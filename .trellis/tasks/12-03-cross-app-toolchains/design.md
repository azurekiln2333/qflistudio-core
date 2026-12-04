# Design: shared cross-app toolchain contracts

Current authority: Next amendment 5 `67b384e0be946af43796852ceb920f15ee0b5c42`,
design blob `40c81bc0e2da3c9339ecaab8c0069627d92c637a`. Android lease package
names require the complete decoded ASCII dotted segment grammar and 3..223 bytes.
Amendment-4 opaque IDs, the amendment-3 foundation and canonical vectors below
remain in force; no schema or protocol changes.

Status: reviewed implementation design. Frozen Next contract:
`2ceb001003b4185b01544242116bb7fb0d07e1e4`, design blob
`8117175f49c174d190b340e29d4851a4bc8dba34`. Core read the exact design,
implementation plan, amendment-3 receipt and canonical vectors. Integrated
rollout/timeline baseline: `f1e3b5d1fe508cd4210ae87ea49ea4d5c5140517`.
Adds no wire value, capability fact or device claim.

## 1. Ownership boundary

| Owner | Responsibility |
| --- | --- |
| Core | Capability codec, eleven-product identity catalog, Android JSONL caller, immutable editor-buffer capture/input/callback, shared OHOS receiver over injected ports, JSON formatter hook and tool slot, sync/provenance, hosted Dart and ArkTS tests. |
| Next | Discovery, installed snapshot and lease, filesystem snapshot materialization/verification/cleanup, Android supervision, Want/channel adapter, caller mailbox/deadline. |
| Language | Runtime adapter, packaging, capability inputs, real Ability/manifest. |
| Release | Signing and promotion. |

Untouched: `lib/services/process_supervisor.dart`, `lib/harness/**`, `lib/git/**`,
`lib/editor/terminal_pane.dart`. Core captures encoded editor overlays before any
asynchronous handoff; Next owns the complete disk snapshot and its cleanup lease.

## 2. Chunk map

| Chunk | Deliverable | Gate |
| --- | --- | --- |
| p2 | strict JSON parser, `interop_capabilities.dart`, `toolchain_catalog.dart`, catalog JSON | Dart vectors |
| p3 | `interop/ohos/receiver/v1/**`, injected-port host | hosted ArkTS harness |
| p4 | `code_formatting.dart`, `StudioProfile.codeFormatter`, editor lane, `ToolsGrid` overrides | Core Flutter tests |
| p5 | `interop_jsonl.dart`, `toolchain_protocol.dart`, cancellable dispatch | Dart vectors |
| p7 | `toolchain_commands.dart`, pure builtin-first command registry | Dart registry tests |
| p8 | catalog/receiver generators, provenance manifest, root-owned workflow wiring | generator drift checks |

## 3. Capability codec (p2)

`ToolchainCapabilities.decode(List<int>)`: strict UTF-8, duplicate-key-preserving
parse, closed-schema and cross-field validation, canonical serialization, 16 KiB
canonical check, digest over those bytes.

Rejected wholesale before any value is exposed: float or exponent integers, NUL,
unpaired surrogates, unknown keys or enum values, wrong casing, invalid
type/engine tokens, noncanonical suffixes, duplicate actions/commands, and any
platform set other than `android` plus `ohos`. No partial profile is returned.

Amendment 3 fixes recursive escaping, scalar-value key order and four normative
byte/digest vectors (fixture blob `e08296014837f5095f462db3e62af126d8a6bb85`).
Require a nonempty unique statement/script `queryModes` list for query and
forbid it elsewhere. `profile(name)` returns one immutable profile. Descriptors
infer no `stdinPolicy` or support. Keep request syntax parsing independent from
capability rejection: semantic fractional/exponent tokens and escaped NUL can
reach correlated request validation. p2 owns the reusable internal parser and
communicates its typed lexical-number API to p5 before caller integration.

## 4. Catalog (p2)

One input, `interop/catalog/toolchain-products.json`: `id`, `primaryLanguage`,
`androidExtensionId`, `ohosBundleName` for the eleven frozen identity rows.

Identity only: no support boolean, no inferred ability name or suffix, no
first-match alias resolution, and duplicate `id`/extension/bundle fails
generation. `generate_catalog.py` emits deterministic Dart and a JSON export for
ArkTS/query consumers.

`ToolchainProducts.all/byId/byAndroidExtensionId/byReceiverBundle` is new. `InteropTargets`
keeps three entries, its constructor, `forLanguage`, `forEntryFile` (including
`main.go` returning null), `installHint`, and `all`. Ten identities never enlarge
`InteropTargets.all` or `InteropRunner.supports`.

## 5. Android JSONL (p5)

`ToolchainLease.packageName` fullmatches
`[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+` after JSON decoding,
with 3..223 ASCII bytes. Preserve exact case and decoded identity; do not trim,
normalize or infer catalog membership. Request syntax validation precedes
acceptance; a different first accepted lease remains a correlation failure.
Next owns allowlist and installed-package identity checks. This grammar does
not alter OHOS bundle fields or the release record's separate 200-character limit.

`ToolchainJsonlDecoder(sessionId, lease, limits)` takes byte chunks and returns
typed events: bounded framing before allocation, strict UTF-8 with multibyte
carry, closed envelope and event payloads, `accepted` first with matching lease,
`seq` from 1 by steps of 1, one terminal, nothing after it.
`finish(exitCode, supervisorConfirmedStop)` fails on missing terminal, exit
mismatch, unconfirmed stop, leftover bytes or trailing frames. Ceilings (1 MiB,
8192 events, 65536-byte frame, 4096-byte text chunk, 131072 retained bytes) are
enforced as crossed, never by truncating input.

