import {
  ReceiverArtifact, ReceiverArtifactDescriptor, ReceiverRuntimeBinding, ReceiverClock,
  ReceiverGrantPorts, ReceiverGrantRecord,
} from './types';
import { validateRelativePath } from './request_codec';

export const ARTIFACT_GRANT_TTL_MS = 900000;
const MAX_OUTPUT_BYTES = 33554432;

class GrantState {
  readonly record: ReceiverGrantRecord;
  revoked = false;
  deleted = false;
  cleanup: Promise<void> | null = null;
  cancelTimer: (() => void) | null = null;
  constructor(record: ReceiverGrantRecord) { this.record = record; }
}

export class ReceiverPayloadGrants {
  private readonly records = new Map<string, GrantState>();
  private readonly retryable = new Set<GrantState>();
  private retryArm: (() => void) | null = null;
  private retryAttempt = 0;
  private recovery: Promise<void> | null = null;
  private static readonly RETRY_BASE_MS = 1000;
  private static readonly RETRY_MAX_MS = 60000;
  private readonly ports: ReceiverGrantPorts;
  private readonly clock: ReceiverClock;
  private readonly sha256: (bytes: Uint8Array) => string;

  constructor(ports: ReceiverGrantPorts, clock: ReceiverClock, sha256: (bytes: Uint8Array) => string) {
    this.ports = ports; this.clock = clock; this.sha256 = sha256;
  }

  async publish(binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[]): Promise<ReceiverGrantRecord> {
    await this.recover();
    await this.sweepLive();
    const descriptors = this.validateArtifacts(files);
    const createdAtMs = this.now();
    const expiresAtMs = createdAtMs + ARTIFACT_GRANT_TTL_MS;
    const epoch = this.clock.epoch();
    if (epoch === null || epoch.length === 0) throw new Error('grant_epoch_unavailable');
    const created = await this.ports.create(binding, files, createdAtMs, expiresAtMs);
    const record: ReceiverGrantRecord = { id: created.id, binding, uri: created.uri, size: created.size,
      sha256: created.sha256, files: descriptors, createdAtMs, expiresAtMs, epoch };
    const state = new GrantState(record);
    // A collision must never revoke/delete the earlier grant with this ID. The
    // duplicate shares grants/<id> with the original, so it is only dropped,
    // never cleaned: cleaning it would delete the original's data.
    if (this.records.has(record.id) || this.retryableHas(record.id)) {
      throw new Error('grant_duplicate');
    }
    if (!this.validRecord(record) || !this.live(record)) {
      await this.discardUnregistered(record);
      throw new Error('grant_expired');
    }
    // Persist before the grant becomes servable. A grant left only in memory
    // would outlive a crash without an original deadline to recover.
    try {
      await this.ports.persist(record);
    } catch (error) {
      await this.discardUnregistered(record);
      if (error instanceof Error) throw error;
      throw new Error('grant_publish_failed');
    }
    if (!this.live(record)) {
      this.records.set(record.id, state);
      await this.cleanup(state);
      throw new Error('grant_expired');
    }
    this.records.set(record.id, state);
    this.arm(state);
    return record;
  }

  private async discardUnregistered(record: ReceiverGrantRecord): Promise<void> {
    if (this.records.has(record.id)) return;
    const state = new GrantState(record);
    this.records.set(record.id, state);
    try {
      await this.cleanup(state);
    } catch {
      // The grant stays queued and unservable; the original publish error is
      // what the caller sees, never a secondary cleanup failure.
    }
  }

  private retryableHas(id: string): boolean {
    for (const state of this.retryable) if (state.record.id === id) return true;
    return false;
  }

  async expire(record: ReceiverGrantRecord): Promise<void> {
    const owned = this.records.get(record.id);
    if (owned === undefined || owned.record !== record) throw new Error('foreign_grant');
    await this.cleanup(owned);
  }

  async sweep(): Promise<void> {
    await this.recover();
    await this.sweepRetryable();
    await this.sweepLive();
  }

