# Review: Core local protocol host and transcript (read-only, independent)

- Reviewer pane: independent read-only review requested by w6D root.
- Repository: `E:/MyNewProjects/Temp/qflistudio-core-cli-adapters-20261202`.
- Date: 2026-12-04.
- Inputs read: task `prd.md`, `design.md`, `implement.md`, `check.jsonl`, `research/hosted-format-and-host-fixture-review.md`, `.trellis/spec/backend/process-supervision.md`, `.trellis/spec/frontend/agent-conversation-ui.md`.
- Original review procedure: no edits, formatter, analyzer, build, test, Git write, CI dispatch or nested agent was used. Root owned commits, pC host-test fixes and p8 protocol tests.

## Current status — accepted; historical blockers superseded

PR [#4](https://github.com/azurekiln2333/qflistudio-core/pull/4) merged accepted head
`5eccd0d732f06001e3b05a98b48d9a2e6a24e9e7` as
`81e0352b78feb4712e2bbef9d005fbdd0d9c8657` on December 3, 2026 UTC.
GitHub API and hosted logs now establish:

- PR `core-check` run `47220717313`, attempt 1: all seven jobs succeeded.
  Check job `144661909467` passed formatting, analysis and the complete suite.
- PR `core-consumer-check` run `47220717286`, attempt 1: both jobs succeeded.
- Main `core-check` run `47225247922`, attempt 1: all seven jobs succeeded.
  Check job `144677727065` passed formatting, analysis and the complete suite.
- Main `core-consumer-check` run `47225247911`, attempt 1: both jobs succeeded.
- PR check and consumer logs checked out synthetic merge
  `618c132a6fc80f8e349abbce19655715d86375cd`; main logs checked out the actual
  merge `81e0352b78feb4712e2bbef9d005fbdd0d9c8657`. These are distinct revisions.

The final protocol-host fixture blob is
`ab1784e73ede718934ad3a1014858ee43b32dcd4`; the legacy-host fixture blob is
`ed1bb4945a97f0f2291116cf03b413a23151b7ed`. GitHub content API confirms both
at the accepted head and merge. Final commit `5eccd0d` changed only the protocol
fixture's formatting. No production behavior change was needed for these
fixture/formatter repairs.

**All B1–B4 findings and residual risks below are superseded historical review
notes, not current blockers.** They include provisional diagnoses from moving
working snapshots; retaining their text does not reassert those diagnoses as
accepted compiler/runtime defects. Historical line numbers and blobs describe
those snapshots only. No source edit or scope expansion follows from them.
See [validation.md](../validation.md) for every final job ID, source revision,
artifact reference and acceptance limitation. Root retains task completion,
document commits and worktree recycling.

## Historical verdict — superseded

- Production diff `lib/harness/local/local_harness_host.dart` and `lib/harness/local/protocol_transcript.dart`: **PASS, formatting only**. Zero behavior change.
- pC fixture `test/harness/local/local_protocol_host_test.dart`: **BLOCKED at the historical snapshot; superseded**. The original review reported four findings, retained below.

## 1. Production diff is formatting only

### Hash proof (read-only byte inspection)

| File | HEAD / PR head `9f7a4b3` | Working blob | Saved run `47158894724` target |
| --- | --- | --- | --- |
| `local_harness_host.dart` | `c073297` | `b0e24bf` | `c073297..b0e24bf` |
| `protocol_transcript.dart` | `fff743c` | `8f7e008` | `fff743c..8f7e008` |

Both working files equal the exact post-format blobs of hosted run `47158894724` (`hosted-format-47158894724.txt:66`, `PR_HEAD_SHA: 9f7a4b36...`). The earlier interim record stands.

### Hunk classification

118 deleted lines, 225 added lines. Classification by content comparison across the whole diff:

- Pure re-wrapping, brace relocation, trailing comma or optional newline: 100% of hunks. Verified examples: `local_harness_host.dart:187` `resumable:` split, `:823` `if (knownProtocol != null)` split, `:1153-1159` `removeWhere` argument list, `:1273-1295` `ProtocolSessionRef` construction, `protocol_transcript.dart:436` `events.indexed.map`, `:462` `text:` ternary.
- Behavior hunks: **none**. Every removed expression reappears with identical tokens, operators, literals, argument order and nesting.

Deliberate check of the two highest-risk shapes:

- `protocol_transcript.dart:462-466` keeps the original null-coalescing precedence `conversation.text.isNotEmpty ? conversation.text : (permission ?? question ?? summary ?? '')`.
- `local_harness_host.dart:1263` keeps `header is Map && header['type'] == 'session' && header['id'] is String` as three separate operands.

Out-of-scope observation, not caused by this diff: decoration on the `if (payload)` statement at `local_harness_host.dart:1618` (Chinese comment above `_startFollower`) is not `dart format` output. It predates the HEAD pin and is unchanged by the saved diff.

## 2. Historical pC host-test findings — superseded

Read at the saved state (SHA-256 changed since the interim record). File: `test/harness/local/local_protocol_host_test.dart`.

### B1. `_RecordingFactory` calls a non-existent superclass method - historical compile-blocker claim (superseded)

- `:834-841` declares `class _RecordingFactory extends AdapterFakeFactory` and calls `super.start(invocation: invocation)`.
- `AdapterFakeFactory` overrides only `start`; the production constructor is positional (`test/harness/protocol/protocol_adapter_fakes.dart:49-57`).
- A superclass constructor call `super.create` (`:835`) cannot appear in a class with no explicit constructor.
- Effect: the whole file fails to compile, so every test in it is reported. Fix: drop the mixing pattern and record invocations in a plain delegate, or add an explicit constructor to `AdapterFakeFactory`.

### B2. Claude fixture never answers the first frame the host sends (superseded)

- `_claudeFactory` (`:889-916`) replies only to a `control_request` whose `request.subtype == 'initialize'`.
- The adapter sends its `initialize` frame when `ClaudeCodeProtocolAdapter._start` constructs the session; that frame must already be answered before `resumeSession` returns.
- Current ordering: the host entry `_claudeFactory(verifiedControls: false)` is passed to `protocolTransportFactory`, then `_claudeRegistry` builds a second, plain `AdapterFakeFactory` for `launchVersionProbe: _FixedCliVersionProbe('2.1.332')`.
- Because `_launchVersionProbe != null`, `_verifyLaunchInvocation` calls the probe, so the second factory is never started; the host would otherwise observe an uninitialized fake.
- Even after correction, `:891` must use one factory instance: the adapter built inside `_claudeRegistry` is the one whose transport the test inspects at `:339` `factory.transports.single.sent.last`.
- Effect after fixing B1: `open` hangs until `initializeTimeout` (20 s) and fails.

### B3. Claude resume assertions contradict verified control capability (superseded)

- `_Resolver('claude')..version = '2.1.332'` (`:300`) equals `_verifiedControlVersion` (`lib/harness/protocol/claude.dart:31`), so `_canUseControlProtocol` is true and the launch vector includes `--permission-prompt-tool=stdio`.
- `_claudeFactory(verifiedControls: false)` (`:301`) then sets `_permissionControlsVerified = false`, so `capabilities` omits `interrupt` and `respondToPermission` (`claude.dart:586-606`).
- The host therefore maps `approve` out (`local_harness_host.dart:214-226`), and `:315-318` is consistent.
- But `:335` `expect(factory.transports.single.sent.last...)` inspects the last sent frame. With controls enabled the adapter sent `initialize` first, so the frame set is `[initialize control_request, user]`; the assertion must bind to the `type == 'user'` frame, not `last`.
- Also `:334` calls `sendPrompt` before any live subscription check of ordering, and `:337` reads `sent.last` twice across a fixture mutation; neither is a behavior blocker but both hide the frame sequence.

No contradicting assertion remains from the earlier record at `:280` and `:287`; the saved file no longer has them. That item is closed.

### B4. `_providers` disables every other built-in, changing the Codex list-child count (superseded)

- `_providers` (`:806-825`) writes all `kBuiltInHarnessProviders` with `enabled: spec.id == providerId`.
- `LocalHarnessHost._refreshSessions` iterates `_registry.resolved`, which contains built-ins (the tests observe this by reading rows for a disabled-log provider), and every built-in with `providerId` mapped by `CliToolId.fromId` enters `_selectProtocol`.
- `_Resolver.resolve` returns `available` for the target id and `notFound` for everything else (`:917-931`). For a non-target id `_protocolProviders` does not contain it, so `_selectProtocol` returns `null` and the loop continues without starting a child.
- Count assertions are therefore consistent only while the non-target ids resolve `notFound`. Do not tighten `_Resolver` to report `available` for other tools without re-deriving `hasLength(2)` / `hasLength(3)` at `:66`, `:88`, `:171`, `:222`.
- Verified consistent at the saved state: `thread/list` child per refresh (`codex.dart:143`, closed in `finally` at `:177-179`), one shared runtime child for `open` and `openView` (`protocol_session_pool.dart:44-89`), and `thread/read` + `thread/resume` only, with `thread/items/list` deferred to `readTranscriptPage` (`codex.dart:205`, `:222`, `:615`).

## 3. Not reopened

- The `thread/items/list` omission from `:84` and `:179` is already fixed in the saved file (both now expect it after `readTranscriptPage`).
- Known fixture failures recorded earlier are not re-reported.

## 4. Historical residual risks — superseded

- Only `local_harness_host.dart` and `protocol_transcript.dart` are verified against the hosted formatter. The four other modified files (`local_harness_host_test.dart`, `local_protocol_host_test.dart`, `claude_test.dart`, `codex_test.dart`) have later working state and exactly match the run's post-format targets except `local_harness_host_test.dart`, whose working blob `d4c63db` differs from the run target `2707bdb`. Root decides whether that file needs a fresh hosted format run.
- Nothing here establishes device, signing or product-run behavior.
