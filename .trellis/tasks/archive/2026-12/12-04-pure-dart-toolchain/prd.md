# Pure Dart toolchain distribution

## Goal

Let Note's standalone Dart driver import Core's existing protocol, JSONL and
capability implementation without resolving Flutter, plugins or vendored UI
dependencies. Keep one authored parser in Core.

## Authority and evidence

- User approved continuation after the concrete seven-file distribution plan on
  2026-12-04. The existing S3 task remains archived.
- Accepted implementation is `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524`.
  It does not contain the new exporter and is not a distribution acceptance pin.
- Note inventory is `1d57267c304817c29a53174e800c975451d2219f`:
  `tool/renderer/pubspec.yaml:1-9` is a separate Dart package. Its private framed
  renderer protocol is not Core JSONL (`src/backend_protocol.dart:25`).
- The inspected Note workflow selects Dart 3.14.0. Core declares Dart ^3.11.5.

## Requirements

1. Add a Core-owned exporter for the seven exact committed files below
   `lib/interop`: `toolchain_protocol.dart`, `interop_jsonl.dart`,
   `src/strict_json.dart`, `interop_capabilities.dart`,
   `src/capability_canonical_json.dart`, `toolchain_catalog.dart`, and
   `src/toolchain_products.g.dart`. Do not edit or relocate these source files.
2. Generate an ordinary unpublished `qfli_toolchain` package with SDK ^3.11.5,
   crypto ^3.0.6 and a public `qfli_toolchain.dart` barrel exporting the four
   public modules. Expose the existing `StrictJsonNull` type so an external
   driver can distinguish explicit JSON null from absence after a closed-key
   check. Preserve source bytes and relative imports.
3. A required full lowercase 40-hex Core revision identifies exporter, embedded
   templates and source blobs together. Verify executing exporter identity;
   read source from Git objects, never dirty source files. Reject revisions
   without the exporter. Record deterministic provenance for all output inputs.
4. `--check` is read-only and detects missing, modified and unexpected entries.
   `--sync` only writes owned output and refuses unexpected/unowned content,
   links, unsafe destinations and nonregular paths before its first write.
   Never delete user data. Keep generated package separate from fixture caches.
5. Consumers use a normal path dependency. A hosted sibling consumer fixture
   resolves packages, analyzes, runs preserved protocol/JSONL/capability tests
   and compiles/runs a real executable smoke through the public barrel. No
   fabricated package_config, manual parser implementation or Flutter root.

## Acceptance

- Hosted negative and determinism tests verify revision/tool identity, unchanged
  source bytes, dirty-source isolation, metadata/digest, no-repair check, refusal
  before mutation and safe ownership of the output directory.
- Standalone dependency evidence excludes Flutter, plugins, vendor and root Core.
  Through the public barrel, exercise a Note direct-preview fixture using
  Next amendment 5 §10. Cover the five explicitly null front fields, missing
  and mistyped values, integer tokens, and accepted then correlated bad_request.
  Reuse existing assertions via explicit test-import transformation only.
  Record actual Dart SDK, Core SHA and generated manifest digest. Check package
  inventory before and after fixture pub/test/compile commands.
- All existing Core/consumer jobs and the new portable job succeed on the exact
  PR head and actual accepted merge. Final docs distinguish source and accepted
  merge, exact hosted run/jobs and consumer-owned adoption gates.
- Retire the merged branch/worktree preserving files; latest main CI stays green.

## Exclusions

No wire/schema changes, root dependency/import migration, same-isolate type
interoperability promise, new producer CLI, Note source/pin/workflow changes,
runtime/UID/device/signing acceptance, or OHOS grant contract amendments.
The current producer CLI is outside the closure. Its canonical output and
64-hex digest have no LF; receiver provenance digest conventions are separate.