  /** Expired/revoked live grants: failure surfaces to the caller. */
  private async sweepLive(): Promise<void> {
    for (const state of Array.from(this.records.values())) {
      if (!this.validRecord(state.record) || !this.live(state.record) || state.revoked || state.deleted) await this.cleanup(state);
    }
  }

  /** Queued retries never fail an unrelated publish or sweep; the grant stays unservable. */
  private async sweepRetryable(): Promise<void> {
    let anyFailed = false;
    for (const state of Array.from(this.retryable)) {
      if (state.cleanup !== null) { anyFailed = true; continue; }
      try {
        await this.cleanup(state);
      } catch {
        anyFailed = true;
      }
    }
    // One bounded timer for the whole queue. A round that left any grant still
    // queued arms the next round with capped backoff; the queue never idles
    // with a live grant unserviced and never busy-loops.
    if (anyFailed && this.retryable.size > 0) {
      this.retryAttempt++;
      this.scheduleRetry();
    } else if (this.retryable.size === 0) {
      this.retryAttempt = 0;
    }
  }

  private async recover(): Promise<void> {
    if (this.recovery === null) {
      // A recover port failure rejects every waiter until a later call retries;
      // recovery must succeed before anything is served from the table.
      this.recovery = this.restore().catch((error: unknown) => {
        this.recovery = null;
        throw error;
      });
    }
    await this.recovery;
  }

  private async restore(): Promise<void> {
    const records = await this.ports.recover();
    for (const record of records) {
      const state = new GrantState(record);
      if (this.records.has(record.id)) {
        // A duplicate recovered identity shares the original's grants/<id>
        // data. Revoking or deleting it would destroy the still-valid
        // original; the duplicate is only dropped, never served or renewed.
        continue;
      }
      this.records.set(record.id, state);
      if (!this.validRecord(record) || !this.live(record)) await this.keepCleanupFailure(state);
      else this.arm(state);
    }
  }

  /** A single record's cleanup failure never fails recovery or skips the rest. */
  private async keepCleanupFailure(state: GrantState): Promise<void> {
    try {
      await this.cleanup(state);
    } catch {
      this.enqueueRetry(state);
    }
  }

  private validateArtifacts(files: readonly ReceiverArtifact[]): readonly ReceiverArtifactDescriptor[] {
    if (files.length === 0 || files.length > 64) throw new Error('output_limit');
    let total = 0;
    const paths = new Set<string>();
    const ids = new Set<string>();
    const descriptors: ReceiverArtifactDescriptor[] = [];
    for (const file of files) {
      const descriptor = file.descriptor;
      total += file.bytes.length;
      if (total > MAX_OUTPUT_BYTES || file.path !== descriptor.path || !validateRelativePath(file.path) ||
          descriptor.id.length < 1 || descriptor.id.length > 64 || /[^\x21-\x7e]/.test(descriptor.id) ||
          ids.has(descriptor.id) || paths.has(file.path) ||
          !/^[a-z][a-z0-9-]{0,47}$/.test(descriptor.type) || descriptor.size !== file.bytes.length ||
          !/^[0-9a-f]{64}$/.test(descriptor.sha256) || this.sha256(file.bytes) !== descriptor.sha256 ||
          !['arm64-v8a', 'x86_64', 'none'].includes(descriptor.abi) ||
          !['none', 'vm', 'source-interpreter', 'native-shared-object'].includes(descriptor.runMode)) throw new Error('payload_integrity');
      for (const path of paths) if (path.startsWith(`${file.path}/`) || file.path.startsWith(`${path}/`)) throw new Error('payload_integrity');
      paths.add(file.path);
      ids.add(descriptor.id);
      const copy: ReceiverArtifactDescriptor = { id: descriptor.id, path: descriptor.path, type: descriptor.type,
        size: descriptor.size, sha256: descriptor.sha256, abi: descriptor.abi, runMode: descriptor.runMode };
      descriptors.push(copy);
    }
    return descriptors;
  }

