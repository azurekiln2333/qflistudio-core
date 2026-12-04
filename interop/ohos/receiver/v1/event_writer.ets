import {
  ReceiverArtifactDescriptor, ReceiverCapabilities, ReceiverCorrelation, ReceiverGrantRecord, ReceiverIdentity,
  ReceiverParameterValue, ReceiverReply, ReceiverTerminal,
} from './types';
import { canonicalJson, parseStrictJson, strictUtf8 } from './strict_json';

export interface BoundedReceiverText {
  readonly text: string;
  readonly truncated: boolean;
}

export function boundReceiverText(text: string): BoundedReceiverText {
  let length = 0;
  let end = 0;
  let invalid = false;
  for (let index = 0; index < text.length;) {
    const first = text.charCodeAt(index);
    let width = 1;
    let bytes = first < 0x80 ? 1 : first < 0x800 ? 2 : 3;
    if (first >= 0xd800 && first <= 0xdbff) {
      const low = text.charCodeAt(index + 1);
      if (index + 1 >= text.length || low < 0xdc00 || low > 0xdfff) { invalid = true; break; }
      width = 2;
      bytes = 4;
    } else if (first >= 0xdc00 && first <= 0xdfff) { invalid = true; break; }
    if (length + bytes > 4096) break;
    length += bytes;
    index += width;
    end = index;
  }
  const result: BoundedReceiverText = { text: text.slice(0, end), truncated: invalid || end !== text.length };
  return result;
}

function base(correlation: ReceiverCorrelation, identity: ReceiverIdentity): Map<string, ReceiverParameterValue> {
  const parameters = new Map<string, ReceiverParameterValue>();
  parameters.set('protocol', 'qfli-interop/1');
  parameters.set('sessionId', correlation.sessionId);
  parameters.set('sessionToken', correlation.sessionToken);
  parameters.set('seq', '1');
  parameters.set('extensionRevision', '1');
  if (!correlation.legacy) parameters.set('generation', correlation.generation);
  parameters.set('receiverVersion', identity.version);
  parameters.set('receiverBundle', identity.bundle);
  parameters.set('receiverUid', identity.uid);
  parameters.set('receiverToken', identity.token);
  return parameters;
}

export function capabilityReply(correlation: ReceiverCorrelation, identity: ReceiverIdentity,
  capabilities: ReceiverCapabilities): ReceiverReply {
  const parameters = base(correlation, identity);
  parameters.set('event', 'done');
  parameters.set('text', '');
  parameters.set('exitCode', '0');
  parameters.set('capabilitiesJson', capabilities.canonicalJson);
  parameters.set('capabilitiesDigest', capabilities.digest);
  parameters.set('languages', capabilities.languages);
  const reply: ReceiverReply = { parameters };
  return reply;
}

export function terminalReply(correlation: ReceiverCorrelation, identity: ReceiverIdentity,
  terminal: ReceiverTerminal, grants: readonly ReceiverGrantRecord[] = []): ReceiverReply {
  if (!Number.isInteger(terminal.exitCode) || terminal.exitCode < 0 || terminal.exitCode > 255) throw new Error('invalid_terminal');
  const bounded = boundReceiverText(terminal.text);
  const parameters = base(correlation, identity);
  parameters.set('event', terminal.code === undefined ? 'done' : 'error');
  parameters.set('text', bounded.text);
  parameters.set('exitCode', `${terminal.exitCode}`);
  if (terminal.code !== undefined) parameters.set('code', terminal.code);
  // Serialize the closed result independently of legacy parameter types.
  const result = `{"status":"${terminal.status}","exitCode":${terminal.exitCode},"confirmedStop":${terminal.confirmedStop ? 'true' : 'false'},"reason":"${terminal.reason}","outputTruncated":${terminal.outputTruncated || bounded.truncated ? 'true' : 'false'}}`;
  parameters.set('resultJson', canonicalJson(parseStrictJson(result)));
  if (grants.length > 1) throw new Error('multiple_grants');
  if (grants.length === 1) {
    const grant = grants[0];
    // JSON.stringify sees only explicit typed scalar/descriptor fields here.
    const wire: ArtifactGrantWire = { schema: 1, uri: grant.uri, size: grant.size, sha256: grant.sha256, files: grant.files };
    parameters.set('artifactGrantJson', canonicalJson(parseStrictJson(JSON.stringify(wire))));
    parameters.set('artifactDescriptorsJson', canonicalJson(parseStrictJson(JSON.stringify(grant.files))));
  }
  strictUtf8(bounded.text);
  const reply: ReceiverReply = { parameters };
  return reply;
}

interface ArtifactGrantWire {
  readonly schema: number;
  readonly uri: string;
  readonly size: number;
  readonly sha256: string;
  readonly files: readonly ReceiverArtifactDescriptor[];
}
