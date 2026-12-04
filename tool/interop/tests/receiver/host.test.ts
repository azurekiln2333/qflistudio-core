import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import {
  createInteropReceiverHost, CALLER_BUNDLE_KEY, CALLER_TOKEN_KEY, CALLER_UID_KEY, STUDIO_BUNDLE,
  ReceiverArchiveEntry, ReceiverBinding, ReceiverExecutionContext, ReceiverFiniteInput, ReceiverGrantRecord,
  ReceiverParameterValue, ReceiverPorts, ReceiverPreparationControl, ReceiverProjectStage, ReceiverReply, ReceiverRuntimeOutcome,
  ReceiverStopOutcome, ReceiverStopReason, ReceiverWantEnvelope,
  ReceiverAction, ReceiverArchiveKind, ReceiverArtifact, ReceiverArtifactAbi, ReceiverArtifactRunMode, ReceiverRuntimeReason,
} from '../../../../interop/ohos/receiver/v1/index';

const sha256 = (bytes: Uint8Array): string => createHash('sha256').update(bytes).digest('hex');
const utf8 = (value: string): Uint8Array => Buffer.from(value, 'utf8');
const BUNDLE = 'com.azurekiln.qfli.lua';
const BRIDGE = 'fixture.fixed.studio.callback'; // injected test route, not a product Ability name

class Deferred<T> {
  readonly promise: Promise<T>;
  resolve!: (value: T) => void;
  reject!: (error: Error) => void;
  constructor() {
    this.promise = new Promise<T>((resolve, reject) => { this.resolve = resolve; this.reject = reject; });
  }
}

class FakeClock {
  nowMs = 0;
  epochId: string | null = 'boot-one';
  private next = 0;
  private readonly timers = new Map<number, { at: number; callback: () => void }>();
  readonly port = {
    now: (): number => this.nowMs,
    epoch: (): string | null => this.epochId,
    schedule: (delay: number, callback: () => void): (() => void) => {
      const id = ++this.next;
      this.timers.set(id, { at: this.nowMs + delay, callback });
      return () => { this.timers.delete(id); };
    },
  };
  async advance(milliseconds: number): Promise<void> {
    this.nowMs += milliseconds;
    for (let iteration = 0; iteration < 100; iteration++) {
      const due = [...this.timers.entries()].filter(([, timer]) => timer.at <= this.nowMs);
      if (due.length === 0) break;
      for (const [id, timer] of due) { this.timers.delete(id); timer.callback(); }
      await flush();
    }
    await flush();
  }
}

async function flush(): Promise<void> { for (let count = 0; count < 40; count++) await Promise.resolve(); }

function capabilities(action = 'run', stdinPolicy: string | undefined = 'request-preferred-project-input-file-fallback', outputs: readonly string[] = []): string {
  const mode = action === 'preview' ? 'document-preview' : action === 'compile' ? 'artifact' : action === 'format' ? 'document' : 'source-interpreter';
  const descriptor = { action, languages: ['lua'], engine: 'lua-5.4', mode,
    inputs: ['source'], outputs, acceptedExtensions: ['.lua'], stdinPolicy };
  return JSON.stringify({ schema: 1, protocol: 'qfli-toolchain/1', revision: 1, language: 'lua', languages: ['lua'], platforms: {
    android: { actions: [], commands: {}, delivery: 'none', presentation: 'caller', nestedPath: false },
    ohos: { actions: [descriptor], commands: {}, delivery: 'final', presentation: 'receiver', nestedPath: false },
  } });
}

interface Fixture {
  readonly host: ReturnType<typeof createInteropReceiverHost>;
  readonly ports: ReceiverPorts;
  readonly calls: string[];
  readonly replies: ReceiverReply[];
  readonly clock: FakeClock;
  readonly completion: Deferred<ReceiverRuntimeOutcome>;
  readonly stop: Deferred<ReceiverStopOutcome>;
  readonly release: Deferred<boolean>;
  readonly stageGate: Deferred<void>;
  readonly archiveGate: Deferred<void>;
  readonly identityGate: Deferred<void>;
  readonly request: () => ReceiverBinding | null;
  readonly context: () => ReceiverExecutionContext | null;
  readonly input: () => ReceiverFiniteInput | null;
  readonly changeArchive: (value: readonly ReceiverArchiveEntry[]) => void;
  readonly changeCapabilities: (value: string) => void;
}

