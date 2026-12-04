# Cross-app toolchain source API

**Status: accepted hosted Core merge `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`; device, signing and release evidence remain separate.**

The [archived accepted merge receipt](../.trellis/tasks/archive/2026-12/12-03-cross-app-toolchains/research/accepted-merge-receipt.md) records the reviewed source, actual merge, hosted runs, source manifests and compiler evidence.

This guide describes Core source interfaces, not an accepted dependency pin, device execution, signing, or release approval.

## Contract authority and source receipts

The current authority is Next revision 1, **amendment 5**, commit `67b384e0be946af43796852ceb920f15ee0b5c42`. The exact contract objects under `.trellis/tasks/12-02-cross-app-toolchains/` are:

| Contract object | Git blob at the frozen Next commit |
| --- | --- |
| `design.md`, including section 6.3 | `40c81bc0e2da3c9339ecaab8c0069627d92c637a` |
| `implement.md`, A45/A46 and sections 9/10 | `cc147c9026accc8ce5632305d81b9c73c28178cc` |
| `research/amendment5-review-receipt.md` | `2a0be7a9317f6caf8ad8f40047a21e12ffec86a0` |

Amendments 1–4 remain in force, including the amendment-3 canonical vectors and amendment-4 opaque identifiers. Amendment 5 fixes the decoded Android lease package grammar and 3..223-byte limit; it changes no fields, object shapes, schema numbers, protocol versions or enum values. Contract adoption is not implementation acceptance.

### Reviewed receiver source

| Source receipt | Scope |
| --- | --- |
| `b8c1de9dd40f3c1bf68f251aae3ace90e34f89f5` | Reviewed shared OHOS receiver, including `ReceiverPreparationControl`, preparation deadlines/cancellation and cleanup ownership. |

### Other source and historical guide receipts

| Source receipt | Scope |
| --- | --- |
| `009fbc3c23860780f9383a4c994fa95b3334b6b8` | Historical receiver baseline used by the amendment-4 review; superseded by the reviewed receiver source above. |
| `080ba8b8494871396beab8b12f0721f74963bbea` | Previously committed snapshot/preparation lifecycle guide; documentation receipt, not a receiver implementation or green check. |
| `f3fc4a3` | Additive Dart toolchain barrel. |
| `6bd2bda` | Immutable Android editor-buffer snapshot input. |
| `0ee1433c33398ac20a8e130f0b26532d1e6fa672` | Optional Android `EditorPage` callback and host-owned UI boundary. |
| `8a83f4f229e46b1716c3eca0a392a0b7b17049d6` | Synchronous capture of writable selected-project editor buffers. |
| `0f2bc08` | Historical genuine ArkTS compilation wiring receipt; superseded by the accepted merge receipt below. |
| `e1a872f` | Existing source handoff receipt, not green acceptance. |
| `03fc46d09481cb5003e9447cc251a56507ab5046` | Shared capability-producer CLI using the production Dart codec. |

These source revisions identify contributions, not approved consumer pins. No source pin advances in this handoff. Synchronization requires the corresponding full immutable Core SHA supplied by root.

The Android driver protocol is `qfli-toolchain/1`. It is separate from the existing OHOS `qfli-interop/1` Want protocol.

## Dart entry points

`package:qfli_studio_core/interop/interop_toolchain.dart` is the public additive barrel. It exports capabilities, JSONL dispatch, catalog, commands, protocol, Android snapshot input/capture, and the `EditorPage` snapshot handler. Direct imports remain available:

| Package import | Public API |
| --- | --- |
| `interop/interop_toolchain.dart` | Toolchain modules plus snapshot input, capture helper, snapshot handler and run outcome. |
| `interop/interop_capabilities.dart` | `ToolchainCapabilities`, `ToolchainPlatformProfile`, `ToolchainActionDescriptor`, `ToolchainCommand`, `ToolchainCommandKind` |
| `interop/toolchain_catalog.dart` | `ToolchainProduct`, `ToolchainProducts` |
| `interop/toolchain_protocol.dart` | `ToolchainLease`, `ToolchainProtocolLimits`, typed events, artifact and preview descriptors, request envelope, protocol errors |
| `interop/interop_jsonl.dart` | `ToolchainJsonlDecoder`, `ToolchainDispatcher`, process/launcher ports, operation/result types, preview validator |
| `interop/toolchain_commands.dart` | Command snapshot, native-file inventory, registry and resolution types |
| `interop/interop_project_snapshot.dart` | `InteropProjectSnapshotInput`; also exported by the toolchain barrel. |
| `interop/interop_snapshot_capture.dart` | `captureInteropProjectSnapshot`; also exported by the toolchain barrel. |
| `interop/interop_snapshot_handler.dart` | `InteropSnapshotHandler`, `InteropRunOutcome`; also exported by the toolchain barrel. |
| `services/code_formatting.dart` | Product formatter request, operation, result and stop types; separate import. |

