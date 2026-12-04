# Implement: shared cross-app toolchain contracts

Current authority: Next amendment 5 `67b384e0be946af43796852ceb920f15ee0b5c42`.
Exact design/implement/review blobs: `40c81bc0e2da3c9339ecaab8c0069627d92c637a`,
`cc147c9026accc8ce5632305d81b9c73c28178cc`,
`2a0be7a9317f6caf8ad8f40047a21e12ffec86a0`. Add the 223-byte decoded ceiling
to the existing Android lease grammar and A46 tests in the focused protocol suite.
Keep lexical rejection, Next identity checks and accepted-event correlation
separate. No OHOS grammar, catalog membership or wire change is authorized.

Amendment 4 `bd9a9e5fd29ed2fbdaef3309efb719ea43fcbfcd` remains in force.
Root read its exact design/implement/review receipt. Align only the two narrower
artifact-ID validators and run A45 decoded token vectors in Dart and production
receiver tests. The existing non-multiline OHOS engine expression already matches
the entire decoded value; retain it and add regression vectors. Installed Archive.id
is Next's boundary. Preserve closed schemas, independent paths and SQL membership.
The amendment-3 work below remains the implementation foundation.

Status: reviewed plan under existing user implementation authorization. Frozen
contract `2ceb001003b4185b01544242116bb7fb0d07e1e4`. Root owns Git, PRs,
workflow edits and merge order. Product validation runs only on GitHub-hosted
runners. Local source editing, Git, metadata and text/hash inspection are allowed.

## 0. Preconditions

- Rollout `c2c3dd7` merged, nine jobs green (root-reported).
- Exact amendment-3 design/plan/receipt/vectors read; prior questions 1-2 resolved.
- Branch `feat/cross-app-toolchains` from accepted `main`; one commit per step.
- Reconcile accepted rollout/timeline main `f1e3b5d` before source implementation.

## 1. p2 — capability codec and catalog

1. `lib/interop/interop_capabilities.dart`: strict UTF-8, duplicate-key-
   preserving parse, closed-schema and cross-field validation, immutable models,
   `profile(platform)` projection, one internal escape policy, 16 KiB check.
2. `interop/catalog/toolchain-products.json`: eleven identity records only;
   ability names and suffixes stay empty until an owner source revision exists.
3. p2 owns the Dart identity facade/data; p8 owns catalog generator/checker and
   consumer exports. Agree output paths before either edits generated data.
4. `lib/interop/toolchain_catalog.dart` facade and additive barrel
   `lib/interop/interop_toolchain.dart`.
5. Leave `InteropTargets`, `InteropStudio`, `InteropRunner.supports` untouched.

Tests: `interop_capabilities_test.dart`, `toolchain_catalog_test.dart`,
`interop_legacy_compat_test.dart`. Cover duplicates at every level, float and
exponent integers, NUL, unpaired surrogates, unknown enums, list uniqueness,
16 KiB and +1, projection isolation, eleven exact extension/bundle IDs,
deterministic regeneration, ambiguous aliases, and unchanged legacy routing
including `main.go` returning null.

Gate: `core-check` and consumer jobs green. Execute all normative amendment-3 vectors.

## 2. p5 — JSONL framing, correlation, dispatch

1. `lib/interop/toolchain_protocol.dart` (closed event, lease, limits, error
   codes) and `lib/interop/interop_jsonl.dart`.
2. Incremental bounded framing with multibyte carry, then the state machine:
   first `accepted`, `seq` from 1, closed payloads, one terminal, `finish()`
   consistent with process exit and confirmed stop.
3. `ToolchainDispatcher`: register session/generation/deadline before launch,
   cancellable result, distinct `cancelled`/`timedOut`/`protocolFailed`, no
   fabricated stop.
4. Add nothing to `InteropEventKind`; keep OHOS parsing separate.

Tests: `interop_jsonl_test.dart`, `toolchain_dispatch_test.dart`. Frames at
max-1/max/max+1 including LF, split multibyte rune, 4096-byte chunk edge, 1 MiB
and 8192-event edges, seq gap/reorder/session mismatch, duplicate and
post-terminal frames, EOF without terminal, exit mismatch, lease mismatch,
truncation with continued drain, cancel during start, deadline before first
frame, late frames after cancel.

Gate: `core-check` `check` job green.

## 3. p3 — OHOS receiver over injected ports

