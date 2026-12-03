import { ReceiverBinding, ReceiverIdentity, ReceiverParameterValue, ReceiverParameters, SystemCaller } from './types';

export const STUDIO_BUNDLE = 'com.azurekiln.qflistudio';
export const CALLER_BUNDLE_KEY = 'ohos.aafwk.param.callerBundleName';
export const CALLER_UID_KEY = 'ohos.aafwk.param.callerUid';
export const CALLER_TOKEN_KEY = 'ohos.aafwk.param.callerToken';

function int32(value: ReceiverParameterValue | undefined): number | null {
  let normalized = -1;
  if (typeof value === 'string') {
    if (!/^[0-9]+$/.test(value) || value.length > 64) return null;
    normalized = Number(value);
  } else if (typeof value === 'number') normalized = value;
  return Number.isInteger(normalized) && normalized >= 0 && normalized <= 2147483647 ? normalized : null;
}

// Pure normalization only. The Ability must supply the actual system Want fields.
export function normalizeSystemCaller(parameters: ReceiverParameters): SystemCaller | null {
  const bundle = parameters.get(CALLER_BUNDLE_KEY);
  const uid = int32(parameters.get(CALLER_UID_KEY));
  const token = int32(parameters.get(CALLER_TOKEN_KEY));
  if (typeof bundle !== 'string' || bundle.length === 0 || uid === null || token === null || token === 0) return null;
  const caller: SystemCaller = { bundle, uid, token };
  return caller;
}

export function sameCaller(a: SystemCaller, b: SystemCaller): boolean {
  return a.bundle === b.bundle && a.uid === b.uid && a.token === b.token;
}

export function sameBinding(a: ReceiverBinding, b: ReceiverBinding): boolean {
  return sameCaller(a.caller, b.caller) && a.expectedReceiverBundle === b.expectedReceiverBundle &&
    a.sessionId === b.sessionId && a.sessionToken === b.sessionToken && a.generation === b.generation;
}

export function validateOwnIdentity(identity: ReceiverIdentity, bundle: string): ReceiverIdentity {
  if (identity.bundle !== bundle || int32(identity.uid) !== identity.uid || int32(identity.token) !== identity.token ||
      identity.token === 0 || !/^(0|[1-9][0-9]*)$/.test(identity.version)) throw new Error('invalid_self_identity');
  const result: ReceiverIdentity = { bundle: identity.bundle, uid: identity.uid, token: identity.token, version: identity.version };
  return result;
}