function fixture(options: {
  blockStage?: boolean; blockArchive?: boolean; blockIdentity?: boolean; invalidStage?: boolean; preview?: boolean;
  preparation?: (step: string, control: ReceiverPreparationControl) => Promise<void>;
  runtimeStart?: (context: ReceiverExecutionContext) => void;
} = {}): Fixture {
  const calls: string[] = [];
  const replies: ReceiverReply[] = [];
  const clock = new FakeClock();
  const completion = new Deferred<ReceiverRuntimeOutcome>();
  const stop = new Deferred<ReceiverStopOutcome>();
  const release = new Deferred<boolean>();
  const stageGate = new Deferred<void>();
  const archiveGate = new Deferred<void>();
  const identityGate = new Deferred<void>();
  let active: ReceiverBinding | null = null;
  let execution: ReceiverExecutionContext | null = null;
  let input: ReceiverFiniteInput | null = null;
  let archive: readonly ReceiverArchiveEntry[] = [{ path: 'main.lua', bytes: utf8('print(1)'), kind: ReceiverArchiveKind.regular }];
  let rawCapabilities = capabilities(options.preview ? 'preview' : 'run');
  if (!options.blockStage) stageGate.resolve();
  if (!options.blockArchive) archiveGate.resolve();
  if (!options.blockIdentity) identityGate.resolve();
  const ports: ReceiverPorts = {
    receiverBundle: BUNDLE,
    studioBridgeAction: BRIDGE,
    clock: clock.port,
    sha256: bytes => { calls.push('hash'); return sha256(bytes); },
    readCapabilities: () => { calls.push('capabilities'); return rawCapabilities; },
    hasInputReadGrant: flags => { calls.push('readGrant'); return (flags & 1) === 1; },
    readOwnIdentity: async control => {
      calls.push('identity');
      if (control !== undefined) await options.preparation?.('identity', control);
      await identityGate.promise;
      return { bundle: BUNDLE, uid: 2, token: 3, version: '42' };
    },
    createStage: async (binding, control) => {
      calls.push('createStage'); active = binding;
      await options.preparation?.('createStage', control);
      await stageGate.promise;
      const stage: ReceiverProjectStage = {
        binding, projectRoot: options.invalidStage ? '/cache/../foreign' : `/cache/receiver/${binding.sessionId}/${binding.generation}`, fresh: true,
        readArchive: async (uri, flags, currentControl) => {
          calls.push(`readArchive:${uri}:${flags}`);
          await options.preparation?.('readArchive', currentControl); await archiveGate.promise; return archive;
        },
        materialize: async (files, currentControl) => {
          calls.push('materialize'); await options.preparation?.('materialize', currentControl); assert.equal(files.length, 1);
        },
        prepareInput: async (value, currentControl) => {
          calls.push('prepareInput'); await options.preparation?.('prepareInput', currentControl); input = value;
        },
        release: async () => { calls.push('release'); return release.promise; },
      };
      return stage;
    },
    startRuntime: (request, context) => {
      calls.push('runtime'); execution = context;
      assert.equal(request.sessionId, context.binding.sessionId);
      options.runtimeStart?.(context);
      return { completion: completion.promise, stopAndRelease: async reason => { calls.push(`stop:${reason}`); return stop.promise; } };
    },
    replyToStudio: async reply => { calls.push(`reply:${String(reply.parameters.get('event'))}`); replies.push(reply); },
    grants: {
      create: async (_binding, files) => { calls.push('grant.create'); return { id: 'grant-one', uri: 'file://receiver/output', size: files[0].bytes.length, sha256: sha256(files[0].bytes) }; },
      persist: async (_record: ReceiverGrantRecord) => { calls.push('grant.persist'); },
      recover: async () => { calls.push('grant.recover'); return []; },
      revoke: async () => { calls.push('grant.revoke'); },
      deleteOwnedData: async () => { calls.push('grant.delete'); },
    },
  };
  return { host: createInteropReceiverHost(ports), ports, calls, replies, clock, completion, stop, release,
    stageGate, archiveGate, identityGate, request: () => active, context: () => execution, input: () => input,
    changeArchive: value => { archive = value; }, changeCapabilities: value => { rawCapabilities = value; } };
}

function want(options: { session?: string; generation?: number; purpose?: string; stdin?: string; stdinPresent?: boolean; preview?: boolean } = {}): ReceiverWantEnvelope {
  const purpose = options.purpose ?? 'execute';
  const execute = purpose === 'execute';
  const files = execute ? '[{"path":"main.lua","content":"cHJpbnQoMSk="}]' : '[]';
  const parameters = new Map<string, ReceiverParameterValue>([
    [CALLER_BUNDLE_KEY, STUDIO_BUNDLE], [CALLER_UID_KEY, '10'], [CALLER_TOKEN_KEY, '11'],
    ['protocol', 'qfli-interop/1'], ['sessionId', options.session ?? 'a'.repeat(32)], ['sessionToken', 'b'.repeat(64)],
    ['language', 'lua'], ['entry', execute ? 'main.lua' : ''], ['action', execute ? options.preview ? 'preview' : 'run' : 'analyze'],
    ['stdin', options.stdin ?? ''], ['timeoutMs', '1000'], ['callerBundle', STUDIO_BUNDLE], ['bridgeAction', BRIDGE],
    ['files', files], ['filesDigest', sha256(utf8(files))], ['purpose', purpose], ['extensionRevision', '1'],
    ['generation', options.generation ?? 1], ['expectedReceiverBundle', BUNDLE], ['stdinPresent', options.stdinPresent ?? false],
  ]);
  if (execute) {
    parameters.set('argvJson', '[]');
    parameters.set('optionsJson', options.preview ? '{"closePolicy":"final-on-close-timeout-cancel-error","presentation":"receiver","schema":1,"sourceMode":"copied-project"}' : '{}');
    return { parameters, uri: 'file://studio/session.zip', flags: 1 };
  }
  return { parameters };
}

