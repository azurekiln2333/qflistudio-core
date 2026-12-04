import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import {
  boundReceiverText, canonicalizeCapabilityInput, decodeReceiverCapabilities, normalizeSystemCaller,
  CALLER_BUNDLE_KEY, CALLER_TOKEN_KEY, CALLER_UID_KEY, STUDIO_BUNDLE, ReceiverParameterValue,
  decodeAuthenticatedRequest,
} from '../../../../interop/ohos/receiver/v1/index';
import { canonicalJson, parseStrictJson, StrictJsonNumber, StrictJsonObject, StrictJsonValue, strictUtf8 } from '../../../../interop/ohos/receiver/v1/strict_json';

const sha256 = (bytes: Uint8Array): string => createHash('sha256').update(bytes).digest('hex');

// Authored expected bytes from frozen Next 2ceb001003b4185b01544242116bb7fb0d07e1e4,
// fixture e08296014837f5095f462db3e62af126d8a6bb85. Never derive expected strings
// by calling the implementation under test.
const vectors = [
  {
    input: '{"s":"\\\"\\\\\\/\\b\\t\\n\\f\\r\\u0001\\u001f"}',
    canonical: '{"s":"\\\"\\\\/\\b\\t\\n\\f\\r\\u0001\\u001f"}',
    length: 35,
    hex: '7b2273223a225c225c5c2f5c625c745c6e5c665c725c75303030315c7530303166227d',
    digest: '56b4b7ebd1f5728c1b15db55fc5817aea601450711bb434a11a57c60af0f17d6',
  },
  {
    input: '{"s":"\\u00e9\\u4e2d\\u0065\\u0301\\u2028\\u2029\\ud83d\\ude00\\u007f"}',
    canonical: '{"s":"é中é\u2028\u2029😀\u007f"}',
    length: 27,
    hex: '7b2273223a22c3a9e4b8ad65cc81e280a8e280a9f09f98807f227d',
    digest: 'ee5ca9709ee6f94566ac103a2c469f1223458cb9463d027e4a5ea39ba78ec106',
  },
  {
    input: '{"\\ud800\\udc00":"supplementary","\\ue000":"bmp","a":"ascii"}',
    canonical: '{"a":"ascii","\ue000":"bmp","𐀀":"supplementary"}',
    length: 48,
    hex: '7b2261223a226173636969222c22ee8080223a22626d70222c22f0908080223a22737570706c656d656e74617279227d',
    digest: '144a1806534e5d25e81ad0b41219da80b94a75a737eb6b43658f489a26861d24',
  },
  {
    input: '{"z":[{"b":2,"a":1},"e\\u0301","\\u00e9"],"a":true}',
    canonical: '{"a":true,"z":[{"a":1,"b":2},"é","é"]}',
    length: 41,
    hex: '7b2261223a747275652c227a223a5b7b2261223a312c2262223a327d2c2265cc81222c22c3a9225d7d',
    digest: '37a073eae0b076a8b80773178f658e64709ce6d9bdf5c18bfef2d85889386ad8',
  },
];

for (const vector of vectors) test(`canonical scalar bytes ${vector.digest.slice(0, 8)}`, () => {
  const canonical = canonicalizeCapabilityInput(vector.input);
  const bytes = strictUtf8(canonical);
  assert.equal(canonical, vector.canonical);
  assert.equal(bytes.length, vector.length);
  assert.equal(Buffer.from(bytes).toString('hex'), vector.hex);
  assert.equal(sha256(bytes), vector.digest);
});

for (const input of [
  '{"s":"\\u0000"}', '{"\\u0000":"x"}', '{"s":"\\ud800"}', '{"s":"\\udc00"}',
  '{"a":1,"\\u0061":2}', '{"n":1.0}', '{"n":1e0}', '{"n":NaN}', '{"n":Infinity}',
  '{"x":{"a":1,"a":2}}', '{"x":[{"a":1,"a":2}]}', '{"s":"' + '\ud800' + '"}',
]) test(`strict canonical rejection ${JSON.stringify(input)}`, () => {
  assert.throws(() => canonicalizeCapabilityInput(input));
});

test('capability canonical helper rejects manually constructed NUL and noninteger AST values', () => {
  for (const value of ['\u0000', new StrictJsonNumber('1.0'), new StrictJsonNumber('1e0')]) {
    assert.throws(() => canonicalJson(value));
    assert.throws(() => canonicalJson(new StrictJsonObject(new Map<string, StrictJsonValue>([['s', value]]))));
  }
});

