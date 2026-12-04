# Design

## Distribution boundary

`tool/interop/sync_dart_toolchain.py --core-root <checkout> --core-ref <R>
--package-root <output> --sync|--check` exports an allowlisted closure. Templates
may be embedded constants in that one script, so its blob pins every template.
The exact executing script must equal R's regular Git blob. Seven production
files are read from R and retain their `lib/interop/` layout. The new barrel at
`lib/qfli_toolchain.dart` exports the four public modules using relative paths.
It selectively exports `StrictJsonNull` from the pinned strict JSON module.
Consumers use `toolchainJsonObject` for closed-key presence, a type check for
explicit null, and `ToolchainRequestEnvelope.validateSemantics` for argv.
No package-specific import rewriting is applied to production source.

The package contains those seven sources, pubspec, barrel and provenance only.
Its manifest is deterministic compact sorted-key UTF-8 without LF, identifies
schema, package, sourceRevision, generator path/blob/SHA256 and every output
record's path/length/SHA256. Production records also identify source path/blob.
Manifest never hashes itself. `CORE-DART-SOURCE.sha256` is manifest SHA256 in
lowercase ASCII followed by LF. This is not the capability producer digest.

## Filesystem ownership

All path and full inventory checks precede writes. Reject source checkout or an
ancestor as destination, repository metadata, filesystem root, symlinks,
junctions/reparse points, nonregular files and directories occupying file paths.
An absent/empty output may be initialized. Nonempty output requires valid
generator/package provenance; unexpected files or directories always reject
sync. Preserve existing records on refusal. Avoid modifying linked external
content (reject hardlinks or replace owned regular paths safely).

`--check` returns drift without creating directories or repairing files. The
generated package never owns `.dart_tool`, lockfiles or build output. Pub/tests
run in a separate sibling fixture depending on it. Do not ignore new contents
merely because pub created them. A final check proves the package was unchanged.

## Hosted validation

Add a separate `core-dart-toolchain-check` workflow on PR and main push, with
pinned actions and the inspected Note Dart SDK input. Use a hosted-only harness
to stage the external fixture and preserve source/revision/package evidence.
Existing generation tests also discover the exporter's Python regression tests.
Existing three Dart suites (`toolchain_protocol_test`, `interop_jsonl_test`,
`interop_capabilities_test`) can be staged with only flutter_test -> test and
Core package -> generated package import replacements. Preserve assertions and
record original/transformed hashes. Reject any unhandled Core/Flutter import.
The existing catalog suite also covers legacy targets outside this closure;
leave that suite unchanged, use public catalog coverage in the portable smoke.

The fixture uses the new public barrel in an AOT executable. Verify resolved
package roots and dependency graph rather than just absence of imports in the
entrypoint. Keep all generated evidence on GitHub and print compact provenance.

## Compatibility and rollout

Root Core continues to own and compile the same original files. Generated types
are intended for Note's separate driver process; serialized protocol is the
boundary to the Flutter app. Do not pass generated type instances to interfaces
loaded from the original Core package within the same isolate.

Acceptance pins a future R containing the tool and sources. The seven production
blob identities can separately be compared with accepted S3 97cad7ed. Note
adoption, real driver/process tests and platform/UID acceptance remain Note-owned.
