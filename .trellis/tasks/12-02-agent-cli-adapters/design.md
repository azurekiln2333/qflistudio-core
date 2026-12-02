# Agent CLI adapters design

## Boundary

This task adds structured CLI discovery and protocol-backed local sessions to shared Core, then exposes discovery through Core Settings. App keeps its existing SettingsStore, product profile and default-host registration. Opening the settings page must not start a host, PTY, mux or CLI.

Planning baseline: App 621876b35579eee122c60f5a4717857fa46bd882; Core 3145f0bb4ea04b1dbb11741fd6d4b339ce32a32b. The App lead owns the Core feature branch, commits and integration order.

Preserve the public harness types in lib/harness/harness_host.dart, exact identity and event contracts in lib/agent_ui/models, and existing local PTY/file behavior in lib/harness/local/local_harness_host.dart. Keep the existing Claude, Codex and Pi log readers for inventory where no protocol list method exists. The App companion Codex proxy is a Desktop-daemon byte tunnel and remains unchanged; local Codex uses a new app-server child over stdio.

Do not edit the shared timeline widgets, workbench Agent panes, composer model controls, session-list UI, backup block, or Herdr session-reference changes owned elsewhere.

## Discovery and settings

New discovery code lives in lib/harness/cli_tools, separate from host startup. Use these exact public types and methods:

```dart
enum CliToolId {
  herdr, codex, claude, pi, gemini, opencode, qwen, kimi,
  cursorAgent, copilot, git, gh, node,
}
enum CliDiscoveryStatus {
  checking, available, notFound, invalidOverride,
  versionUnavailable, probeFailed, unsupportedPlatform,
}
enum CliPathSource { system, manualOverride, legacyProviderConfig }
enum CliInvocationSupport { supported, unsupportedShellShim }

class CliToolSpec {
  const CliToolSpec({required this.id, required this.label,
    required this.executableNames, required this.versionArguments,
    this.desktopOnly = true});
  final CliToolId id;
  final String label;
  final List<String> executableNames;
  final List<String> versionArguments;
  final bool desktopOnly;
}

class CliToolResult {
  const CliToolResult({required this.id, required this.status,
    this.checkedAt, this.resolvedPath, this.version, this.pathSource,
    this.diagnosticCode});
  final CliToolId id;
  final CliDiscoveryStatus status;
  final DateTime? checkedAt;
  final String? resolvedPath;
  final String? version;
  final CliPathSource? pathSource;
  final String? diagnosticCode;
}

class CliToolInvocation {
  const CliToolInvocation({required this.id, required this.executable,
    required this.arguments, required this.workingDirectory,
    required this.environment, required this.runInShell,
    required this.support});
  final CliToolId id;
  final String executable; // freshly resolved on actual start
  final List<String> arguments; // fixed CLI/protocol arguments only
  final String workingDirectory;
  final Map<String, String> environment; // current merged runtime values
  final bool runInShell;
  final CliInvocationSupport support;
}

class CliToolSettingsSnapshot {
  const CliToolSettingsSnapshot({required this.overrides,
    required this.results});
  final Map<CliToolId, String> overrides;
  final Map<CliToolId, CliToolResult> results;
}

abstract interface class CliToolResolver {
  Future<CliToolResult> resolve(CliToolSpec tool, {String? overridePath});
  Future<CliToolInvocation> resolveInvocation(CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  });
}

abstract interface class CliToolStore {
  Future<CliToolSettingsSnapshot> load();
  Future<void> saveOverride(CliToolId id, String? path);
  Future<void> saveResult(CliToolResult result);
}

class CliToolController extends ChangeNotifier {
  CliToolController({required CliToolResolver resolver,
    required CliToolStore store});
  Future<void> load();
  Future<CliToolResult> redetect(CliToolId id);
  Future<void> redetectAll();
  Future<void> setOverride(CliToolId id, String path);
  Future<void> clearOverride(CliToolId id);
  CliToolResult? resultFor(CliToolId id);
  String? overrideFor(CliToolId id);
}
```

The catalog is one immutable 13-entry list in PRD order. Inject registry access, process start, storage path and file access so the resolver/store can be tested without the user's machine state. The controller exposes the cached result while a recheck is running and keeps override and detection writes separate.

Keep the canonical catalog in one file. Persist overrides and compact last-check results in app storage as qfli_cli_tools.json. Keep it separate from SettingsStore so its writes cannot race the existing whole-settings JSON queue. Override precedence for a built-in provider is: new CLI override, existing qfli_harness_providers.json executable, then system PATH. Preserve custom provider fields and do not rewrite their records.

