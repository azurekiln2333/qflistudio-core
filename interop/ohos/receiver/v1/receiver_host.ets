import {
  InteropReceiverHost, ReceiverArtifact, ReceiverCapabilities, ReceiverCorrelation,
  ReceiverDecision, ReceiverFiniteInput, ReceiverGrantRecord, ReceiverIdentity, ReceiverPorts,
  ReceiverRequest, ReceiverRuntimeBinding, ReceiverRuntimeOutcome, ReceiverStatus, ReceiverReason, ReceiverStopReason, ReceiverTerminal, ReceiverWantEnvelope,
  ReceiverInputFallback, ReceiverInputOverlay, ReceiverPreparationControl,
} from './types';
import { normalizeSystemCaller, sameBinding, STUDIO_BUNDLE, validateOwnIdentity } from './identity';
import { capabilityAction, decodeReceiverCapabilities } from './capability_codec';
import { capabilityReply, terminalReply } from './event_writer';
import {
  decodeAuthenticatedRequest, decodeCorrelation, MAX_INPUT_BYTES, MAX_INPUT_FILES,
  ReceiverRequestError, validateProjectRoot, validateRelativePath,
} from './request_codec';
import { ReceiverPayloadGrants } from './payload_grants';
import { ReceiverSession, ReceiverSessionRegistry } from './session_registry';

class InteropReceiverHostImpl implements InteropReceiverHost {
  private readonly ports: ReceiverPorts;
  private readonly registry = new ReceiverSessionRegistry();
  private readonly grants: ReceiverPayloadGrants;
  private readonly negotiations = new Set<string>();
  private ready = false;
  private disposed = false;

  constructor(ports: ReceiverPorts) {
    // No port calls at construction. In particular, grant recovery and
    // capability/self-identity reads never precede Want authentication.
    this.ports = ports;
    this.grants = new ReceiverPayloadGrants(ports.grants, ports.clock, ports.sha256);
  }

  async onColdStart(want: ReceiverWantEnvelope): Promise<ReceiverDecision> { return this.accept(want, false); }
  async onWarmWant(want: ReceiverWantEnvelope): Promise<ReceiverDecision> { return this.accept(want, false); }
  async requestCancel(want: ReceiverWantEnvelope): Promise<ReceiverDecision> { return this.accept(want, true); }

  async onReady(): Promise<void> {
    if (this.disposed) return;
    this.ready = true;
    const session = this.registry.session;
    if (session !== null && !session.preparing && !session.dispatched && session.preparation === null && session.stopReason === null) {
      if (this.live(session)) this.begin(session);
      return;
    }
    // Recheck the original deadline before anything queued may start.
    if (session !== null && !session.dispatched && session.stopReason === null && this.now() >= session.deadlineMs) {
      this.live(session);
    }
  }

  async dispose(): Promise<void> {
    this.disposed = true;
    const session = this.registry.session;
    if (session !== null) await this.stop(session, ReceiverStopReason.dispose);
    // Output expiry is independent of the runtime/input lease and does not
    // block confirmed stop. Do not revoke a still-live retained output here.
  }

  async publishArtifactGrant(binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[]): Promise<ReceiverGrantRecord> {
    const session = this.registry.session;
    if (session === null || session.binding === null || !sameBinding(session.binding, binding) ||
        binding.receiver.bundle !== session.binding.receiver.bundle || binding.receiver.uid !== session.binding.receiver.uid ||
        binding.receiver.token !== session.binding.receiver.token || binding.receiver.version !== session.binding.receiver.version ||
        !this.live(session) || !session.dispatched || session.publishingGrant || session.grants.length !== 0) {
      throw new Error('stale_session');
    }
    const descriptor = capabilityAction(this.capabilities(), session.request.action, session.request.language);
    if (descriptor === null) throw new Error('unsupported_action');
    for (const file of files) if (!descriptor.outputs.includes(file.descriptor.type)) throw new Error('unsupported_output');
    session.publishingGrant = true;
    try {
      const record = await this.grants.publish(binding, files);
      if (!this.live(session)) {
        await this.grants.expire(record);
        throw new Error('stale_session');
      }
      session.grants.push(record);
      return record;
    } finally {
      session.publishingGrant = false;
    }
  }

