# Agent conversation UI

Provider-neutral conversation models, bounded view-state paging, shared lazy
rows and workspace presentation. Source adapters depend inward on this
folder. It must not import `harness`, `remote_control`, `vibe_coding` or editor
code. Current delivery is local-first; remote integration is deferred.

Import `package:qfli_studio_core/agent_ui/agent_ui.dart` for the public surface,
or import a model/controller directly when presentation is not needed.

## Frozen event model

`AgentConversationEvent` preserves the constructor in the task's frozen API.
Kinds: `user`, `assistant`, `reasoning`, `plan`, `toolCall`, `toolResult`,
`fileChange`, `approval`, `system`, `unknown`. Statuses: `queued`, `running`,
`completed`, `error`, `cancelled`, `unknown`.

- IDs are nonempty, stable source IDs, unique inside the exact session binding.
  History and live delivery must use the same IDs. Never use list positions,
  display titles or working directories as identity.
- Events and pages are ordered oldest-to-newest by the source. Timestamps are
  optional facts, not ordering keys. Do not fabricate reasoning or metadata.
- Live deliveries contain full event snapshots. Adapters assemble incremental
  text deltas before delivering a replacement with the same ID.
- `durationMs`, `at`, additions and deletions may be null. Null means unknown;
  zero remains a real zero. JSON uses ISO 8601 dates and enum names above.
- Unknown enum names survive through `rawKind`/`rawStatus`. Unknown JSON fields
  survive in `extra`, including nested extension content. JSON decoders reject
  malformed known fields instead of silently dropping their content. Adapters
  must surface such failures or retain the raw source as an `unknown` event.
- `detailsAvailable` is explicit source availability. It does not authorize
  arbitrary file reads or require hidden detail layout. Keep large details
  lazy and retrieve them through a source-owned, scoped operation.
- `copyWith` retains omitted optional fields. Passing explicit null clears an
  optional field. Constructor lists/maps are immutable by convention; decoded
  lists/maps and published controller event lists are unmodifiable.

## Exact identity

`AgentSessionIdentity` requires `hostId`, `providerId` and `sessionId`, with
optional opaque `sourceKind`/`sourceRef`. Equality, hash and `key` include all
five. The key is a JSON tuple, avoiding delimiter collisions and distinguishing
null from empty source values. It is not a path. Preserve branch/leaf identity
from the source; do not guess a session from cwd, title or the newest file.

## Bounded source contract

```dart
Future<AgentConversationPage> loadPage({
  required AgentSessionIdentity session,
  required int limit,
  String? beforeCursor,
});
```

A null cursor requests a recent tail of at most `limit` events. Each page is
`AgentConversationPage(events: ..., beforeCursor: ..., hasEarlier: ...)`.
An earlier cursor is opaque, exclusive and scoped to the full session binding.
When `hasEarlier` is true it must be non-null and must advance to a cursor not
already consumed in this open generation. The controller detects repeats and
cycles; the adapter guarantees monotonic source progress because opaque cursors
cannot be numerically compared. An empty page may advance the cursor across
non-display source records. The controller never auto-drains pages.

The adapter must bound bytes/records **before** parsing and decoding. Reading
all history and then taking `limit` rows does not satisfy this contract. Source
rotation, oversized/partial records, transport bounds and detail retrieval
remain adapter responsibilities. Never omit content behind a cursor silently.
A response exceeding the requested event limit fails explicitly, preserving
the prior events/cursor for retry rather than truncating and losing records.

## Controller usage and races

```dart
final controller = AgentConversationController(loadPage: loadPage);
final opening = controller.open(identity);
final generation = controller.generation; // Capture before awaiting anything.
// Capture identity and generation in this binding's source callback.
final subscription = sourceEvents.listen((events) {
  controller.applyLive(identity, events, generation: generation);
});
await opening;
// Inspect controller.error; source failures do not throw from open().
```

- `open` advances generation synchronously and clears old content before
  notification or source work. A-B-A late responses cannot change the new A.
- Same-session concurrent opens share their future. A successful active
  session is retained. `force: true` opens a fresh generation. A failed open
  can be retried with `open` or `retry`; retry also advances generation.
- `applyLive` rejects stale generations even when the identity is unchanged.
  Capture generation when binding, not by reading it inside an old callback.
  Updates replace stable IDs in place; new IDs append in source order. Live
  updates arriving during a history read win over its older snapshots. Initial
  history establishes page-ID order, then appends live-only IDs. Earlier pages
  prepend only unseen IDs, retaining every visible row's relative position.
- `loadEarlier` performs one bounded read. Concurrent calls share a future.
  `earlierError` retains events and cursor; `retry` repeats the failed page.
  Initial failures are exposed as `error`. Both have stack-trace getters.
- Events grow only with explicit paging and actual live delivery. There is no
  automatic history drain, cross-session cache or silent loaded-event eviction.
  Defaults: 80 events per page, maximum configured page size 200. Invalid size
  configuration is rejected rather than clamped silently.
- `clear` and `dispose` invalidate all outstanding callbacks. They do not stop
  a process, cancel source I/O, detach a lease or close someone else's stream.
  The adapter/view owns subscription cancellation and resource lifetime.

The shared timeline receives controller events/loading state and an
`onLoadEarlier` callback. Widgets own expansion and scroll retention; the
controller never creates widgets, parses provider logs or manages drafts.

## Verification boundary

No local analyzer, formatter, test, build, product execution or dependency
operation is allowed. GitHub-hosted checks must cover A-B-A races, initial and
earlier retries, duplicate opens, stale live delivery, stable-ID replay,
overlap ordering, cursor cycles, source errors, oversized pages, and JSON
round trips with unknown content/null facts. Reader byte/record bounds and
widget layout regressions are separate gates. Source inspection alone is not
passing validation or physical-device performance acceptance.