On Windows, every redetection and every actual invocation resolves a fresh Machine and User Path/PATHEXT view from the registry using case-insensitive value lookup. Combine Machine then User PATH entries; expand percent variables with inherited and volatile per-logon values. If a registry read fails, use the inherited value for that field. Follow PATHEXT order and normal PATH precedence. Resolve manual paths first. Probe only fixed version arguments with bounded time and output.

The actual host must call resolveInvocation when it starts Herdr or a protocol adapter; a saved settings result is display cache and is never an executable launch binding. Pass the returned executable, fixed argument vector, working directory and merged environment to the supervised process factory. Session text and other user-supplied text always travel over the protocol's stdin stream, never as shell or process arguments. Direct binaries use runInShell false. A .cmd/.bat invocation is supported only when the fixed launch vector passes the tested Windows quoting helper; otherwise return unsupportedShellShim and do not attempt a protocol start. Never interpolate prompt or session text into cmd.exe.

Do not persist PATH/PATHEXT, command output, credentials, auth state, protocol events or transcripts. Discovery state describes path/version checks only; it does not imply authentication or protocol readiness.

CommandLineToolsPage displays all 13 rows with path, version, source and status visible. It offers Save override, Clear override, Recheck per row and Recheck all. Show saved values immediately, with checked time or a never-checked state. Keep the rows visible on unsupported platforms and spawn no probes there. Add one 命令行工具 route in the existing Editor Settings section; preserve category indexes and account/AI gates. The page receives the same Core controller instance and does not add another App SettingsStore.

## Protocol interface

New provider-neutral contracts live under lib/harness/protocol. p9 owns these declarations and the common supervised JSON-line transport. Adapter selection is by verified provider/launch definition, not merely by executable discovery.

