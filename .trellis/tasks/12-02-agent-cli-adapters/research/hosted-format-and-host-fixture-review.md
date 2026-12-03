# Research: Core hosted formatting and host fixture review

- Query: Verify the saved pending edits to local_harness_host.dart and protocol_transcript.dart match the hosted format patch; inspect the separately owned host fixture after its save.
- Scope: internal; bounded source, patch, log-text, and hash inspection only.
- Date: 2026-12-04

## Current acceptance — final hosted checks succeeded

This historical source review is superseded for acceptance by PR #4's accepted
head `5eccd0d732f06001e3b05a98b48d9a2e6a24e9e7` and merge
`81e0352b78feb4712e2bbef9d005fbdd0d9c8657`. GitHub API and hosted logs were
read on December 3, 2026 UTC (December 4 local):

| Stage | Workflow / run / attempt | Result |
| --- | --- | --- |
| Accepted PR head | `core-check` / `47220717313` / 1 | All seven jobs success; check job `144661909467` passed formatting, analysis and the complete suite. |
| Accepted PR head | `core-consumer-check` / `47220717286` / 1 | Both official and OHOS consumer jobs success. |
| Main merge | `core-check` / `47225247922` / 1 | All seven jobs success; check job `144677727065` passed formatting, analysis and the complete suite. |
| Main merge | `core-consumer-check` / `47225247911` / 1 | Both official and OHOS consumer jobs success. |

The final formatter-only commit `5eccd0d` applied the exact three-hunk hosted
patch from run `47208485110`, job `144619194410`, to
`test/harness/local/local_protocol_host_test.dart`. The accepted fixture blob
is `ab1784e73ede718934ad3a1014858ee43b32dcd4`, replacing the pre-format
`30bd7b3509843810ef554a791615c2479e2af7a4` retained in the historical stable
source review below. The legacy fixture remains
`ed1bb4945a97f0f2291116cf03b413a23151b7ed`; the two production formatting
blobs remain those in the historical hash table. GitHub content API confirms
all four blobs at the accepted head and merge.

Both accepted check jobs report 48 formatted files with zero changes, no
analyzer errors or warnings, 131 informational diagnostics, and JSON
`done.success=true`. PR logs checked out synthetic merge
`618c132a6fc80f8e349abbce19655715d86375cd`, while main logs checked out
`81e0352b78feb4712e2bbef9d005fbdd0d9c8657`.

Every earlier BLOCKED/follow-up state below is explicitly superseded. Historical
source-review PASS states remain evidence of their named snapshots, not a
substitute for the final hosted results. Full job IDs and artifact references
are in [validation.md](../validation.md). Raw formatter patches/logs remain
outside the durable documentation handoff and must not be committed. This
update changes documentation only; root owns completion, commits and recycling.

## Historical source-review findings

**PASS for the two production-file formatting edits and the final saved host fixtures.** The final stable test blobs listed below resolve the earlier intermediate blockers. No source-review blocker remains within the assigned files; root owns hosted validation and commit readiness across the complete change.

### Files found

Repository: `E:/MyNewProjects/Temp/qflistudio-core-cli-adapters-20261202`.

- `lib/harness/local/local_harness_host.dart`: local protocol wiring; 29 hosted format hunks.
- `lib/harness/local/protocol_transcript.dart`: typed history/live transcript projection; 13 hosted format hunks.
- `hosted-format-47158894724.patch`: existing saved hosted formatter diff; read without changing it.
- `hosted-format-47158894724.txt`: existing saved hosted formatter log, including exact source pin and both patch sections.
- `test/harness/local/local_protocol_host_test.dart`: protocol host fixture; final stable source review completed.
- `test/harness/local/local_harness_host_test.dart`: legacy host fixture; final stable source review completed.

### Exact patch/content evidence

Saved log `hosted-format-47158894724.txt:66` specifies `PR_HEAD_SHA: 9f7a4b36f65d55f2e4fa76eaab1d6ff99607ff8d`. Lines 70-71 report formatting of the two assigned production files. Their patch sections start at log lines 77 and 577.

Both complete assigned-file patch sections occur verbatim in the saved log after CRLF-to-LF normalization. Whole-file content hashes, calculated by read-only byte inspection with the standard blob header, match the patch's target object IDs:

| File | Patch object transition | Current LF-normalized whole-file blob SHA-1 |
| --- | --- | --- |
| `local_harness_host.dart` | `c073297..b0e24bf` | `b0e24bfa7c58e949800f8ad159c52f5795a98cda` |
| `protocol_transcript.dart` | `fff743c..8f7e008` | `8f7e008b40f6f1db45eb07f096cc19566dc54f09` |

The complete-file hash match establishes that the current two files match the hosted patch targets, rather than only matching the displayed changed lines. No Git operation was used for this check.

Raw saved-file SHA-256 at inspection:

- Host: `5228d0073fb58bca9e7e4b7a17311284674dd92d9ea5c5c46ad1d2d08b7293ce`.
- Transcript: `70ee038e4554e47f1ecc32fbe6f893759d680a028b26797dee299a29128a9bd1`.
- Hosted patch: `dddffbd768dab944539201eb02c577d85405beceb803e241240386ecd9004b9a`.