function altered(source: ReceiverWantEnvelope, key: string, value: ReceiverParameterValue | undefined): ReceiverWantEnvelope {
  const parameters = new Map(source.parameters);
  if (value === undefined) parameters.delete(key); else parameters.set(key, value);
  return { ...source, parameters };
}

async function negotiate(f: Fixture): Promise<void> {
  assert.equal(await f.host.onColdStart(want({ purpose: 'capabilities' })), 'replied');
  const reply = f.replies[0].parameters;
  assert.equal(reply.get('generation'), 1);
  assert.equal(reply.get('receiverVersion'), '42');
  assert.equal(reply.get('receiverToken'), 3);
  assert.equal(typeof reply.get('capabilitiesJson'), 'string');
  f.replies.length = 0;
  f.calls.length = 0;
}

function result(f: Fixture): Record<string, unknown> {
  assert.equal(f.replies.length, 1);
  return JSON.parse(String(f.replies[0].parameters.get('resultJson'))) as Record<string, unknown>;
}

test('cold/warm/cancel untrusted identity is silent before any port read or callback', async () => {
  const f = fixture();
  const spoof = altered(altered(want(), CALLER_BUNDLE_KEY, 'com.attacker'), 'callerBundle', STUDIO_BUNDLE);
  assert.equal(await f.host.onColdStart(spoof), 'ignored');
  assert.equal(await f.host.onWarmWant(spoof), 'ignored');
  assert.equal(await f.host.requestCancel(spoof), 'ignored');
  assert.equal(await f.host.onWarmWant(altered(want(), CALLER_TOKEN_KEY, 0)), 'ignored');
  assert.deepEqual(f.calls, []);
  assert.equal(f.replies.length, 0);
});

test('first pending is not replaced; correlated invalid warm and full queue leave it intact', async () => {
  const f = fixture(); await negotiate(f);
  assert.equal(await f.host.onColdStart(want()), 'queued');
  assert.equal(await f.host.onWarmWant(altered(want({ session: 'c'.repeat(32) }), 'stdinPresent', 'false')), 'bad_request');
  assert.equal(await f.host.onWarmWant(want({ session: 'd'.repeat(32) })), 'busy');
  assert.equal(f.calls.includes('createStage'), false);
  assert.equal(JSON.parse(String(f.replies[1].parameters.get('resultJson'))).reason, 'busy');
  f.replies.length = 0;
  await f.host.onReady(); await flush();
  assert.equal(f.request()?.sessionId, 'a'.repeat(32));
  assert.equal(f.calls.filter(call => call === 'runtime').length, 1);
});

test('readiness wait consumes original deadline and expired queued work never stages or dispatches', async () => {
  const f = fixture(); await negotiate(f);
  await f.host.onColdStart(want());
  await f.clock.advance(1000);
  await f.host.onReady(); await flush();
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(f.calls.includes('createStage'), false);
  assert.equal(result(f).status, 'timed_out');
  assert.equal(result(f).exitCode, 124);
  assert.equal(result(f).confirmedStop, true);
});

test('queued cancellation signals only the exact OS/session/token/generation binding', async () => {
  const f = fixture(); await negotiate(f);
  await f.host.onColdStart(want());
  assert.equal(await f.host.requestCancel(want({ purpose: 'cancel', generation: 2 })), 'bad_request');
  f.replies.length = 0;
  assert.equal(await f.host.requestCancel(want({ purpose: 'cancel' })), 'cancel_requested');
  await flush();
  await f.host.onReady();
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(result(f).status, 'cancelled');
  assert.equal(result(f).exitCode, 130);
});

test('cancel during grant copy waits for in-flight stage and input cleanup, never dispatches', async () => {
  const f = fixture({ blockArchive: true }); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want()); await flush();
  assert.equal(f.calls.some(call => call.startsWith('readArchive:')), true);
  await f.host.requestCancel(want({ purpose: 'cancel' })); await flush();
  assert.equal(f.replies.length, 0);
  assert.equal(f.calls.includes('release'), false);
  f.archiveGate.resolve(); await flush();
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(f.calls.includes('release'), true);
  assert.equal(f.replies.length, 0);
  f.release.resolve(true); await flush();
  assert.equal(result(f).confirmedStop, true);
  assert.equal(result(f).status, 'cancelled');
});

