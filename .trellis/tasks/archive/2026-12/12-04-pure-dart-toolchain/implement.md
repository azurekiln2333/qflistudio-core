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

- [x] Exporter and eleven hosted regression tests implemented.
- [x] Standalone fixture and workflow implemented, pinned SDK evidence reviewed.
- [x] Independent source/spec review and documentation complete.
- [x] Scoped commits pushed and PR 7 verified on the reviewed head.
- [x] Actual merge verified and the immutable pin delivered to Note.
- [x] Branch refs retired and worktree recycled after the main gates passed.

## Hosted commands

Only Actions may run Python regression tests, exporter, generators, Dart pub,
format/analyze/test/compile or SDK setup. Local source/Git/text/hash inspection
is permitted. Do not download artifacts or SDKs locally. Preserve existing
Core, genuine ArkTS, path-matrix and official/OHOS consumer gates.

## Evidence

Base main: d45a0415cc66f6a1a6b455c81235efbbeb464103.
Accepted implementation ancestry: 97cad7ed134f6f9f3f1dae00a1a4a51586b4a524.
PR source, accepted merge, hosted jobs, SDK identities and the distribution
manifest digest are recorded in [the acceptance receipt](accepted-merge-receipt.md).
