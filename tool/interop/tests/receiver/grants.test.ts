import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import {
  ARTIFACT_GRANT_TTL_MS, ReceiverArtifact, ReceiverRuntimeBinding, ReceiverClock,
  ReceiverGrantPorts, ReceiverGrantRecord, ReceiverPayloadGrants,
  ReceiverArtifactAbi, ReceiverArtifactRunMode,
} from '../../../../interop/ohos/receiver/v1/index';

const sha256 = (bytes: Uint8Array): string => createHash('sha256').update(bytes).digest('hex');
const binding: ReceiverRuntimeBinding = {
  receiver: { bundle: 'com.azurekiln.qfli.json', uid: 2, token: 3, version: '42' },
  caller: { bundle: 'com.azurekiln.qflistudio', uid: 10, token: 11 },
  expectedReceiverBundle: 'com.azurekiln.qfli.json',
  sessionId: 'a'.repeat(32), sessionToken: 'b'.repeat(64), generation: 1,
};
const bytes = Buffer.from('{"x":1}\n', 'utf8');
const artifact: ReceiverArtifact = {
  path: 'out/document.json', bytes,
  descriptor: { id: 'document', path: 'out/document.json', type: 'formatted-document',
    size: bytes.length, sha256: sha256(bytes), abi: ReceiverArtifactAbi.none, runMode: ReceiverArtifactRunMode.none },
};

class Clock {
  nowMs = 10;
  epochId: string | null = 'boot-a';
  readonly callbacks = new Set<() => void>();
  readonly port: ReceiverClock = {
    now: () => this.nowMs,
    epoch: () => this.epochId,
    schedule: (_delay, callback) => { this.callbacks.add(callback); return () => { this.callbacks.delete(callback); }; },
  };
}

function grantFixture(recovered: readonly ReceiverGrantRecord[] = []) {
  const clock = new Clock();
  const calls: string[] = [];
  const persisted: ReceiverGrantRecord[] = [];
  let createCount = 0;
  const ports: ReceiverGrantPorts = {
    create: async (_binding, files, createdAt, expiresAt) => {
      calls.push(`create:${createdAt}:${expiresAt}`);
      assert.equal(expiresAt - createdAt, 900000);
      return { id: `grant-${++createCount}`, uri: 'file://receiver/grants/' + createCount, size: bytes.length, sha256: sha256(files[0].bytes) };
    },
    persist: async record => { calls.push('persist'); persisted.push(record); },
    recover: async () => { calls.push('recover'); return recovered; },
    revoke: async record => { calls.push(`revoke:${record.id}`); },
    deleteOwnedData: async record => { calls.push(`delete:${record.id}`); },
  };
  return { clock, calls, ports, persisted, grants: new ReceiverPayloadGrants(ports, clock.port, sha256) };
}

test('grant TTL is exactly 900000 ms; before/at/after expiry with no renewal', async () => {
  assert.equal(ARTIFACT_GRANT_TTL_MS, 900000);
  const f = grantFixture();
  const record = await f.grants.publish(binding, [artifact]);
  assert.equal(record.createdAtMs, 10);
  assert.equal(record.expiresAtMs, 900010);
  f.clock.nowMs = 900009;
  await f.grants.sweep();
  assert.equal(f.calls.some(call => call.startsWith('revoke:')), false);
  assert.equal(f.persisted.length, 1);
  assert.equal(f.persisted[0].expiresAtMs, 900010);
  f.clock.nowMs = 900010;
  await f.grants.sweep();
  assert.deepEqual(f.calls.filter(call => call.startsWith('revoke:') || call.startsWith('delete:')), ['revoke:grant-1', 'delete:grant-1']);
  f.clock.nowMs = 900011;
  await f.grants.sweep(); await f.grants.sweep();
  assert.equal(f.calls.filter(call => call.startsWith('revoke:')).length, 1);
  assert.equal(f.calls.filter(call => call.startsWith('delete:')).length, 1);
});

test('same epoch restart preserves original expiry rather than issuing another 15 minutes', async () => {
  const initial = grantFixture();
  const record = await initial.grants.publish(binding, [artifact]);
  const restarted = grantFixture([record]);
  restarted.clock.nowMs = record.expiresAtMs - 1;
  await restarted.grants.sweep();
  assert.equal(restarted.persisted.length, 0);
  assert.equal(restarted.calls.some(call => call.startsWith('create:')), false);
  assert.equal(restarted.calls.some(call => call.startsWith('revoke:')), false);
  restarted.clock.nowMs++;
  await restarted.grants.sweep();
  assert.equal(restarted.calls.includes('revoke:grant-1'), true);
  assert.equal(restarted.calls.includes('delete:grant-1'), true);
});

for (const epoch of [null, 'different-boot']) test(`lost/replaced epoch expires fail-closed: ${epoch}`, async () => {
  const initial = grantFixture();
  const record = await initial.grants.publish(binding, [artifact]);
  const restarted = grantFixture([record]); restarted.clock.epochId = epoch;
  await restarted.grants.sweep(); await restarted.grants.sweep();
  assert.deepEqual(restarted.calls.filter(call => call.startsWith('revoke:') || call.startsWith('delete:')), ['revoke:grant-1', 'delete:grant-1']);
  assert.equal(restarted.persisted.length, 0);
});

test('missing original deadline expires; time moving backwards expires instead of renewing', async () => {
  const initial = grantFixture();
  const record = await initial.grants.publish(binding, [artifact]);
  const corrupt = grantFixture([{ ...record, expiresAtMs: 0 }]);
  await corrupt.grants.sweep();
  assert.equal(corrupt.calls.includes('delete:grant-1'), true);
  initial.clock.nowMs = record.createdAtMs - 1;
  await initial.grants.sweep();
  assert.equal(initial.calls.includes('delete:grant-1'), true);
});

test('input stage lifetime is absent from grant policy and retained output has no renew/release API', async () => {
  const f = grantFixture();
  await f.grants.publish(binding, [artifact]);
  assert.deepEqual(Object.getOwnPropertyNames(ReceiverPayloadGrants.prototype).filter(name => name === 'renew' || name === 'release'), []);
  assert.equal(f.calls.some(call => call === 'runtime' || call === 'input.release'), false);
});

test('digest/size/path/count violations fail before creating or persisting a URI', async () => {
  for (const files of [
    [{ ...artifact, path: '../escape' }],
    [{ ...artifact, descriptor: { ...artifact.descriptor, sha256: '0'.repeat(64) } }],
    [{ ...artifact, descriptor: { ...artifact.descriptor, size: bytes.length + 1 } }],
    [artifact, artifact],
    Array.from({ length: 65 }, () => artifact),
  ]) {
    const f = grantFixture();
    await assert.rejects(f.grants.publish(binding, files));
    assert.equal(f.calls.some(call => call.startsWith('create:')), false);
    assert.equal(f.persisted.length, 0);
  }
});

test('revocation failure never deletes first; repeat sweep retries owned cleanup idempotently', async () => {
  const f = grantFixture();
  let fail = true;
  let revokes = 0;
  const ports: ReceiverGrantPorts = { ...f.ports, revoke: async () => { revokes++; if (fail) throw new Error('temporary'); } };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const record = await grants.publish(binding, [artifact]);
  f.clock.nowMs = record.expiresAtMs;
  await assert.rejects(grants.sweep());
  assert.equal(f.calls.includes('delete:grant-1'), false);
  fail = false;
  await grants.sweep(); await grants.sweep();
  assert.equal(revokes, 2);
  assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 1);
});