```dart
enum ProtocolCapability {
  listSessions, createSession, resumeSession, sendPrompt,
  interrupt, respondToPermission,
}

class ProtocolCapabilities {
  const ProtocolCapabilities({required this.values,
    this.permissionKinds = const <String>{}});
  final Set<ProtocolCapability> values;
  final Set<String> permissionKinds;
  bool supports(ProtocolCapability value) => values.contains(value);
}

class ProtocolSessionRef {
  const ProtocolSessionRef({required this.providerId,
    required this.sessionId, required this.cwd, required this.title,
    required this.identity, this.updatedAt, this.sourceRef});
  final String providerId;
  final String sessionId; // exact opaque provider ID
  final String cwd;
  final String title;
  final AgentSessionIdentity identity;
  final DateTime? updatedAt;
  final String? sourceRef; // exact file path for a file-history entry
}

class ProtocolSessionPage {
  const ProtocolSessionPage({required this.sessions,
    this.nextCursor, this.hasMore = false});
  final List<ProtocolSessionRef> sessions;
  final String? nextCursor;
  final bool hasMore;
}

abstract interface class AgentProtocolAdapter {
  String get providerId;
  ProtocolCapabilities get capabilities;
  Future<ProtocolCapabilities> initialize();
  Future<ProtocolSessionPage> listSessions({required String cwd,
    String? cursor, int limit = 80});
  Future<ProtocolSession> openSession(ProtocolSessionRef session);
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session);
  Future<ProtocolSession> createSession({required String cwd,
    String? title, List<String> arguments = const <String>[]});
  Future<void> dispose();
}

abstract interface class ProtocolSession {
  AgentSessionIdentity get identity;
  ProtocolCapabilities get capabilities;
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  });
  Stream<ProtocolEvent> get events;
  Future<void> sendPrompt(String text);
  Future<void> interrupt();
  Future<void> respond(ProtocolPermissionDecision decision);
  Future<void> release(); // release this lease, not the shared runtime
}

class ProtocolPermissionDecision {
  const ProtocolPermissionDecision({required this.requestId,
    required this.decision, this.text});
  final String requestId; // stable UI ID resolved to the original typed wire ID
  final String decision; // exact advertised provider value
  final String? text;
}

class ProtocolPermissionRequest {
  const ProtocolPermissionRequest({required this.requestId,
    required this.kind, required this.displaySummary,
    required this.decisions});
  final String requestId; // stable UI ID, mapped to the typed wire ID locally
  final String kind;
  final String displaySummary;
  final List<String> decisions; // exact values accepted by this provider
}

class ProtocolQuestionRequest {
  const ProtocolQuestionRequest({required this.requestId,
    required this.prompt, required this.options});
  final String requestId; // same transport-scoped mapping used for permissions
  final String prompt;
  final List<String> options;
}

class ProtocolEvent {
  const ProtocolEvent({required this.conversationEvent,
    this.transcriptEvent, this.command, this.permissionRequest,
    this.questionRequest});
  final AgentConversationEvent conversationEvent; // stable ID, timestamps, status, tool and file-change stats
  final TranscriptEvent? transcriptEvent; // matching approval/question UI ID and advertised options
  final String? command; // provider-recorded command text, never an invocation input
  final ProtocolPermissionRequest? permissionRequest;
  final ProtocolQuestionRequest? questionRequest;
}

class ProtocolHistoryPage {
  const ProtocolHistoryPage({required this.events, this.beforeCursor,
    this.hasEarlier = false});
  final List<ProtocolEvent> events; // source order, oldest to newest
  final String? beforeCursor; // provider-owned exclusive cursor
  final bool hasEarlier;
}

enum RpcRequestIdKind { string, number }

class RpcRequestId {
  const RpcRequestId.string(String value)
    : kind = RpcRequestIdKind.string, value = value;
  const RpcRequestId.number(num value)
    : kind = RpcRequestIdKind.number, value = value;
  final RpcRequestIdKind kind;
  final Object value;
  Object toJsonValue() => value;
  String get correlationKey => '${kind.name}:$value';
}

abstract interface class RpcRequestIdMap {
  String register(RpcRequestId wireId); // returns collision-safe UI requestId
  RpcRequestId resolve(String uiRequestId); // returns original JSON type/value
  void remove(String uiRequestId);
}

abstract interface class ProtocolTransport {
  Stream<Object?> get messages; // decoded JSON values in source order
  Stream<String> get stderr;
  Future<int> get exitCode;
  Future<void> send(Object jsonValue);
  Future<Object?> request(String method, {Object? params});
  // Correlation keys retain both the JSON type and value, so numeric 1 and
  // string "1" never collide. Server request responses use RpcRequestIdMap.
  Future<void> close(); // closes only this app-owned child
}

abstract interface class ProtocolTransportFactory {
  Future<ProtocolTransport> start({required CliToolInvocation invocation});
}

abstract interface class AgentProtocolRegistry {
  AgentProtocolAdapter? adapterFor({required String providerId,
    required String executable});
}

enum ProtocolOpenMode { open, resume }

class ProtocolSessionKey {
  const ProtocolSessionKey({required this.providerId,
    required this.executable, required this.arguments,
    required this.cwd, required this.sessionId});
  final String providerId;
  final String executable;
  final List<String> arguments;
  final String cwd;
  final String sessionId;
}

abstract interface class ProtocolSessionPool {
  Future<ProtocolSession> acquire({required ProtocolSessionKey key,
    required AgentProtocolAdapter adapter, required ProtocolSessionRef session,
    required ProtocolOpenMode mode});
  Future<void> dispose(); // stops only app-owned transports
}
```

`ProtocolPermissionRequest` carries a stable UI request ID, kind, display summary and provider-advertised decision strings. p9 must expose one immutable typed representation in `protocol_event.dart`; never store a raw provider JSON map in an event. p9 also owns request correlation and line/record bounds in `protocol_transport.dart`.

Each stream event and history page carries the shared typed AgentConversationEvent projection and, when legacy controls need it, the matching TranscriptEvent. Preserve source event IDs, order and timestamps; retain actual AgentFileChange path/additions/deletions/diff, plan/tool status, command details, and approval/question request IDs and options. The two projections use the same event ID and timestamp, and TranscriptEvent.conversationEvent refers to the same typed content. Build both projections in one decoder per adapter. Do not infer missing counts or reorder by timestamp. Construct shared models only from allowlisted fields; never pass raw provider maps into their extension-preserving fromJson methods or extra fields.

History reads accept a limit from 1 through 200, defaulting to 80. Return a bounded page in original source order with an exclusive provider cursor. An unsupported history method returns an explicit capability error; it never reads transcript content from file inventory. Subscribe to live events before requesting history, then merge overlapping IDs as updates so initial replay neither duplicates records nor loses events emitted during the read. Bound the temporary replay buffer and report an explicit overflow error instead of silently dropping records.

