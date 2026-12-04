# JSON product formatter and shared-tool replacement proposal

Status: **READY** — source-ready research proposal for JSON owner **w6Q:p1**
and the Core coordinator, with all three independent-review corrections applied.
No product source, test, workflow or receiver implementation is included.
Only this research file belongs to this worker. Root owns commits, pushes, PRs
and hosted execution. Implementation follows rollout and the task review gate.

## 1. Recommendation and immutable inputs

Add an optional `StudioProfile.codeFormatter` operation factory. It must receive
an immutable snapshot of the current unsaved buffer and return an immediately
available cancellation handle. Keep `CodeFormatter.format` synchronous and
unchanged when no product formatter handles the file. Add keyed replacement of
the common JSON card to `ToolsGrid`, using the existing `toolsTabBuilder` route.
Do not repurpose the disk-based file-tool or legacy cross-app run interfaces.

Research ran in `E:/MyNewProjects/Temp/qflistudio-core-toolchains-20261203`,
branch `feat/cross-app-toolchains`. The initial Core HEAD was
`3145f0bb4ea04b1dbb11741fd6d4b339ce32a32b`. During research root advanced it to
`a9351e19438a6afa2cf40e7ddbec933f2a70ca82`
(`docs(toolchains): define the approved Core delivery scope`). Read-only
`git diff --name-only <initial> <advanced> -- lib vendor/re_editor test` returned
no paths. Source references below therefore describe unchanged product code
at both commits. Root's task update explicitly includes S3-8 in `prd.md`.

The contract is **Next commit
`a22773e89f6a04bfcb3006342c10da84fd1217cb`**, revision 1 amendment 1, frozen on
December 2, 2026. This is not the future accepted Core implementation SHA.
Read the following with `git -C E:/MyNewProjects/QFLIProjects/qflistudio-next
show <full-commit>:<path>`, never from sibling working-tree files:

| Path under `.trellis/tasks/12-02-cross-app-toolchains/` | Exact blob |
| --- | --- |
| `design.md` | `777e94c40eb613f293701019f4b1f3fee5012310` |
| `implement.md` | `c19c6c191fbd4f0d30aa9beae1061631dd57080d` |
| `research/capability-matrix.md` | `4d1e1e3dd2ca97f4f4197e0c2cd23ac024a36e9b` |
| `release-gate/next-gate-contract-draft.md` | `63d5e5dc721ffe712c5d24d4488fe153bf89f51d` |
| `release-gate/next-gate-records.schema.json` | `6a26e4ee516724c7555665e7a5e58bef126e1a20` |

Also read the three frozen release-gate provenance, gate-receipt and promotion
examples from the same commit. They contain synthetic values, not evidence of
successful gates or usable runtime pins.

Policy/spec inputs: global `C:/Users/lichengyu/.codex/AGENTS.md`, workspace and
worktree `AGENTS.md`, `.trellis/workflow.md`, frontend/backend/guides indexes,
frontend offline-editor-analysis, offline-content, component/state guidance,
and shared cross-layer, reuse and cloud-only guides. All runtime validation
belongs on GitHub-hosted Actions. This research ran no build, test, analyzer,
formatter, dependency operation, artifact download, WSL or Git mutation.
Runtime environment reported `PI_PROVIDER=newapi`, `PI_MODEL=gpt-6.1-sol`,
`PI_REASONING_LEVEL=max`. No disconnect or concurrency error occurred.

## 2. Existing call paths and gaps

All paths in this section are Core paths unless prefixed `Next@contract`.