`services/studio_profile.dart` re-exports the code-formatting types. `lib/interop/src/` contains internal implementation details, not consumer entry points.

### Standalone Dart drivers

Accepted distribution commit `78ce55729e0c09fc64262703ebf6e666d54e9b84`
passed all three main workflows. Use this SHA for `CORE_REF`. The [distribution
receipt](../.trellis/tasks/archive/2026-12/12-04-pure-dart-toolchain/accepted-merge-receipt.md)
records the generated manifest digest, SDK identity and portable consumer run.

Use `package:qfli_toolchain/qfli_toolchain.dart` in a separate Dart process.
It exports `toolchain_protocol`, `interop_jsonl`, `interop_capabilities` and
`toolchain_catalog`. A driver can decode an incoming request with
`ToolchainRequestEnvelope.decode` and validate its semantics after acceptance.
The caller uses `ToolchainJsonlDecoder` to check the returning event sequence
and lease. Communicate across the process boundary using serialized bytes.
The package requires Dart `^3.11.5` and declares `crypto: ^3.0.6`.

The barrel also exports `StrictJsonNull`. A driver checking a closed options
object can use `toolchainJsonObject` to require its keys, then test each value
with `is StrictJsonNull`. A missing member yields Dart `null`. In Note direct
preview, `frontConfigPath`, `frontHost`, `frontPort`, `frontHealthPath` and
`frontToken` must each contain explicit JSON null. `toolchainJsonInteger`
retains the lexical integer check. Generic argv validation is available through
`ToolchainRequestEnvelope.validateSemantics`.

On a GitHub-hosted runner, check out Core at the full accepted **distribution**
SHA and run the exporter from that checkout. Use an empty package directory
beside the driver. The following example assumes `driver/` is the consumer
package root and `qfli_toolchain/` is its sibling.

```sh
python3 -B "$CORE_ROOT/tool/interop/sync_dart_toolchain.py" --sync \
  --core-root "$CORE_ROOT" --core-ref "$CORE_REF" \
  --package-root "$DRIVER_PARENT/qfli_toolchain"
python3 -B "$CORE_ROOT/tool/interop/sync_dart_toolchain.py" --check \
  --core-root "$CORE_ROOT" --core-ref "$CORE_REF" \
  --package-root "$DRIVER_PARENT/qfli_toolchain"
```

Declare a normal dependency in `driver/pubspec.yaml` and run pub from `driver/`.

```yaml
dependencies:
  qfli_toolchain:
    path: ../qfli_toolchain
```

`CORE-DART-SOURCE-MANIFEST.json` identifies the selected commit, exporter blob,
seven committed Dart files, generated pubspec and barrel. Each file has a
length and SHA-256. `CORE-DART-SOURCE.sha256` contains the manifest digest
followed by LF. Retain this digest with the Core and driver commits. Run
`--check` again after driver validation to detect changes to the package.

The `core-dart-toolchain-check` workflow exercises the standalone package on the
checked-out revision. The driver owner validates its actual process entry point,
response events and produced artifacts. An isolated renderer's private-frame
tests cover its renderer protocol. The accepted S3 commit `97cad7ed` identifies
the source of the seven copied files and predates the distribution tool.

## Capability codec and catalog

`ToolchainCapabilities.decode(List<int>)` validates the whole document before exposing a profile. The codec rejects malformed UTF-8, BOM, duplicate decoded keys, invalid surrogate pairs, NUL, fractional/exponent numbers, unknown fields and invalid cross-field values. It emits amendment-3 canonical UTF-8 and SHA-256, with a 16 KiB canonical-byte limit and no Unicode normalization. `canonicalUtf8` returns a defensive copy.

```dart
import 'package:qfli_studio_core/interop/interop_toolchain.dart';

final capabilities = ToolchainCapabilities.decode(capabilityBytes);
final ToolchainPlatformProfile android = capabilities.profile('android');
final ToolchainActionDescriptor? run = android.action('run');
```

`profile(String platform)` accepts `'android'` or `'ohos'` and throws `ArgumentError` for another selector. `action(String name)` returns the matching descriptor or `null` when absent. Both selectors use strings, not protocol action enums.

Android and OHOS profiles remain isolated. A declared action does not prove installation, signer trust, runtime readiness, or authorization to execute.

`ToolchainProducts` exposes `all`, `byId`, `byAndroidExtensionId`, and `byReceiverBundle`. Its eleven rows contain only `id`, `primaryLanguage`, `androidExtensionId`, and `ohosBundleName`. The catalog supplies no support flags, Ability names, labels, aliases, suffixes, or runnable fallback. It does not expand legacy `InteropTargets` routing.

### Amendment 4 decoded identifier rule