test('pure capability canonicalization has no invented raw whitespace transport cap', () => {
  const raw = ' '.repeat(1048577) + vectors[0].input;
  assert.equal(canonicalizeCapabilityInput(raw), vectors[0].canonical);
  const document = JSON.stringify(capabilityDocument());
  assert.equal(decodeReceiverCapabilities(' '.repeat(1048577) + document, sha256).language, 'sql');
});

test('request syntax numbers retain lexical fractional/exponent forms and escaped NUL', () => {
  const value = parseStrictJson('{"fraction":1000.0,"exponent":1e3,"entry":"\\u0000"}');
  assert.ok(value instanceof StrictJsonObject);
  const fraction = value.get('fraction');
  const exponent = value.get('exponent');
  assert.ok(fraction instanceof StrictJsonNumber);
  assert.ok(exponent instanceof StrictJsonNumber);
  assert.equal(fraction.raw, '1000.0');
  assert.equal(exponent.raw, '1e3');
  assert.equal(value.get('entry'), '\u0000');
});

test('system identity normalization accepts only exact unsigned int32 number/decimal forms', () => {
  for (const value of [0, 42, 2147483647, '0', '00042', '2147483647']) {
    const caller = normalizeSystemCaller(new Map<string, ReceiverParameterValue>([
      [CALLER_BUNDLE_KEY, STUDIO_BUNDLE], [CALLER_UID_KEY, value], [CALLER_TOKEN_KEY, '7'],
    ]));
    assert.equal(caller?.uid, Number(value));
    assert.equal(caller?.token, 7);
  }
  for (const value of [-1, 1.5, NaN, Infinity, 2147483648, '', '-1', '+1', ' 1', '1 ', '1.0', '1e0', '0x10', '2147483648']) {
    assert.equal(normalizeSystemCaller(new Map<string, ReceiverParameterValue>([
      [CALLER_BUNDLE_KEY, STUDIO_BUNDLE], [CALLER_UID_KEY, value], [CALLER_TOKEN_KEY, 7],
    ])), null);
  }
  assert.equal(normalizeSystemCaller(new Map<string, ReceiverParameterValue>([
    [CALLER_BUNDLE_KEY, STUDIO_BUNDLE], [CALLER_UID_KEY, 42], [CALLER_TOKEN_KEY, 0],
  ])), null);
});

test('foreground text is bounded at a Unicode scalar boundary without trimming newlines', () => {
  const bounded = boundReceiverText('a'.repeat(4093) + '😀\r\n');
  assert.equal(bounded.text, 'a'.repeat(4093));
  assert.equal(bounded.truncated, true);
  assert.deepEqual(boundReceiverText('a'.repeat(4092) + '😀'), { text: 'a'.repeat(4092) + '😀', truncated: false });
  assert.deepEqual(boundReceiverText('x\r\n'), { text: 'x\r\n', truncated: false });
});

test('amendment-4 engine tokens accept every visible ASCII scalar after JSON decoding', () => {
  for (let code = 0x21; code <= 0x7e; code++) {
    const engine = String.fromCharCode(code);
    const decoded = decodeReceiverCapabilities(JSON.stringify(capabilityDocument(engine)), sha256);
    assert.equal(decoded.actions[0].engine, engine, `U+${code.toString(16).padStart(4, '0')}`);
  }
});

test('amendment-4 engine tokens count decoded characters and preserve canonical escaping', () => {
  const quote = '"'.repeat(64);
  const backslash = '\\'.repeat(64);
  for (const engine of [quote, backslash]) {
    const decoded = decodeReceiverCapabilities(JSON.stringify(capabilityDocument(engine)), sha256);
    assert.equal(decoded.actions[0].engine, engine);
    assert.equal(decoded.actions[0].engine.length, 64);
  }

  const escapedBang = '\\u0021'.repeat(64);
  const escaped = decodeReceiverCapabilities(
    engineDocumentFromEncodedToken(`"${escapedBang}"`), sha256,
  );
  const literal = decodeReceiverCapabilities(JSON.stringify(capabilityDocument('!'.repeat(64))), sha256);
  assert.equal(escaped.actions[0].engine, '!'.repeat(64));
  assert.equal(escaped.canonicalJson, literal.canonicalJson);

  const equivalentSpellings = ['"!"', '"\\u0021"'];
  const canonicalBang = decodeReceiverCapabilities(engineDocumentFromEncodedToken(equivalentSpellings[0]), sha256);
  for (const spelling of equivalentSpellings.slice(1)) {
    assert.equal(
      decodeReceiverCapabilities(engineDocumentFromEncodedToken(spelling), sha256).canonicalJson,
      canonicalBang.canonicalJson,
    );
  }
  const slashSpellings = ['"/"', '"\\/"', '"\\u002f"'];
  const canonicalSlash = decodeReceiverCapabilities(engineDocumentFromEncodedToken(slashSpellings[0]), sha256);
  for (const spelling of slashSpellings.slice(1)) {
    const decoded = decodeReceiverCapabilities(engineDocumentFromEncodedToken(spelling), sha256);
    assert.equal(decoded.actions[0].engine, '/');
    assert.equal(decoded.canonicalJson, canonicalSlash.canonicalJson);
  }
});

