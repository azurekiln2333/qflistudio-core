import {
  ReceiverAction, ReceiverCapabilities, ReceiverCorrelation, ReceiverFile, ReceiverOptions,
  ReceiverParameters, ReceiverParameterValue, ReceiverPurpose, ReceiverRequest, ReceiverWantEnvelope,
} from './types';
import { CALLER_BUNDLE_KEY, CALLER_TOKEN_KEY, CALLER_UID_KEY, normalizeSystemCaller, STUDIO_BUNDLE } from './identity';
import {
  canonicalJson, jsonInteger, parseStrictJson, StrictJsonArray, StrictJsonNumber,
  StrictJsonObject, StrictJsonValue, strictObjectKeys, strictUtf8,
} from './strict_json';
import { capabilityAction } from './capability_codec';

export const MAX_INPUT_BYTES = 262144;
export const MAX_INPUT_FILES = 64;

export class ReceiverRequestError extends Error {
  readonly code: string;
  constructor(code: string) { super(code); this.code = code; this.name = 'ReceiverRequestError'; }
}

function bad(): never { throw new ReceiverRequestError('bad_request'); }
function text(parameters: ReceiverParameters, key: string): string {
  const value = parameters.get(key);
  if (typeof value !== 'string') return bad();
  return value;
}
function jsonText(value: StrictJsonValue | undefined): string {
  if (typeof value !== 'string') return bad();
  return value;
}

export function validateRelativePath(path: string): boolean {
  if (path.length === 0 || path.length > 240 || path.indexOf('\\') >= 0 || path.startsWith('/') || path.indexOf(':') >= 0) return false;
  try { strictUtf8(path, true); } catch { return false; }
  for (let index = 0; index < path.length; index++) {
    const code = path.charCodeAt(index);
    if (code < 0x20 || code === 0x7f) return false;
  }
  for (const part of path.split('/')) {
    if (part.length === 0 || part === '.' || part === '..' || part.startsWith('.')) return false;
  }
  return true;
}

export function validateProjectRoot(root: string): boolean {
  if (!root.startsWith('/') || root === '/' || root.endsWith('/') || root.indexOf('\\') >= 0 || root.indexOf(':') >= 0) return false;
  try { if (strictUtf8(root, true).length > 4096) return false; } catch { return false; }
  const parts = root.slice(1).split('/');
  for (const part of parts) if (part.length === 0 || part === '.' || part === '..') return false;
  for (let index = 0; index < root.length; index++) if (root.charCodeAt(index) < 0x20 || root.charCodeAt(index) === 0x7f) return false;
  return true;
}

// Authentication is intentionally separate from request decoding and side effects.
export function decodeCorrelation(want: ReceiverWantEnvelope, receiverBundle: string, bridgeAction: string): ReceiverCorrelation | null {
  const caller = normalizeSystemCaller(want.parameters);
  if (caller === null || caller.bundle !== STUDIO_BUNDLE) return null;
  const parameters = want.parameters;
  if (parameters.get('protocol') !== 'qfli-interop/1' || parameters.get('callerBundle') !== STUDIO_BUNDLE ||
      parameters.get('bridgeAction') !== bridgeAction) return null;
  const sessionId = parameters.get('sessionId');
  const sessionToken = parameters.get('sessionToken');
  if (typeof sessionId !== 'string' || typeof sessionToken !== 'string') return null;
  const legacy = !parameters.has('purpose') && !parameters.has('extensionRevision');
  let generation = 0;
  if (legacy) {
    if (!/^[A-Za-z0-9_-]{8,64}$/.test(sessionId) || !/^[A-Za-z0-9]{16,64}$/.test(sessionToken)) return null;
  } else {
    const suppliedGeneration = parameters.get('generation');
    if (!/^[0-9a-f]{32}$/.test(sessionId) || !/^[0-9a-f]{64}$/.test(sessionToken) ||
        typeof suppliedGeneration !== 'number' || !Number.isSafeInteger(suppliedGeneration) || suppliedGeneration < 1 ||
        parameters.get('expectedReceiverBundle') !== receiverBundle) return null;
    generation = suppliedGeneration;
  }
  const correlation: ReceiverCorrelation = { caller, expectedReceiverBundle: receiverBundle,
    sessionId, sessionToken, generation, legacy };
  return correlation;
}

function decodeBase64(value: string): Uint8Array {
  if (value.length % 4 !== 0 || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) return bad();
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  const output: number[] = [];
  for (let index = 0; index < value.length; index += 4) {
    const a = alphabet.indexOf(value[index]);
    const b = alphabet.indexOf(value[index + 1]);
    const c = value[index + 2] === '=' ? 0 : alphabet.indexOf(value[index + 2]);
    const d = value[index + 3] === '=' ? 0 : alphabet.indexOf(value[index + 3]);
    if ((value[index + 2] === '=' && (b & 15) !== 0) || (value[index + 3] === '=' && value[index + 2] !== '=' && (c & 3) !== 0)) return bad();
    output.push((a << 2) | (b >> 4));
    if (value[index + 2] !== '=') output.push(((b & 15) << 4) | (c >> 2));
    if (value[index + 3] !== '=') output.push(((c & 3) << 6) | d);
    if (output.length > MAX_INPUT_BYTES) throw new ReceiverRequestError('payload_too_large');
  }
  return new Uint8Array(output);
}

