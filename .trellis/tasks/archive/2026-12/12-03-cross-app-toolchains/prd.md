# Shared cross-app toolchain contracts

## Goal

Give QFLI applications one strict platform-specific toolchain contract and one shared OHOS receiver. Language repositories receive a reviewed source candidate first, then the accepted merged Core SHA, exported APIs and hosted run IDs.

## Approved contract and ownership

Current authority: Next revision 1 amendment 5,
`67b384e0be946af43796852ceb920f15ee0b5c42`, design blob
`40c81bc0e2da3c9339ecaab8c0069627d92c637a`. It fixes the decoded Android
lease package grammar and 3..223-byte limit with A46 hosted vectors. Amendment 4
opaque IDs and A45 remain in force; fields, schema and protocol stay intact.
The predecessor implementation authorization and canonical vectors below remain
applicable. HTTP and OHOS transport proposals remain unadopted.

The user approved Core cross-app work after product rollout and authorized implementation after the Next contract freeze. The source is Next commit `2ceb001003b4185b01544242116bb7fb0d07e1e4`, revision 1 amendment 3. Its design blob is `8117175f49c174d190b340e29d4851a4bc8dba34`; its implementation-plan blob is `c5eb251fbd2a0a9fbdd7443fd0b24914a45c1d77`.

Core owns codec/catalog/caller code, shared OHOS receiver source, synchronization/provenance and tests. Next owns discovery, installed snapshot validation, Android supervision and application integration. Language owners own runtime adapters, packaging and capability inputs. Release owns signing and promotion. Report schema conflicts to Next before changing the frozen contract.

## Requirements

| ID | Required behavior |
| --- | --- |
| S3-1 | Parse the closed capability schema strictly. Reject duplicate keys, floating values, unknown fields/enums, invalid Unicode/NUL and oversized canonical content. Canonicalize deterministically and project only the current platform. |
| S3-2 | Supply the eleven-product catalog and derive Android queries and OHOS identities from one source. Unknown or unavailable data must not become runnable support. |
| S3-3 | Preserve legacy qfli-interop/1 decoding and payload-free Java probing. Negotiate revision 1 before new actions and enforce amended scalar/session/stdin/result contracts. |
| S3-4 | Provide bounded JSONL parsing/correlation and cancellable Dart dispatch. Register session/generation/deadline before asynchronous work and report real terminal/output states. |
| S3-5 | Deliver shared authenticated OHOS receiver source, bounded ready queue, authoritative generation/busy state, exactly-once terminal lifecycle, payload validation and cleanup-owned stop acknowledgement. |
| S3-6 | Enforce expiry-only 15-minute artifact grants and preview lifetime. Reject untrusted callers before state mutation/callback. Distinguish receiver identity and session token. |
| S3-7 | Supply deterministic receiver synchronization/provenance and executable hosted tests. Source inspection does not establish device execution. |
| S3-8 | Add an optional asynchronous cancellable product formatter using captured unsaved input and stale-result protection. Let a product replace the common JSON tool entry. Keep synchronous defaults and incremental parsing. |

## Acceptance criteria

- Core and consumer PR workflows pass at the exact implementation head, followed by merge-SHA verification.
- Hosted vectors cover canonical bytes/digests, strict rejection, platform separation, legacy compatibility, JSONL bounds/order, authentication and queue/cancel/timeout races.
- Receiver synchronization reproduces exact source bytes with immutable provenance; tampered inputs fail hosted checks.
- Formatting tests preserve newer edits, cancel on document changes and use captured unsaved text. Tool replacement leaves one intended JSON entry.
- Language handoff identifies codec/catalog/caller/receiver/sync exports, reviewed source SHA, accepted merge SHA and run IDs separately.
- Next/language/release execution and packaging gates remain distinct from Core acceptance.

## Constraints and integration order

Finish rollout first. Preserve timeline and Next-owned CLI history and ownership. Reconcile accepted main before implementation. The frozen contract and synthetic examples are not implementation receipts.

Read/edit text locally; run all product validation on GitHub-hosted runners. Root owns Git and merge order. Commit/push each completed change, use a code PR and recycle accepted worktrees without deleting files. Do not invent capabilities, API receipts or release eligibility.