for (const engine of [
  '', ' ', 'sqlite ', ' sqlite', 'sqlite\n', 'sqlite\r', '\u007f', 'é', '中', '!'.repeat(65),
  ...Array.from({ length: 0x20 }, (_, code) => `x${String.fromCharCode(code)}`),
]) test(`amendment-4 rejects the complete engine token ${JSON.stringify(engine)}`, () => {
  assert.throws(() => decodeReceiverCapabilities(JSON.stringify(capabilityDocument(engine)), sha256));
});

for (const token of ['null', '1', 'true', '[]', '{}']) {
  test(`amendment-4 rejects non-string engine ${token}`, () => {
    assert.throws(() => decodeReceiverCapabilities(engineDocumentFromEncodedToken(token), sha256));
  });
}

test('SQL query engine selection remains exact to the advertised engine', () => {
  const advertised = decodeReceiverCapabilities(JSON.stringify(capabilityDocument('mysql')), sha256);
  const accepted = sqlQueryRequest(advertised, 'mysql');
  assert.equal(accepted.options.get('engine'), 'mysql');
  assert.throws(
    () => sqlQueryRequest(advertised, 'sqlite'),
    error => error instanceof Error && error.message === 'bad_request',
  );
});

test('SQL statement parameters preserve null/string values and UTF-8 boundaries', () => {
  const advertised = decodeReceiverCapabilities(JSON.stringify(capabilityDocument()), sha256);
  const values = [null, '', 'quoted " value', 'é'.repeat(2048), null];
  const accepted = sqlQueryRequest(advertised, 'sqlite', JSON.stringify({
    engine: 'sqlite', mode: 'statement', parameters: values,
  }));
  assert.deepEqual(accepted.options.get('parameters'), values);
  assert.deepEqual(sqlQueryRequest(advertised, 'sqlite', JSON.stringify({
    engine: 'sqlite', mode: 'statement', parameters: Array(256).fill(null),
  })).options.get('parameters'), Array(256).fill(null));
});

test('SQL parameters reject other JSON values, oversize strings, counts and script mode', () => {
  const advertised = decodeReceiverCapabilities(JSON.stringify(capabilityDocument()), sha256);
  for (const parameters of [[false], [true], [1], [{}], [[]], ['é'.repeat(2048) + 'x'], ['a\u0000b'], Array(257).fill(null)]) {
    assert.throws(() => sqlQueryRequest(advertised, 'sqlite', JSON.stringify({
      engine: 'sqlite', mode: 'statement', parameters,
    })));
  }
  assert.throws(() => sqlQueryRequest(advertised, 'sqlite', JSON.stringify({
    engine: 'sqlite', mode: 'script', parameters: [null, 'value'],
  })));
});

function engineDocumentFromEncodedToken(token: string): string {
  const document = JSON.stringify(capabilityDocument());
  const encodedDefault = '"sqlite"';
  assert.ok(document.includes(encodedDefault));
  return document.replace(encodedDefault, token);
}