test('runtime cancellation replies exactly once only after real stop and stage cleanup', async () => {
  const f = fixture(); await negotiate(f); await f.host.onReady();
  await f.host.onWarmWant(want()); await flush();
  assert.equal(f.calls.includes('runtime'), true);
  await f.host.requestCancel(want({ purpose: 'cancel' })); await flush();
  assert.equal(f.calls.includes('stop:cancel'), true);
  assert.equal(f.replies.length, 0);
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); await flush();
  assert.equal(f.calls.includes('release'), true);
  assert.equal(f.replies.length, 0);
  f.release.resolve(true); await flush();
  assert.deepEqual(result(f), { status: 'cancelled', exitCode: 130, confirmedStop: true, reason: 'cancelled', outputTruncated: false });
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: 'late', outputTruncated: false }); await flush();
  assert.equal(f.replies.length, 1);
});

test('unconfirmed runtime stop never releases input and reports stop_unconfirmed, not stopped', async () => {
  const f = fixture(); await negotiate(f); await f.host.onReady();
  await f.host.onWarmWant(want()); await flush();
  await f.host.requestCancel(want({ purpose: 'cancel' }));
  f.stop.resolve({ runtimeStopped: false, resourcesReleased: true }); await flush();
  assert.equal(f.calls.includes('release'), false);
  assert.equal(result(f).confirmedStop, false);
  assert.equal(result(f).reason, 'stop_unconfirmed');
  assert.equal(await f.host.onWarmWant(want({ generation: 2 })), 'busy');
});

test('copy deadline is rechecked after await before materialization or runtime start', async () => {
  const f = fixture({ blockArchive: true }); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want()); await flush();
  await f.clock.advance(1000); f.archiveGate.resolve(); await flush();
  assert.equal(f.calls.includes('materialize'), false);
  assert.equal(f.calls.includes('runtime'), false);
  f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'timed_out');
});

const preparationSteps = ['identity', 'createStage', 'readArchive', 'materialize', 'prepareInput'];

for (const step of preparationSteps) {
  for (const reason of [ReceiverStopReason.cancel, ReceiverStopReason.timeout]) {
    test(`${reason} reaches blocked ${step} before waiting for its real I/O to quiesce`, async () => {
      const quiesced = new Deferred<void>();
      const controls: ReceiverPreparationControl[] = [];
      const visited: string[] = [];
      const stopped: ReceiverStopReason[] = [];
      const f = fixture({ preparation: async (current, control) => {
        controls.push(control); visited.push(current);
        assert.equal(control.stopReason(), null);
        if (current !== step) return;
        const unsubscribe = control.onStop(value => { stopped.push(value); });
        try { await quiesced.promise; } finally { unsubscribe(); }
      } });
      await negotiate(f); await f.host.onReady();
      await f.host.onColdStart(want()); await flush();
      assert.equal(visited[visited.length - 1], step);
      assert.ok(controls.every(control => control === controls[0]));
      assert.equal(controls[0].deadlineMs, 1000);
      if (reason === ReceiverStopReason.cancel) {
        const cancellation = f.host.requestCancel(want({ purpose: 'cancel' }));
        assert.deepEqual(stopped, [reason]);
        assert.equal(await cancellation, 'cancel_requested');
      } else {
        const expiration = f.clock.advance(1000);
        assert.deepEqual(stopped, [reason]);
        await expiration;
      }
      await flush();
      assert.equal(controls[0].stopReason(), reason);
      assert.equal(f.calls.includes('runtime'), false);
      assert.equal(f.calls.includes('release'), false);
      assert.equal(f.replies.length, 0);
      assert.equal(await f.host.onWarmWant(want({ generation: 2 })), 'busy');
      f.replies.length = 0;
      // The port has stopped touching its files; only now may cleanup proceed.
      quiesced.resolve(); await flush();
      assert.equal(f.calls.includes('runtime'), false);
      assert.equal(visited[visited.length - 1], step);
      if (step !== 'identity') {
        assert.equal(f.calls.includes('release'), true);
        assert.equal(f.replies.length, 0);
        f.release.resolve(true); await flush();
      }
      assert.deepEqual(result(f), {
        status: reason === ReceiverStopReason.cancel ? 'cancelled' : 'timed_out',
        exitCode: reason === ReceiverStopReason.cancel ? 130 : 124,
        confirmedStop: true, reason: reason === ReceiverStopReason.cancel ? 'cancelled' : 'timeout', outputTruncated: false,
      });
      assert.deepEqual(stopped, [reason]);
    });
  }
}