  private validRecord(record: ReceiverGrantRecord): boolean {
    return record.id.length > 0 && /^[a-z][a-z0-9+.-]*:\/\//.test(record.uri) &&
      Number.isSafeInteger(record.createdAtMs) && record.createdAtMs >= 0 &&
      Number.isSafeInteger(record.expiresAtMs) && record.expiresAtMs - record.createdAtMs === ARTIFACT_GRANT_TTL_MS &&
      Number.isSafeInteger(record.size) && record.size >= 0 && record.size <= MAX_OUTPUT_BYTES &&
      /^[0-9a-f]{64}$/.test(record.sha256) && record.files.length > 0 && record.files.length <= 64;
  }

  private now(): number {
    const now = this.clock.now();
    if (!Number.isSafeInteger(now) || now < 0) throw new Error('clock_unavailable');
    return now;
  }

  private live(record: ReceiverGrantRecord): boolean {
    const epoch = this.clock.epoch();
    const now = this.clock.now();
    return epoch !== null && record.epoch !== null && epoch === record.epoch &&
      Number.isSafeInteger(now) && now >= record.createdAtMs && now < record.expiresAtMs;
  }

  private arm(state: GrantState): void {
    if (state.cancelTimer !== null) state.cancelTimer();
    const remaining = Math.max(0, state.record.expiresAtMs - this.clock.now());
    state.cancelTimer = this.clock.schedule(remaining, () => {
      state.cancelTimer = null;
      if (!this.live(state.record)) {
        this.cleanup(state).catch(() => { this.enqueueRetry(state); });
      } else this.arm(state);
    });
  }

  private async cleanup(state: GrantState): Promise<void> {
    if (state.cleanup !== null) return state.cleanup;
    if (state.cancelTimer !== null) { state.cancelTimer(); state.cancelTimer = null; }
    state.cleanup = this.clean(state);
    try { await state.cleanup; } finally { state.cleanup = null; }
  }

  private async clean(state: GrantState): Promise<void> {
    // Only a successful revocation latches state.revoked. A failed attempt
    // keeps the grant unservable and retries revocation; owned data is never
    // deleted before revocation has succeeded.
    try {
      if (!state.revoked) { await this.ports.revoke(state.record); state.revoked = true; }
    } catch (error) {
      this.enqueueRetry(state);
      throw error instanceof Error ? error : new Error('grant_revoke_failed');
    }
    try {
      if (!state.deleted) { await this.ports.deleteOwnedData(state.record); state.deleted = true; }
    } catch (error) {
      this.enqueueRetry(state);
      throw error instanceof Error ? error : new Error('grant_delete_failed');
    }
    this.dequeueRetry(state);
    if (this.records.get(state.record.id) === state) this.records.delete(state.record.id);
    if (state.cancelTimer !== null) { state.cancelTimer(); state.cancelTimer = null; }
  }

  /** Expired, revoked or failed cleanup never keeps serving the grant. */
  private enqueueRetry(state: GrantState): void {
    if (state.cancelTimer !== null) { state.cancelTimer(); state.cancelTimer = null; }
    if (this.records.get(state.record.id) === state) this.records.delete(state.record.id);
    if (this.retryable.has(state)) return;
    this.retryable.add(state);
    this.retryCleanup();
  }

  private dequeueRetry(state: GrantState): void {
    this.retryable.delete(state);
  }

  private scheduleRetry(): void {
    if (this.retryArm !== null || this.retryable.size === 0) return;
    const delay = Math.min(
      ReceiverPayloadGrants.RETRY_BASE_MS * Math.pow(2, this.retryAttempt),
      ReceiverPayloadGrants.RETRY_MAX_MS,
    );
    this.retryArm = this.clock.schedule(delay, () => {
      this.retryArm = null;
      this.sweepRetryable().catch(() => { /* still pending; swept again */ });
    });
  }

  private retryCleanup(): void {
    this.scheduleRetry();
  }
}