  async sweepGrants(): Promise<void> { await this.grants.sweep(); }

  private capabilities(): ReceiverCapabilities {
    return decodeReceiverCapabilities(this.ports.readCapabilities(), this.ports.sha256);
  }

  private async accept(want: ReceiverWantEnvelope, cancelOnly: boolean): Promise<ReceiverDecision> {
    // Symmetric cold/warm/control entry points: identity is checked before
    // state inspection, clock/capability reads, reply, URI or grant operations.
    const caller = normalizeSystemCaller(want.parameters);
    if (caller === null || caller.bundle !== STUDIO_BUNDLE) return ReceiverDecision.ignored;
    const correlation = decodeCorrelation(want, this.ports.receiverBundle, this.ports.studioBridgeAction);
    if (correlation === null) return ReceiverDecision.ignored;
    const receivedAt = this.now();
    let request: ReceiverRequest;
    let capabilities: ReceiverCapabilities;
    try {
      const active = this.registry.session;
      capabilities = want.parameters.get('purpose') === 'cancel' && active !== null && active.capabilities !== null ? active.capabilities : this.capabilities();
      request = decodeAuthenticatedRequest(want, correlation, capabilities, this.ports.sha256);
      if (request.purpose === 'execute' && !this.ports.hasInputReadGrant(request.flags)) throw new ReceiverRequestError('bad_request');
      if (cancelOnly && request.purpose !== 'cancel') throw new ReceiverRequestError('bad_request');
    } catch {
      await this.reject(correlation, 'bad_request', ReceiverReason.receiverError);
      return ReceiverDecision.badRequest;
    }
    if (this.disposed) return ReceiverDecision.disposed;
    if (request.purpose === 'cancel') {
      const session = this.registry.matching(request);
      if (session === null) {
        await this.reject(correlation, 'bad_request', ReceiverReason.receiverError);
        return ReceiverDecision.badRequest;
      }
      this.stop(session, ReceiverStopReason.cancel).catch(() => { /* retained slot remains busy */ });
      return ReceiverDecision.cancelRequested;
    }
    if (request.purpose === 'probe' || request.purpose === 'capabilities') {
      const identity = await this.identity();
      if (this.disposed || this.now() >= receivedAt + request.timeoutMs) return ReceiverDecision.ignored;
      await this.ports.replyToStudio(capabilityReply(correlation, identity, capabilities));
      if (request.purpose === 'capabilities' && !this.disposed && this.now() < receivedAt + request.timeoutMs) {
        this.negotiations.add(this.negotiationKey(request.caller.uid, request.caller.token, identity, capabilities));
      }
      return ReceiverDecision.replied;
    }
    // A real handshake for this OS caller and current receiver/capability
    // identity is required. No package name or action enum infers support.
    if (this.negotiations.size === 0) {
      await this.reject(correlation, 'toolchain_unavailable', ReceiverReason.receiverError);
      return ReceiverDecision.badRequest;
    }
    if (this.registry.busy) {
      await this.reject(correlation, 'toolchain_unavailable', ReceiverReason.busy);
      return ReceiverDecision.busy;
    }
    const session = this.registry.admit(request, receivedAt,
      (current: ReceiverSession): ReceiverStopReason | null => this.preparationStopReason(current));
    if (session === null) {
      await this.reject(correlation, 'bad_request', ReceiverReason.receiverError);
      return ReceiverDecision.badRequest;
    }
    session.capabilities = capabilities;
    session.cancelTimer = this.ports.clock.schedule(Math.max(0, session.deadlineMs - this.now()), () => {
      this.stop(session, ReceiverStopReason.timeout).catch(() => { /* no fabricated stop */ });
    });
    if (!this.ready) {
      // The whole readiness wait consumes the original admission deadline. The
      // timer armed at admission must not free the slot before onReady runs.
      if (this.now() >= session.deadlineMs) {
        this.stop(session, ReceiverStopReason.timeout).catch(() => { /* no fabricated stop */ });
        return ReceiverDecision.queued;
      }
      return ReceiverDecision.queued;
    }
    this.begin(session);
    return ReceiverDecision.started;
  }