test('all preparation ports receive the same admission control and original deadline', async () => {
  const controls: ReceiverPreparationControl[] = [];
  const visited: string[] = [];
  const f = fixture({ preparation: async (step, control) => { visited.push(step); controls.push(control); } });
  await negotiate(f);
  await f.host.onColdStart(want());
  await f.clock.advance(300);
  await f.host.onReady(); await flush();
  assert.deepEqual(visited, preparationSteps);
  assert.equal(controls[0].deadlineMs, 1000);
  assert.ok(controls.every(control => control === controls[0]));
  assert.equal(controls[0].stopReason(), null);
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: '', outputTruncated: false });
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'completed');
});

test('identity reentry into onReady preserves one preparation, runtime and cleanup', async () => {
  const visited: string[] = [];
  let reentered = false;
  const f = fixture({ preparation: async (step: string): Promise<void> => {
    visited.push(step);
    if (step === 'identity' && !reentered) {
      reentered = true;
      await f.host.onReady();
    }
  } });
  await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want()); await flush();
  assert.equal(reentered, true);
  assert.deepEqual(visited, preparationSteps);
  assert.equal(f.calls.filter(call => call === 'identity').length, 1);
  assert.equal(f.calls.filter(call => call === 'createStage').length, 1);
  assert.equal(f.calls.filter(call => call === 'runtime').length, 1);
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: '', outputTruncated: false }); await flush();
  assert.equal(f.calls.filter(call => call === 'stop:completed').length, 1);
  assert.equal(f.replies.length, 0);
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); await flush();
  assert.equal(f.calls.filter(call => call === 'release').length, 1);
  assert.equal(f.replies.length, 0);
  f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'completed');
  assert.equal(result(f).confirmedStop, true);
});

for (const observe of ['stopReason', 'onStop']) test(`${observe} notices an expired deadline before a delayed watchdog`, async () => {
  const quiesced = new Deferred<void>();
  const controls: ReceiverPreparationControl[] = [];
  const f = fixture({ preparation: async (step, control) => {
    if (step === 'readArchive') { controls.push(control); await quiesced.promise; }
  } });
  await negotiate(f); await f.host.onReady(); await f.host.onColdStart(want()); await flush();
  const control = controls[0]; assert.ok(control);
  const stopped: ReceiverStopReason[] = [];
  control.onStop(reason => { stopped.push(reason); });
  f.clock.nowMs = 1000;
  if (observe === 'stopReason') assert.equal(control.stopReason(), ReceiverStopReason.timeout);
  else {
    const late: ReceiverStopReason[] = [];
    const unsubscribe = control.onStop(reason => { late.push(reason); });
    assert.deepEqual(late, [ReceiverStopReason.timeout]); unsubscribe(); unsubscribe();
  }
  assert.deepEqual(stopped, [ReceiverStopReason.timeout]);
  assert.equal(f.replies.length, 0);
  assert.equal(f.calls.includes('release'), false);
  quiesced.resolve(); await flush(); f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'timed_out');
});

test('stop listeners isolate failures, unsubscribe idempotently and notify late registrations once', async () => {
  const quiesced = new Deferred<void>();
  const controls: ReceiverPreparationControl[] = [];
  const f = fixture({ preparation: async (step, control) => {
    if (step === 'prepareInput') { controls.push(control); await quiesced.promise; }
  } });
  await negotiate(f); await f.host.onReady(); await f.host.onColdStart(want()); await flush();
  const control = controls[0]; assert.ok(control);
  const notices: string[] = [];
  control.onStop(() => { notices.push('throw'); throw new Error('adapter listener failed'); });
  control.onStop(reason => {
    notices.push(reason);
    control.onStop(late => { notices.push(`reentrant:${late}`); });
  });
  const unsubscribe = control.onStop(() => { notices.push('removed'); });
  unsubscribe(); unsubscribe();
  assert.equal(await f.host.requestCancel(want({ purpose: 'cancel' })), 'cancel_requested');
  assert.deepEqual(notices, ['throw', 'cancel', 'reentrant:cancel']);
  const lateUnsubscribe = control.onStop(reason => { notices.push(`late:${reason}`); });
  lateUnsubscribe(); lateUnsubscribe();
  assert.doesNotThrow(() => control.onStop(() => { throw new Error('late listener failed'); }));
  await f.clock.advance(1001);
  assert.equal(control.stopReason(), ReceiverStopReason.cancel);
  assert.equal(await f.host.requestCancel(want({ purpose: 'cancel' })), 'cancel_requested');
  assert.deepEqual(notices, ['throw', 'cancel', 'reentrant:cancel', 'late:cancel']);
  assert.equal(f.replies.length, 0);
  quiesced.resolve(); await flush(); f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'cancelled');
});