### Semantic review of the 42 production-file hunks

The changed code preserves identifiers, expressions, literals, conditions, callback nesting, argument order, and control flow. Changes are indentation, blank lines, expression/argument wrapping, and optional trailing commas.

Specific nontrivial wrapping sites inspected:

- Host patch old lines 781, 1138, and 1246 preserve conditional provider construction, entry-removal predicate, and nested ProtocolSessionRef/AgentSessionIdentity fields.
- Host patch old lines 1305 and 1499 preserve launch revalidation/capability checks and Claude CLI arguments/version guard.
- Host patch old lines 1858, 1894, and 1962 preserve allowed built-in provider set, Pi invocation callback, and Windows shim validation.
- Transcript patch old lines 353 and 438 preserve request-ID/decision fallback order and visible text/permission/question projection.
- Transcript patch old lines 492-510 preserves error transformation and forwarding of recent-history arguments.

No semantic modification was found in either assigned production file.

### Related specs and task contract

Read task `prd.md`, `design.md`, and `implement.md`; `.trellis/workflow.md`; frontend spec index and quality guidelines; agent-conversation-ui spec; and the cloud-only verification guide.

The task preserves exact identity, protocol history/live projection, provider failure behavior, original request IDs/decisions, and exclusion of encrypted reasoning payloads. The formatting diff does not change those behaviors. This review does not reopen the earlier protocol architecture.

### External references and versions

No new external research was needed. Hosted evidence is the already-saved formatter text from run `47158894724`, pinned in that text to source `9f7a4b36f65d55f2e4fa76eaab1d6ff99607ff8d`. Run/job status was not independently queried during this assignment.

## Caveats / Not Found

- The initial fixture snapshot had SHA-256 `ee9f5014b5ccecbabbbc6bafe3d8cb5547e9f05397881a29fa4cd890d85669f7` and last write `2026-12-03T18:20:43Z`. It and the intermediate blocker snapshots below are superseded by the final stable review.
- No code edits, formatter, analyzer, build, test, installation, Git operations, CI dispatch, artifact download, or nested agent were used. Root owns commit readiness across other files and the hosted validation result.

### Intermediate fixture save: follow-up required (superseded)

The owner began saving the fixture at `2026-12-03T20:11:09Z`. Inspection hash at this intermediate point: `f35113da1ef3138cbc579110744af68fc84bd5af49aec54c0d2d7143680353b6`.

This is not the final saved review target. Two stale assertions were sent to root for relay:

- Runtime Codex call expectations in `test/harness/local/local_protocol_host_test.dart:84` and `:179` omit `thread/items/list`; `lib/harness/protocol/codex.dart:606` issues that method for initial history. The fixture already supports it at test line 931.
- The new `_claudeFactory` at test line 891 answers initialization with `commands` and `output_style` at lines 907-908. Production `claude.dart:617` sends that initialization control request, records a verified response at `:623`, and grants permission capability at `:595`. The intermediate assertions still expect no approval at test line 280 and exactly one sent frame at `:287`, while `protocol_adapter_fakes.dart:98` records every send, including initialization. The final assertions must represent those actual events and capabilities.

### Post-READY fixture review: BLOCKED (superseded)

The root requested a final review after pC reported all corrections saved. Production-file hashes remain identical to the PASS above. The following test-only blockers remain:

1. **Codex request-order and invocation-count assertions still undercount actual work.** `local_protocol_host_test.dart:84`, `:188`, and `:272` expect only initialize/read/resume after awaiting host open. Production `local_harness_host.dart:1406` awaits `ProtocolTranscriptSessionHandle.open`, which awaits `_replay.load` at `protocol_transcript.dart:90`. Replay calls the session history reader, and Codex issues `thread/items/list` at `codex.dart:615`. Each independently opened transcript handle loads its page. The first test opens both `host.open` and `host.openView` at lines 61-62, so it performs two initial history reads before the first call-list assertion. `readTranscriptPage` makes a further history call at `protocol_transcript.dart:200`, so the later list at test lines 94-100 also undercounts. The first test also expects two fresh invocations at `:103` while asserting three created transports at `:72`. Keep actual list-only child and shared runtime assertions, but account for all history reads and fresh starts.

2. **Legacy test helpers retained after their imports/call site were removed.** In the latest observed `local_harness_host_test.dart`, `_PagedHistoryAdapter` remains at `:480` and `_PagedHistorySession` at `:543`, while the file no longer imports `dart:async`, the conversation/identity models, or protocol types. `adapter_registry.dart:5` exports only `AgentProtocolRegistry`, not all protocol types. These unused classes still reference `AgentProtocolAdapter`, `ProtocolSessionRef`, `AgentSessionIdentity`, `ProtocolEvent`, `AgentConversationEvent`, and `StreamController`. Remove the abandoned helpers or finish their required imports/call site within the assigned tests. The newer protocol host test already covers real adapter history; do not add a production bypass to support the stale helpers.