| Concern | Observed implementation | Consequence |
| --- | --- | --- |
| Product injection | `lib/services/studio_profile.dart:97-126,158-210` has nullable analyzer/debugger and tools/document builders, but no formatter provider. | Add one optional field; old profile constructors remain valid. |
| Current format | `lib/editor/editor_page.dart:2573-2580` captures `_editor.current`, calls synchronous `CodeFormatter.format(open.name, open.controller.text)` and assigns text only when `changed`. | This is the single shared entry point to extend. It has no operation lifecycle. |
| Shortcut | `editor_page.dart:3629-3634,3701-3706` maps Ctrl+I and Meta+I to `FormatIntent`, whose callback calls `_formatCurrent`. | Intercepting a product-only button does not replace keyboard formatting. The handler itself needs guards. |
| Menus/quick bar | `editor_page.dart:4918-4940,5180-5218,5295-5326` derives menu actions from `EditorQuickBarSource`; `lib/editor/editor_quick_bar.dart:337-365` gates formatting for read-only/orphaned documents. | Keep menu and quick bar on that same action. Keyboard invocation currently bypasses those UI gates. |
| Text/version | `lib/editor/open_file.dart:24-45,63-70` owns the controller, fixed file/owner identities, `revision` and `lastChangedText`. `lib/editor/editor_controller.dart:135-159` increments revision for actual text changes, not selection/folding notifications. | Capture `OpenFile` identity, revision and exact text. A dirty boolean cannot reject edit-then-undo races. |
| Closing | `editor_controller.dart:173-217` removes a tab before deferred controller disposal; `editor_page.dart:1170-1247` disposes the page. | Check membership before touching a borrowed controller, even during the deferred-disposal window. |
| Workspace availability | `editor_page.dart:1090-1147` reconciles removed roots, retains dirty recovery buffers and uses `_isOrphaned`. `_leaving` handles the dispose window at `:1357-1366`. | Cancel on owner loss; `mounted` alone is insufficient during dispose. |
| Auto-save | `editor_page.dart:1369-1405` saves actual changes under the existing settings/cloud policy. | Formatting must not pre-save. Applying a result must use the normal edit path, leaving auto-save policy unchanged. |
| Undo | `vendor/re_editor/lib/src/_code_line.dart:174-181,1113-1117` implements the `text` setter through `runRevocableOp`. Public composing/options APIs are in `src/code_line.dart:106-174`. | Use the existing setter for one undoable whole-document change. No invented transaction APIs or vendor edit is needed. |
| Line endings | `vendor/re_editor/lib/src/code_lines.dart:253` serializes with the controller's `TextLineBreak`; `src/code_line.dart:1174-1183` splits CRLF/CR/LF into logical lines. | Send the exact captured buffer; compare expected stored text in the existing line-break convention before applying. |
| Disk tool | `editor_page.dart:2582-2614` pre-saves before `EditorFileTool.run(file, projectPath)`; the type is at `studio_profile.dart:424-439`. | Not an unsaved-buffer formatter hook. Do not route format through `_runEditorTool`. |
| Document editor | `studio_profile.dart:355-422` exposes borrowed inline resources and a separate full-page document request. `editor_page.dart:2650-2696,2786-2844` wires them. | Existing builders remain useful for JSON-owned UI. A full-page save is not the shared Format action and has different save semantics. |
| Inline shortcuts | `studio_profile.dart:309-311`, `editor_page.dart:5720-5723` lets a contribution override source-editor actions. | JSON integration must not shadow `FormatIntent` with its old parser-based formatter after the shared hook lands. Do not remove other products' shortcut overrides. |
| Shared tools | `lib/pages/tools_grid.dart:12-26` has no stable optional ID on `ToolDefinition`; `:42-98` defines nine common cards, JSON at `:67-72`; `:155-171` appends all of them. | Product sections cannot replace the common JSON destination. |
| Tool state | `tools_grid.dart:167` currently uses `builtin:${tool.title}`. `lib/widgets/tools_browser.dart:204-212` indexes by ID; `lib/tools/tool_state_store.dart:118-144` persists recent/favorite IDs. | Replace before rendering and preserve the existing JSON storage ID. A second card with a colliding ID is not replacement. |
| Tools route | `lib/pages/quick_tools_page.dart:31-75,117-123` prefers `toolsTabBuilder`, otherwise builds `ToolsGrid`; `toolsPageBuilder` already overrides `ContentToolsPage`. | No second profile-level tools framework or global product-name switch is needed. |

### Legacy interop is not the receiver API for this proposal

`lib/interop/interop_protocol.dart:20-26` currently has only
`InteropAction.compile/run/analyze`. `lib/interop/interop_targets.dart:71`
contains only Java/C++/Python, not JSON. `lib/interop/interop_runner.dart:103-146`
collects disk files and fixes `action: InteropAction.run`;
`interop_payload.dart:41,103-111` reads files from disk. `InteropRun` exposes
text streams/exit code, not verified formatted-document bytes.
`interop_transport.dart:77-136` separates a cancellation request from an optional
confirmed stop. The experimental background route remains a separate transport.