test('uncooperative preparation retains the slot and disposal waits for actual completion', async () => {
  const quiesced = new Deferred<void>();
  const f = fixture({ preparation: async step => { if (step === 'materialize') await quiesced.promise; } });
  await negotiate(f); await f.host.onReady(); await f.host.onColdStart(want()); await flush();
  assert.equal(f.calls.includes('materialize'), true);
  await f.clock.advance(1000);
  assert.equal(await f.host.onWarmWant(want({ generation: 2 })), 'busy');
  f.replies.length = 0;
  let disposed = false;
  const disposal = f.host.dispose().then(() => { disposed = true; });
  await flush();
  assert.equal(disposed, false);
  assert.equal(f.calls.includes('release'), false);
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(f.replies.length, 0);
  quiesced.resolve(); await flush();
  assert.equal(f.calls.includes('release'), true);
  assert.equal(disposed, false);
  f.release.resolve(true); await disposal;
  assert.equal(result(f).status, 'timed_out');
  assert.equal(result(f).confirmedStop, true);
});

test('cancelled stage creation rejects only after partial allocation cleanup', async () => {
  const quiesced = new Deferred<void>();
  let partialOwned = false;
  let stopObserved = false;
  const f = fixture({ preparation: async (step, control) => {
    if (step !== 'createStage') return;
    partialOwned = true;
    const unsubscribe = control.onStop(() => { stopObserved = true; });
    try {
      await quiesced.promise;
      partialOwned = false;
      throw new Error('cancelled stage allocation');
    } finally { unsubscribe(); }
  } });
  await negotiate(f); await f.host.onReady(); await f.host.onColdStart(want()); await flush();
  await f.host.requestCancel(want({ purpose: 'cancel' })); await flush();
  assert.equal(stopObserved, true);
  assert.equal(partialOwned, true);
  assert.equal(f.replies.length, 0);
  quiesced.resolve(); await flush();
  assert.equal(partialOwned, false);
  assert.equal(f.calls.includes('release'), false);
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(result(f).status, 'cancelled');
  assert.equal(result(f).confirmedStop, true);
});

test('bad session root and archive links fail closed before any materialization', async () => {
  for (const invalidStage of [true, false]) {
    const f = fixture({ invalidStage }); await negotiate(f); await f.host.onReady();
    if (!invalidStage) f.changeArchive([{ path: 'main.lua', bytes: utf8('print(1)'), kind: ReceiverArchiveKind.symlink }]);
    await f.host.onColdStart(want()); await flush();
    assert.equal(f.calls.includes('materialize'), false);
    assert.equal(f.calls.includes('runtime'), false);
    f.release.resolve(true); await flush();
    assert.equal(result(f).status, 'failed');
  }
});

test('finite stdin preserves explicit empty vs absent and never infers policy', async () => {
  for (const explicit of [false, true]) {
    const f = fixture(); await negotiate(f); await f.host.onReady();
    await f.host.onColdStart(want({ stdinPresent: explicit })); await flush();
    assert.equal(f.input()?.stdinPresent, explicit);
    assert.equal(f.input()?.bytes.length, 0);
    assert.equal(f.input()?.eof, true);
    assert.equal(f.input()?.fallback, explicit ? 'eof' : 'staged-project-input-file');
    assert.equal(f.input()?.overlay, explicit ? 'explicit-stdin' : 'none');
  }
});

test('payload digest, count, decoded byte and prefix violations never create a stage', async () => {
  const payloads = [
    { files: [{ path: 'main.lua', content: 'cHJpbnQoMSk=' }], digest: '0'.repeat(64) },
    { files: Array.from({ length: 65 }, (_, index) => ({ path: `file${index}.lua`, content: '' })) },
    { files: [{ path: 'main.lua', content: Buffer.alloc(262145).toString('base64') }] },
    { files: [{ path: 'main.lua', content: '' }, { path: 'main.lua/child', content: '' }] },
  ];
  for (const payload of payloads) {
    const f = fixture(); await negotiate(f); await f.host.onReady();
    const files = JSON.stringify(payload.files);
    const request = altered(altered(want(), 'files', files), 'filesDigest', payload.digest ?? sha256(utf8(files)));
    assert.equal(await f.host.onColdStart(request), 'bad_request');
    assert.equal(f.calls.includes('createStage'), false);
    assert.equal(f.calls.includes('runtime'), false);
  }
});

for (const invalid of [
  (w: ReceiverWantEnvelope) => altered(w, 'stdinPresent', undefined),
  (w: ReceiverWantEnvelope) => altered(w, 'stdinPresent', 'false'),
  (w: ReceiverWantEnvelope) => altered(w, 'stdin', 'not allowed without present'),
  (w: ReceiverWantEnvelope) => altered(w, 'stdin', '\u0000'),
  (w: ReceiverWantEnvelope) => altered(altered(w, 'stdinPresent', true), 'stdin', 'x'.repeat(4097)),
  (w: ReceiverWantEnvelope) => altered(w, 'generation', '1'),
  (w: ReceiverWantEnvelope) => altered(w, 'generation', 1.5),
  (w: ReceiverWantEnvelope) => altered(w, 'zipPath', '/private/studio/source.zip'),
]) test('malformed finite input/scalar schema never reaches source/runtime work', async () => {
  const f = fixture(); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(invalid(want())); await flush();
  assert.equal(f.calls.includes('createStage'), false);
  assert.equal(f.calls.includes('runtime'), false);
});