function sqlQueryRequest(capabilities: ReturnType<typeof decodeReceiverCapabilities>, engine: string,
  optionsJson = JSON.stringify({ engine, mode: 'statement' })) {
  const files = '[{"content":"c2VsZWN0IDE=","path":"main.sql"}]';
  const parameters = new Map<string, ReceiverParameterValue>([
    [CALLER_BUNDLE_KEY, STUDIO_BUNDLE], [CALLER_UID_KEY, 10], [CALLER_TOKEN_KEY, 11],
    ['protocol', 'qfli-interop/1'], ['sessionId', 'a'.repeat(32)], ['sessionToken', 'b'.repeat(64)],
    ['language', 'sql'], ['entry', 'main.sql'], ['action', 'query'], ['stdin', ''], ['timeoutMs', '1000'],
    ['callerBundle', STUDIO_BUNDLE], ['bridgeAction', 'fixture.callback'], ['files', files],
    ['filesDigest', sha256(strictUtf8(files))], ['purpose', 'execute'], ['extensionRevision', '1'],
    ['generation', 1], ['expectedReceiverBundle', 'com.azurekiln.qfli.sql'], ['stdinPresent', false],
    ['argvJson', '[]'], ['optionsJson', optionsJson],
  ]);
  const correlation = {
    caller: { bundle: STUDIO_BUNDLE, uid: 10, token: 11 },
    expectedReceiverBundle: 'com.azurekiln.qfli.sql',
    sessionId: 'a'.repeat(32), sessionToken: 'b'.repeat(64), generation: 1, legacy: false,
  };
  return decodeAuthenticatedRequest(
    { parameters, uri: 'content://studio/session.zip', flags: 1 },
    correlation,
    capabilities,
    sha256,
  );
}

function capabilityDocument(engine = 'sqlite'): Record<string, any> {
  const action = { action: 'query', languages: ['sql'], engine, mode: 'project-engine',
    inputs: ['source'], outputs: ['query-result'], queryModes: ['statement', 'script'], stdinPolicy: 'none' };
  return { schema: 1, protocol: 'qfli-toolchain/1', revision: 1, language: 'sql', languages: ['sql'], platforms: {
    android: { actions: [], commands: {}, delivery: 'none', presentation: 'caller', nestedPath: false },
    ohos: { actions: [action], commands: {}, delivery: 'final', presentation: 'receiver', nestedPath: false },
  } };
}

test('whole capability validation isolates OHOS and never infers stdin policy', () => {
  const document = capabilityDocument();
  delete document.platforms.ohos.actions[0].stdinPolicy;
  const value = decodeReceiverCapabilities(JSON.stringify(document), sha256);
  assert.equal(value.actions.length, 1);
  assert.equal(value.actions[0].action, 'query');
  assert.equal(value.actions[0].stdinPolicy, undefined);
  assert.deepEqual(value.actions[0].queryModes, ['statement', 'script']);
  assert.equal(value.digest, sha256(strictUtf8(value.canonicalJson)));
});

for (const mutation of [
  (d: Record<string, any>) => { delete d.platforms.ohos.actions[0].queryModes; },
  (d: Record<string, any>) => { d.platforms.ohos.actions[0].queryModes = []; },
  (d: Record<string, any>) => { d.platforms.ohos.actions[0].queryModes = ['statement', 'statement']; },
  (d: Record<string, any>) => { d.platforms.ohos.actions[0].queryModes = ['batch']; },
  (d: Record<string, any>) => { d.platforms.ohos.actions[0].mode = 'vm'; },
  (d: Record<string, any>) => { d.platforms.android.actions = [{ ...d.platforms.ohos.actions[0], unknown: true }]; },
  (d: Record<string, any>) => { d.platforms.android.nestedPath = true; },
  (d: Record<string, any>) => { d.platforms.extra = d.platforms.ohos; },
  (d: Record<string, any>) => { d.platforms.ohos.actions.push(d.platforms.ohos.actions[0]); },
  (d: Record<string, any>) => { d.platforms.ohos.commands.x = { file: 'libx.so', kind: 'shared' }; },
]) test('invalid dual profile rejects the whole capability document', () => {
  const document = capabilityDocument();
  mutation(document);
  assert.throws(() => decodeReceiverCapabilities(JSON.stringify(document), sha256));
});

test('queryModes is forbidden on nonquery actions, canonical limit counts bytes not code units', () => {
  const document = capabilityDocument();
  Object.assign(document.platforms.ohos.actions[0], { action: 'run', mode: 'vm' });
  assert.throws(() => decodeReceiverCapabilities(JSON.stringify(document), sha256));
  assert.equal(strictUtf8(canonicalizeCapabilityInput('{"s":"' + 'x'.repeat(16376) + '"}')).length, 16384);
  assert.throws(() => canonicalizeCapabilityInput('{"s":"' + 'x'.repeat(16377) + '"}'));
});