Therefore **do not call** guessed `InteropRunner.format`, JSON receiver methods,
artifact getters or negotiated capability helpers. This document proposes a
product-local editor interface, not the wire/caller API under development by
other Core workers. Actual negotiated caller/receiver symbols must come from
their accepted source receipt. No legacy probe, online fallback or saved-disk
`run` call may substitute for JSON format.

## 3. Proposed public Dart interface

Everything in the code block below is **new proposal**, not an existing export.
Put it in new `lib/services/code_formatting.dart`. Import the existing
`code_analysis.dart` to reuse `CodeDocumentSnapshot` rather than introducing a
second source-snapshot type. Export the new library from `studio_profile.dart`,
as that file already does for analysis and debugging.

```dart
abstract interface class ProductCodeFormatter {
  // Pure applicability check on a normalized absolute path; no I/O or worker.
  bool supportsFile(String path);

  // Returns a handle synchronously, before asynchronous preparation or spawn.
  // If this throws, it must have created no work requiring later cancellation.
  CodeFormatOperation start(CodeFormatRequest request);
}

final class CodeFormatRequest {
  const CodeFormatRequest({
    required this.projectPath,
    required this.document,
    required this.timeout,
  });

  final String projectPath;
  final CodeDocumentSnapshot document;
  final Duration timeout;
}

abstract interface class CodeFormatOperation {
  // Full bounded text or a typed non-application outcome. Never partial text.
  Future<CodeFormatResult> get result;

  // Idempotent; latches cancellation immediately, including during preparation.
  // Completion of this future is not by itself proof of actual cleanup.
  Future<CodeFormatStop> cancel();

  // Completes successfully only after actual worker and execution-resource
  // cleanup. Never complete merely because result/cancel timed out.
  Future<void> get done;
}

sealed class CodeFormatResult {
  const CodeFormatResult();
}

final class CodeFormatSuccess extends CodeFormatResult {
  const CodeFormatSuccess(this.text);
  final String text;
}

enum CodeFormatFailureKind {
  invalidInput,
  unavailable,
  cancelled,
  timedOut,
  failed,
}

final class CodeFormatFailure extends CodeFormatResult {
  const CodeFormatFailure({required this.kind, required this.message});
  final CodeFormatFailureKind kind;
  final String message;
}

final class CodeFormatStop {
  const CodeFormatStop({required this.confirmedStop, required this.message});
  final bool confirmedStop;
  final String message;
}
```

Add exactly these constructor/field entries to `StudioProfile`:

```dart
// Constructor named argument, default null:
this.codeFormatter,

// Optional product formatter; null preserves the shared synchronous default.
final ProductCodeFormatter? codeFormatter;
```

Contract details:

- Normalize the applicability path and `document.path` once with the existing
  `p.normalize(p.absolute(open.path))` expression. Normalize `projectPath` with
  `p.normalize(p.absolute(open.projectRootPath))`. Pass the same normalized file
  path to `supportsFile` and the captured request. These are logical editor
  identities, not filesystem resolution or permission to reread/replace source.
  `document.text` is the captured unsaved UTF-16 string, including empty input
  and CRLF. `document.revision` is the captured `OpenFile.revision`.
- The dispatcher's single synchronous `try`/`catch` surrounds normalization,
  `supportsFile`, applicable-provider lane admission and `start`. A throw from
  either provider method reports failure without fallback or an uncaught action
  error. Applicability failure must not clear an existing operation's ticket.
  A throwing `start` retires only its newly registered, unstarted ticket; by
  contract it has created no work requiring cancellation. Once a handle exists,
  any later setup error invalidates/cancels that operation and retains its real
  `done` fence instead of clearing the lane through the admission-error branch.
- The provider must format `document.text`, not `File(document.path)` and not a
  newly read live controller. No `BuildContext`, controller, save callback or
  write-capable editor object crosses the interface. A product may stage only
  the captured bytes in its own isolated operation context.