  private begin(session: ReceiverSession): void {
    if (!this.registry.owns(session) || session.preparing || session.preparation !== null ||
        session.dispatched || session.stopReason !== null || this.disposed) return;
    if (!this.live(session)) return;
    // Identity ports can synchronously re-enter onReady before prepare returns
    // its Promise. Reserve preparation before invoking any adapter callback.
    session.preparing = true;
    session.preparation = this.prepare(session);
    session.preparation.then(() => {
      session.preparing = false;
      if (!this.registry.owns(session)) return;
      if (session.stopReason !== null) this.stop(session, session.stopReason).catch(() => {});
    }, () => {
      session.preparing = false;
      this.stop(session, ReceiverStopReason.receiverError).catch(() => {});
    });
  }

  private async prepare(session: ReceiverSession): Promise<void> {
    session.identity = await this.identity(session.preparationControl);
    if (!this.live(session)) return;
    const capabilities = this.capabilities();
    if (session.capabilities === null || session.capabilities.digest !== capabilities.digest ||
        !this.negotiations.has(this.negotiationKey(session.request.caller.uid, session.request.caller.token, session.identity, capabilities))) {
      throw new Error('negotiation_changed');
    }
    const binding: ReceiverRuntimeBinding = { caller: session.request.caller,
      expectedReceiverBundle: session.request.expectedReceiverBundle, sessionId: session.request.sessionId,
      sessionToken: session.request.sessionToken, generation: session.request.generation, receiver: session.identity };
    session.binding = binding;
    const stage = await this.ports.createStage(binding, session.preparationControl);
    session.stage = stage;
    if (!this.live(session)) return;
    if (!stage.fresh || !sameBinding(stage.binding, binding) ||
        stage.binding.receiver.bundle !== binding.receiver.bundle || stage.binding.receiver.uid !== binding.receiver.uid ||
        stage.binding.receiver.token !== binding.receiver.token || stage.binding.receiver.version !== binding.receiver.version ||
        !validateProjectRoot(stage.projectRoot)) throw new Error('invalid_project_stage');
    if (session.request.payloadUri === undefined) throw new Error('missing_payload');
    const archive = await stage.readArchive(session.request.payloadUri, session.request.flags, session.preparationControl);
    if (!this.live(session)) return;
    if (archive.length > MAX_INPUT_FILES) throw new Error('payload_too_large');
    const seen = new Set<string>();
    let bytes = 0;
    for (const item of archive) {
      bytes += item.bytes.length;
      if (item.kind !== 'regular' || !validateRelativePath(item.path) || seen.has(item.path) || bytes > MAX_INPUT_BYTES) throw new Error('payload_integrity');
      seen.add(item.path);
      const expected = session.request.files.find(file => file.path === item.path);
      if (expected === undefined || expected.bytes.length !== item.bytes.length || this.ports.sha256(expected.bytes) !== this.ports.sha256(item.bytes)) {
        throw new Error('payload_integrity');
      }
    }
    if (seen.size !== session.request.files.length) throw new Error('payload_integrity');
    await stage.materialize(session.request.files, session.preparationControl);
    if (!this.live(session)) return;
    const descriptor = capabilityAction(capabilities, session.request.action, session.request.language);
    if (descriptor === null) throw new Error('unsupported_action');
    const policy = descriptor.stdinPolicy;
    const explicit = session.request.stdinPresent;
    // No policy is synthesized when absent. Explicit input remains finite;
    // only an advertised policy can select project-root input.txt fallback.
    const input: ReceiverFiniteInput = {
      stdinPresent: explicit,
      bytes: new Uint8Array(session.request.stdinBytes),
      policy,
      fallback: !explicit && (policy === 'request-preferred-project-input-file-fallback' || policy === 'project-input-file') ? ReceiverInputFallback.stagedProjectInputFile : ReceiverInputFallback.eof,
      overlay: explicit && (policy === 'request-preferred-project-input-file-fallback' || policy === 'project-input-file') ? ReceiverInputOverlay.explicitStdin : ReceiverInputOverlay.none,
      eof: true,
    };
    await stage.prepareInput(input, session.preparationControl);
    if (!this.live(session)) return;
    // The synchronous handle must fence any later native launch, including a
    // cancellation arriving while the adapter is still preparing its runtime.
    session.runtime = this.ports.startRuntime(session.request, {
      binding, projectRoot: stage.projectRoot, input, deadlineMs: session.deadlineMs,
      previewReady: () => { /* internal nonterminal, no Want callback */ },
      publishArtifacts: async (files: readonly ReceiverArtifact[]) => {
        if (!this.registry.owns(session) || !this.live(session) || session.binding === null || !session.dispatched) throw new Error('stale_session');
        return this.publishArtifactGrant(session.binding, files);
      },
    });
    session.dispatched = true;
    session.runtime.completion.then((outcome: ReceiverRuntimeOutcome) => {
      if (!this.registry.owns(session)) return;
      session.outcome = outcome;
      this.stop(session, outcome.reason === 'close' ? ReceiverStopReason.close : outcome.reason === 'receiver_error' ? ReceiverStopReason.receiverError : ReceiverStopReason.completed).catch(() => {});
    }, () => { this.stop(session, ReceiverStopReason.receiverError).catch(() => {}); });
  }