1. `interop/ohos/receiver/v1/{types,identity,request_codec,session_registry,
   payload_grants,event_writer,receiver_host,index}.ets`, no OHOS SDK import.
2. `identity.ets`: pure normalization of bundle/UID/token, number and strict
   decimal-string forms, reject negative, empty, malformed, overflow.
3. `receiver_host.ets`: authenticate before mutation, one pending item, busy,
   recheck deadline and generation after each await, one terminal,
   cleanup-fenced `confirmedStop`, fixed reply target.
4. `payload_grants.ets`: 900000 ms on injected monotonic time, no renewal,
   fail-closed restart, owned-data-only idempotent cleanup.
5. `event_writer.ets`: 4 KiB UTF-8 Unicode-safe bound, strict `resultJson`
   `{status,exitCode,confirmedStop,reason,outputTruncated}`.
6. Ports stay narrow: clock, input copy, grant create/revoke, runtime stop,
   reply, payload validation.

Tests in `tool/interop/tests/` against production modules with fake ports:
cold and warm unauthenticated Want mutates nothing; spoofed `callerBundle`
ignored; first request fills the slot; second gets `busy`; readiness wait
consumes the deadline; cancel before dispatch never runs; cancel after dispatch
needs the exact binding; stale generation cannot complete; one terminal only
after stop plus cleanup; unconfirmed stop reports `stop_unconfirmed`; grant
expiry just-before/at/after, no renewal, lost epoch expires, repeat cleanup is
idempotent.

Gate: hosted ArkTS harness job wired by root; job green. No device claim.

## 4. p4 — JSON formatter hook and tool slot

1. `lib/services/code_formatting.dart`: `ProductCodeFormatter`,
   `CodeFormatRequest`, `CodeFormatOperation`, `CodeFormatResult`,
   `CodeFormatStop`, reusing `CodeDocumentSnapshot`.
2. Nullable `StudioProfile.codeFormatter` plus re-export; keep every existing
   constructor default.
3. `editor_page.dart`: `_formatTicket`/`_formatGeneration`, guards →
   applicability → synchronous fallback → lane admission, one `try`/`catch`,
   120 s watchdog, cancel on tab/owner/revision/text/composition/dispose, apply
   fence with no await before the setter, apply only after `done`.
4. `EditorQuickBarSource`: optional `onCancelFormat`, `cancel_format` in the
   workbench menu, quick bar and short-height fallback; enable only for an
   applicable busy provider.
5. `tools_grid.dart`: `ToolDefinition.id`, `ToolsGrid.commonToolOverrides`,
   `CommonToolIds.json`, pre-render replacement, `ArgumentError` on unknown key
   or contradictory ID.

Tests: `editor_product_formatter_test.dart`, `editor_quick_bar_test.dart`,
`tools_grid_test.dart`, `studio_profile_test.dart`. Cover null and unhandled
fallback while a cancelled JSON `done` is unsettled; captured unsaved text over
stale disk; path normalization; throws from `supportsFile` and `start`; edit,
edit-then-undo, tab switch, close/reopen, owner remove/re-add, composition,
dispose; cancel races and unconfirmed stop; timeout; every entry point
(`Ctrl/Meta+I`, phone card, fallback, menu); one JSON slot with preserved ID
after reload; other eight cards unchanged. Gate: `core-check` `check` green,
including the complete existing suite.

## 5. p8 — sync, generators, harness wiring

1. `tool/interop/generate_catalog.py --check` and
   `tool/interop/sync_ohos_receiver.py --sync|--check`, writing
   `CORE-SOURCE-MANIFEST.json` and `CORE-SOURCE.sha256`.
2. Emit the ArkTS/query consumer export from the same canonical input and report
   the required job definition to root, who edits
   `.github/workflows/core-check.yml`. No workflow edit here.
3. Tests in `tool/interop/tests/`: double generation is byte-identical,
   modified/missing/unexpected file fails `--check`, manifest digest recomputes,
   no timestamps, no self-inclusion.

Gate: generator/sync suite and ArkTS harness green at one head.

## 5a. p7 — pure command registry

1. Add `lib/interop/toolchain_commands.dart` and
   `test/toolchain_commands_test.dart`; coordinate p2 capability and p5 lease
   types before writing duplicate models.
2. Accept explicit argv and trusted installed-snapshot inputs. Resolve builtins
   first, require declared PIE entries, and reject ambiguous external names.
3. Replace snapshot sets atomically on update/removal. Preserve argv values;
   do not evaluate shell text or create aliases/processes.
