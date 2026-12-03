# Embedded Agent interactions

## 1. Scope / Trigger

Apply this contract when changing editor Agent navigation, session loading,
transcript paging, composer controls or user-message actions.

## 2. Signatures

- `FileExplorer.sections` supplies the Sessions body and contextual actions.
  `SidebarSectionSwitch` lives in the existing card header.
- `VibeAgentRuntime.open(projectId, sessionId)` shares an in-flight open per
  session and returns one cached facade.
- `AgentRuntime.loadModelList()` is a compatibility extension. Runtimes may
  implement `AgentModelListLoader` to return
  `AgentModelListResult(models: ..., status: ...)`, where status is `ready`,
  `empty`, `failed` or `signInRequired`.
  Legacy `models()` retains its list fallback and signed-out exception.
  `AgentRuntime.modelDefaultSource` reports `unknown`, `settings` or `server`
  through the same optional loader. Dispatch with an explicitly typed loader
  pattern so the compatibility extension never calls itself.
- `AgentMessageView.sourceText` is nullable raw user input. `attachedPaths`
  defaults to an empty list and contains actual attachment paths.
  A null source means legacy metadata is absent. An empty source means the
  user sent attachments without text; preserve it through JSON and actions.
- `ChatTranscript` receives `sessionKey`, `busy`, `onEdit` and `onResend`.
  `AgentUserMessage.of` projects typed message metadata for these actions.

## 3. Contracts

Files and Sessions share one sidebar card and one header row on desktop and in
the drawer. Keep the project selector on the left and put one ordinary
Files/Sessions icon toggle at the far right. Do not add a segmented capsule or
a second switch row. Switching replaces the body and contextual actions. Give
every header action a 44x44 target and a 20px icon in both modes. Set explicit
size, padding and density on popup menu buttons. Keep at least 96px for the
project selector at narrow widths. Preserve tree expansion, search and
browsing state, lazy Agent activation and offline gating. Move file actions to
a labeled overflow menu when the header is narrow.

Opening a session reads only the message tail. Do not scan the whole file for
compaction on that path. Reverse line reading accumulates byte chunks and joins
once per line. Canonical history/header records can bypass JSON decoding during
message paging. Noncanonical JSON falls back to the real decoder. History reads
stop at the newest valid snapshot, including an empty snapshot. A malformed
latest record must not hide an older valid one. Decode large snapshots outside
the UI isolate. Remove facade listeners on destruction and reject opens for
sessions deleted during the read.

Session switches clear stale facade content before awaiting the selected
session. Keep drafts scoped to sessions. Reading earlier messages preserves the
visible reading position. New output follows the bottom only when the reader
was already there. A session change starts at that session's latest message.

Copy uses displayed text. Only settled user messages offer edit/resend. Edit
restores raw text and attachments into the composer for an explicit new send.
Confirm before replacing a nonempty draft, then replace both text and
attachments. Recheck session identity and busy state after asynchronous dialogs.
Direct resend uses the existing send pipeline and preserves an independent
draft on success and failure. Never reconstruct attachments from display text.
Old persisted records without metadata retain their displayed text and no
inferred attachments. Retry retains typed attachments.
Keep source text and attachment metadata per controller message across sends.
Projecting a later run must not erase earlier user inputs. Attachment-only sends
use the same send pipeline, retain an empty source and remain retryable.

Composer controls retain at least 44 logical pixels of touch area. The painted
send circle can be smaller. Reserve real gaps between attachment, permission,
model and send controls even when flex space collapses. Preserve disabled and
keyboard behavior and theme colors.

Model catalog status is separate from usable settings choices. An empty or
failed catalog can still return the configured model. Preserve that option
without treating it as a successful catalog read. Render the selected model ID
when it is absent from the list. Only a null selection uses a default label:
settings for direct routing, server default for relay routing without a model
field, or a neutral default when the route is unknown. Loading, empty, read
failure and sign-in reasons belong in a separate
menu row. Localize at the widget boundary, including HTTP 401 from the real
runtime. Keep retry available and fence model responses across retries/sign-out.
Never assign `ComposerState.modelId` during rendering or catalog refresh: its
setter clears reasoning effort. Retain the selected effort even when catalog
metadata is absent. Selecting the same ID does not reset effort. Sending passes
the composer's model ID and effort without replacing them from the catalog.
Same-account concurrent catalog loads share the account fence: warm-cache and
cold-cache `Future.wait` calls must return `ready` for every same-token caller.
Increment request sequencing only for response ownership that must invalidate
an older request; do not make a same-account cache read stale merely because
another same-account read started. Concurrent cold requests may each return
their fetched result, but only the current request writes the cache. A late prior-session response cannot overwrite memory or disk
cache from a newer request. Check ownership immediately before each cache
mutation. Serialize cache writes through an asynchronous queue, await that
queue before disk reads, and recheck ownership after every await before using
disk data. After the final ownership check, invoke the asynchronous disk write
without another await before the write call. Keep session identity in memory
only and never serialize credentials in the model cache.