- The factory's immediate handle closes cancellation-during-launch races. A
  `Future<CodeFormatOperation> start` alone would leave a window with no stop
  handle. Register the ticket before invoking `start`, and attach to returned
  futures immediately; futures also retain an already completed result. If the
  ticket was invalidated synchronously during `start`, attach the returned handle
  and request cancellation immediately, before any result can be applied.
- The page owns one product-operation lane; a product adapter also owns any
  shared-runtime lane across pages. Neither lane gates the synchronous fallback
  for unhandled files. A busy runtime returns an explicit unavailable failure,
  rather than replacing another page's worker or cancelling its operation.
- `result` may become a failure before stop is confirmed. `done` is the cleanup
  fence, with the same meaning as `DebugSession.done` at
  `lib/services/debug_session.dart:280-284`. A valid provider settles `result`
  before `done`. A faulted `done` is not cleanup confirmation.
- `CodeFormatStop` describes local editor-provider cancellation, not a new wire
  result or release receipt. Never infer native/OHOS `confirmedStop` from a
  cancelled Future. The adapter maps its actual backend's stop semantics.
- Success is a complete string, not `changed`, stdout, a path or a truncated
  prefix. Core computes whether the stored buffer would change. Invalid JSON
  returns `invalidInput`, not an unchanged successful/validated document.
- The **JSON adapter**, not generic Core dispatch, enforces JSON's frozen
  standalone 2 Mi UTF-16 input and 4 Mi UTF-16 output ceilings; its disk-backed
  entry points also enforce the 2 MiB file cap. It rejects oversized input
  before starting its worker and oversized complete output before success,
  never truncating either. Each other provider owns its explicit bounds and
  returns only complete bounded success. Keep the public API above unchanged:
  no JSON constants or new limits-policy API in Core, no new approval gate for
  another product's bounds, and no added cap on synchronous fallback formatting.
- Use a 120-second operation budget for the initial product hook only; the
  synchronous fallback receives no new deadline. The product deadline
  starts before `start`, includes preparation and result/cleanup wait, and is
  not reset by cancellation. A watchdog invalidates UI application and invokes
  `cancel`; it cannot make `done` true. An adapter with a smaller maximum budget
  rejects the request explicitly. No automatic retry or provider fallback follows
  failure.

## 4. Editor state, application fence and cancellation

Keep the integration private to `EditorPage` for this narrow change. Do not
refactor `EditorController` or add a second general job scheduler. Proposed
private state is one `_FormatTicket? _formatTicket` and a monotonically
increasing `_formatGeneration`. Each ticket holds the exact `OpenFile`,
controller identity, provider identity, owner root, snapshot, operation handle,
watchdog, borrowed-controller listener, and invalidated/cancel-requested flags.
Retain at most one product operation per page, including a stopping operation.
That lane is not a lock on formatting files the provider does not handle.

1. `_formatCurrent` remains a `void` action wrapper. First reject `_leaving`,
   missing/read-only/orphaned files and `controller.isComposing`. Do **not**
   inspect the busy lane here. These safety guards also cover shortcut invocation.
2. In one synchronous `try`/`catch`, read
   `StudioProfile.current?.codeFormatter`. A null provider selects fallback
   directly. Otherwise compute `p.normalize(p.absolute(open.path))` and call
   `supportsFile` with that path. A false result selects fallback. Execute the
   existing `CodeFormatter.format(open.name, open.controller.text)` branch and
   return **before** checking the product lane. Keep its synchronous result and
   setter behavior; do not add caps, a deadline, an await or an isolate.
   Pending JSON cleanup therefore cannot block TXT/JS fallback. Fallback never
   awaits, clears or replaces the pending product ticket or its cleanup fence.
   A throw during applicability is failure, not an unhandled file and not
   permission to fallback.
3. Only a successfully selected applicable provider reaches the busy-lane guard.
   If occupied, return without queueing, replacing or starting work. Otherwise,
   still within the same `try`/`catch`, normalize the owner root using
   `p.normalize(p.absolute(open.projectRootPath))` and capture text/revision once
   with the already normalized file path. Register the new ticket and watchdog
   before calling `start`; attach both futures with error handling immediately.
   The common catch handles both `supportsFile` and `start` throws, preserving
   any pre-existing ticket and retiring only a failed admission's new ticket.
   An applicable provider failure never falls back to the default formatter.
