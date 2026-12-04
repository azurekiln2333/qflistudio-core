# Shared toolchain contracts

## Scope and trigger

Apply when editing `lib/interop/` toolchain APIs, the shared receiver under
`interop/ohos/receiver/v1/`, or their hosted generators and adapters. Frozen
Next contract `67b384e0be946af43796852ceb920f15ee0b5c42` (amendment 5)
governs wire values; amendment 3 canonical byte vectors remain unchanged.
Source/API review and hosted checks do not establish device or release acceptance.

## Signatures

- `ToolchainCapabilities.decode(List<int>)` validates the entire capability document.
- `ToolchainProducts` supplies identity lookup, not installed support.
- `ToolchainDispatcher.start(...)` returns `ToolchainOperation` synchronously.
- `ToolchainLauncher` returns `Future<ToolchainProcess>`; its byte streams retain
  output produced before the future completes and before listeners attach.
- `ToolchainOperation.result`, `done`, and `cancel()` describe different states.
- `ProductCodeFormatter.start(CodeFormatRequest)` returns an immediate operation
  over a captured `CodeDocumentSnapshot`; only successful `done` proves cleanup.
- `sync_ohos_receiver.py --sync|--check --core-ref <full-SHA>` reads exact Git blobs.
- `sync_dart_toolchain.py --core-ref <full-SHA> --package-root <dir> --sync|--check`
  exports `qfli_toolchain` for a standalone Dart process. The executing script
  must be byte-identical to the script blob at the specified commit.
- `ReceiverPreparationControl` exposes the original `deadlineMs`,
  `stopReason()` and `onStop(listener) -> unsubscribe`. The same admission-owned
  control accompanies identity, stage creation, archive copy, materialization
  and finite-input preparation.

## Contracts

The standalone Dart package uses seven allowlisted Git blobs under `lib/interop`.
Preserve each blob's bytes and relative imports. The public barrel exports the
four protocol, JSONL, capability and catalog libraries and selectively exports
`StrictJsonNull`. Drivers can distinguish a JSON null value from an absent key
without a second parse. Pub resolution takes place in the separate consumer
directory, with a path dependency on the generated package. Record the exact
distribution commit and digest of `CORE-DART-SOURCE-MANIFEST.json` with the
consumer commit. Keep the application's existing Flutter imports in its process.

Capabilities reject duplicate decoded keys, invalid UTF-8/scalars, NUL and
fractional/exponent integer fields. Canonical object keys sort by Unicode scalar
value, recursively; array order is retained. The size ceiling applies to canonical
UTF-8. Execute the frozen four byte/digest vectors in both implementations.

Engine and artifact IDs require the complete decoded string to contain 1..64
visible ASCII characters (U+0021..U+007E). Slash, backslash, quote and colon are
opaque ID characters, never path, URI or shell input. Preserve exact identity,
duplicate rejection and advertised SQL engine membership. Validate separate
path/type/command fields with their existing grammars. Next owns Archive.id;
Core supplies no installed-archive parser.

Android lease package names fullmatch
`[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+` after JSON decoding,
with 3..223 ASCII bytes. Match and count decoded values, preserving exact case.
Keep grammar, Next catalog/installed identity and first-event correlation as
separate stages. OHOS bundles and release test-record limits are independent.

Request syntax retains numeric lexemes and escaped NUL until trusted correlation
and semantic validation. Do not reuse capability rejection as the request parser.

Register session, generation and deadline before launch. Buffer early output;
never expose an unbounded or lossy broadcast startup stream. A terminal event
callback is provisional until actual process exit and stream/resource cleanup.
Cancellation latches intent; it cannot invent confirmed termination. Preserve the
lane and owned resources when cleanup is unconfirmed.