function decodeFiles(serialized: string, digest: string, sha256: (bytes: Uint8Array) => string): ReceiverFile[] {
  if (serialized.length > MAX_INPUT_BYTES * 2) throw new ReceiverRequestError('payload_too_large');
  const bytes = strictUtf8(serialized, true);
  if (!/^[0-9a-f]{64}$/.test(digest) || sha256(bytes) !== digest) throw new ReceiverRequestError('payload_integrity');
  const decoded = parseStrictJson(serialized, { rejectNul: true, rejectNonInteger: true, maxBytes: MAX_INPUT_BYTES * 2 });
  if (!(decoded instanceof StrictJsonArray) || decoded.items.length > MAX_INPUT_FILES) return bad();
  const result: ReceiverFile[] = [];
  const seen = new Set<string>();
  let total = 0;
  for (const value of decoded.items) {
    if (!(value instanceof StrictJsonObject) || !strictObjectKeys(value, ['path', 'content'])) return bad();
    const path = jsonText(value.get('path'));
    if (!validateRelativePath(path) || seen.has(path)) return bad();
    for (const previous of seen) if (previous.startsWith(`${path}/`) || path.startsWith(`${previous}/`)) return bad();
    seen.add(path);
    const content = decodeBase64(jsonText(value.get('content')));
    total += content.length;
    if (total > MAX_INPUT_BYTES) throw new ReceiverRequestError('payload_too_large');
    const file: ReceiverFile = { path, bytes: content };
    result.push(file);
  }
  return result;
}

function parseStringArray(raw: string): readonly string[] {
  const value = parseStrictJson(raw, { rejectNul: true, maxBytes: 100000 });
  if (!(value instanceof StrictJsonArray) || value.items.length > 64 || canonicalJson(value) !== raw) return bad();
  const result: string[] = [];
  let total = 0;
  for (const item of value.items) {
    if (typeof item !== 'string') return bad();
    const length = strictUtf8(item, true).length;
    total += length;
    if (length > 4096 || total > 16384) return bad();
    result.push(item);
  }
  return result;
}

function parseOptions(raw: string, action: ReceiverAction, engine: string, queryModes: readonly string[] | undefined): ReceiverOptions {
  const value = parseStrictJson(raw, { rejectNul: true, rejectNonInteger: true, maxBytes: 16384 });
  if (!(value instanceof StrictJsonObject) || canonicalJson(value) !== raw) return bad();
  const result = new Map<string, ReceiverParameterValue>();
  if (action === 'query') {
    if (!strictObjectKeys(value, ['engine', 'mode'], ['parameters'])) return bad();
    const selectedEngine = value.get('engine');
    const mode = value.get('mode');
    if (typeof selectedEngine !== 'string' || selectedEngine !== engine || (selectedEngine !== 'sqlite' && selectedEngine !== 'mysql') ||
        typeof mode !== 'string' || queryModes === undefined || !queryModes.includes(mode)) return bad();
    result.set('engine', selectedEngine);
    result.set('mode', mode);
    const parameters = value.get('parameters');
    if (parameters !== undefined) {
      if (mode !== 'statement' || !(parameters instanceof StrictJsonArray) || parameters.items.length > 256) return bad();
      const items: Array<string | null> = [];
      for (const parameter of parameters.items) {
        if (parameter === null) {
          items.push(null);
        } else {
          const text = jsonText(parameter);
          if (strictUtf8(text, true).length > 4096) return bad();
          items.push(text);
        }
      }
      result.set('parameters', items);
    }
    return result;
  }
  if (action === 'preview') {
    // Only the frozen receiver-owned options are recognized here. This does
    // not implement or adopt the separately blocked HTTP ownership draft.
    const noteKeys = ['schema', 'presentation', 'sourceMode', 'closePolicy'];
    const webKeys = ['bridgeMode', 'upstreamHost', 'upstreamPort', 'healthPath', 'healthToken', 'startupTimeoutMs'];
    const web = value.has('bridgeMode');
    if (!strictObjectKeys(value, web ? noteKeys.concat(webKeys) : noteKeys)) return bad();
    if (jsonInteger(value.get('schema')) !== 1 || value.get('presentation') !== 'receiver' ||
        value.get('sourceMode') !== 'copied-project' || value.get('closePolicy') !== 'final-on-close-timeout-cancel-error') return bad();
    if (web && (value.get('bridgeMode') !== 'receiver-owned' || value.get('upstreamHost') !== '127.0.0.1' ||
        jsonInteger(value.get('upstreamPort')) !== 0 || value.get('healthPath') !== '/__qfli/health' ||
        jsonInteger(value.get('startupTimeoutMs')) !== 10000 || typeof value.get('healthToken') !== 'string' ||
        jsonText(value.get('healthToken')).length === 0)) return bad();
    for (const member of value.entries()) {
      if (member.value instanceof StrictJsonNumber) {
        const integer = jsonInteger(member.value);
        if (integer === null) return bad();
        result.set(member.key, integer);
      } else if (typeof member.value === 'string') result.set(member.key, member.value);
      else return bad();
    }
    return result;
  }
  if (value.size !== 0) return bad();
  return result;
}