  private live(session: ReceiverSession): boolean {
    if (!this.registry.owns(session) || session.stopReason !== null || this.disposed) return false;
    if (this.now() >= session.deadlineMs) {
      this.stop(session, ReceiverStopReason.timeout).catch(() => {});
      return false;
    }
    return true;
  }

  private preparationStopReason(session: ReceiverSession): ReceiverStopReason | null {
    if (session.stopReason === null && this.registry.owns(session) && this.now() >= session.deadlineMs) {
      this.stop(session, ReceiverStopReason.timeout).catch(() => {});
    }
    return session.stopReason;
  }

  private stop(session: ReceiverSession, reason: ReceiverStopReason): Promise<void> {
    if (!this.registry.owns(session)) return Promise.resolve();
    const firstStop = session.stopReason === null;
    if (firstStop) {
      // A delayed watchdog must not turn an overdue preview close into success.
      // An earlier latched stop reason remains authoritative during cleanup.
      const completed = reason === ReceiverStopReason.completed || reason === ReceiverStopReason.close;
      session.stopReason = completed && this.now() >= session.deadlineMs ? ReceiverStopReason.timeout : reason;
    }
    if (session.cancelTimer !== null) { session.cancelTimer(); session.cancelTimer = null; }
    if (session.cleanup === null) {
      // Defer the body so the cleanup Promise is published before any callback
      // or runtime completion can re-enter this method.
      session.cleanup = Promise.resolve().then(() => this.finish(session));
    }
    // Notify before finish awaits preparation. Publish cleanup first so listener
    // re-entry cannot create a second cleanup operation or terminal attempt.
    if (firstStop && session.stopReason !== null) session.notifyStop(session.stopReason);
    return session.cleanup;
  }

  private async finish(session: ReceiverSession): Promise<void> {
    if (session.preparation !== null) {
      try { await session.preparation; } catch { /* cleanup owns failed prepare */ }
    }
    if (!this.registry.owns(session)) return;
    let runtimeStopped = session.runtime === null;
    let resourcesReleased = session.runtime === null;
    if (session.runtime !== null) {
      try {
        const result = await session.runtime.stopAndRelease(session.stopReason ?? ReceiverStopReason.receiverError);
        runtimeStopped = result.runtimeStopped === true;
        resourcesReleased = result.resourcesReleased === true;
      } catch { runtimeStopped = false; resourcesReleased = false; }
    }
    let inputReleased = session.stage === null;
    // An unconfirmed runtime must retain its stage/lease; never delete files
    // still in use merely because a UI cancellation Future completed.
    if (runtimeStopped && resourcesReleased && session.stage !== null) {
      try { inputReleased = await session.stage.release(); } catch { inputReleased = false; }
    }
    const confirmed = runtimeStopped && resourcesReleased && inputReleased;
    if (!session.terminalClaimed) {
      session.terminalClaimed = true;
      const terminal = this.result(session, confirmed);
      let identity = session.identity;
      if (identity === null) {
        try { identity = await this.identity(); } catch { identity = null; }
      }
      if (identity !== null && this.registry.owns(session)) {
        try { await this.ports.replyToStudio(terminalReply(session.request, identity, terminal, confirmed ? session.grants : [])); }
        catch { /* exactly one attempt; transport loss is never a successful stop receipt */ }
      }
    }
    if (confirmed) this.registry.release(session);
    else session.cleanup = null;
  }