Notify preparation stop listeners synchronously after latching the reason and
publishing the cleanup promise. Polling the control rechecks the original
monotonic deadline. A preparation promise settles only after its actual I/O
quiesces; racing a stop notification against live I/O is not cleanup. A failed
stage creator cleans partial allocations before rejecting, or returns an owned
stage for the host to release. Stage release itself is uncancelled. Uncooperative
preparation retains the busy slot and cannot produce confirmed stop.

`startRuntime` returns its stop handle synchronously. Artifact publication is
accepted only after that return; synchronous publication inside the call rejects.

Preview descriptors are untrusted metadata. A caller-supplied binding validator
must authorize readiness. Missing validation cannot produce a usable preview.
Unfrozen HTTP proposals add no receiver or JSONL fields.

Catalog rows infer neither capabilities nor Ability routes. Command lookup is
builtin-first, uses trusted installed snapshots supplied by Next, and refuses
ambiguous external names. Core does not verify installed packages or launch aliases.

## Validation and error matrix

| Input or event | Required result |
| --- | --- |
| Duplicate escaped-equivalent key | Reject before map overwrite |
| Request semantic NUL or fractional timeout | Preserve parsing, reject after correlation |
| Unknown capability field or invalid queryModes | Reject whole document |
| Valid opaque ID with independently invalid artifact path | Reject the path |
| Trailing LF, space, DEL, non-ASCII or 65-character ID | Reject the whole ID |
| Valid-shaped 224-byte lease package, including escaped spelling | Reject lease syntax before acceptance |
| Valid different package in first accepted event | Correlation failure; never retarget |
| Prior generation callback | Ignore; do not mutate current session |
| Cancel result without cleanup | Retain cleanup fence and lane |
| Cancel or timeout during preparation | Notify control; await I/O quiescence and stage release |
| Late stop listener or delayed watchdog | Deliver the latched reason once; retain original deadline |
| Artifact publication before runtime handle return | Reject publication |
| Preview without binding validator | Unavailable readiness |
| Unexpected synchronized receiver file | Refuse sync; never delete it |
| Exporter absent at pin or executing bytes differ | Fail before package writes |
| Missing or changed standalone package file | Report drift on read-only `--check` |
| Unexpected package file, directory or link | Preserve the entry and refuse sync |
| Note direct front key absent or its value is false or a string | Standalone driver fixture returns correlated `bad_request` after `accepted` |

## Good, base and bad cases

- Good: capture unsaved bytes synchronously, retain immutable overlays, and let
  Next materialize and lease the Android snapshot through confirmed cleanup.
- Base: no product formatter keeps the existing synchronous formatter.
- Bad: reread source from disk after capture, infer installed support from identity,
  or reinterpret a returned cancellation future as process-tree termination.

## Required tests

Exercise the standalone distribution on a GitHub-hosted runner using a sibling
consumer's actual pub resolution. Analyze the package library and consumer,
reuse the three protocol/JSONL/capability test suites with only test import
changes, and run a compiled public-barrel executable. Recheck the package after
compilation. A private renderer-frame or Flutter-root test alone does not cover
this boundary.

Cover A46 package 3/222/223/224/256-byte edges, decoded escape equivalence,
case distinction, malformed values and first-event lease mismatch. Cover exact
canonical bytes/digests, nested duplicates, lexical number and NUL
boundaries, startup output before launcher return, cancel/deadline/late-launch
races, provisional terminal events, preview binding failures,
preparation cancellation at every port, listener reentry/throw/unsubscribe,
uncooperative I/O, partial-stage cleanup and runtime publication timing. Preserve legacy
interop tests. Generation must be deterministic and `--check` must not repair.
Run all validation on GitHub-hosted runners. Node behavior tests over staged
production source are distinct from genuine SDK ArkTS compilation and device tests.

## Wrong versus correct

Wrong: expose bare broadcast stdout before the dispatcher can subscribe, then
accept an incomplete sequence or claim a cancellation proves cleanup.

Correct: buffer from process registration, enforce the accepted-first sequence,
and settle cleanup only from the actual process/stream/resource completion fence.
