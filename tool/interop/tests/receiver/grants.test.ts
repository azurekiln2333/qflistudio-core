import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import {
  ARTIFACT_GRANT_TTL_MS, ReceiverArtifact, ReceiverRuntimeBinding, ReceiverClock,
  ReceiverGrantPorts, ReceiverGrantRecord, ReceiverPayloadGrants,
  ReceiverArtifactAbi, ReceiverArtifactRunMode,
} from '../../../../interop/ohos/receiver/v1/index';
import { parseStrictJson } from '../../../../interop/ohos/receiver/v1/strict_json';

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

function artifactWithId(id: string, path = artifact.path): ReceiverArtifact {
  return { ...artifact, path, descriptor: { ...artifact.descriptor, id, path } };
}

function decodedId(source: string): string {
  const value = parseStrictJson(source);
  assert.equal(typeof value, 'string');
  return value as string;
}

class Clock {
  nowMs = 10;
  epochId: string | null = 'boot-a';
  readonly callbacks = new Set<() => void>();
  readonly delays: number[] = [];
  readonly port: ReceiverClock = {
    now: () => this.nowMs,
    epoch: () => this.epochId,
    schedule: (delay, callback) => {
      this.delays.push(delay);
      this.callbacks.add(callback);
      return () => { this.callbacks.delete(callback); };
    },
  };
}

function grantFixture(recovered: readonly ReceiverGrantRecord[] = [], startId = 0) {
  const clock = new Clock();
  const calls: string[] = [];
  const persisted: ReceiverGrantRecord[] = [];
  let createCount = startId;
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

test('normal-operation expiry timer and later sweeps clean one grant, retrying revocation before delete', async () => {
  const f = grantFixture();
  let revokes = 0;
  let fail = true;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    revoke: async failed => { revokes++; f.calls.push(`revoke:${failed.id}`); if (fail) throw new Error('temporary'); },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  // Register the expiry timer through the scheduler port and fire it at expiry.
  const record = await grants.publish(binding, [artifact]);
  assert.equal(record.expiresAtMs, 900010);
  assert.deepEqual(f.clock.delays, [900000]);
  assert.equal(f.clock.callbacks.size, 1);
  f.clock.nowMs = record.expiresAtMs;
  const scheduled = Array.from(f.clock.callbacks);
  f.clock.callbacks.clear();
  for (const callback of scheduled) callback();
  await new Promise(resolve => setImmediate(resolve));
  // First revocation fails: no delete, grant stays queued and unservable.
  assert.equal(revokes, 1);
  assert.equal(f.calls.includes('delete:grant-1'), false);
  fail = false;
  await grants.sweep();
  await grants.sweep();
  // Retry revokes successfully, then deletes exactly once.
  assert.equal(revokes, 2);
  assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 1);
  // The queue is drained; later sweeps never retry a completed cleanup.
  const callsBefore = f.calls.length;
  await grants.sweep();
  assert.equal(f.calls.length, callsBefore);
});

