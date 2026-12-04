// Portable receiver contracts. Platform adapters supply OS provenance and real cleanup.
export type ReceiverParameterScalar = string | number | boolean | null;
export type ReceiverParameterValue = ReceiverParameterScalar | readonly ReceiverParameterScalar[];
export type ReceiverParameters = ReadonlyMap<string, ReceiverParameterValue>;
export type ReceiverOptions = ReadonlyMap<string, ReceiverParameterValue>;
export interface ReceiverWantEnvelope {
  readonly parameters: ReceiverParameters;
  readonly uri?: string;
  readonly flags?: number;
  readonly type?: string;
}
export interface SystemCaller {
  readonly bundle: string;
  readonly uid: number;
  readonly token: number;
}
export interface ReceiverIdentity extends SystemCaller {
  readonly version: string;
}
export interface ReceiverBinding {
  readonly caller: SystemCaller;
  readonly expectedReceiverBundle: string;
  readonly sessionId: string;
  readonly sessionToken: string;
  readonly generation: number;
}
export interface ReceiverRuntimeBinding extends ReceiverBinding {
  readonly receiver: ReceiverIdentity;
}
export interface ReceiverCorrelation extends ReceiverBinding {
  readonly legacy: boolean;
}
export enum ReceiverAction {
  compile = 'compile', run = 'run', analyze = 'analyze', validate = 'validate',
  format = 'format', query = 'query', preview = 'preview',
}
export enum StdinPolicy {
  requestOnly = 'request-only', requestPreferredProjectInputFileFallback = 'request-preferred-project-input-file-fallback',
  projectInputFile = 'project-input-file', none = 'none',
}
export enum ReceiverAnalysisLevel { syntax = 'syntax', semantic = 'semantic' }
export enum ReceiverPurpose { probe = 'probe', capabilities = 'capabilities', execute = 'execute', cancel = 'cancel' }
export interface ReceiverActionDescriptor {
  readonly action: ReceiverAction;
  readonly engine: string;
  readonly mode: string;
  readonly analysisLevel?: ReceiverAnalysisLevel;
  readonly languages: readonly string[];
  readonly inputs: readonly string[];
  readonly outputs: readonly string[];
  readonly stdinPolicy?: StdinPolicy;
  readonly acceptedExtensions?: readonly string[];
  readonly queryModes?: readonly string[];
  readonly commands?: readonly string[];
}
export interface ReceiverCapabilities {
  readonly canonicalJson: string;
  readonly digest: string;
  readonly language: string;
  readonly languages: readonly string[];
  readonly actions: readonly ReceiverActionDescriptor[];
}
export interface ReceiverFile {
  readonly path: string;
  readonly bytes: Uint8Array;
}
export interface ReceiverRequest extends ReceiverCorrelation {
  readonly purpose: ReceiverPurpose;
  readonly legacy: boolean;
  readonly language: string;
  readonly entry: string;
  readonly action: ReceiverAction;
  readonly timeoutMs: number;
  readonly stdinPresent: boolean;
  readonly stdinBytes: Uint8Array;
  readonly files: readonly ReceiverFile[];
  readonly argv: readonly string[];
  readonly options: ReceiverOptions;
  readonly payloadUri?: string;
  readonly flags: number;
}
export enum ReceiverStatus {
  completed = 'completed', failed = 'failed', timedOut = 'timed_out', cancelled = 'cancelled', transportFailed = 'transport_failed',
}
export enum ReceiverReason {
  completed = 'completed', programExit = 'program_exit', timeout = 'timeout', cancelled = 'cancelled', close = 'close',
  receiverError = 'receiver_error', stopUnconfirmed = 'stop_unconfirmed', transportLost = 'transport_lost', busy = 'busy',
}
export interface ReceiverResult {
  readonly status: ReceiverStatus;
  readonly exitCode: number;
  readonly confirmedStop: boolean;
  readonly reason: ReceiverReason;
  readonly outputTruncated: boolean;
}
export interface ReceiverTerminal extends ReceiverResult {
  readonly text: string;
  readonly code?: string;
}
export interface ReceiverReply {
  readonly parameters: ReadonlyMap<string, ReceiverParameterValue>;
}
export enum ReceiverStopReason {
  completed = 'completed', cancel = 'cancel', timeout = 'timeout', dispose = 'dispose', receiverError = 'receiver_error', close = 'close',
}
// One host-owned control is shared by every operation preparing an admitted session.
// stopReason also checks the monotonic deadline when a timer callback is delayed.
// onStop delivers the first latched reason once, immediately for late subscribers.
// Listener exceptions are isolated; the returned unsubscribe is idempotent.
export interface ReceiverPreparationControl {
  readonly deadlineMs: number;
  readonly stopReason: () => ReceiverStopReason | null;
  readonly onStop: (listener: (reason: ReceiverStopReason) => void) => () => void;
}
export enum ReceiverRuntimeReason {
  completed = 'completed', programExit = 'program_exit', close = 'close', receiverError = 'receiver_error',
}
export enum ReceiverArchiveKind { regular = 'regular', directory = 'directory', symlink = 'symlink', other = 'other' }
export enum ReceiverInputFallback { stagedProjectInputFile = 'staged-project-input-file', eof = 'eof' }
export enum ReceiverInputOverlay { explicitStdin = 'explicit-stdin', none = 'none' }
export interface ReceiverStopOutcome {
  readonly runtimeStopped: boolean;
  readonly resourcesReleased: boolean;
}
export interface ReceiverRuntimeOutcome {
  readonly exitCode: number;
  readonly reason: ReceiverRuntimeReason;
  readonly text: string;
  readonly outputTruncated: boolean;
}
export interface ReceiverRuntimeHandle {
  // Preview ready/focus/pause are internal; completion settles only on close/error/exit.
  readonly completion: Promise<ReceiverRuntimeOutcome>;
  readonly stopAndRelease: (reason: ReceiverStopReason) => Promise<ReceiverStopOutcome>;
}
export interface ReceiverArchiveEntry extends ReceiverFile {
  readonly kind: ReceiverArchiveKind;
}
export interface ReceiverFiniteInput {
  readonly stdinPresent: boolean;
  readonly bytes: Uint8Array;
  readonly policy?: StdinPolicy;
  readonly fallback: ReceiverInputFallback;
  readonly overlay: ReceiverInputOverlay;
  // The host always supplies true: all input is finite and ends at EOF.
  readonly eof: boolean;
}
export interface ReceiverProjectStage {
  readonly binding: ReceiverRuntimeBinding;
  readonly projectRoot: string;
  readonly fresh: boolean;
  // Copy the read-granted URI into this owned stage, then return bounded
  // inventory/bytes without extraction; never follow archive links.
  // Each preparation Promise settles only after its actual I/O has quiesced,
  // including on cancellation. Do not race a stop signal against active I/O.
  readonly readArchive: (uri: string, flags: number, control: ReceiverPreparationControl) => Promise<readonly ReceiverArchiveEntry[]>;
  readonly materialize: (files: readonly ReceiverFile[], control: ReceiverPreparationControl) => Promise<void>;
  // Never use inherited/global stdin. Overlay, if requested, stays in projectRoot.
  readonly prepareInput: (input: ReceiverFiniteInput, control: ReceiverPreparationControl) => Promise<void>;
  // Uncancelled cleanup: release the input grant, finite input and complete owned
  // stage. Idempotent; settle only after actual cleanup has completed.
  readonly release: () => Promise<boolean>;
}
export interface ReceiverExecutionContext {
  readonly binding: ReceiverRuntimeBinding;
  readonly projectRoot: string;
  readonly input: ReceiverFiniteInput;
  readonly deadlineMs: number;
  readonly previewReady: () => void;
  // Valid only after startRuntime returns its synchronous handle. Calls made
  // inside startRuntime reject; publish from a later continuation instead.
  readonly publishArtifacts: (files: readonly ReceiverArtifact[]) => Promise<ReceiverGrantRecord>;
}
export interface ReceiverClock {
  readonly now: () => number;
  readonly epoch: () => string | null;
  // Schedule asynchronously; the returned function cancels the callback.
  readonly schedule: (delayMs: number, callback: () => void) => () => void;
}
export interface ReceiverArtifactDescriptor {
  readonly id: string;
  readonly path: string;
  readonly type: string;
  readonly size: number;
  readonly sha256: string;
  readonly abi: ReceiverArtifactAbi;
  readonly runMode: ReceiverArtifactRunMode;
}
export enum ReceiverArtifactAbi { arm64 = 'arm64-v8a', x64 = 'x86_64', none = 'none' }
export enum ReceiverArtifactRunMode {
  none = 'none', vm = 'vm', sourceInterpreter = 'source-interpreter', nativeSharedObject = 'native-shared-object',
}
export interface ReceiverArtifact extends ReceiverFile {
  readonly descriptor: ReceiverArtifactDescriptor;
}
export interface ReceiverGrantRecord {
  readonly id: string;
  readonly binding: ReceiverRuntimeBinding;
  readonly uri: string;
  readonly size: number;
  readonly sha256: string;
  readonly files: readonly ReceiverArtifactDescriptor[];
  readonly createdAtMs: number;
  readonly expiresAtMs: number;
  readonly epoch: string | null;
}
export interface ReceiverGrantCreated {
  readonly id: string;
  readonly uri: string;
  readonly size: number;
  readonly sha256: string;
}
export interface ReceiverGrantPorts {
  // Copy into grant-owned storage; never retain the execution stage or runtime.
  readonly create: (binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[], createdAtMs: number,
    expiresAtMs: number) => Promise<ReceiverGrantCreated>;
  readonly persist: (record: ReceiverGrantRecord) => Promise<void>;
  readonly recover: () => Promise<readonly ReceiverGrantRecord[]>;
  readonly revoke: (record: ReceiverGrantRecord) => Promise<void>;
  readonly deleteOwnedData: (record: ReceiverGrantRecord) => Promise<void>;
}
export interface ReceiverPorts {
  readonly receiverBundle: string;
  // Fixed Studio action from the language's reviewed platform adapter, not a Want route.
  readonly studioBridgeAction: string;
  readonly clock: ReceiverClock;
  readonly sha256: (bytes: Uint8Array) => string;
  // Bounded platform metadata lookup, including handshake/rejection/final reads
  // without a control. With a control, honor stop and settle after I/O quiesces.
  readonly readOwnIdentity: (control?: ReceiverPreparationControl) => Promise<ReceiverIdentity>;
  readonly readCapabilities: () => string;
  // Adapter applies its pinned SDK's real read-grant bit, never a guessed flag.
  readonly hasInputReadGrant: (flags: number) => boolean;
  // Cancellation must quiesce I/O and clean partial allocations before rejection,
  // or return the owned stage so the host can release it. Never abandon a stage.
  readonly createStage: (binding: ReceiverRuntimeBinding, control: ReceiverPreparationControl) => Promise<ReceiverProjectStage>;
  // Must return the stop handle synchronously, before any native asynchronous start.
  // Artifact publication is accepted only after this call returns the handle.
  readonly startRuntime: (request: ReceiverRequest, context: ReceiverExecutionContext) => ReceiverRuntimeHandle;
  // Adapter uses a fixed Studio destination/action. No caller-selected destination argument.
  readonly replyToStudio: (reply: ReceiverReply) => Promise<void>;
  readonly grants: ReceiverGrantPorts;
}
export enum ReceiverDecision {
  ignored = 'ignored', badRequest = 'bad_request', queued = 'queued', started = 'started',
  busy = 'busy', cancelRequested = 'cancel_requested', replied = 'replied', disposed = 'disposed',
}
export interface InteropReceiverHost {
  readonly onColdStart: (want: ReceiverWantEnvelope) => Promise<ReceiverDecision>;
  readonly onWarmWant: (want: ReceiverWantEnvelope) => Promise<ReceiverDecision>;
  readonly requestCancel: (want: ReceiverWantEnvelope) => Promise<ReceiverDecision>;
  readonly onReady: () => Promise<void>;
  readonly dispose: () => Promise<void>;
  readonly publishArtifactGrant: (binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[]) => Promise<ReceiverGrantRecord>;
  readonly sweepGrants: () => Promise<void>;
}