`ToolchainDispatcher` registers session, generation and deadline before launch,
returns one cancellable result, and reports `cancelled`, `timedOut`,
`protocolFailed` distinctly. A local deadline reports `cancelRequested`; it never
fabricates a stop. `InteropEventKind` gains no new value.

### Command registry (p7)

`toolchain_commands.dart` consumes explicit argv and current trusted installed
lease inputs supplied by Next. Builtins win before external resolution. Register
only advertised PIE commands; two packages advertising the same external name
produce a conflict, never first-found precedence. Updates replace the previous
snapshot atomically so stale entries cannot survive package removal or version
changes. No shell evaluation, process launch, installed-package verification or
PATH alias creation belongs in this pure Core registry. Next confirmed this
ownership boundary on December 3, 2026; desktop agent discovery remains separate
under Next-owned `lib/harness/cli_tools`.

## 6. OHOS receiver host (p3)

Sole authority for pending/active execution. Modules under
`interop/ohos/receiver/v1/`: `types`, `identity`, `request_codec`,
`session_registry`, `payload_grants`, `event_writer`, `receiver_host`, `index`.
No OHOS SDK import in that tree.

`createInteropReceiverHost(ports)` exports `onColdStart`, `onWarmWant`, `onReady`,
`requestCancel`, `dispose`. `ReceiverWantEnvelope` is a read-only parameter map
plus URI and flags. `normalizeSystemCaller` is pure and authorizes nothing. The
host authenticates before its first mutation: failure means no pending item, no
busy transition, no URI access, no cancel transition, no callback.
One pending item per receiver, never replaced; a second request gets `busy`; wait
and grant copy consume the original deadline; generation and deadline are
rechecked after each await and before dispatch; a stale generation cannot finish
a newer session. Token match proves correlation only; `confirmedStop=true`
requires the adapter's stop-and-release result. Grants: fixed 900000 ms on
injected monotonic time, no renewal, fail-closed on an unrecoverable epoch,
revoke and delete owned data only, idempotent cleanup, retention never delays
stop. Terminal `resultJson` is exactly
`{status,exitCode,confirmedStop,reason,outputTruncated}`. Native booleans stay
booleans; `receiverVersion` is an adapter self-version read. Injection,
self-version and real grants remain platform gates, not blockers.

## 7. JSON product hooks (p4)

`ProductCodeFormatter.start(CodeFormatRequest) -> CodeFormatOperation` returns a
handle synchronously; `result`, `cancel()` and `done` stay separate and `done` is
the only cleanup fence. `CodeFormatRequest.document` reuses `CodeDocumentSnapshot`
with captured unsaved text, revision and normalized absolute path.
`StudioProfile.codeFormatter` is nullable and additive.

One private lane per page. Order: safety guards (`_leaving`, missing,
read-only, orphaned, composing) → applicability → existing synchronous
`CodeFormatter.format` when no provider applies → busy guard only for an
applicable provider. Fallback never waits on or clears the lane. One `try`/`catch`
covers normalization, `supportsFile` and `start`; an applicable failure never
falls back.

Apply needs mount, unchanged provider/ticket/generation, same `OpenFile`,
available owner, no composition, and identical revision and text, with no await
before the setter. Success applies through the existing whole-document setter
after `done`; equal normalized output adds no undo step. Cancellation latches on
tab change, removal, owner loss, revision/text change, composition, explicit
cancel, timeout and disposal. Initial budget 120 s. JSON's 2 Mi/4 Mi UTF-16
bounds belong to its adapter.

`ToolsGrid(commonToolOverrides)` resolves the common list before building
sections; `CommonToolIds.json = 'builtin:JSON 格式化'` keeps the persisted ID. A
known key replaces that slot in place; unknown key or contradictory ID throws
`ArgumentError`.

## 8. Sync, provenance, harness (p8)

`sync_ohos_receiver.py --sync|--check` treats `interop/ohos/receiver/v1/**` as the
only shared set, copies bytes into a consumer's `interop/shared/core/`, and writes
`CORE-SOURCE-MANIFEST.json` (sorted POSIX paths, lengths, SHA-256, canonical
bytes, no timestamps) plus `CORE-SOURCE.sha256`. `--check` fails on missing,
changed or unexpected files and never repairs. The harness runs production shared
modules on pinned Node/TypeScript with injected ports; root wires the job. A
transpile-only check or Dart test is not ArkTS behavior.

## 9. Compatibility and risks

Unchanged: `InteropTargets` members and results, `InteropStudio` identity,
`InteropRequest`/`InteropEvent`/`InteropEventSequencer` legacy fields,
`InteropTransport.probe/start`, `InteropLaunch`, existing legacy target
identities, and the experimental Java background transport. New receiver
requests authenticate the exact Studio caller bundle. New surfaces are
additive exports of `lib/interop/interop_toolchain.dart`; legacy `analyze` stays
probe-only.

| Risk | Handling |
| --- | --- |
| Runtimes disagree on JSON escapes | Execute amendment-3 normative bytes in both codec implementations. |
| `queryModes` leaks across actions | Reject the whole capability document under amendment 3. |
| Catalog row read as support | Separate identity API, no support flags. |
| Lane blocks ordinary formatting | Applicability and fallback precede admission; tested. |
| Hosted pass read as device proof | Evidence sections stay separate. |