4. Invalidate synchronously on active-tab change, captured-tab removal, owner
   removal/orphaning, actual captured-buffer revision/text change, IME composition
   start, explicit user cancel, timeout or page disposal. Increment the generation
   and call `cancel` exactly once, retaining the lane until `done`. Closing and
   reopening the same path creates a different `OpenFile` and cannot revive work.
5. Observe tab membership/selection through `_onEditorChanged`, checking before
   its history/read-only early returns (`editor_page.dart:1340-1354`). Observe the
   captured controller directly to catch text/composition changes even when the
   buffer was already dirty and `EditorController` does not notify again. Compare
   text/revision; cursor-only and folding-only changes must not cancel.
6. Recheck/invalidate on `_reconcileWorkspaceMembers` and at page disposal before
   `_editor.dispose`. An observed owner-loss event permanently invalidates the
   ticket even if that root is re-added before the result returns. Remove the
   borrowed-controller listener before retirement/disposal, not after its object
   has been disposed. The provider must own everything needed for late cleanup.
7. Consume `result`, then require successful `done` before applying success.
   Provider exceptions become an explicit failure, but do not release the product
   lane until cleanup is known. An unconfirmed/throwing stop keeps product starts
   fenced until a later successful `done`; its return alone cannot authorize a
   retry. Unhandled files retain synchronous formatting during this wait.
8. Immediately before applying, require all of the following with **no await**
   between the final check and the setter:
   - page mounted and not `_leaving`;
   - ticket/generation still valid and not cancelled/timed out;
   - identical configured provider and captured controller;
   - captured `OpenFile` still in `_editor.files` and identical to current;
   - same available owner, not read-only/orphaned, no active composition;
   - exact captured revision **and** current text still equal the snapshot.
9. Compare `CodeLines.fromText(result.text).asString(controller.options.lineBreak)`
   to the captured buffer. This uses verified existing APIs and avoids an undo
   edit for newline-only representation differences. Core adds no JSON-size
   check to this generic apply path; the adapter has enforced its own complete
   output policy before success. Do not mutate the request text or provider
   result. On a real change, retire/detach the ticket before assigning
   `open.controller.text = result.text`; its listener must not cancel its own
   accepted edit. Keep the existing whole-document caret behavior.
10. The setter creates one undo step and the normal revision/dirty notification.
    With auto-save disabled, disk is unchanged. With auto-save/cloud enabled,
    the normal existing save path receives the accepted edit. Never manually
    reset `dirty`, edit `lastChangedText`, pre-save or force a save for formatting.
11. Dispose timers/listeners after settlement and handle late failures without
    touching page UI/controllers. A stale result is discarded, not copied to a
    different active tab and not reported as applied. Do not log document text.

### User-visible cancellation and common action routing

Add `VoidCallback? onCancelFormat` with a null default to
`EditorQuickBarSource`. Keep action ID `format`. After the existing editable-file
safety gates, disable `onFormat` for an occupied lane **only when the current
file selects an applicable product provider**. A null provider or false
`supportsFile` result leaves TXT/JS and other synchronous fallback enabled,
even while a cancelled JSON worker is still cleaning up.

Use a private pure applicability helper for both the action and UI preview;
it reads the current provider and receives the same normalized absolute path.
It returns the provider or null and lets errors propagate to its caller. The
actual dispatcher calls it inside the same `try`/`catch` as `start`, as above.
For busy-state UI preview only, catch applicability errors without a build-time
exception, report, worker launch or fallback. Leave the Format action invokable
in that error case so explicit invocation reports the failure through the
dispatch boundary. Re-evaluate on invocation; a preview is not launch authority.
This needs no extra public API or persistent applicability cache.

When `onCancelFormat` is non-null, append a `cancel_format` action beside Format,
with `Icons.cancel_outlined` and `取消格式化`. It always cancels the captured
product ticket, including while the current file uses fallback. The callback is
idempotent while stopping. Keep ordinary editing, save and undo available;
changes to the captured document invalidate its result.