`ActionDescriptor.engine`, delivered artifact descriptor `id`, and installed asset `Archive.id` must be JSON strings whose **entire decoded value** matches `[\x21-\x7e]{1,64}`: 1–64 visible-ASCII characters, U+0021 through U+007E. Decode JSON escapes before counting. Empty values, spaces, controls (including a trailing LF or decoded NUL), DEL, non-ASCII characters and 65-character values are invalid. Do not trim, case-fold, normalize, or require an alphanumeric first character.

Slash, backslash, colon and quote are valid opaque identifier characters, not path, URI or shell syntax. Exact identity lookup and archive references are allowed. JSON `"/"`, `"\/"` and `"\u002f"` denote the same identity; `A` and `a`, or `/` and `%2F`, remain distinct. Preserve required uniqueness and SQL's currently advertised-engine membership checks. A lexically valid token does not authorize an engine. Use separately validated `path`, `assetPath` and `entry` values for filesystem work. All other named grammars, closed schemas and canonical escaping stay unchanged.

Core applies this rule at the Dart and OHOS engine validators, the Dart artifact decoder and the OHOS artifact-grant validator. Whole-value validation rejects a trailing line feed; the existing non-multiline ECMAScript engine matcher already enforces this. Core has **no installed asset `Archive.id` parser**; Next owns that manifest/reference boundary. The receiver's injected `readArchive` inventory port is not such a parser.

A45 requires decoded punctuation/escape equivalence, 64/65-character edges, whole-token control rejection, exact identity and unchanged path/schema/SQL membership checks in GitHub-hosted tests for each implemented boundary. Acceptance requires the immutable implementation revision and its passing hosted receipt. HTTP preview proof, preserved-binary acquisition and canonical ZIP/payload inventory proposals remain unadopted.

### Shared capability producer (hosted only)