test('preview ready/pause analogues are internal; final awaits explicit close and cleanup', async () => {
  const f = fixture({ preview: true }); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want({ preview: true })); await flush();
  f.context()?.previewReady(); f.context()?.previewReady(); await f.host.onReady();
  assert.equal(f.replies.length, 0);
  assert.equal(f.calls.filter(call => call === 'runtime').length, 1);
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.close, text: '', outputTruncated: false }); await flush();
  assert.equal(f.replies.length, 0);
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true });
  f.release.resolve(true); await flush();
  assert.equal(result(f).reason, 'close');
  assert.equal(result(f).confirmedStop, true);
});

for (const reason of [ReceiverRuntimeReason.completed, ReceiverRuntimeReason.close]) {
  for (const elapsed of [999, 1000, 1001]) test(`${reason} at ${elapsed}ms checks the deadline even before the watchdog runs`, async () => {
    const preview = reason === ReceiverRuntimeReason.close;
    const f = fixture({ preview }); await negotiate(f); await f.host.onReady();
    await f.host.onColdStart(want({ preview })); await flush();
    assert.equal(f.calls.includes('runtime'), true);
    // Advance monotonic time without delivering the scheduled watchdog callback.
    f.clock.nowMs = elapsed;
    f.completion.resolve({ exitCode: 0, reason, text: '', outputTruncated: false }); await flush();
    const expired = elapsed >= 1000;
    assert.deepEqual(f.calls.filter(call => call.startsWith('stop:')), [`stop:${expired ? 'timeout' : reason}`]);
    assert.equal(f.replies.length, 0);
    assert.equal(f.calls.includes('release'), false);
    // Crossing the deadline during cleanup must not relabel a prior completion.
    await f.clock.advance(1001 - elapsed);
    f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); await flush();
    assert.equal(f.calls.includes('release'), true);
    assert.equal(f.replies.length, 0);
    f.release.resolve(true); await flush();
    assert.deepEqual(result(f), {
      status: expired ? 'timed_out' : 'completed', exitCode: expired ? 124 : 0,
      confirmedStop: true, reason: expired ? 'timeout' : reason, outputTruncated: false,
    });
    assert.equal(f.replies[0].parameters.get('event'), expired ? 'error' : 'done');
    assert.equal(f.calls.filter(call => call.startsWith('stop:')).length, 1);
  });
}

test('cancel latched before the deadline survives a late preview close during cleanup', async () => {
  const f = fixture({ preview: true }); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want({ preview: true })); await flush();
  f.clock.nowMs = 999;
  assert.equal(await f.host.requestCancel(want({ purpose: 'cancel' })), 'cancel_requested'); await flush();
  assert.deepEqual(f.calls.filter(call => call.startsWith('stop:')), ['stop:cancel']);
  f.clock.nowMs = 1001;
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.close, text: '', outputTruncated: false }); await flush();
  assert.equal(f.replies.length, 0);
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); await flush();
  assert.equal(f.replies.length, 0);
  f.release.resolve(true); await flush();
  assert.deepEqual(result(f), { status: 'cancelled', exitCode: 130, confirmedStop: true, reason: 'cancelled', outputTruncated: false });
  assert.equal(f.calls.filter(call => call.startsWith('stop:')).length, 1);
});

test('overdue preview close still requires confirmed runtime cleanup', async () => {
  const f = fixture({ preview: true }); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want({ preview: true })); await flush();
  f.clock.nowMs = 1001;
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.close, text: '', outputTruncated: false }); await flush();
  assert.deepEqual(f.calls.filter(call => call.startsWith('stop:')), ['stop:timeout']);
  assert.equal(f.replies.length, 0);
  f.stop.resolve({ runtimeStopped: false, resourcesReleased: true }); await flush();
  assert.equal(f.calls.includes('release'), false);
  assert.deepEqual(result(f), { status: 'transport_failed', exitCode: 124, confirmedStop: false, reason: 'stop_unconfirmed', outputTruncated: false });
  assert.equal(await f.host.onWarmWant(want({ generation: 2, preview: true })), 'busy');
});