Include `cancel_format` in `_workbenchMenuActions` and the workbench editing
set, so it renders as `workbench-menu-cancel_format`. The phone quick bar uses
`quick-cancel_format`; its short-height fallback uses
`quick-fallback-cancel_format`, following `editor_page.dart:4130-4133`.
No new key binding or modal blocking dialog is needed. Ctrl/Meta+I, the phone
card, short-height fallback and desktop menu all retain `_formatCurrent` as
their formatting entry. A busy keyboard request starts no **product** work;
an unhandled file still formats synchronously. Emit bounded status/error messages
such as `已请求取消格式化` without claiming actual stop before confirmation.
Default products receive no extra cancel action and no changed layout.

## 5. Replace the common JSON tool without duplicating it

Proposed additive surface, all in existing `lib/pages/tools_grid.dart`:

```dart
abstract final class CommonToolIds {
  // Freeze the old persisted ID as an opaque slot key; do not derive from label.
  static const json = 'builtin:JSON 格式化';
}

// New optional ToolDefinition constructor argument and field:
this.id,
final String? id;

// New ToolsGrid constructor argument and field:
this.commonToolOverrides = const <String, ToolDefinition>{},
final Map<String, ToolDefinition> commonToolOverrides;
```

Set the existing common JSON definition's explicit `id: CommonToolIds.json`.
All other definitions keep the current fallback `id ?? 'builtin:${tool.title}'`.
The JSON ID deliberately retains the existing Chinese storage spelling:
changing it to `common:json` would lose existing recent/favorite associations.
New display titles may be localized without changing this slot's identity.

Inside `ToolsGrid.build`, resolve the common list **before** constructing
`ToolsBrowserSection`/`ToolsBrowserEntry`. A known override key replaces exactly
that common slot, retaining its order, category and effective ID. Use the
replacement's icon/title/description/builder/onTap; inherit the slot ID when
replacement `id` is null. If non-null it must match the slot ID. Reject unknown
keys and contradictory IDs with `ArgumentError`, not a debug-only assert or
silent append. Do not mutate the global unmodifiable `commonTools` list, and
do not filter by localized title/product key. Keep builder/onTap exclusivity.

JSON owner wiring uses **existing** `StudioProfile.toolsTabBuilder` to return
`ToolsGrid(onOpenTerminal: onOpenTerminal, commonToolOverrides: {...})`, with
`CommonToolIds.json` mapped to the JSON-owned worker-backed tool page or route.
Do not also add that same JSON destination to a product section. Distinct JSON
features may remain separate cards with distinct IDs. Reuse existing
`toolsPageBuilder` if the separate `ContentToolsPage` route needs the same page.
No new field on `StudioProfile` is required for tool replacement.

The same provider/runtime must back advertised validate/format in that product
page and the editor hook. The common `JsonToolPage` remains unchanged for
products that do not opt in. `ToolsGridSliver(tools: ...)` remains unchanged
because it already renders an explicit caller-provided list.

## 6. File and hosted-test plan

These are proposed implementation files, not changes performed by this worker.

| File | Minimum implementation responsibility |
| --- | --- |
| New `lib/services/code_formatting.dart` | Typed request, product factory, immediately cancellable operation and outcome/cleanup contracts. Reuse `CodeDocumentSnapshot`. |
| `lib/services/studio_profile.dart` | Optional `codeFormatter`, constructor argument and re-export only. Preserve existing constructor defaults. |
| `lib/editor/editor_page.dart` | Applicability/fallback before product-lane admission, one guarded normalized-path dispatch, captured-buffer lifecycle, watchdog, cleanup/apply fence and file-specific action enablement. |
| `lib/editor/editor_quick_bar.dart` | Optional cancel callback and conditional action. Existing format/read-only/owner gates remain. |
| `lib/pages/tools_grid.dart` | Optional stable IDs, `CommonToolIds.json` and pre-render keyed override. |
| New `test/editor_product_formatter_test.dart` | Mounted `EditorPage` tests with controllable operation futures and cancellation counts. Copy existing mount/editor-discovery patterns, not private production APIs. |
| `test/editor_quick_bar_test.dart` | Default action list unchanged; supplied format/cancel callbacks retain enablement. Mounted-editor tests prove busy state disables only applicable-provider formatting. |
| `test/tools_grid_test.dart` | Default nine cards plus exact one-slot JSON replacement and preserved ID behavior. |
| `test/studio_profile_test.dart` | Nullable formatter default; existing profile constructors/toolsTabBuilder behavior; hook accepts a fake product formatter. |
| `.trellis/spec/frontend/` | Coordinator records the accepted public formatter/stale-result contract after implementation review. This worker does not edit specs. |

