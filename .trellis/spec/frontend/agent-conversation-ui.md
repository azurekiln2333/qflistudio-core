# Shared Agent conversations and local loading

## 1. Scope / Trigger

Apply when changing Agent timelines, local session loading, standalone PC/tablet
navigation or Herdr workspace presentation. The implementation lives under
lib/agent_ui with source adapters outside that directory. Current work is the
local wave; remote integration follows its cloud gate. Validation is pending.

## 2. Signatures

- AgentConversationEvent: stable id, kind, text, optional summary/at/durationMs,
  turnId/parentId/toolCallId/toolName, status, plan, files, detailsAvailable.
- AgentSessionIdentity(hostId, providerId, sessionId, sourceKind?, sourceRef?):
  key encodes the exact tuple without delimiter collisions.
- AgentConversationPage(events, beforeCursor?, hasEarlier=false): source order
  from oldest to newest, bounded by the requested limit.
- AgentConversationController(loadPage, pageSize=80, maxPageSize=200): open,
  loadEarlier, retry, clear and applyLive(identity, events, generation: token).
- AgentConversationTimeline(events, sessionKey, hasEarlier, loadingEarlier,
  onLoadEarlier, onOpenFile, liveTextOf, padding, trailingBuilder).
- AgentConversationEventTile(event, initiallyExpanded, expanded?,
  onExpansionChanged?, onOpenFile, fileExists, liveText, trailingBuilder): a
  nullable controlled expansion follows the default until the user chooses.
- HarnessSessionViewHost.openView(sessionId) returns one independently owned
  handle; HarnessSessionActivityHandle.setViewActive pauses view work.
- HarnessPagedTranscriptHandle.readTranscriptPage(limit: 80, beforeCursor:)
  preserves raw TranscriptEvent approvals and optional conversationEvent.
- resolveExactLocalTranscriptSource(source:, homeDirectory:) resolves an
  evidenced tuple to a file without changing its identity.
- TranscriptLogReader.readPage(filePath, limit:, beforeCursor:, maxBytes:),
  startDelta(filePath, fromOffset:) and readDelta(filePath, cursor,
  maxBytes:, maxRecords:) separate bounded pages from append continuations.

## 3. Contracts

The agent_ui directory cannot import remote_control, harness, vibe_coding or
editor modules. Provider adapters depend inward and preserve stable event IDs.
Source identity is separate from a pane operation target. A pane can acquire a
new Agent occupant while retaining its pane ID; never use cwd/title or the
newest log file as proof that the conversation is the same.

Only show recorded reasoning and supplied timing/counts. Null metadata means
unknown. Preserve source event order instead of sorting by timestamp or status.
An unknown event remains displayable; it is not silently dropped.

open advances generation synchronously before awaiting data. Live subscriptions
capture that generation when binding. A-B-A switching does not make an old A
response current. Initial and earlier failures remain visible and retryable.
Earlier pages prepend unseen IDs without moving existing rows. Live content
wins over an older overlapping response. Source adapters own opaque exclusive
cursors and bounded I/O before decoding, not a take(limit) after a full read.

Collapsed bodies must not be constructed or laid out. Preserve expansion by
session/event identity even when a lazy row leaves the viewport. Large live
text updates only its row. Prepending variable-height history preserves the
reading position; auto-follow applies only while already at the bottom.
Pending approval/question controls remain available outside collapsed detail.

Center transcript content within 760 logical pixels, with responsive horizontal
padding, normal body line height and comfortable message/group gaps. Only user
messages use a light bubble. Process headers use transparent Material without
cards, fills, shadows, rounded borders or outer frames. The expanded process
section uses an indented fine left rule.

Keep final answers, errors, approvals/questions and file paths with recorded
addition/deletion counts directly visible. Fold only process detail. Adjacent
process events may share a group only when their known turn and parent match;
top-level events with the same known turn qualify. A tool-call ID alone is not
group identity. File-bearing events remain independent visible rows. Summaries
use actual tool names and supplied facts; never add overlapping durations.

The timeline owns explicit event choices and per-member group choices for the
session. Preserve them across event replacement, regrouping, singleton/group
transitions, prepends, eviction and lazy disposal. A session change resets them.
Without a user choice, open the latest running child and close completed detail.
An actual mounted child anchors reading position inside a tall expanded group.

Keep unchanged message snapshots and projections stable. A status-only notify
must not rebuild the entire transcript. Use a direct ID lookup for live text.
Opening only a recent page must not choose new message IDs from that page's
length. Persist newly allocated IDs verbatim across reopen and backward paging.

Standalone PC/tablet reading does not register an editor project or start an
editor. Phone routing remains compatible. A view owns its own lease; closing
or evicting it must not detach another page or stop the real Agent. Hidden
retained views stop unnecessary layout and polling while preserving final
output. Late callbacks cannot mutate a replacement view or decoder.

