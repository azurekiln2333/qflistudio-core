# Implementation plan
Approval source: user-approved rollout execution and amendments through b0cd70c.

1. Verify models; read global/repository/workflow/spec context.
2. Parallel Pi reviews: AGENTS rules; UI copy; Trellis/CI; branches/worktree history.
3. Persist complete task artifacts and context. Commit/push each documentation change separately.
4. Start reviewed task. Code/workflow changes go on an implementation branch, with separate commits/pushes and PR.
5. Monitor gh run/check results; inspect failed logs and fix causes. Merge only with successful PR checks.
6. Resolve needed outstanding work, archive superseded tips, move detached worktrees into ARecyclerBin, and retire branch refs.
7. Review full scope, capture reusable spec and task evidence, verify final main/workflows/PRs/branches, and report SHA/run IDs.

Local work is limited to text/source edits, Git, Trellis metadata, Herdr and gh metadata/log inspection. All product validation executes on GitHub Actions.