export function decodeAuthenticatedRequest(want: ReceiverWantEnvelope, correlation: ReceiverCorrelation,
  capabilities: ReceiverCapabilities, sha256: (bytes: Uint8Array) => string): ReceiverRequest {
  const parameters = want.parameters;
  const allowed = new Set<string>(['protocol', 'sessionId', 'sessionToken', 'language', 'entry', 'action', 'stdin', 'timeoutMs',
    'callerBundle', 'bridgeAction', 'files', 'filesDigest', 'purpose', 'extensionRevision', 'generation',
    'expectedReceiverBundle', 'stdinPresent', 'argvJson', 'optionsJson', CALLER_BUNDLE_KEY, CALLER_UID_KEY, CALLER_TOKEN_KEY]);
  for (const key of parameters.keys()) if (!allowed.has(key)) return bad();
  const language = text(parameters, 'language');
  const entry = text(parameters, 'entry');
  const actionText = text(parameters, 'action');
  const stdin = text(parameters, 'stdin');
  const timeoutText = text(parameters, 'timeoutMs');
  const filesText = text(parameters, 'files');
  const timeoutMs = /^(0|[1-9][0-9]*)$/.test(timeoutText) ? Number(timeoutText) : -1;
  if (!Number.isSafeInteger(timeoutMs) || timeoutMs < 1000 || timeoutMs > 120000) return bad();
  const stdinBytes = strictUtf8(stdin, true);
  if (stdinBytes.length > 4096) throw new ReceiverRequestError('payload_too_large');
  const files = decodeFiles(filesText, text(parameters, 'filesDigest'), sha256);
  const actions = ['compile', 'run', 'analyze', 'validate', 'format', 'query', 'preview'];
  if (!actions.includes(actionText) || language.length === 0) return bad();
  const action = actionText as ReceiverAction;
  let purpose: ReceiverPurpose = ReceiverPurpose.probe;
  let stdinPresent = false;
  let argv: readonly string[] = [];
  let options: ReceiverOptions = new Map<string, ReceiverParameterValue>();
  if (correlation.legacy) {
    if (parameters.has('stdinPresent') || parameters.has('generation') || parameters.has('expectedReceiverBundle') ||
        parameters.has('argvJson') || parameters.has('optionsJson')) return bad();
  } else {
    const purposeValue = parameters.get('purpose');
    if ((purposeValue !== 'capabilities' && purposeValue !== 'execute' && purposeValue !== 'cancel') || parameters.get('extensionRevision') !== '1') return bad();
    purpose = purposeValue as ReceiverPurpose;
    const present = parameters.get('stdinPresent');
    if (typeof present !== 'boolean') return bad();
    stdinPresent = present;
    if (!stdinPresent && stdinBytes.length !== 0) return bad();
  }
  if (purpose !== 'execute') {
    if (entry !== '' || stdin !== '' || stdinPresent || filesText !== '[]' || files.length !== 0 || want.uri !== undefined ||
        parameters.has('argvJson') || parameters.has('optionsJson')) return bad();
    if (purpose !== 'cancel' && action !== 'analyze') return bad();
    if (!capabilities.languages.includes(language)) throw new ReceiverRequestError('unsupported_language');
  } else {
    const descriptor = capabilityAction(capabilities, action, language);
    if (descriptor === null) throw new ReceiverRequestError('toolchain_unavailable');
    if (stdinPresent && (descriptor.stdinPolicy === undefined || descriptor.stdinPolicy === 'none')) return bad();
    if (!validateRelativePath(entry) || !files.some(file => file.path === entry)) return bad();
    if (descriptor.acceptedExtensions !== undefined && !descriptor.acceptedExtensions.some(extension => entry.endsWith(extension))) return bad();
    if (want.uri === undefined || !/^(file|content):\/\//.test(want.uri) || strictUtf8(want.uri, true).length > 4096 ||
        typeof want.flags !== 'number' || !Number.isSafeInteger(want.flags) || want.flags < 0) return bad();
    argv = parseStringArray(text(parameters, 'argvJson'));
    options = parseOptions(text(parameters, 'optionsJson'), action, descriptor.engine, descriptor.queryModes);
  }
  const request: ReceiverRequest = { caller: correlation.caller, expectedReceiverBundle: correlation.expectedReceiverBundle,
    sessionId: correlation.sessionId, sessionToken: correlation.sessionToken, generation: correlation.generation,
    legacy: correlation.legacy, purpose, language, entry, action, timeoutMs, stdinPresent, stdinBytes,
    files, argv, options, payloadUri: want.uri, flags: want.flags ?? 0 };
  return request;
}