test('old completion and cancellation cannot complete a newer generation', async () => {
  const f = fixture(); await negotiate(f); await f.host.onReady();
  await f.host.onColdStart(want()); await flush();
  f.completion.resolve({ exitCode: 1, reason: ReceiverRuntimeReason.programExit, text: 'exit 1\n', outputTruncated: false });
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); f.release.resolve(true); await flush();
  assert.equal(result(f).reason, 'program_exit');
  assert.equal(result(f).exitCode, 1);
  f.replies.length = 0;
  assert.equal(await f.host.onWarmWant(want({ generation: 2 })), 'started');
  await flush();
  // The test runtime completion is already resolved; the new result must still
  // carry generation 2 and never reuse generation 1's receipt.
  assert.equal(f.replies.filter(reply => reply.parameters.get('generation') === 2).length, 1);
  assert.equal(f.replies.filter(reply => reply.parameters.get('generation') === 1).length, 0);
  assert.equal(f.calls.filter(call => call === 'runtime').length, 2);
});

test('legacy payload-free analyze probe is additive and never executed as source analysis', async () => {
  const f = fixture();
  let legacy = want({ purpose: 'capabilities' });
  for (const key of ['purpose', 'extensionRevision', 'generation', 'expectedReceiverBundle', 'stdinPresent']) legacy = altered(legacy, key, undefined);
  legacy = altered(legacy, 'sessionId', 'legacy-session');
  legacy = altered(legacy, 'sessionToken', 'LegacyToken123456');
  assert.equal(await f.host.onColdStart(legacy), 'replied');
  assert.equal(f.replies[0].parameters.get('extensionRevision'), '1');
  assert.equal(f.replies[0].parameters.get('generation'), undefined);
  assert.equal(f.calls.includes('runtime'), false);
  assert.equal(await f.host.onWarmWant(want()), 'bad_request');
  assert.equal(f.calls.includes('createStage'), false);
  f.replies.length = 0;
  f.calls.length = 0;
  await negotiate(f);
  assert.equal(await f.host.onWarmWant(want()), 'queued');
});

function outputArtifact(type: string): ReceiverArtifact {
  const bytes = utf8('output');
  return { path: 'out/result', bytes, descriptor: {
    id: 'result', path: 'out/result', type, size: bytes.length, sha256: sha256(bytes),
    abi: ReceiverArtifactAbi.none, runMode: ReceiverArtifactRunMode.none,
  } };
}

test('artifact publication inside startRuntime rejects and a later continuation succeeds', async () => {
  const publications: Promise<void>[] = [];
  const timing: string[] = [];
  const f = fixture({ runtimeStart: context => {
    publications.push(assert.rejects(context.publishArtifacts([outputArtifact('diagnostics')]), /stale_session/));
    timing.push('handle returning');
    publications.push(Promise.resolve().then(async () => {
      await context.publishArtifacts([outputArtifact('diagnostics')]);
      timing.push('published after return');
    }));
  } });
  f.changeCapabilities(capabilities('run', 'none', ['diagnostics']));
  await negotiate(f); await f.host.onReady(); await f.host.onColdStart(want()); await flush();
  assert.equal(publications.length, 2);
  await Promise.all(publications);
  assert.deepEqual(timing, ['handle returning', 'published after return']);
  assert.equal(f.calls.filter(call => call === 'grant.create').length, 1);
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: '', outputTruncated: false });
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'completed');
});

test('concurrent artifact publication reserves the one-grant slot before await', async () => {
  const f = fixture();
  f.changeCapabilities(capabilities('run', 'none', ['diagnostics']));
  await negotiate(f); await f.host.onReady();
  await f.host.onWarmWant(want()); await flush();
  const context = f.context(); assert.ok(context);
  const first = context.publishArtifacts([outputArtifact('diagnostics')]);
  await assert.rejects(context.publishArtifacts([outputArtifact('diagnostics')]), /stale_session/);
  await first;
  assert.equal(f.calls.filter(call => call === 'grant.create').length, 1);
  f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: '', outputTruncated: false });
  f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); f.release.resolve(true); await flush();
  assert.equal(result(f).status, 'completed');
  assert.equal(typeof f.replies[0].parameters.get('artifactGrantJson'), 'string');
});

for (const action of [ReceiverAction.compile, ReceiverAction.format]) {
  for (const valid of [false, true]) test(`${action} requires its typed output artifact: ${valid}`, async () => {
    const f = fixture();
    const type = valid ? action === ReceiverAction.compile ? 'lua-bytecode' : 'formatted-document' : 'diagnostics';
    f.changeCapabilities(capabilities(action, 'none', [type]));
    await negotiate(f); await f.host.onReady();
    await f.host.onWarmWant(altered(want(), 'action', action)); await flush();
    const context = f.context(); assert.ok(context);
    await context.publishArtifacts([outputArtifact(type)]);
    f.completion.resolve({ exitCode: 0, reason: ReceiverRuntimeReason.completed, text: '', outputTruncated: false });
    f.stop.resolve({ runtimeStopped: true, resourcesReleased: true }); f.release.resolve(true); await flush();
    assert.equal(result(f).status, valid ? 'completed' : 'failed');
    assert.equal(result(f).exitCode, valid ? 0 : 1);
    assert.equal(result(f).confirmedStop, true);
  });
}