Keep one RpcRequestIdMap per owned transport generation. Numeric 1 and string "1" map to distinct UI IDs and return their original JSON type/value in responses. A UI decision must also match the active session and advertised decision set. Remove completed entries and invalidate the map on transport close; an unknown, stale or cross-session UI ID sends no response. Preserve the mapping only in memory. Use the same mapping for permission and question requests.

Use the existing process supervisor for owned children. Drain stdout and stderr, bound JSON line size, correlate JSON-RPC requests, report startup/exit errors and make close idempotent. A pooled runtime key contains providerId, resolved executable, launch arguments, cwd and provider session ID. Share the runtime for that exact key and issue independent view leases. Releasing one lease cannot close another view or session. Host shutdown closes only app-owned children; it never kills a user-managed daemon.

Use a protocol list API when it exists. Only use existing file inventory when that provider protocol has no list operation. Once a protocol-backed row is opened or resumed, display history from ProtocolSession.readRecentHistory and live events from its event stream. A file inventory supplies only an exact session reference and metadata; it never substitutes transcript content for protocol history and never creates, resumes or messages a session. All prompt, interrupt, permission and resume operations go through the provider interface using that exact provider ID. An unsupported operation reports an explicit capability error and creates no replacement session. Keep the composer available when the adapter supports resuming that exact history row.

### Provider adapters

- Codex: start local codex app-server with JSON-RPC stdio against the pinned schema. Use supported thread/list pagination and exact-ID thread read/resume/turn operations. Do not use the companion proxy, project/list or projectId.
- Claude: use the exact saved session ID with supported stream-json input/output and stdio permission-prompt control. The public CLI reference documents stream-json input/output and the permission-prompt-tool flag; the exact stdio control_request/control_response schema and minimum supported version must be pinned to verified Agent SDK/CLI source fixtures before enabling the controls. Preserve wire request-ID types in the local correlation map. Use existing file inventory for listing only. If the installed CLI version or verified schema is unsupported, hide those controls and return an explicit unavailable capability; do not fabricate permission events.
- Pi (pA): use pi --mode rpc. RPC has no session-list method, so list from existing file inventory. Switch to the exact recorded sessionPath using switch_session; use documented RPC prompt/abort/events. Do not use the interactive /resume picker as a protocol.
- ACP: launch only a CLI whose ACP command is verified. Use JSON-RPC stdio and initialize capability negotiation. Gate session/list, load, resume, prompt, cancel and permission responses on advertised capabilities/methods. Preserve advertised auth owner and method; never store ACP credentials in CLI settings.

Each adapter allowlists fields while decoding. Show supplied reasoning summaries only. Codex encrypted_content and unknown private payloads never enter display text, caches, persistence, logs or transcript fallback. Never log full provider payloads. List/open/resume failures remain retryable for the same identity; they do not pick another file or create a new session.

## Local host seam (App lead)

Keep HarnessHost and HarnessSessionHandle unchanged. LocalHarnessHost offers protocol-backed discovery/open/resume before its existing PTY/file fallback, translates provider events to existing transcript capabilities and exact identities, and returns independent view leases where openView is used. Keep the PTY/file path for providers without a verified adapter. Once an adapter is selected, a failed protocol call reports against the requested session and permits retry; it does not switch to file transcript content or a different runtime. Resolve a fresh CliToolInvocation for every actual child start. Do not widen this seam into timeline UI or Herdr transport/session-reference code.

## Required failure behavior

| Condition | Result |
| --- | --- |
| Tool missing | Keep the row, show notFound, start no session. |
| Manual path invalid | Retain the entered override, show invalidOverride and do not silently fall back. |
| Version command fails | Preserve resolved path and report versionUnavailable or probeFailed. |
| Settings page opens | Render saved state; start no host, PTY, mux or CLI. |
| Protocol has no list method | Use only that provider's existing file inventory. |
| Protocol history is unavailable | Report an explicit capability error; use no file transcript substitute. |
| Shell shim launch is unsafe | Return unsupportedShellShim and start no child. |
| ACP capability is absent | Do not call its method or show its control. |
| Claude version/schema is unverified | Hide permission controls and report their capability as unavailable. |
| Permission ID is stale or unknown | Reject it without answering another request. |
| Open/resume fails | Show a retryable error for that exact session; create no replacement. |
| A view detaches | Release only its lease. |
| Provider emits encrypted or unknown private payload | Exclude it from user-visible projection, persistence and logs. |