test('record is servable only after persist and a restart recovers its original deadline', async () => {
  const f = grantFixture();
  let persistGate!: () => void;
  const waitPersist = new Promise<void>(resolve => { persistGate = resolve; });
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    persist: async persisted => { await waitPersist; f.calls.push('persist'); f.persisted.push(persisted); },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const publication = grants.publish(binding, [artifact]);
  await new Promise(resolve => setImmediate(resolve));
  // Created but not yet persisted: nothing exists that a restarted host could
  // recover, renew or serve, and no timer was armed for it.
  assert.equal(f.persisted.length, 0);
  assert.equal(f.clock.callbacks.size, 0);
  persistGate();
  const record = await publication;
  f.clock.nowMs = record.expiresAtMs - 1;
  await grants.sweep();
  assert.equal(f.calls.includes('revoke:grant-1'), false);
  const afterRestart = grantFixture([record]);
  afterRestart.clock.nowMs = record.expiresAtMs - 1;
  await afterRestart.grants.sweep();
  assert.equal(afterRestart.calls.includes('revoke:grant-1'), false);
  afterRestart.clock.nowMs = record.expiresAtMs;
  await afterRestart.grants.sweep();
  assert.equal(afterRestart.calls.includes('revoke:grant-1'), true);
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

test('persist rejection waits for owned cleanup and retains Error failures', async () => {
  const failures: unknown[] = [new Error('persist_failed'), 'persist_failed', null, undefined, 7, { message: 'persist_failed' }];
  for (const failure of failures) {
    const f = grantFixture();
    let finishDelete!: () => void;
    const deletion = new Promise<void>(resolve => { finishDelete = resolve; });
    let enteredDelete!: () => void;
    const deleting = new Promise<void>(resolve => { enteredDelete = resolve; });
    const ports: ReceiverGrantPorts = {
      ...f.ports,
      persist: async () => { f.calls.push('persist'); throw failure; },
      deleteOwnedData: async record => {
        f.calls.push(`delete:${record.id}`);
        enteredDelete();
        await deletion;
      },
    };
    const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
    const publication = grants.publish(binding, [artifact]);
    void publication.then(() => {}, () => {});
    let settled = false;
    publication.then(() => { settled = true; }, () => { settled = true; });
    const rejected = assert.rejects(publication, error => {
      if (failure instanceof Error) assert.equal(error, failure);
      else assert.equal(error instanceof Error && error.message === 'grant_publish_failed', true);
      return true;
    });
    await deleting;
    assert.equal(settled, false);
    finishDelete();
    await rejected;
    await grants.sweep();
    assert.equal(f.calls.filter(call => call === 'revoke:grant-1').length, 1);
    assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 1);
    assert.equal(f.clock.callbacks.size, 0);
  }
});

test('persist failure stays unservable and a retry cleanup that fails is retried on later sweeps', async () => {
  const f = grantFixture();
  let revokeAttempts = 0;
  let failRevoke = true;
  let failDelete = true;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    persist: async () => { throw new Error('disk_full'); },
    revoke: async record => {
      revokeAttempts++;
      f.calls.push(`revoke:${record.id}`);
      if (failRevoke) throw new Error('busy');
    },
    deleteOwnedData: async record => {
      f.calls.push(`delete:${record.id}`);
      if (failDelete) throw new Error('busy');
    },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  await assert.rejects(grants.publish(binding, [artifact]), /disk_full/);
  failRevoke = false;
  // The failed grant is queued; a sweep retries revocation then delete. The
  // delete failure is queued too, never surfaced to an unrelated sweep.
  await grants.sweep();
  assert.equal(revokeAttempts, 2);
  assert.equal(f.calls.includes('delete:grant-1'), true);
  failDelete = false;
  await grants.sweep();
  await grants.sweep();
  assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 2);
  assert.equal(f.calls.filter(call => call === 'revoke:grant-1').length, 2);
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

test('A45 accepts all visible ASCII ID characters and exact 64-character boundaries', async () => {
  const ids = [
    ...Array.from({ length: 94 }, (_, index) => String.fromCharCode(0x21 + index)),
    '../x', '$(command);|&<>*?[]{}', '%2f', 'MiXeD',
    '!'.repeat(64), '~'.repeat(64), '"'.repeat(64), '\\'.repeat(64),
  ];
  for (const id of ids) {
    const f = grantFixture();
    const record = await f.grants.publish(binding, [artifactWithId(id)]);
    assert.equal(record.files[0].id, id);
    assert.equal(record.files[0].path, artifact.path);
    assert.equal(f.persisted[0].files[0].id, id);
  }
});

test('A45 checks decoded identity and length rather than JSON escape spelling', async () => {
  const spellings = new Map<string, string>([
    ['"!"', '!'], ['"\\u0021"', '!'],
    ['"/"', '/'], ['"\\/"', '/'], ['"\\u002f"', '/'],
    ['"' + '\\u0021'.repeat(64) + '"', '!'.repeat(64)],
    ['"' + '\\u0022'.repeat(64) + '"', '"'.repeat(64)],
    ['"' + '\\u005c'.repeat(64) + '"', '\\'.repeat(64)],
  ]);
  for (const [source, expected] of spellings) {
    const f = grantFixture();
    const record = await f.grants.publish(binding, [artifactWithId(decodedId(source))]);
    assert.equal(record.files[0].id, expected);
  }
});

test('A45 rejects empty, whitespace, controls, non-ASCII and 65-character IDs before grant creation', async () => {
  const ids = [
    '', ' ', ' id', 'id ', 'i d',
    ...Array.from({ length: 32 }, (_, index) => String.fromCharCode(index)),
    ...Array.from({ length: 32 }, (_, index) => 'id' + String.fromCharCode(index)),
    '\x7f', '\x80', 'é', '中', '😀',
    '!'.repeat(65), '"'.repeat(65), '\\'.repeat(65),
    decodedId('"' + '\\u0021'.repeat(65) + '"'),
  ];
  for (const id of ids) {
    const f = grantFixture();
    await assert.rejects(f.grants.publish(binding, [artifactWithId(id)]), /payload_integrity/);
    assert.equal(f.calls.some(call => call.startsWith('create:')), false, JSON.stringify(id));
    assert.equal(f.persisted.length, 0, JSON.stringify(id));
  }
});

test('A45 opaque IDs do not relax independent artifact paths or type grammar', async () => {
  for (const id of ['../x', '/', '\\', ':', 'a\\b', 'a:b']) {
    const accepted = grantFixture();
    assert.equal((await accepted.grants.publish(binding, [artifactWithId(id)])).files[0].id, id);
    const rejected = grantFixture();
    await assert.rejects(rejected.grants.publish(binding, [artifactWithId(id, id)]), /payload_integrity/);
    assert.equal(rejected.calls.some(call => call.startsWith('create:')), false);
  }
  for (const type of ['Formatted-Document', '../document']) {
    const f = grantFixture();
    await assert.rejects(f.grants.publish(binding, [
      { ...artifact, descriptor: { ...artifact.descriptor, id: '/', type } },
    ]), /payload_integrity/);
    assert.equal(f.persisted.length, 0);
  }
});

test('A45 duplicate decoded IDs reject despite distinct paths and escape spelling', async () => {
  for (const [first, second] of [
    ['"!"', '"\\u0021"'], ['"/"', '"\\/"'], ['"/"', '"\\u002f"'],
    ['"\\""', '"\\u0022"'], ['"\\\\"', '"\\u005c"'],
  ]) {
    const f = grantFixture();
    await assert.rejects(f.grants.publish(binding, [
      artifactWithId(decodedId(first)),
      artifactWithId(decodedId(second), 'out/other.json'),
    ]), /payload_integrity/);
    assert.equal(f.calls.some(call => call.startsWith('create:')), false);
    assert.equal(f.persisted.length, 0);
  }
  const f = grantFixture();
  const ids = ['A', 'a', '/', '%2f'];
  const record = await f.grants.publish(binding, ids.map((id, index) => artifactWithId(id, 'out/' + index + '.json')));
  assert.deepEqual(record.files.map(file => file.id), ids);
});

test('revocation failure never deletes first; repeat sweep retries owned cleanup idempotently', async () => {
  const f = grantFixture();
  let fail = true;
  let revokes = 0;
  const ports: ReceiverGrantPorts = { ...f.ports, revoke: async () => { revokes++; if (fail) throw new Error('temporary'); } };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const record = await grants.publish(binding, [artifact]);
  f.clock.nowMs = record.expiresAtMs;
  // Expired live grant: revocation failure surfaces to the sweeper, no delete.
  await assert.rejects(grants.sweep(), /temporary/);
  assert.equal(f.calls.includes('delete:grant-1'), false);
  await assert.rejects(grants.expire(record), /foreign_grant/);
  fail = false;
  await grants.sweep(); await grants.sweep();
  assert.equal(revokes, 2);
  assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 1);
});

test('revoke failure never marks revoked: success must precede any delete', async () => {
  const f = grantFixture();
  const order: string[] = [];
  let failRevoke = true;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    revoke: async record => {
      order.push(`revoke:${record.id}`);
      f.calls.push(`revoke:${record.id}`);
      if (failRevoke) throw new Error('busy');
    },
    deleteOwnedData: async record => {
      order.push(`delete:${record.id}`);
      f.calls.push(`delete:${record.id}`);
    },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const record = await grants.publish(binding, [artifact]);
  f.clock.nowMs = record.expiresAtMs;
  await assert.rejects(grants.sweep(), /busy/);
  // Failed revocation: the grant stays queued, unservable, and never deleted.
  assert.deepEqual(order, ['revoke:grant-1']);
  failRevoke = false;
  await grants.sweep();
  // Revocation is retried and must succeed before deleteOwnedData is called.
  assert.deepEqual(order, ['revoke:grant-1', 'revoke:grant-1', 'delete:grant-1']);
});

test('recovery keeps going when one record fails cleanup; publish stays usable', async () => {
  const initial = grantFixture();
  const first = await initial.grants.publish(binding, [artifact]);
  const second = await initial.grants.publish(binding, [artifactWithId('other', 'out/other.json')]);
  // Restart with one expired record whose revocation fails and one live record.
  // The restarted fixture continues the ID sequence so a new publish does not
  // collide with the still-queued failed record.
  const expired = { ...first, expiresAtMs: first.createdAtMs + 1 };
  const restarted = grantFixture([expired, second], 2);
  restarted.clock.nowMs = second.createdAtMs;
  let failRevoke = true;
  const ports: ReceiverGrantPorts = {
    ...restarted.ports,
    revoke: async record => {
      restarted.calls.push(`revoke:${record.id}`);
      if (failRevoke && record.id === expired.id) throw new Error('busy');
    },
  };
  const grants = new ReceiverPayloadGrants(ports, restarted.clock.port, sha256);
  // Recovery must not reject: the failed record is queued, the live one served.
  await grants.sweep();
  assert.equal(restarted.calls.includes(`revoke:${expired.id}`), true);
  failRevoke = false;
  // A new publish is not blocked by the still-queued failed record.
  const third = await grants.publish(binding, [artifactWithId('third', 'out/third.json')]);
  assert.equal(third.id, 'grant-3');
  // The queued record is retried and completes; exactly one revoke so far from
  // recovery, plus this retry's revoke, makes two.
  await grants.sweep();
  assert.equal(restarted.calls.filter(call => call === `revoke:${expired.id}`).length, 2);
});

test('a failed queued cleanup never fails an unrelated publish', async () => {
  const f = grantFixture();
  let failRevoke = true;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    revoke: async record => {
      f.calls.push(`revoke:${record.id}`);
      if (failRevoke) throw new Error('busy');
    },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const first = await grants.publish(binding, [artifact]);
  f.clock.nowMs = first.expiresAtMs;
  // Expire the first grant: revocation fails, it is queued and unservable.
  await assert.rejects(grants.sweep(), /busy/);
  // An unrelated publish must not be rejected by the queued failure.
  const second = await grants.publish(binding, [artifactWithId('second', 'out/second.json')]);
  assert.equal(second.id, 'grant-2');
});

test('duplicate recovered ID is dropped without touching the still-valid original', async () => {
  const initial = grantFixture();
  const original = await initial.grants.publish(binding, [artifact]);
  // Recover the original plus a second record that reuses its ID. The two
  // share grants/<id> data, so the duplicate must never be revoked or deleted.
  const duplicate = { ...original };
  const restarted = grantFixture([original, duplicate]);
  restarted.clock.nowMs = original.createdAtMs + 1;
  await restarted.grants.sweep();
  // The original is still live; neither it nor the duplicate was cleaned.
  assert.equal(restarted.calls.some(call => call.startsWith('revoke:')), false);
  assert.equal(restarted.calls.some(call => call.startsWith('delete:')), false);
  // The original remains servable: a later expiry cleans it exactly once.
  restarted.clock.nowMs = original.expiresAtMs;
  await restarted.grants.sweep();
  assert.equal(restarted.calls.filter(call => call === `revoke:${original.id}`).length, 1);
  assert.equal(restarted.calls.filter(call => call === `delete:${original.id}`).length, 1);
});

test('retry timer re-arms across consecutive failures with one bounded timer', async () => {
  const f = grantFixture();
  let revokeAttempts = 0;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    revoke: async record => {
      revokeAttempts++;
      f.calls.push(`revoke:${record.id}`);
      // Fail the first two attempts, succeed on the third.
      if (revokeAttempts <= 2) throw new Error('busy');
    },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const record = await grants.publish(binding, [artifact]);
  f.clock.nowMs = record.expiresAtMs;
  // First failure via sweep: queued, one retry timer armed.
  await assert.rejects(grants.sweep(), /busy/);
  assert.equal(revokeAttempts, 1);
  assert.equal(f.clock.callbacks.size, 1);
  // Drive the retry timer: second failure re-arms, still exactly one timer.
  let scheduled = Array.from(f.clock.callbacks);
  f.clock.callbacks.clear();
  for (const callback of scheduled) callback();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(revokeAttempts, 2);
  assert.equal(f.clock.callbacks.size, 1);
  // Drive again: third attempt succeeds, queue drains, no timer remains.
  scheduled = Array.from(f.clock.callbacks);
  f.clock.callbacks.clear();
  for (const callback of scheduled) callback();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(revokeAttempts, 3);
  assert.equal(f.calls.filter(call => call === 'delete:grant-1').length, 1);
  assert.equal(f.clock.callbacks.size, 0);
});

test('same-ID states are deduplicated by identity, never displacing each other', async () => {
  const f = grantFixture();
  let failRevoke = true;
  const ports: ReceiverGrantPorts = {
    ...f.ports,
    revoke: async record => {
      f.calls.push(`revoke:${record.id}`);
      if (failRevoke) throw new Error('busy');
    },
  };
  const grants = new ReceiverPayloadGrants(ports, f.clock.port, sha256);
  const first = await grants.publish(binding, [artifact]);
  f.clock.nowMs = first.expiresAtMs;
  // First grant expires, revocation fails: state object A is queued by identity.
  await assert.rejects(grants.sweep(), /busy/);
  // A second publish whose port returns the same id must be rejected as a
  // duplicate because A is still queued, and must not disturb A's ownership.
  const dupePorts: ReceiverGrantPorts = {
    ...f.ports,
    create: async (_binding, files) => ({
      id: first.id, uri: 'file://receiver/grants/dupe', size: bytes.length,
      sha256: sha256(files[0].bytes),
    }),
  };
  (grants as unknown as { ports: ReceiverGrantPorts }).ports = dupePorts;
  await assert.rejects(grants.publish(binding, [artifact]), /grant_duplicate/);
  // A's data is never deleted by the duplicate's discard path.
  assert.equal(f.calls.filter(call => call === `delete:${first.id}`).length, 0);
  // A is still queued and retries successfully once revocation stops failing.
  failRevoke = false;
  await grants.sweep();
  assert.equal(f.calls.filter(call => call === `revoke:${first.id}`).length, 2);
  assert.equal(f.calls.filter(call => call === `delete:${first.id}`).length, 1);
});
