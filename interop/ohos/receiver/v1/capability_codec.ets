import {
  canonicalJson,
  compareUnicodeScalars,
  jsonInteger,
  parseStrictJson,
  StrictJsonError,
  StrictJsonArray,
  StrictJsonObject,
  StrictJsonValue,
  strictObjectKeys,
  strictUtf8,
} from './strict_json';
import { ReceiverAction, ReceiverActionDescriptor, ReceiverAnalysisLevel, ReceiverCapabilities, StdinPolicy } from './types';

const ACTIONS: Set<string> = new Set(['compile', 'run', 'analyze', 'validate', 'format', 'query', 'preview']);
const MODES: Set<string> = new Set(['artifact', 'source-interpreter', 'vm', 'native-shared-object', 'diagnostics', 'document', 'project-engine', 'document-preview']);
const PROFILES: Set<string> = new Set(['android', 'ohos']);
const STDIN_POLICIES: Set<string> = new Set(['request-only', 'request-preferred-project-input-file-fallback', 'project-input-file', 'none']);
const DELIVERIES: Set<string> = new Set(['jsonl', 'final', 'none']);
const PRESENTATIONS: Set<string> = new Set(['caller', 'receiver']);
const TOKEN = /^[a-z][a-z0-9-]{0,47}$/;
const NAME = /^[a-z][a-z0-9+._-]{0,47}$/;

function invalid(): never { throw new StrictJsonError('capabilities_invalid'); }

function required(value: StrictJsonObject, key: string): StrictJsonValue {
  const found = value.get(key);
  if (found === undefined) return invalid();
  return found;
}

function object(value: StrictJsonValue): StrictJsonObject {
  if (!(value instanceof StrictJsonObject)) return invalid();
  return value;
}

function text(value: StrictJsonValue, pattern?: RegExp, allowEmpty = false): string {
  if (typeof value !== 'string' || (!allowEmpty && value.length === 0) || (pattern !== undefined && !pattern.test(value))) return invalid();
  return value;
}

function enumText(value: StrictJsonValue, allowed: Set<string>): string {
  const result = text(value);
  if (!allowed.has(result)) return invalid();
  return result;
}

function stringList(value: StrictJsonValue, minimum: number, maximum: number, pattern: RegExp, allowEmpty = false): string[] {
  if (!(value instanceof StrictJsonArray) || value.items.length < minimum || value.items.length > maximum) return invalid();
  const result: string[] = [];
  for (const item of value.items) result.push(text(item, pattern, allowEmpty));
  const seen = new Set<string>();
  for (const item of result) {
    if (seen.has(item)) return invalid();
    seen.add(item);
  }
  return result;
}

function descriptor(value: StrictJsonValue, languages: readonly string[]): ReceiverActionDescriptor {
  const item = object(value);
  const requiredKeys = ['action', 'languages', 'engine', 'mode', 'inputs', 'outputs'];
  const optionalKeys = ['analysisLevel', 'queryModes', 'stdinPolicy', 'acceptedExtensions', 'commands'];
  if (!strictObjectKeys(item, requiredKeys, optionalKeys)) return invalid();
  const action = enumText(required(item, 'action'), ACTIONS) as ReceiverAction;
  const actionLanguages = stringList(required(item, 'languages'), 1, 16, /^[\s\S]*$/, true);
  for (const language of actionLanguages) if (!languages.includes(language)) return invalid();
  const engine = text(required(item, 'engine'));
  if (engine.length < 1 || engine.length > 64) return invalid();
  for (let index = 0; index < engine.length; index++) {
    const code = engine.charCodeAt(index);
    if (code < 0x21 || code > 0x7e) return invalid();
  }
  const mode = enumText(required(item, 'mode'), MODES);
  if ((action === 'compile' && mode !== 'artifact') ||
      (action === 'run' && mode !== 'source-interpreter' && mode !== 'vm' && mode !== 'native-shared-object') ||
      (action === 'analyze' && mode !== 'diagnostics') ||
      ((action === 'validate' || action === 'format') && mode !== 'document') ||
      (action === 'query' && mode !== 'project-engine') || (action === 'preview' && mode !== 'document-preview')) return invalid();
  const inputs = stringList(required(item, 'inputs'), 1, 16, TOKEN);
  const outputs = stringList(required(item, 'outputs'), 0, 16, TOKEN);
  let analysisLevel: ReceiverAnalysisLevel | undefined;
  const analysisValue = item.get('analysisLevel');
  if (action === 'analyze') {
    if (analysisValue === undefined) return invalid();
    const level = enumText(analysisValue, new Set<string>(['syntax', 'semantic']));
    analysisLevel = level as ReceiverAnalysisLevel;
  } else if (analysisValue !== undefined) {
    analysisLevel = enumText(analysisValue, new Set<string>(['syntax', 'semantic'])) as ReceiverAnalysisLevel;
  }
  let queryModes: string[] | undefined;
  const queryValue = item.get('queryModes');
  if (action === 'query') {
    if (queryValue === undefined) return invalid();
    queryModes = stringList(queryValue, 1, 2, /^(statement|script)$/);
  } else if (queryValue !== undefined) return invalid();
  let stdinPolicy: StdinPolicy | undefined;
  const stdinValue = item.get('stdinPolicy');
  if (stdinValue !== undefined) stdinPolicy = enumText(stdinValue, STDIN_POLICIES) as StdinPolicy;
  let acceptedExtensions: string[] | undefined;
  const extensionsValue = item.get('acceptedExtensions');
  if (extensionsValue !== undefined) acceptedExtensions = stringList(extensionsValue, 0, 16384, /^\.[a-z0-9][a-z0-9+_-]*$/);
  let commands: string[] | undefined;
  const commandsValue = item.get('commands');
  if (commandsValue !== undefined) commands = stringList(commandsValue, 0, 16384, NAME);
  const result: ReceiverActionDescriptor = {
    action,
    engine,
    mode,
    analysisLevel,
    languages: actionLanguages,
    inputs,
    outputs,
    stdinPolicy,
    acceptedExtensions,
    queryModes,
    commands,
  };
  return result;
}

