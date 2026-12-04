# Implementation and acceptance

## Ownership

- Root: task/spec/docs, commits/push/PR/merge, evidence/handoff and retirement.
- Implementer exporter: `tool/interop/sync_dart_toolchain.py` and
  `tool/interop/tests/generation/test_sync_dart_toolchain.py` only.
- Implementer hosted fixture: `.github/workflows/core-dart-toolchain-check.yml`,
  `tool/interop/verify_dart_toolchain.py`, and
  `tool/interop/dart_fixture/` only. Coordinate exporter filenames with its owner.
- Check agent: review and self-fix only these owned task changes; never execute
  validation locally. Pi reviews are read-only unless root explicitly assigns
  file ownership. No cross-repository edits.

## Sequence

- [ ] Exporter and hosted regression tests implemented.
- [ ] Standalone fixture/workflow implemented, pinned SDK evidence reviewed.
- [ ] Independent source/spec review and documentation complete.
- [ ] Scoped commits pushed; PR opened; exact-head workflows all successful.
- [ ] Actual merge checked; run/job IDs and provenance recorded; Note handoff sent.
- [ ] Branch refs retired, worktree recycled, main latest workflows successful.

## Hosted commands

Only Actions may run Python regression tests, exporter, generators, Dart pub,
format/analyze/test/compile or SDK setup. Local source/Git/text/hash inspection
is permitted. Do not download artifacts or SDKs locally. Preserve existing
Core, genuine ArkTS, path-matrix and official/OHOS consumer gates.

## Evidence

Base main: d45a0415cc66f6a1a6b455c81235efbbeb464103.
Accepted implementation ancestry: 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524.
PR source, accepted merge, run/jobs, SDK and manifest digest: pending execution.
