# Accepted timeline worktree retirement

Recorded 2026-12-04 (Asia/Shanghai).

PR 3 merged head `35138501b235d851952169f575b24bff7d48ea75` as
`f1e3b5d1fe508cd4210ae87ea49ea4d5c5140517`. The current main
`06d9800e6f42a56c0103599e39118ef10ca881d5` contains that history. The timeline
worktree was clean, with no branch-only commits.

| Revision | Core run | Consumer run | Result |
| --- | --- | --- | --- |
| PR head `35138501` | 47022529126 | 47022529108 | 7 + 2 successful jobs |
| Merge `f1e3b5d1` | 47024815820 | 47024815892 | 7 + 2 successful jobs |
| Main `06d9800e` | 47043283585 | 47043283590 | 7 + 2 successful jobs |

The three Pi owners released their work. Their agents exited normally, and
their parent shells moved to the canonical Core directory. Process inspection
confirmed no remaining foreground process in the timeline directory.

Root detached the timeline worktree at its existing head and used
`git worktree move` to preserve the whole directory, including ignored runtime
files, at `E:/MyNewProjects/Temp/ARecyclerBin/qflistudio-core-timeline-20261202`.
Root then removed only the merged `feat/conversation-timeline` local and remote
branch references. The three Pi panes restarted in canonical Core with
`newapi/gpt-6.1-sol`, thinking `max`.

CLI PR 4 and toolchain PR 5 remained open. Their branches and worktrees were
retained; their commits beyond main are branch-only work, not disposable history.