Legacy handles returned by `HarnessHub.openSession` are shared through the
hub's active-session cache. `TaskWorkPage` and `HubSessionView` use one owner
registry for these handles. A stale open may close the active handle only when
no view has claimed it. A non-owner release must not call `detach()` on a
shared legacy handle. Independent `openView` handles keep their owner-scoped
detach path.

Herdr workspace/tab/pane order is authoritative. Before mutations, verify the
source and any selected target still have the expected binding. Never replay
a mutation after a lost response. Maintain one mutation lane across visibility
changes. Refresh failures must clear loading even if a source throws before
its first await. Resume must replay a valid snapshot after polling was paused.

Exact local resolution supports Pi path/herdr:pi and Codex id/herdr:codex.
Explicit existing local file forms remain compatible. Unknown tuples return
null without I/O. Supported malformed, missing, ambiguous or unreadable sources
throw; never replace such errors with a guessed source or terminal fallback.
Codex resolution checks the exact UUID filename and first session_meta ID under
the sessions directory. It bounds directory entries, depth and header bytes.
Keep the original source tuple in leases/cursors and the resolved path for I/O.
Source-bound readers serve only that exact view. Their discovery API rejects
before I/O; unbound readers discover sessions. Never stamp a bound tuple onto
neighboring files returned by a directory scan.

Append cursors retain partial JSON/UTF-8, buffered records and within-record
events. An unchanged file stamp cannot bypass pending work. A complete final
record without LF emits once. Detected replacement/truncation and Pi leaf switches
invalidate the old view rather than merging unrelated ancestry. Same-size
modified/changed timestamp changes invalidate both live and history cursors.
Check the fixed byte fence before the unchanged-stamp shortcut and again after
parsing. The supported logs are append-only: portable stat plus bounded samples
cannot prove whole-file immutability if a producer rewrites unsampled bytes
while preserving all observed metadata. Do not claim arbitrary rewrite detection
or rescan entire histories on every poll. Empty bounded
history windows advance their cursor when older history remains. Oversized
records expose unavailable content explicitly instead of silently losing it.
All these reader behaviors remain subject to the final hosted integration gate.

## 4. Validation & Error Matrix

| Condition | Required result |
| --- | --- |
| A-B-A while initial page is pending | Old A cannot replace current A. |
| Earlier page overlaps live IDs | Preserve current order and live content. |
| Source cursor repeats or cycles | Expose error; retain current content. |
| Source synchronous refresh failure | Clear loading and allow retry. |
| Same pane has a new Agent/session branch | Reject old binding and reopen explicitly. |
| Hidden view's stream completes | Preserve buffered final text. |
| Late decoder/poll callback after replacement | No update of replacement state. |
| Long file has no appended bytes | Avoid repeating historical decode. |
| Producer stops after a large burst | Drain buffered records across batches. |
| Hide/resume during an in-flight read | Preserve output and the polling lane. |
| Pi appends a sibling of the selected leaf | Invalidate old ancestry; reopen. |
| Partial/oversized JSONL record | Preserve explicit correctness/continuation state. |
| Collapsed tool has large output | No hidden text/diff layout. |
| Group completes after manual expansion | Preserve the user choice. |
| Group completes without a user choice | Close process detail; keep results visible. |
| History prepends into a group | Keep event-level reading position and choices. |
| File path appears in a collapsed tool | Open the exact path without opening detail. |

## 5. Good / Base / Bad Cases

Good: opening a large local conversation reads a recent page, renders lazy
rows, then prepends older messages without moving the current reading position.
Base: a legacy TranscriptEvent still displays through its compatible adapter.
Bad: silently truncate history, infer session from cwd, or dispose a shared
cached handle as though it belonged to one route.

## 6. Tests Required

Run only on GitHub-hosted Actions. Cover controller generation/error/cursor
rules, lazy detail construction, expansion persistence, variable-height prepend,
live bottom following, store reopen IDs, incremental file reads, partial records,
view leases, exact Herdr identity and suspended terminal replay. Existing
edit/resend/attachment/approval and phone navigation suites remain required.
Capture paired baseline/candidate timeline screenshots at 390x844 and 1440x900
on GitHub. Use identical event fixtures, restore all three timeline/tile/text
candidate files after baseline capture, and link the hosted four-PNG artifact
from the PR. Include full viewport, final answer and recorded file counts.
Record exact App/Core SHAs and run conclusions. Cloud checks do not establish
physical-device latency or production-signing acceptance.

## 7. Wrong vs Correct

Wrong: read a 512KB tail every polling tick, decode it, then discard old IDs.
Correct: detect unchanged files and read append ranges with correct partial
record and rotation handling.

Wrong: create IDs from visibleMessages.length after opening a tail page.
Correct: allocate collision-resistant IDs independently of the loaded page.

Wrong: infer a shared process group from a tool-call ID or hide file actions
inside output detail. Correct: group adjacent same-turn/same-parent process
events and leave actionable results visible.