Existing fixture reference: `test/editor_workbench_cleanup_test.dart:193-208`
extracts `EditorController` from mounted editor descendants, and `:258-298`
exercises keyed workbench menu actions. `test/tools_grid_test.dart:13-22,104-125`
asserts all nine common pages; `:466-500` proves the default JSON card's current
format/copy route. `test/widget_test.dart:518-525` covers synchronous formatting.

Required new hosted assertions:

1. **Default compatibility and lane isolation:** null/unhandled provider still
   invokes the current synchronous behavior for valid/invalid JSON, C-like and
   cleanup-only files without new numeric caps or deadlines. Start a JSON product
   operation, cancel it by switching tabs, and hold its `done` unresolved. On
   TXT and JS tabs, phone/workbench Format stays enabled and Ctrl/Meta+I, menu
   and quick-bar invocation still run the synchronous formatter with the same
   output/undo behavior. Provider start count stays one and the JSON ticket stays
   fenced. Returning to JSON remains blocked until real cleanup; its late result
   never applies. A null-provider variant also keeps fallback available. With no
   operation, default profiles show no cancel action and existing tools stay green.
2. **Unsaved source and dispatch boundary:** disk has A, active buffer has B;
   hook receives B exactly once, captured revision, empty input and CRLF/astral
   Unicode included. Assert `supportsFile` receives exactly
   `p.normalize(p.absolute(open.path))` and the request reuses it; owner root is
   `p.normalize(p.absolute(open.projectRootPath))`. Cover dot segments and relative
   paths without filesystem resolution. Disk remains A before/after apply with
   auto-save off. Throw separately from `supportsFile` and `start`: each reports
   one failure, performs no fallback or unsafe ticket release, and raises no
   uncaught action/build error. A UI-preview throw remains explicitly invokable
   for that diagnostic; a `supportsFile` throw cannot cancel a pending old ticket.
3. **Application:** valid success applies only after cleanup, increments revision,
   marks dirty and undoes/redoes as one operation. Identical normalized output
   adds no undo record and does not reset selection. Auto-save-enabled behavior
   continues through the existing revision-safe save path.
4. **Staleness:** edit while pending, edit then undo to identical text, tab switch
   then back, close/reopen same path, owner remove/re-add, orphaned dirty buffer,
   composing, and page disposal each block application and request cancellation.
   Pure selection/folding notifications do not cancel or increment revision.
5. **Cancellation races:** cancel before provider preparation finishes, repeated
   cancel, success racing cancellation, done before consumer attachment, late
   completion after dispose, and cancellation that returns unconfirmed. No stale
   apply, second concurrent product start, unhandled future error or
   disposed-controller access. Verify factory-throw, result-throw, cleanup-fault and never-settling
   cleanup separately; none permits an unsafe replacement operation.
6. **Product timeout and provider-owned bounds:** one original product deadline,
   timeout during preparation and no second product start until cleanup. A
   cancelled/timed-out Future does not prove backend termination. JSON-owned
   adapter tests exercise its 2 Mi/4 Mi UTF-16 thresholds and oversized failure
   without truncation. Generic Core tests use another fake provider's explicit
   policy with success above those JSON thresholds and confirm it is not rejected
   by Core. Synchronous fallback gains no bound or watchdog. All applies use full
   successful output, never a truncated prefix.
7. **All entry points:** Ctrl+I, Meta+I, phone `quick-format`, short-height fallback
   and `workbench-menu-format` reach the same captured provider; cancel works in
   phone/workbench menus. Read-only/orphaned/IME states cannot bypass the guard
   through `Actions.invoke(context, const FormatIntent())` or keyboard events.
