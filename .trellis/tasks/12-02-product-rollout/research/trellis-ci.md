# Research: Trellis provenance and PR CI

## Current ownership override (2026-12-02)

The final task plan supersedes the implementation recommendations in this historical snapshot. Next w6D:p1 owns PR #1, AGENTS.md and both workflows until integration/handoff; Core freezes those paths. The coordinated event design is pull_request to main plus **main-only push**, avoiding duplicate branch-push and PR runs. Core verifies all existing jobs and PR formatting coverage after handoff, and coordinates any residual fix; it does not take over PR #1. Historical all-branch push observations below describe the earlier inspected main.

- Query: Record Trellis output disposition and exact PR-trigger / changed-Dart CI follow-ups for core.
- Scope: Repository and GitHub metadata; planning-only static review.
- Date: 2026-12-02
- Inspected main: `285747a00c2b3e4b7b15f54c417bb4aeb20e5501`.
- Current PR: #1 at head `cfd2317cc47b66248ab670be59a93d12b6440393` (reported by coordinator).

## Conclusion

Keep durable Trellis 0.6.17 files and reviewed shared adapters already tracked on main; do not add a duplicate Trellis-output commit. Leave `.trellis/.template-hashes.json`, `.claude/`, and Trellis runtime state local/ignored. Add `pull_request` targeting `main` to both existing Actions workflows, without path filters. Fix `core-check` changed-Dart selection for PR base/head diffs, including merge-ref runs. Preserve every existing job/check; do not add gate jobs. Merge is gated manually on all PR checks succeeding; no branch-protection or ruleset change is needed or recommended.

## Trellis output disposition and provenance

Tracked baseline imported in `beb333361484486306e48f66336d8d9a88075df6` (`chore(migration): preserve portable progress and reviewed source history`). Git blob IDs at inspected main:

| Path | Git blob ID | Disposition |
| --- | --- | --- |
| `.trellis/.version` | `ec92ab1e18e3217b31e12a016b84b20ab60faa34` | Keep; records `0.6.17`. |
| `.trellis/.gitignore` | `5a991ea50fb9ec0ff7e7706258f6e0b89d7b5ef7` | Keep; ignores developer/session/runtime state and caches. |
| `.gitignore` | `3c713e873140661b131ab01c537c9f451414b588` | Keep; allowlists reviewed adapter paths and ignores generated template identity. |
| `.codex/config.toml` | `e1feee37f111c58f56cd9f4c495817dea9116db6` | Keep; tracked adapter. |
| `.codex/hooks.json` | `f1fd3f3e5e357b78292a7056661bc22671c325c9` | Keep; tracked hooks. |
| `.agents/skills/trellis-start/SKILL.md` | `e557bff0b36fcd1addeeefb4ce56cec88fe695c2` | Keep; representative tracked shared skill. |

`.agents/` (46 files) and `.codex/` (8 files) are tracked from the migration commit, not pending local output. The ignored `.trellis/.template-hashes.json` has SHA-256 `700125BAFDE472372491E6539A43BB4A037BE2216062CCF0B2CD29F15496E561`; its 52 entries refer to `.claude/...` outputs. It is per-checkout generated state, not portable provenance for `.agents` / `.codex`; retain its ignore rule. `.claude/` is ignored too. The migration commit establishes tracked snapshot provenance, but not the generating run for this local manifest or upstream identity of every adapter.

Adapter template-wide reconciliation is deferred outside this rollout scope; make no bulk adapter edits. Existing project cloud-only requirements take precedence over any adapter text suggesting local product checks. Verification remains on GitHub-hosted Actions.

## PR workflow changes

- `.github/workflows/core-check.yml:3-6` and `.github/workflows/core-consumer-check.yml:3-6` currently have `push` (all branches) and `workflow_dispatch`, but no PR trigger. Add `pull_request` with base `main`; retain both existing triggers and use no `paths` / `paths-ignore` filters.
- `.github/workflows/core-check.yml:65-76` selects formatted Dart files with `git diff-tree ... HEAD`, which may miss PR changes at a merge ref. For PRs, select changed Dart paths from the event base/head range (three-dot diff; ensure both commits are available); preserve existing push handling, fixture-test additions, formatter, and fail-on-format-diff assertion.
- Preserve all existing jobs, matrix entries, permissions, pinned actions, artifacts, and checks: `core-check`'s `check`, five-case `interop-path-contract`, and `screenshots`; `core-consumer-check`'s official/OHOS matrix and formatting, analysis, and test steps. No new gate/aggregate jobs.

## Follow-up checks and status

1. On PR #1, verify both workflows run for base `main` without path-filter exclusions; confirm all current jobs/matrix children are present and succeed on the exact PR head SHA before merge.
2. Confirm PR formatter discovers changed Dart files across base/head at the merge ref, retains fixture inputs, and still fails on formatting differences; confirm push formatting behavior is unchanged.
3. After merge, query `gh run list --branch main --commit <merged-SHA>`; require both workflows and all existing jobs to succeed. Record immutable SHA, run IDs, and job conclusions before reporting green.
4. At earlier inspection, main was `protected: false` with no rulesets; this is factual context only, not a requested settings change. The earlier `gh pr list` observation of no open PRs is historical and superseded by PR #1.
5. Earlier current-main runs: `core-consumer-check` `46724771883` succeeded; `core-check` `46724771637` was still in progress. Re-query rather than treating those observations as final acceptance. Older successful baseline runs `46083260928` / `46083260917` on `bdf86f922eb259f191f4313508ed7156493b0cf1` do not replace PR or latest-main checks.

## Evidence and limits

- Workflow evidence: `.github/workflows/core-check.yml:3-13,65-84,191-217,363-365`; `.github/workflows/core-consumer-check.yml:3-13,16-28,106-122`.
- Cloud-only policy: `.trellis/spec/guides/cloud-only-verification.md:5-17,31-33`; `.trellis/workflow.md:5-19`.
- No source/workflow edits, Git writes, local product commands, protection changes, or jobs were made. Root coordinator owns implementation, commits, PR decisions, and hosted acceptance.