function validateProfile(value: StrictJsonValue, languages: readonly string[], platform: string): ReceiverActionDescriptor[] {
  const profile = object(value);
  if (!strictObjectKeys(profile, ['actions', 'commands', 'delivery', 'presentation', 'nestedPath'])) return invalid();
  const actionsValue = required(profile, 'actions');
  if (!(actionsValue instanceof StrictJsonArray) || actionsValue.items.length > 7) return invalid();
  const actions: ReceiverActionDescriptor[] = [];
  const actionNames = new Set<string>();
  for (const item of actionsValue.items) {
    const parsed = descriptor(item, languages);
    if (actionNames.has(parsed.action)) return invalid();
    actionNames.add(parsed.action);
    actions.push(parsed);
  }
  const commands = object(required(profile, 'commands'));
  if (commands.size > 128) return invalid();
  const commandEntries = commands.entries();
  for (const pair of commandEntries) {
    if (!NAME.test(pair.key)) return invalid();
    const command = object(pair.value);
    if (!strictObjectKeys(command, ['file', 'kind'])) return invalid();
    text(required(command, 'file'), /^lib[A-Za-z0-9][A-Za-z0-9+._-]{0,119}\.so$/);
    if (required(command, 'kind') !== 'pie') return invalid();
  }
  const delivery = enumText(required(profile, 'delivery'), DELIVERIES);
  enumText(required(profile, 'presentation'), PRESENTATIONS);
  const nestedPath = required(profile, 'nestedPath');
  if (typeof nestedPath !== 'boolean') return invalid();
  if (commands.size === 0 && actions.length === 0) {
    if (delivery !== 'none' || nestedPath) return invalid();
  } else if (delivery !== (platform === 'android' ? 'jsonl' : 'final')) return invalid();
  for (const item of actions) {
    if (item.commands !== undefined) for (const name of item.commands) if (!commands.has(name)) return invalid();
  }
  return actions;
}

export function decodeReceiverCapabilities(raw: string, sha256: (bytes: Uint8Array) => string): ReceiverCapabilities {
  let parsed: StrictJsonValue;
  try {
    parsed = parseStrictJson(raw, { rejectNul: true, rejectNonInteger: true, maxBytes: null });
  } catch {
    return invalid();
  }
  const root = object(parsed);
  if (!strictObjectKeys(root, ['schema', 'protocol', 'revision', 'language', 'languages', 'platforms'])) return invalid();
  if (jsonInteger(required(root, 'schema')) !== 1 || text(required(root, 'protocol')) !== 'qfli-toolchain/1') return invalid();
  const revision = jsonInteger(required(root, 'revision'));
  if (revision === null || revision < 1 || revision > 2147483647) return invalid();
  const language = text(required(root, 'language'), /^(cpp|dart|go|java|json|lua|note|python|rust|sql|web)$/);
  const languages = stringList(required(root, 'languages'), 1, 16, /^[\s\S]*$/, true);
  for (let index = 1; index < languages.length; index++) {
    if (compareUnicodeScalars(languages[index - 1], languages[index]) >= 0) return invalid();
  }
  if (!languages.includes(language)) return invalid();
  const profiles = object(required(root, 'platforms'));
  if (profiles.size !== 2) return invalid();
  for (const key of profiles.keys()) if (!PROFILES.has(key)) return invalid();
  const android = profiles.get('android');
  const ohos = profiles.get('ohos');
  if (android === undefined || ohos === undefined) return invalid();
  validateProfile(android, languages, 'android');
  const actions = validateProfile(ohos, languages, 'ohos');
  const canonical = canonicalJson(parsed);
  const bytes = strictUtf8(canonical, true);
  if (bytes.length > 16 * 1024) return invalid();
  const digest = sha256(bytes);
  if (!/^[0-9a-f]{64}$/.test(digest)) return invalid();
  const result: ReceiverCapabilities = { canonicalJson: canonical, digest, language, languages, actions };
  return result;
}

export function canonicalizeCapabilityInput(raw: string): string {
  const parsed = parseStrictJson(raw, { rejectNul: true, rejectNonInteger: true, maxBytes: null });
  const canonical = canonicalJson(parsed);
  if (strictUtf8(canonical, true).length > 16 * 1024) throw new StrictJsonError('size');
  return canonical;
}

export function capabilityAction(capabilities: ReceiverCapabilities, action: ReceiverAction, language: string): ReceiverActionDescriptor | null {
  for (const descriptor of capabilities.actions) {
    if (descriptor.action === action && descriptor.languages.includes(language)) return descriptor;
  }
  return null;
}

export function isCapabilityInteger(value: StrictJsonValue): boolean {
  return jsonInteger(value) !== null;
}

export function hasCapabilityProfile(raw: StrictJsonObject, name: string): boolean {
  const profilesValue = raw.get('platforms');
  if (profilesValue === undefined || !(profilesValue instanceof StrictJsonObject)) return false;
  return profilesValue.has(name);
}

export function validateCapabilityRoot(raw: StrictJsonValue): boolean {
  if (!(raw instanceof StrictJsonObject)) return false;
  return strictObjectKeys(raw, ['schema', 'protocol', 'revision', 'language', 'languages', 'platforms']);
}

export function canonicalCapabilityDigest(raw: string, sha256: (bytes: Uint8Array) => string): string {
  const canonical = canonicalizeCapabilityInput(raw);
  return sha256(strictUtf8(canonical, true));
}