8. **Replacement:** after override, one JSON entry in the normal list opens the
   product destination, not `JsonToolPage`; all eight other common cards and
   terminal/product sections retain order/behavior. Default still opens
   `JsonToolPage`. Recent/favorite references to `builtin:JSON 格式化` resolve to
   the replacement, including after state reload and with a changed title.
   Search and compact/card density use the same replacement. Unknown key or
   conflicting ID is rejected. Use existing 320px/large-text coverage too.
   Recently-used presentation may repeat the same intended destination by design;
   it must not reintroduce the old parser-backed card as a different tool.

Root runs the complete `core-check` PR workflow, whose existing
`.github/workflows/core-check.yml:3-8,30-33,131-138` includes `pull_request`, a
GitHub-hosted runner, analysis and the complete test suite. Consumer checks
remain required by task acceptance. No workflow edit is needed solely to pick
up tests under `test/`. Root records implementation SHA, run/attempt/job
conclusions and accepted merge SHA. This document reports **no executed test**.

## 7. JSON owner handoff and contract gates

JSON owner may implement a proposed `JsonCodeFormatter implements
ProductCodeFormatter` in its own repository after accepting Core's actual
source receipt. Its name/path are a proposal, not a claim about an existing
JSON API. Register it with `StudioProfile(codeFormatter: ...)`; opt in to the
common-card override through the existing tools builder. Keep its incremental
Flutter parser for editing; do not use that parser as fallback execution for
advertised format/validate when the shared worker is unavailable.

Frozen constraints controlling this integration:

- `Next@contract design.md:98-113`: JSON product and extension must execute the
  same standalone worker and same-ABI runtime bytes for advertised operations.
  Same Dart source/version alone does not meet that requirement. Immutable
  runtime/build-input/worker/output hashes belong in both package inventories.
- `design.md:734-740`: cross-app format returns a full verified
  `formatted-document` artifact and does not overwrite source. User-invoked
  Format authorizes applying only the matching current buffer after verification.
  Do not read transformed bytes from terminal text or trust an artifact path as
  a grant. The product-local adapter may return a string only after its own
  backend's complete verified delivery and cleanup rules are satisfied.
- `design.md:449-452,1249-1287`: standalone limits do not enlarge OHOS transport.
  OHOS rejects above 256 KiB/64 files before dispatch and again at receiver;
  transformed bytes use a bounded read-granted artifact, not the 4 KiB callback.
  Do not encode source into stdin to evade limits. A future cross-app adapter
  must explicitly stage the captured buffer, never silently recollect disk.
- `design.md:1004-1037`: new format/validate actions require negotiated valid
  revision-1 capability data and the current-platform profile. No JSON receiver
  exists merely because a product hook is configured. Preserve Java legacy and
  experimental-background code/test semantics.
- `design.md:736-740`: hosted parity corpus covers duplicate keys, Unicode and
  surrogate pairs, numeric range/lexemes, pointers, precise errors/positions,
  depth/node limits and bounded output. Add actual mounted-editor and product
  tools tests using the shared backend, not only the fake Core operation tests.
- `release-gate/next-gate-contract-draft.md` sections 2-7 and schema definitions
  require same-run/attempt candidate -> Next gate -> unchanged-member promotion,
  actual API29/4KiB and API35+/16KiB Next-UID execution, exact action coverage,
  authenticated receipts, runtime provenance and later central release signing.
  Core UI tests and synthetic example receipts satisfy none of those gates.

Next/Core caller and receiver owners must supply their actual exported symbols
and green source receipts before JSON wires cross-app behavior. The narrow
editor/tool proposal above depends on no guessed receiver API and changes no
frozen wire field, catalog identity or release selector.

### Independent-review disposition: READY

- Applicability/fallback precedes product-lane admission. Menu/shortcut behavior
  and the pending-JSON-cleanup TXT/JS regression agree on that ordering.
- JSON limits remain adapter-owned. Generic Core and synchronous fallback gain
  no JSON cap, provider-policy API or new-product bounds approval requirement.
- Existing `p.normalize(p.absolute(...))` normalizes dispatch paths. One guarded
  dispatch boundary catches both `supportsFile` and `start` failures.
- Captured unsaved input, stale-result checks and actual cleanup fencing remain.
  Public API is unchanged from the proposal; only private routing is clarified.
  This is document re-review, not executed validation. All tests remain hosted.