  private result(session: ReceiverSession, confirmed: boolean): ReceiverTerminal {
    const reason = session.stopReason;
    const outcome = session.outcome;
    const timedOut = reason === 'timeout';
    const cancelled = reason === 'cancel' || reason === 'dispose';
    let exitCode = timedOut ? 124 : cancelled ? 130 : outcome === null ? 1 : outcome.exitCode;
    const validExit = Number.isInteger(exitCode) && exitCode >= 0 && exitCode <= 255;
    let code: string | undefined;
    let status: ReceiverStatus = ReceiverStatus.completed;
    let finalReason: ReceiverReason = reason === 'close' ? ReceiverReason.close : ReceiverReason.completed;
    if (!confirmed) { status = ReceiverStatus.transportFailed; finalReason = ReceiverReason.stopUnconfirmed; code = 'internal'; }
    else if (timedOut) { status = ReceiverStatus.timedOut; finalReason = ReceiverReason.timeout; code = 'timeout'; }
    else if (cancelled) { status = ReceiverStatus.cancelled; finalReason = ReceiverReason.cancelled; code = 'cancelled'; }
    else if (reason === 'receiver_error' || !validExit || outcome === null) { status = ReceiverStatus.failed; finalReason = ReceiverReason.receiverError; code = 'internal'; }
    else if (exitCode !== 0) { status = ReceiverStatus.failed; finalReason = ReceiverReason.programExit; }
    if (status === 'completed' && !this.hasRequiredOutput(session)) {
      status = ReceiverStatus.failed; finalReason = ReceiverReason.receiverError; code = 'internal'; exitCode = 1;
    }
    const terminal: ReceiverTerminal = { status, exitCode: validExit ? exitCode : 1, confirmedStop: confirmed,
      reason: finalReason, outputTruncated: outcome === null ? false : outcome.outputTruncated === true,
      text: outcome === null ? '' : outcome.text, code };
    return terminal;
  }

  private hasRequiredOutput(session: ReceiverSession): boolean {
    const action = session.request.action;
    if (action !== 'compile' && action !== 'format') return true;
    const programTypes = ['java-class', 'dart-kernel', 'micropython-bytecode',
      'native-shared-object', 'wasm-wasi', 'lua-bytecode'];
    for (const grant of session.grants) {
      for (const file of grant.files) {
        if (action === 'compile' ? programTypes.includes(file.type) : file.type === 'formatted-document') return true;
      }
    }
    return false;
  }

  private async reject(correlation: ReceiverCorrelation, code: string, reason: ReceiverReason): Promise<void> {
    const identity = await this.identity();
    const terminal: ReceiverTerminal = { status: ReceiverStatus.failed, exitCode: 1, confirmedStop: false,
      reason, outputTruncated: false, text: '', code };
    await this.ports.replyToStudio(terminalReply(correlation, identity, terminal));
  }

  private async identity(control?: ReceiverPreparationControl): Promise<ReceiverIdentity> {
    return validateOwnIdentity(await this.ports.readOwnIdentity(control), this.ports.receiverBundle);
  }

  private now(): number {
    const now = this.ports.clock.now();
    if (!Number.isSafeInteger(now) || now < 0) throw new Error('clock_unavailable');
    return now;
  }

  private negotiationKey(uid: number, token: number, identity: ReceiverIdentity, capabilities: ReceiverCapabilities): string {
    return `${uid}:${token}:${identity.bundle}:${identity.uid}:${identity.token}:${identity.version}:${capabilities.digest}`;
  }
}

export function createInteropReceiverHost(ports: ReceiverPorts): InteropReceiverHost {
  return new InteropReceiverHostImpl(ports);
}