4. Cover builtin priority, missing command, duplicate providers, unsafe command
   names/files, argument preservation and stale update/removal in hosted tests.

Next owns actual snapshot verification, PATH aliases and native supervision.
Root owns barrel export coordination and exact-head hosted acceptance.

## 6. Review and handoff

### Additive Android editor snapshot seam

Next supplied the reviewed source map at immutable `9bcb27e6d1ea457aff9dfcd5966689345335ea5e`,
`research/next-snapshot-implementation-plan.md` in its cross-app task. Core owns
the additive buffer input and callback seam; Next owns native inventory,
materialization, installed verification and cleanup lifetime.

- p7 owns `lib/interop/interop_project_snapshot.dart` and its focused test:
  an absolute lexically normalized Android/POSIX source root, relative entry,
  and deeply copied encoded buffer overlays. No disk reads or symlink trust.
- Overlays use the frozen 32 MiB/4096-file/64-component/240-relative-path-byte
  ceilings. Next counts the complete snapshot, including non-overlay files.
- After p4 releases editor ownership, root coordinates a separate source unit
  to synchronously encode every open selected-project buffer before any await,
  then invoke an explicitly configured snapshot callback. Legacy OHOS collector,
  wire, 256 KiB/64-file limits, and ordinary local-run save behavior stay intact.
- Callback registration and result/cleanup ownership must be explicit; source
  root limits must not be confused with the separate materialized driver root.
- Hosted regressions cover mutation isolation, unsaved/new entries, unrelated
  project exclusion, encoding preservation, and captured input during later edits.

- Required: every core-check and core-consumer-check job, plus ArkTS harness
  and generator/sync. Record run ID, attempt, head SHA, job conclusions.
- Handoff lists separately: codec/catalog/caller/receiver/sync exports, reviewed
  source SHA, accepted merge SHA, run IDs, open receipts, and unproven gates
  (identity injection, self-version, grants, runtime stop, preview, signing).
- No consumer pin change, language packaging or release eligibility claim.
- After accepted merge, detach and move the worktree with `git worktree move`
  into `E:\MyNewProjects\Temp\ARecyclerBin\`, then retire its branch references.

## 7. Rejection and rollback

Stop and report when a frozen enum or escape rule is needed by a shipping
vector; a change alters a legacy wire value; a fix touches CLI/host ownership or
a peer's uncommitted files; or a test passes only by truncating input, faking a
stop or treating identity as support. Roll back per chunk: revert that commit,
keep the barrel out of consumer imports, restore the catalog pair together.

## 8. Evidence table

| Field | Value |
| --- | --- |
| Contract commit / design blob | `67b384e0be946af43796852ceb920f15ee0b5c42` / `40c81bc0e2da3c9339ecaab8c0069627d92c637a` |
| Historical Core research commit | `dd5b62c60427d42f3314f73f8fc22ef5e17cec1c`; amendment-2 research, superseded by current amendment-5 authority |
| Source contributions | `03fc46d09481cb5003e9447cc251a56507ab5046` producer; `b8c1de9dd40f3c1bf68f251aae3ace90e34f89f5` preparation control |
| Reviewed PR source head | `552f57d416fb63e03f598b2da5f467275d46752f` |
| PR source gates | Core `47248193691` 9/9 SUCCESS; consumer `47248193725` 2/2 SUCCESS, attempt 1; executed synthetic checkout `44b58bde23f5c178ab6721c34b85dee37555af61` |
| Accepted merge SHA | `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524` |
| Actual merge Core gates | At the accepted merge, Core `47254204593` 9/9 SUCCESS, attempt 1; check `144777262008`, contract `144777261819`, genuine ArkTS `144777261962` SUCCESS |
| Actual merge consumer gates | At the accepted merge, consumer `47254204633` 2/2 SUCCESS, attempt 1; official `144777261710` and OHOS `144777262098` SUCCESS |
| Actual merge synchronization | `sourceRevision=97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`; canonical manifest SHA-256 `075d71ab737c731414a804c094583484210efeb0ddd045df2e9f045a68c497de`; compiler staging digest remains separate |
| Receipts | Amendment 5 is current authority; producer digest is 64 lowercase hex bytes with no LF; only `CORE-SOURCE.sha256` is LF-terminated. HTTP/Want transport, device identity, grants, runtime cleanup, signing and release remain separate gates. |

The full immutable acceptance evidence is in [the accepted merge receipt](research/accepted-merge-receipt.md).