## 4. Validation & Error Matrix

| Condition | Required behavior |
| --- | --- |
| Concurrent opens of one session | One facade, read and listener chain. |
| Delete during open | Fail the open; do not cache a resurrected facade. |
| Truncated large history record | Continue to an older valid snapshot. |
| Noncanonical whitespace/key order | Decode without losing messages/history. |
| Switch while loading | No flash of the previous conversation. |
| Busy or pending message | No edit/resend action. Copy remains available. |
| Edit with existing draft | Confirm; cancellation preserves text and attachments. |
| Direct resend fails | Preserve the independent draft and expose retry. |
| A second message is sent | Earlier messages retain their source and attachments. |
| Attachment-only message reopens | Keep empty source text and the real paths. |
| Width 320 / text scale 1.3 | No overflow or touching selector groups. |
| Selected model missing / loading / empty / failed | Retain model ID and effort in chip, menu and send. |
| Null model with available catalog | Keep route default; do not pick the first entry. |
| Catalog HTTP 401 / other failure | Show sign-in / load-failure reason, retaining settings choices. |
| Catalog retry after sign-out | Ignore the prior response; preserve composer selection. |
| Prior-token catalog completes after the new request | Keep new memory/disk cache; serialize no token. |

## 5. Good / Base / Bad Cases

Good: a message with an attached file reopens with raw text and its real path,
then resends without consuming another draft. Base: legacy text-only messages
still copy and edit. Bad: parsing an attachment list out of rendered text or
rebuilding one facade for every concurrent tap.

Good: a failed catalog exposes its typed status alongside the usable configured
model. Base: a legacy runtime still works through `models()`. Bad: infer catalog
success from a nonempty settings fallback or overwrite a retained model with
the first returned option.

## 6. Tests Required

Run store/runtime/facade/metadata suites, composer and composer-state suites,
transcript and pane suites, editor embedding/sidebar/topbar suites, and file
explorer/workspace regressions. Check variable-height prepend geometry,
per-session drafts, pending/busy menus and attachment replacement. Inspect
320/360/424 layouts, both themes and scale 1.3. Desktop synthetic benchmarks do
not establish device speed; label their scope and separately inspect OHOS.
Run only on GitHub-hosted Actions. Model cases belong in the existing composer,
workbench pane and facade suites. Assert retained IDs/efforts, null settings
selection, all three Studio locales, retry callbacks, sign-out response fences,
real runtime HTTP 503/401 with and without configured choices, fallback API
compatibility, cache behavior, direct/relay defaults, prior-token late writes,
credential-free cache bytes and outgoing model/effort fields.
Candidate coverage must pass hosted checks before claiming validation.

Session refresh widget tests must exercise the real refresh button and retain
the broadcast stream fixture. `HarnessHub.refresh` awaits subscription
cancellation before resubscribing. After the tap, allow one real event-loop turn
through `tester.runAsync`, then pump the widget before asserting the new
subscription and cleared error. Fake-clock pumps alone do not flush every
root-zone cancellation continuation. Do not await the whole refresh operation
inside `runAsync` or replace production callbacks to accommodate a test clock.

## 7. Wrong vs Correct

Wrong: collect multiple large history candidates before checking the newest,
or use a fixed candidate cap that skips valid older history. Correct: decode
candidate records during reverse scanning and stop at the first valid snapshot.

Wrong: put a second Files/Sessions strip above the file card. Correct: render
the switch and context actions in the original card header.

Wrong: populate a missing selected ID from the catalog during widget init/update.
Correct: display the retained ID, keep reasoning effort and report catalog status
separately. Let an explicit user selection change the outgoing model.