The legacy test changed during this review: first read SHA-256 `761f73ad9996a9f1bd7412710b4b6a11814f76382f14ca7781e5be239a475b0b`, then `5a09027d4cfc06a3877baafd2e2793b142fd7a1c696b82d0a531f20fd22f18e6`. Protocol test hash was `fa8c76e603c0111334f4b3a991d2fab44e962f2e9849ed6c7522e333e17d160b`. Root was notified to freeze a completed save before the next approval.

The Claude changes are directionally correct in the reviewed save: fixed `launchVersionProbe` is injected through the existing registry at protocol test lines 952-968; the fixture replies to initialization; negotiated controls are asserted at `:333`; the prompt frame is selected and its user type/session asserted at `:339`. These corrections do not require a production API or default change.

### READY v2 recheck (superseded)

The legacy helper/import blocker is fixed: `local_harness_host_test.dart` now has SHA-256 `79c2c6db7071c5bb5b2bed6affb807f627df47b212a51e1215ec703fb94802d5`; `_PagedHistory*` helpers are absent. Its explicit empty injected registry at line 58 retains the legacy regression route without changing production defaults.

**Remaining blocker:** `local_protocol_host_test.dart` is unchanged at hash `fa8c76e603c0111334f4b3a991d2fab44e962f2e9849ed6c7522e333e17d160b`, last write `2026-12-03T20:28:29Z`. The Codex assertions above remain incorrect at lines 84, 99, 103, 188, 272, and 281.

Exact history call chain: `local_harness_host.dart:1406` -> `protocol_transcript.dart:90` -> `protocol_session_pool.dart:340` -> lease delegation at `:224` -> `codex.dart:615`. Explicit `readTranscriptPage` adds another request at `protocol_transcript.dart:200`. The shared two-view case must include two initial history requests, then a third after the explicit read. Each one-view case has one initial history request, then a second when explicitly reading. Fresh invocation count must match the three started transports in the first case (`codex.dart:341` resolves immediately before start at `:362`).

Root received the precise remaining test-only corrections. No production API/default change is needed or approved.

### Final stable fixture source review: PASS (historical pre-formatter snapshot)

Date: 2026-12-04. Read-only whole-file text hashing reconfirmed the final supplied snapshots after the implementation owner completed corrections:

| File | Final LF-normalized whole-file blob SHA-1 |
| --- | --- |
| `test/harness/local/local_harness_host_test.dart` | `ed1bb4945a97f0f2291116cf03b413a23151b7ed` |
| `test/harness/local/local_protocol_host_test.dart` | `30bd7b3509843810ef554a791615c2479e2af7a4` |

The following evidence resolves every earlier source blocker:

- Legacy fixture: `_PagedHistoryAdapter` and `_PagedHistorySession` are absent. Unused imports and the abandoned helper references are removed. `local_harness_host_test.dart:47` keeps the explicit legacy helper, using `_NoProtocolResolver` and an empty injected registry at `:58`. The default-registry no-fallback test still constructs `LocalHarnessHost` directly at `:359`. This preserves separate legacy and production-default coverage.
- Shared Codex runtime: `local_protocol_host_test.dart:61` opens two independent transcript handles. The expected method list at `:84` now contains two initial `thread/items/list` requests after initialize/read/resume. The explicit page request at `:96` produces the third history request in the list at `:101`. Invocation count at `:111` is three, matching the three transports at `:70`. Existing identity, stdin/environment, shared runtime, and detach cleanup assertions remain.
- Stored Codex override: the one-handle expectation at `local_protocol_host_test.dart:196` includes its initial `thread/items/list`. Fresh executable and environment assertions remain.
- Claude negotiation: the fixture at `local_protocol_host_test.dart:894` replies with a `control_response`, echoes the exact initialization request ID at `:909`, and places `commands` and `output_style` inside the nested response payload at `:910`. Production `claude.dart:774` dispatches this frame directly to `_handleControlResponse`; `:834` reads that exact envelope and completes the matching request from `:837` through `:849`. Its added `session_id` does not interfere with correlation. Production `:623` verifies the supplied fields and grants permission capability at `:595`, matching the approval assertion at test `:303`.
- Claude prompt and identity: `local_protocol_host_test.dart:309` selects the last sent frame after initialization, then checks the `user` frame type and exact session ID. Resume arguments at `:314`, the emitted live event at `:318`, unsupported protocol history at `:299` and `:305`, and the exclusion of file-only transcript content remain covered.
- Claude launch/version isolation: `_FixedCliVersionProbe` at `local_protocol_host_test.dart:826` implements the existing probe API. `_claudeRegistry` at `:922` supplies it through the existing `launchVersionProbe` constructor parameter at `:933`, pinned to `2.1.332`. Production `local_harness_host.dart:1127` obtains Claude references from the host's configured inventory at `:1130`; it does not require an inventory or session root on this injected adapter. The host uses metadata from that inventory at `:1248`, with an exact filename-derived session ID at `:1256`, without reading file transcript history.

The production formatting PASS above remains unchanged. Root received the final PASS with both exact test blob IDs. This is source review, not a claim of formatter/analyzer/test success; those outcomes must come from GitHub Actions.
