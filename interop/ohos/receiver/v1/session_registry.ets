import { ReceiverRequest, ReceiverRuntimeHandle, ReceiverProjectStage, ReceiverStopReason, ReceiverIdentity, ReceiverGrantRecord, ReceiverRuntimeOutcome, ReceiverRuntimeBinding, ReceiverCapabilities } from './types';
import { sameBinding } from './identity';

export class ReceiverSession {
  readonly request: ReceiverRequest;
  readonly deadlineMs: number;
  readonly serial: number;
  stage: ReceiverProjectStage | null = null;
  runtime: ReceiverRuntimeHandle | null = null;
  stopReason: ReceiverStopReason | null = null;
  preparing = false;
  terminalClaimed = false;
  cleanup: Promise<void> | null = null;
  cancelTimer: (() => void) | null = null;
  preparation: Promise<void> | null = null;
  identity: ReceiverIdentity | null = null;
  binding: ReceiverRuntimeBinding | null = null;
  capabilities: ReceiverCapabilities | null = null;
  grants: ReceiverGrantRecord[] = [];
  publishingGrant = false;
  dispatched = false;
  outcome: ReceiverRuntimeOutcome | null = null;

  constructor(request: ReceiverRequest, deadlineMs: number, serial: number) {
    this.request = request;
    this.deadlineMs = deadlineMs;
    this.serial = serial;
  }
}

// One receiver owns one pending/preparing/running/stopping slot. It is retained
// until cleanup, never replaced by a new Want or by a newer generation.
export class ReceiverSessionRegistry {
  private current: ReceiverSession | null = null;
  private sequence = 0;
  private readonly generations = new Map<string, number>();

  get busy(): boolean { return this.current !== null; }
  get session(): ReceiverSession | null { return this.current; }

  admit(request: ReceiverRequest, nowMs: number): ReceiverSession | null {
    if (this.current !== null) return null;
    const previous = this.generations.get(this.key(request));
    if (previous !== undefined && request.generation <= previous) return null;
    const session = new ReceiverSession(request, nowMs + request.timeoutMs, ++this.sequence);
    this.generations.set(this.key(request), request.generation);
    this.current = session;
    return session;
  }

  owns(session: ReceiverSession): boolean { return this.current === session; }

  matching(request: ReceiverRequest): ReceiverSession | null {
    const session = this.current;
    return session !== null && sameBinding(session.request, request) ? session : null;
  }

  release(session: ReceiverSession): void {
    if (this.current === session) this.current = null;
  }

  private key(request: ReceiverRequest): string {
    return `${request.caller.bundle}:${request.caller.uid}:${request.caller.token}:${request.sessionId}`;
  }
}
