# Journal - lichengyu (Part 1)

> AI development session journal
> Started: 2026-10-11

---



## Session 1: Terminal soft-keyboard Return and tap fix
<!-- trellis-session: v=2 fp=e091eb4cf844c53a -->

**Date**: 2026-10-12
**Task**: Terminal soft-keyboard Return and tap fix
**Branch**: `main`

### Summary

Fixed all three terminal inputs (editor pane, window terminal, online terminal) so Return submits the command without collapsing the soft keyboard, and so tapping an already-focused terminal no longer re-pops the keyboard. Root cause: send is terminating (shouldUnfocus: true -> keyboard hides) and none is silently dropped by the OHOS engine (handleFunctionKey has no NONE branch). Switched to TextInputAction.unspecified via a shared TerminalInputBehavior helper; raising the keyboard now only happens when unfocused; hardware Return handled on all three fields. Added focused-after-Return and hardware-Return tests; terminal suites pass (83). Also gave the file-explorer sidebar an MD3 outlined card look (separate change, same branch).

### Git Commits

| Hash | Message |
|------|---------|
| `69d3fe1` | chore(task): add terminal soft-keyboard fix task |
| `a09c973` | fix(terminal): submit Return without hiding the soft keyboard |

### Status

[OK] **Completed**


## Session 2: Preserve core migration source and portable progress
<!-- trellis-session: v=2 fp=49015be6873b2b11 -->

**Date**: 2026-11-27
**Task**: Preserve core migration source and portable progress
**Branch**: `main`

### Summary

Authorized migration execution resumed. Independently preserved all refs/reflogs and 70 worktrees, aligned source main to the tested public baseline, reconciled original root WIP and prepared inert linked-source preservation, portable Trellis context and checkout-independent CI repairs. Publication and candidate cloud validation remain pending.

### Main Changes

- All 56 original root product files have published-history provenance; do not replay obsolete source.
- Seven inert patches preserve 41 unique authored linked-worktree files under the planning-only follow-up task.

### Git Commits

| Hash | Message |
|------|---------|
| `476a30acee21dc486ee2849dd8064a7be665e4d5` | test(screenshots): add opt-in workbench capture job |

### Testing

- [OK] No local builds, tests, formatters, analysis, installs, artifact downloads or WSL invocation. Source/hash/history inspection only.

### Status

[OK] **Completed**

### Next Steps

- Finish static candidate review, publish only through shared push gate, validate exact SHA on GitHub, then pull and compare target and obtain Herdr handoff.


## Session 3: Prepare reviewed core migration candidate under publication hold
<!-- trellis-session: v=2 fp=8da77e290cfcdef9 -->

**Date**: 2026-11-27
**Task**: Prepare reviewed core migration candidate under publication hold
**Branch**: `main`

### Summary

Preserved portable Trellis and inert source history, committed permanent interop fixture portability and hosted coverage, completed bounded source/index review. Core-last order prevents push request until brain releases it. Exact candidate CI, target parity and handoff remain pending; no local product execution or cleanup.

### Git Commits

| Hash | Message |
|------|---------|
| `beb333361484486306e48f66336d8d9a88075df6` | chore(migration): preserve portable progress and reviewed source history |
| `9c70b5067a7347c3d5992686c24e56ef2d007151` | fix(test): resolve interop fixtures independently of checkout names |

### Status

[OK] **Completed**


## Session 4: Accept rollout and timeline; start shared toolchain implementation
<!-- trellis-session: v=2 fp=7c178785c19756d7 -->

**Date**: 2026-12-03
**Task**: Accept rollout and timeline; start shared toolchain implementation
**Branch**: `main`

### Summary

Rollout and timeline merged with all nine hosted jobs green on each exact merge. Timeline archived; rollout final repository inventory remains open while CLI and S3 implement independently.

### Main Changes

- Deliver three user READMEs, factual copy and comfortable shared timeline.

### Git Commits

| Hash | Message |
|------|---------|
| `c2c3dd7` | fix(ui): report observed states and preserve model selections |
| `f1e3b5d` | feat(timeline): show answers and group process details |

### Testing

- [OK] Rollout main: 47020136986 and 47020136800 success; timeline main: 47024815820 and 47024815892 success.

### Status

[OK] **Completed**

### Next Steps

- Review and validate Core S3 and Next-owned CLI, then retire remaining feature refs and recycle worktrees.


## Session 5: Accept and retire Core cross-app toolchains
<!-- trellis-session: v=2 fp=d13a27fd40534663 -->

**Date**: 2026-12-04
**Task**: Accept and retire Core cross-app toolchains
**Branch**: `main`

### Summary

Accepted S3 hosted merge, delivered immutable consumer API receipts, corrected explorer fixture settlement through PR 6, archived S3 and preserved its detached worktree in ARecyclerBin.

### Main Changes

- Recorded source-to-merge mapping, producer no-LF byte contract and distinct canonical/staging manifests.
- Retired merged S3 and explorer-fix branches; preserved all 1583 worktree files including 19 ignored files with matching SHA-256 values.

### Git Commits

| Hash | Message |
|------|---------|
| `97cad7ed134f6f9f3f1dae00a1a4a51586b4a524` | Merge pull request #5: Integrate cross-app toolchain contracts |
| `0fff0893c8faee2d2a6f72d5c703d5d9acdbe74a` | docs(interop): record accepted toolchain merge |
| `92c6dcb9760120360007a45548573e0df5a40acf` | Merge pull request #6 from azurekiln2333/fix/explorer-root-restore |
| `1d1e3153ed6b11d2d42ae117e88cccb144c8ac40` | docs(interop): clarify accepted hosted scope |

### Testing

- [OK] Accepted merge 97cad7ed: main Core 47254204593 9/9 and consumer 47254204633 2/2 SUCCESS, including genuine API26 ArkTS.
- [OK] Maintenance head 1d1e315: Core 47284758668 has 9/9 successful jobs; consumer 47284758539 has 2/2 successful jobs. Final archival commit must pass its own main workflows.

### Status

[OK] **Completed**

### Next Steps

- Language owners independently review consumer adoption; device identity, grants, runtime cleanup, API24 compilation, signing and release remain separately evidenced.


## Session 6: Deliver the standalone Dart toolchain package
<!-- trellis-session: v=2 fp=4c333b0a5103cb55 -->

**Date**: 2026-12-04
**Task**: Deliver the standalone Dart toolchain package
**Branch**: `main`

### Summary

Delivered the immutable seven-file Dart package and explicit-null public API to Note. Core, consumer and standalone checks passed on the actual PR 7 merge.

### Main Changes

- Export a normal Dart package from pinned Git blobs and verify its public API in a sibling consumer.

### Git Commits

| Hash | Message |
|------|---------|
| `78ce55729e0c09fc64262703ebf6e666d54e9b84` | Merge pull request #7 from azurekiln2333/feat/pure-dart-toolchain |

### Testing

- [OK] Main runs 47349729105, 47349728985 and 47349729113 passed all 12 jobs. The standalone run passed 74 tests and its compiled Note option fixture.

### Status

[OK] **Completed**

### Next Steps

- Note owns product driver adoption and OS lifecycle evidence.