[`tool/interop/canonicalize_capabilities.dart` at the producer source receipt](https://github.com/azurekiln2333/qflistudio-core/blob/03fc46d09481cb5003e9447cc251a56507ab5046/tool/interop/canonicalize_capabilities.dart) reads a capability input and calls the actual `ToolchainCapabilities.decode`, then reuses its `canonicalUtf8` and `sha256`. It does not implement a second canonicalizer or infer product support.

Run from the Core repository root in an already-prepared GitHub-hosted job. Both generation and check mode require runner-provided `GITHUB_ACTIONS=true` and `RUNNER_ENVIRONMENT=github-hosted`; the CLI checks these before argument parsing or filesystem access. Do not run locally or set these variables to bypass the guard.

```sh
# Generate the two packaging outputs on the hosted runner.
dart run tool/interop/canonicalize_capabilities.dart \
  --input "$CAPABILITIES_INPUT" \
  --output "$CANONICAL_OUTPUT" \
  --digest-output "$DIGEST_OUTPUT"

# Check exact bytes without creating or repairing outputs.
dart run tool/interop/canonicalize_capabilities.dart \
  --input "$CAPABILITIES_INPUT" \
  --output "$CANONICAL_OUTPUT" \
  --digest-output "$DIGEST_OUTPUT" --check
```

All three path options are required. `--output` receives the codec's exact canonical UTF-8 bytes **without a trailing LF**. `--digest-output` receives exactly **64 lowercase hexadecimal ASCII bytes**, also **without a trailing LF**. This digest is SHA-256 of those canonical bytes, not of the raw input. Unlike the receiver provenance file `CORE-SOURCE.sha256`, this digest file has no final LF.

Before any output is created or rewritten, the CLI preflights every input/output leaf and parent: the input must be an existing regular file, outputs must be absent or regular files, and existing parents must be directories. It rejects symlinks, special files, aliased paths (including existing hard links), and ancestor relationships among the three file paths. Complete schema validation and reads of both existing outputs also precede writes; generation creates missing output parents and writes only missing or changed outputs.

`--check` compares both files byte-for-byte. Missing files, changed whitespace, digest casing, or a final LF are drift. It returns `0` for an exact match and `1` for drift or an error, with diagnostics on stderr; it never creates directories, writes outputs, or repairs drift. The producer source receipt adds no green acceptance or consumer-pin approval.

## Lease and request boundary

`ToolchainLease` is an immutable value whose factory takes named arguments, with value equality, `hashCode`, and `toJson()`. Its fields are `packageName`, `longVersionCode`, `abi`, and `manifestSha256`. The version is a canonical positive decimal **string**, bounded to signed int64. ABI is `arm64-v8a` or `x86_64`; the digest is lowercase SHA-256.

Amendment 5 requires `packageName` to fullmatch `[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+` after JSON decoding, at 3..223 ASCII bytes. Escape spelling does not count toward the limit. Preserve case and decoded identity; no trimming, normalization, keyword restriction or per-segment limit. Malformed request leases fail structural validation before acceptance. A lexically valid name does not establish catalog membership or installed identity; Next checks those before launch. A different echoed first lease remains a Core correlation failure. OHOS bundles and the release record's separate 200-character limit are unchanged. A46 hosted acceptance is recorded for accepted merge `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524` in Core run `47254204593`, check job `144777262008`.

The lease describes installed-package identity. It does not authenticate the package, verify files, or grant access to a project snapshot. Next owns installed-state rechecks, executable paths, preparation, and lease cleanup.

`ToolchainRequestEnvelope.decode(bytes, compiledAbi: ...)` establishes structural protocol/session/lease correlation separately from capability parsing. Valid fractional/exponent tokens and escaped NUL in semantic fields survive syntax parsing. `validateSemantics(...)` reports invalid portable semantic fields as correlated errors. It is not complete driver admission: filesystem ownership, negotiated support, stdin policy, and closed action-specific options still require owner validation before side effects.

## Android editor-buffer snapshot input

Import `package:qfli_studio_core/interop/interop_project_snapshot.dart` directly. The `InteropProjectSnapshotInput` factory takes required named arguments `String projectRoot`, `String entry`, and `Map<String, List<int>> overlays`. It exposes the normalized `projectRoot`, `entry`, deeply copied immutable `overlays`, and `int overlayBytes`.

`projectRoot` must be an absolute POSIX path with valid Unicode scalars and no NUL. Normalization is lexical: it performs no disk access and proves no filesystem identity, readability, symlink confinement, or ownership. `entry` and overlay keys must be canonical relative file paths. Invalid input throws `FormatException`.

The factory enforces at most 33,554,432 overlay bytes, 4096 overlay files, 64 components per relative path including the filename, and 240 UTF-8 bytes per relative path. It preserves supplied bytes exactly, including encoding and line endings. An overlay replaces a disk file or adds an unsaved file. Empty overlays are valid, and the entry need not have an overlay.

This value does not itself collect open buffers, wire an editor callback, materialize files, or hold a project lease. `captureInteropProjectSnapshot` performs the editor-buffer capture described below. Next owns complete filesystem capture/verification, materialization, aggregate limits over overlays plus other project files, and retention through confirmed process/output cleanup. The driver's separate 4096 UTF-8-byte root limit applies to Next's staged directory, not this internal source-workspace root. This API adds no wire or capability keys and does not change the legacy OHOS 262,144-byte / 64-file payload limits.

### EditorPage Android snapshot callback

The committed [EditorPage callback source](https://github.com/azurekiln2333/qflistudio-core/blob/0ee1433c33398ac20a8e130f0b26532d1e6fa672/lib/editor/editor_page.dart) adds optional `androidSnapshotHandler: InteropSnapshotHandler?`. It is active only on Android and non-web builds. Other platforms ignore it. Without a configured handler, the existing legacy route remains unchanged, including refusal to run when selected-project buffers are dirty.

The [handler contract](https://github.com/azurekiln2333/qflistudio-core/blob/0ee1433c33398ac20a8e130f0b26532d1e6fa672/lib/interop/interop_snapshot_handler.dart) is:

```dart
typedef InteropSnapshotHandler = Future<InteropRunOutcome?> Function({
  required BuildContext context,
  required InteropProjectSnapshotInput snapshot,
  required String language,
});
```

The capture helper returns `InteropProjectSnapshotInput` and takes required named arguments `String projectRoot`, `String entry`, and `Iterable<OpenFile> openFiles`.

[`captureInteropProjectSnapshot`](https://github.com/azurekiln2333/qflistudio-core/blob/8a83f4f229e46b1716c3eca0a392a0b7b17049d6/lib/interop/interop_snapshot_capture.dart) is called synchronously before the handler is awaited. It includes every writable buffer owned by the selected project, including clean buffers; it excludes read-only historical tabs and buffers owned by other projects. It freezes selected text and encoding before encoding any buffer, then preserves each buffer's encoding in the captured bytes. Conflicting text or encoding at one normalized path throws `FormatException`. The entry may be absolute or relative to the project root and need not be open.

Capture uses normalized Android/POSIX paths. It performs no disk lookup or symlink check. It supplies overlays, not a complete or verified filesystem snapshot. Next owns filesystem checks, disk inputs, installed capabilities, materialization and native leases. This path does not change or expand the existing three-target `InteropTargets` entry-to-target map.

The callback future reports UI flow, not native process or cleanup state. A null result, callback exception, page disposal, or completion of the editor's running gesture does not confirm native termination or release snapshot/SDK leases. The host retains those resources until its process-tree, stream and cleanup fences complete. The Android callback path does not fall back to the legacy disk collector or local run route after null, error, or unavailable outcomes. The host must check `context.mounted` before using the context after an await.

## JSONL decoder

Construct `ToolchainJsonlDecoder` with `sessionId`, `lease`, and effective `limits`. Feed bytes incrementally with `add(...)`. Call `finish(processExitCode: ..., supervisorConfirmedStop: ...)` only after natural process completion.

The decoder checks strict UTF-8, LF-terminated bounded frames, matching session and lease, consecutive sequence numbers, first-and-unique `accepted`, closed payloads, and exactly one terminal with no trailing bytes. Effective limits cannot exceed:

- 65536 serialized bytes per frame, including LF (minimum 1024).
- 4096 UTF-8 bytes per text chunk.
- 1 MiB serialized transport and 8192 events.
- 128 KiB retained stdout, stderr, and diagnostic text combined.
- 64 artifacts and 32 MiB decoded artifact bytes.

On retained-text overflow, the decoder keeps a Unicode-boundary prefix, records truncation, and continues draining. Artifact descriptors are metadata; the owner must verify confined regular files, bytes, and hashes before import.

`artifactTypes` constrains delivered types. Trusted `programArtifactTypes` can classify additional negotiated **program outputs** for compile-result checks. The decoder rejects diagnostic, query-result, formatted-document, and HTML-document tokens as programs. This output classification does not authorize a later run from a prior artifact.

## Dispatcher and supervisor port

`ToolchainDispatcher.start(...)` returns `ToolchainOperation` synchronously. It registers session, generation, deadline, and cancellation state before asynchronous launch. The injected `ToolchainLauncher` receives `ToolchainLaunchContext` and returns a `Future<ToolchainProcess>`.

The process port provides `stdout`, `stderr`, `done` (`ToolchainProcessExit`), and `requestStop(ToolchainStopReason)`. **Both streams must buffer output from process creation until the dispatcher subscribes, including output produced before the launcher Future resolves. An unbuffered broadcast stream does not satisfy this API.** The supervisor adapter must register ownership and capture output at its `onRegistered` seam. It must return a late process handle after cancellation so the dispatcher can request stop and drain it.

Next owns the real process tree, environment, installed/project leases, and cleanup. Core does not kill a Future or infer cleanup from cancellation.

| Operation surface | Meaning |
| --- | --- |
| `onEvent` callback | Parsed events; terminal events are provisional. |
| `result` | Classified outcome with observed protocol/process data, or an early unconfirmed cancellation/timeout report. |
| `done` | Successful cleanup fence. The dispatcher lane remains occupied until cleanup is confirmed. |

Cancellation, timeout, and protocol failure have distinct statuses. A stop request is not confirmation. The acknowledgement grace can complete `result` with `confirmedStop == false` while `done` remains pending. A driver terminal alone does not prove process-tree cleanup.

## Preview metadata and binding validation

`ToolchainPreviewDescriptor` is parsed metadata, not proof that a listener exists or that a URL belongs to the current session. `healthOk` is not listener or URL-ownership evidence.

Preview delivery through `onEvent` requires the injected `validatePreviewBinding` callback:

- Without a validator, readiness is `unavailable`, the code is `toolchain_unavailable`, and stop is requested.
- A rejected binding gives `bindingMismatch` and requests protocol-failure stop.
- An accepted binding gives `ownerValidated`; only then can the preview event reach `onEvent`.

The owner must validate the active session, actual port, token/base path, and exact URL. Core does not open the URL or implement HTTP ownership proof. The unfrozen HTTP draft is not adopted.

## Command registry

`ToolchainCommandRegistry` resolves an already-tokenized argv vector against a complete set of Next-supplied snapshots. `replaceSnapshots`, `updateSnapshot`, and `removeSnapshot` publish snapshot changes. A snapshot includes the lease, canonical native-library directory, negotiated command map, and native-file inventory. Registry checks do not establish package trust.

`resolve(argv)` returns `builtin`, `external`, `unsupported`, `conflict`, or `invalidInvocation`. Builtins take precedence. Duplicate public names conflict; there is no first-match selection.

External resolution preserves exact argv, including public argv0, and returns a separate absolute `executablePath` with the same lease. The registry performs no shell parsing, expansion, process launch, or PATH mutation. Next supplies the environment adapter and rechecks the installed snapshot before execution.

## OHOS receiver source interface

The source entry point is `interop/ohos/receiver/v1/index.ets`. After synchronization, import its public surface from `interop/shared/core/index.ets`. The factory signature is `createInteropReceiverHost(ports: ReceiverPorts): InteropReceiverHost`; construction calls no ports.

| Host method | Return type |
| --- | --- |
| `onColdStart(want: ReceiverWantEnvelope)` | `Promise<ReceiverDecision>` |
| `onWarmWant(want: ReceiverWantEnvelope)` | `Promise<ReceiverDecision>` |
| `requestCancel(want: ReceiverWantEnvelope)` | `Promise<ReceiverDecision>` |
| `onReady()` | `Promise<void>` |
| `dispose()` | `Promise<void>` |
| `publishArtifactGrant(binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[])` | `Promise<ReceiverGrantRecord>` |
| `sweepGrants()` | `Promise<void>` |

`ReceiverWantEnvelope.parameters` is a `ReadonlyMap<string, ReceiverParameterValue>`, not a plain object or serialized JSON. Optional envelope fields are `uri`, `flags`, and `type`. Parameter values are string, number, boolean, null, or a readonly array of those scalars.

The adapter must pass the actual OS Want fields `ohos.aafwk.param.callerBundleName`, `ohos.aafwk.param.callerUid`, and `ohos.aafwk.param.callerToken`. `normalizeSystemCaller` normalizes these values but establishes no OS provenance. The host accepts the exact Studio bundle `com.azurekiln.qflistudio` and authenticates cold, warm, and cancel entry points before state inspection/mutation, clock or capability reads, replies, or URI/grant operations. Caller-supplied lookalike fields are not authority.

### Receiver string enums

These are the exported source members and their exact string values. Do not substitute Dart enum names, camel-case spellings for underscored wire values, or guessed aliases.

| Export | Members and string values |
| --- | --- |
| `ReceiverAction` | `compile = 'compile'`, `run = 'run'`, `analyze = 'analyze'`, `validate = 'validate'`, `format = 'format'`, `query = 'query'`, `preview = 'preview'` |
| `StdinPolicy` | `requestOnly = 'request-only'`, `requestPreferredProjectInputFileFallback = 'request-preferred-project-input-file-fallback'`, `projectInputFile = 'project-input-file'`, `none = 'none'` |
| `ReceiverAnalysisLevel` | `syntax = 'syntax'`, `semantic = 'semantic'` |
| `ReceiverPurpose` | `probe = 'probe'`, `capabilities = 'capabilities'`, `execute = 'execute'`, `cancel = 'cancel'` |
| `ReceiverStatus` | `completed = 'completed'`, `failed = 'failed'`, `timedOut = 'timed_out'`, `cancelled = 'cancelled'`, `transportFailed = 'transport_failed'` |
| `ReceiverReason` | `completed = 'completed'`, `programExit = 'program_exit'`, `timeout = 'timeout'`, `cancelled = 'cancelled'`, `close = 'close'`, `receiverError = 'receiver_error'`, `stopUnconfirmed = 'stop_unconfirmed'`, `transportLost = 'transport_lost'`, `busy = 'busy'` |
| `ReceiverStopReason` | `completed = 'completed'`, `cancel = 'cancel'`, `timeout = 'timeout'`, `dispose = 'dispose'`, `receiverError = 'receiver_error'`, `close = 'close'` |
| `ReceiverRuntimeReason` | `completed = 'completed'`, `programExit = 'program_exit'`, `close = 'close'`, `receiverError = 'receiver_error'` |
| `ReceiverArchiveKind` | `regular = 'regular'`, `directory = 'directory'`, `symlink = 'symlink'`, `other = 'other'` |
| `ReceiverInputFallback` | `stagedProjectInputFile = 'staged-project-input-file'`, `eof = 'eof'` |
| `ReceiverInputOverlay` | `explicitStdin = 'explicit-stdin'`, `none = 'none'` |
| `ReceiverArtifactAbi` | `arm64 = 'arm64-v8a'`, `x64 = 'x86_64'`, `none = 'none'` |
| `ReceiverArtifactRunMode` | `none = 'none'`, `vm = 'vm'`, `sourceInterpreter = 'source-interpreter'`, `nativeSharedObject = 'native-shared-object'` |
| `ReceiverDecision` | `ignored = 'ignored'`, `badRequest = 'bad_request'`, `queued = 'queued'`, `started = 'started'`, `busy = 'busy'`, `cancelRequested = 'cancel_requested'`, `replied = 'replied'`, `disposed = 'disposed'` |

### Injected ports and cleanup

`ReceiverPorts` requires every field below. These are adapter responsibilities, not implemented OS services:

| Port field | Exact type / signature |
| --- | --- |
| `receiverBundle` | `string` |
| `studioBridgeAction` | `string`; fixed reviewed Studio action, never selected by the Want. |
| `clock` | `ReceiverClock` |
| `sha256` | `(bytes: Uint8Array) => string` |
| `readOwnIdentity` | `(control?: ReceiverPreparationControl) => Promise<ReceiverIdentity>`; control is optional for handshake/rejection/final reads. |
| `readCapabilities` | `() => string` |
| `hasInputReadGrant` | `(flags: number) => boolean` |
| `createStage` | `(binding: ReceiverRuntimeBinding, control: ReceiverPreparationControl) => Promise<ReceiverProjectStage>`; control is mandatory. |
| `startRuntime` | `(request: ReceiverRequest, context: ReceiverExecutionContext) => ReceiverRuntimeHandle` |
| `replyToStudio` | `(reply: ReceiverReply) => Promise<void>`; fixed Studio destination/action. |
| `grants` | `ReceiverGrantPorts` |

`ReceiverPreparationControl` is exported from the public `index.ets` alongside these ports. The host creates one control per admitted session and shares it with preparation identity lookup, `createStage`, `readArchive`, `materialize`, and `prepareInput`:

```ts
interface ReceiverPreparationControl {
  readonly deadlineMs: number;
  readonly stopReason: () => ReceiverStopReason | null;
  readonly onStop: (listener: (reason: ReceiverStopReason) => void) => () => void;
}
```

`deadlineMs` is the original absolute monotonic session deadline (`receivedAt + timeoutMs`); readiness waiting and all preparation consume that same budget. `stopReason()` returns the first latched reason or `null` and checks the deadline even if its timer callback is delayed. `onStop(listener)` also refreshes the deadline before subscribing. It delivers the first latched reason once; a listener added after stop is called immediately. Listener exceptions do not block other listeners. The returned unsubscribe function is idempotent.

`readOwnIdentity(control?: ReceiverPreparationControl)` accepts the control optionally because handshake, rejection, and final-reply identity reads do not belong to session preparation. Every identity lookup must be bounded, including calls without a control. When supplied, the adapter honors the stop and settles only after its lookup I/O quiesces. `createStage(binding: ReceiverRuntimeBinding, control: ReceiverPreparationControl)` always receives the session control. On cancellation or failure before returning a stage, it must quiesce I/O and clean partial allocations before rejecting, or return the owned stage so the host can release it. It must not abandon partial stage state.

Every stage-preparation Promise settles only after its actual I/O has quiesced, including on cancellation. Adapters must not race the stop signal against still-active I/O. The host latches and notifies stop immediately, then waits for preparation to settle before cleanup. Once an owned stage is available, `release(): Promise<boolean>` runs without a cancellation control, is idempotent, and settles only after actual cleanup. If preparation or release remains unconfirmed, the host retains the receiver's busy slot; a stop request or timeout alone never frees it for another session.

`ReceiverIdentity` contains `bundle: string`, `uid: number`, `token: number`, and `version: string`; the adapter reads its own real identity/version. `ReceiverRuntimeBinding` adds that receiver identity to caller identity, expected receiver bundle, session ID, session token, and generation. Receiver identity and session token serve different roles.

`ReceiverClock` provides `now: () => number`, `epoch: () => string | null`, and `schedule: (delayMs: number, callback: () => void) => () => void`. Scheduling is asynchronous; its returned function cancels the callback. The adapter supplies monotonic time and a recoverable epoch.

`ReceiverProjectStage` supplies `binding`, `projectRoot`, `fresh`, and these functions:

- `readArchive(uri: string, flags: number, control: ReceiverPreparationControl): Promise<readonly ReceiverArchiveEntry[]>` copies the read-granted URI into the owned stage and returns bounded inventory/bytes without extraction or following links. Its Promise settles only after I/O quiesces, including on stop.
- `materialize(files: readonly ReceiverFile[], control: ReceiverPreparationControl): Promise<void>` writes the validated files and settles only after writes quiesce.
- `prepareInput(input: ReceiverFiniteInput, control: ReceiverPreparationControl): Promise<void>` prepares finite input, never uses inherited/global stdin, and settles only after I/O quiesces.
- `release(): Promise<boolean>` has no control argument. It idempotently releases the input grant, finite input, and complete owned stage after active preparation I/O has quiesced.

`ReceiverFiniteInput` contains `stdinPresent`, `bytes`, optional `policy`, `fallback`, `overlay`, and `eof`. The host sets `eof` to `true` and never synthesizes an omitted stdin policy.

`startRuntime` returns its handle **synchronously, before native asynchronous start**. `ReceiverExecutionContext` carries the runtime binding, project root, finite input, deadline, `previewReady: () => void`, and `publishArtifacts: (files: readonly ReceiverArtifact[]) => Promise<ReceiverGrantRecord>`. Artifact publication is accepted only after `startRuntime` has returned that synchronous handle; a call made inside `startRuntime` rejects, so adapters publish from a later continuation. `ReceiverRuntimeHandle.completion` is `Promise<ReceiverRuntimeOutcome>`; its outcome contains `exitCode`, `reason`, `text`, and `outputTruncated`. `stopAndRelease(reason: ReceiverStopReason)` separately returns `Promise<ReceiverStopOutcome>` with `runtimeStopped` and `resourcesReleased`. Only both flags plus successful stage release establish `confirmedStop`. Runtime completion, preview-ready, focus, and pause are not cleanup confirmation; preview-ready, focus, and pause do not complete a session.

`ReceiverGrantPorts` provides:

- `create(binding: ReceiverRuntimeBinding, files: readonly ReceiverArtifact[], createdAtMs: number, expiresAtMs: number): Promise<ReceiverGrantCreated>`; copy into grant-owned storage, never retain the execution stage/runtime.
- `persist(record: ReceiverGrantRecord): Promise<void>`.
- `recover(): Promise<readonly ReceiverGrantRecord[]>`.
- `revoke(record: ReceiverGrantRecord): Promise<void>`.
- `deleteOwnedData(record: ReceiverGrantRecord): Promise<void>`.

`ARTIFACT_GRANT_TTL_MS` is exactly `900000`. Grants expire without renewal and fail closed when the epoch cannot be recovered. Retained output is separate from runtime/input resources and must not delay stop confirmation. Platform identity injection, real grant bits, URI access, and actual cleanup remain adapter/runtime evidence gates, not unresolved source enum definitions.

## Source generation and synchronization

These commands describe hosted workflow operations; do not run them in a local editing checkout. Set `CORE_REF` to the full reviewed immutable Core commit SHA supplied by root. An explicit `--core-ref` accepts exactly 40 lowercase hexadecimal characters, not a branch, tag, or short prefix. The tool reads committed Git blobs from that revision, not mutable worktree files. A source receipt authorizes identifying those bytes; it does not advance a consumer dependency pin.

```sh
python3 "$CORE_ROOT/tool/interop/sync_ohos_receiver.py" --sync \
  --core-root "$CORE_ROOT" --core-ref "$CORE_REF" \
  --consumer-root "$CONSUMER_ROOT"

python3 "$CORE_ROOT/tool/interop/sync_ohos_receiver.py" --check \
  --core-root "$CORE_ROOT" --core-ref "$CORE_REF" \
  --consumer-root "$CONSUMER_ROOT"

python3 "$CORE_ROOT/tool/interop/generate_catalog.py" --check \
  --core-root "$CORE_ROOT"
```

Only regular Git source blobs under `interop/ohos/receiver/v1/` are copied into the consumer's `interop/shared/core/`. Provenance metadata lives in that destination:

- `CORE-SOURCE-MANIFEST.json` contains `schema: 1`, full `sourceRevision`, `sourcePath: "interop/ohos/receiver/v1"`, and `files` sorted by source-relative POSIX path. Each file record has exactly `path`, byte `length`, and lowercase `sha256`.
- Manifest bytes are deterministic UTF-8 JSON with sorted object keys, compact separators, and no timestamp. The file list excludes both provenance files.
- `CORE-SOURCE.sha256` contains the lowercase SHA-256 of the exact manifest bytes, followed by LF; it is not a digest of a reserialized manifest or the receiver tree alone.

Check mode reports missing, modified, and unexpected files without repair. Sync refuses unexpected destination files rather than deleting them. Destination symlinks and nonregular source entries are rejected. Root records the full Core revision, consumer revision, manifest digest, and hosted run/job receipts separately from device and release acceptance.

Catalog check compares `lib/interop/src/toolchain_products.g.dart` and `interop/catalog/toolchain-products.generated.json` with the single input `interop/catalog/toolchain-products.json`. These exports contain identity data, not runtime support.

## Product formatter hook

`StudioProfile.codeFormatter` is optional. `ProductCodeFormatter.supportsFile(path)` checks applicability; `start(CodeFormatRequest)` returns an operation handle synchronously. The request carries the captured unsaved `CodeDocumentSnapshot`, normalized project path, and timeout. Providers format that captured text rather than rereading stale disk contents.

`CodeFormatOperation.result`, `cancel()`, and `done` are separate. Success returns a complete document, never truncated success. Only successful `done` confirms cleanup; editor application uses staleness and document-identity guards.

`ToolsGrid.commonToolOverrides` can replace the existing JSON slot using `CommonToolIds.json`, preserving its persisted identity. Unknown slots, contradictory IDs, and duplicate overridden product entries fail rather than creating a second JSON card.

## Acceptance boundary

The accepted hosted receipt covers the whole Core and consumer gates at merge `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`; platform execution and release evidence remain separate:

| Evidence | Recorded state | Scope |
| --- | --- | --- |
| Node behavior `interop-contract` | **SUCCESS** at accepted merge `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`, run `47254204593`, job `144777261819` (28 generation/sync + 152 receiver tests). | Hosted generation/provenance checks and production receiver behavior executed through the Node/TypeScript harness. |
| Genuine SDK `interop-arkts` | **SUCCESS** at accepted merge `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`, run `47254204593`, job `144777261962`. | `tool/interop/compile_receiver_arkts.sh` compiled the staged production `.ets` sources with tools `26.0.0.821`, SDK `26.0.0.105` / API 26 and Node `v24.14.1`; unsigned fixture HAP SHA-256 `50d4e511ee9823d731327ab1c30a9e5ed87b6e8e779103ee82ea08af84575231`. |
| Whole Core and consumers | **Accepted hosted merge green.** Core run `47254204593` was 9/9 success; consumer run `47254204633` was 2/2 success. | Merge SHA verification was completed for the Core contract, ArkTS and both consumer checkouts. This does not authorize a dependency-pin advance or device/release acceptance. |
| Platform execution and release | Separate evidence required. | Actual caller/receiver identity, URI grants, runtime/input cleanup, preview ownership, device execution, signing, packaging, and release promotion. |

Source receipts identify interfaces and bytes. Hosted job receipts prove only their named check at their recorded revision. An accepted merge/pin, device acceptance, and release approval remain separate decisions.
