# Research: Current rollout acceptance delta and ownership

The table below is the pre-handoff snapshot. At formal handoff, canonical main and live GitHub main both resolved to `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6`. The feature refs were removed and its detached worktree was moved into `ARecyclerBin`. Core owns policy, workflows, rollout code and historical branches. The [current PRD](../prd.md) governs remaining work, including the expanded section 1.3 audit.

- Scope: bounded post-merge status/owner review; reuse prior Trellis and branch research.
- Date: 2026-12-02. Local main intentionally remains `b3e5c3f35d985647e281d65bc3474e9ea4e084f7`; no local branch update performed.
- GitHub merge SHA: `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6`.

## Post-merge CI and ancestry

**Current GitHub main SHA `acf0720...` has both workflows successful.** Independently read `gh run view` once per run; GitHub reported completion/update times in UTC on 2026-12-02:

| Run | Event / SHA | Result and jobs |
| --- | --- | --- |
| `46793028408` `core-check` | push / `acf0720...` | success, updated `02:29:11Z`. All seven jobs succeeded: `check` (`143160011520`), interop canonical (`143160011583`), legacy (`143160011469`), relocated (`143160011397`), missing-app-root (`143160011655`), invalid-java-root (`143160011600`), and screenshots (`143160011107`). |
| `46793028602` `core-consumer-check` | push / `acf0720...` | success, updated `02:13:38Z`. Both consumers succeeded: official (`143160011346`) and OHOS (`143160011662`). |

PR #1 evidence remains independently confirmed: merged at `02:10:28Z`, head `cd2a2d32d031ef664a4d2003cb096fe7cf149c3e`, merge `acf0720...`. PR workflows `46788671094` (`core-check`, seven jobs) and `46788671089` (`core-consumer-check`, two jobs) concluded success. GitHub reports merge commit parents `[b3e5c3f35d985647e281d65bc3474e9ea4e084f7, cd2a2d32d031ef664a4d2003cb096fe7cf149c3e]`; the full feature head is preserved as parent two, not rewritten away.

## Acceptance and ownership ledger

| Requirement / action | Status | Correct owner and prerequisite |
| --- | --- | --- |
| R1 — approved collaboration/Pi rules | Main block present at `AGENTS.md:76-114`, including Pi fallback. Missing the explicit rule that user READMEs contain user-facing material and development/CI material belongs in `docs/development.md`. | **w6D:p1 owns AGENTS.md** until explicit handoff; then Core root adds/reviews only the missing README rule. Do not edit before release. |
| R2 — Trellis 0.6.17 provenance | Complete per `research/trellis-ci.md`: tracked files/adapters stay; generated `.template-hashes.json`, `.claude`, runtime state remain ignored. Template-wide adapter reconciliation remains deferred. | No new action; no bulk adapter changes. |
| R3 — factual UI copy | Pending; implement the final bounded disposition/file list in `research/ui-copy.md`, across specified locale variants; preserve behavioral/error conditions and existing tests. | Core rollout root coordinates implementation after PR #1 source review and task activation; use an owned PR for code, then require all existing checks green before merge. |
| R4 — PR triggers / formatter | Complete on PR #1: both workflows target PRs to main; `core-check` handles base/head PR diff and push cases; existing jobs remain. PR and post-merge runs above succeeded. | **w6D:p1 owns both workflow files** through explicit handoff. No additional action absent new regression or authorized workflow change. |
| R5 — user README set and developer-note relocation | Pending: `README.md`, `docs/README.zh-CN.md`, `docs/README.zh-TW.md`, and `docs/development.md`; preserve the other workers' existing drafts. | Core rollout root coordinates docs after source/feature ownership handoff and fact-refresh against merged main. Publish each prescribed document commit; inspect links and translation parity. |
| R6 — branch/history disposition | PR #1 ancestry preserved. Historical `ci/mobile-diag` tip `8a03c3077c65c728dccf9c2841f75ad1cde7b6d4` and `wsui/integration` tip `0defbf39d1ef35e4eae43717e1a910da0f9cfbe5` still require archive tags before their branch refs retire (see `research/branch-inventory.md`). | **w6D:p1 owns only feature PR #1 branch/worktree/dirty-file cleanup. Core root owns historical archive tags and historical ref retirement after explicit handoff**; Next is not owner unless separately delegated. Preserve exact tips; verify each remote tag before deleting its corresponding branch; refresh ledger/ref state first. |
| R7 — hosted validation | Current GitHub main SHA `acf0720...` passes both workflows. Local checkout remains deliberately at planning SHA `b3e5c3f...`. | Root records evidence and must not infer local-main parity. New R3/R5 changes need their own required hosted validation; final rollout ref/PR cleanup waits for the specified owners and gates. |

## Remaining gates

1. **Handoff:** w6D:p1 completes PR #1 feature-worktree, branch and dirty-file disposition, then explicitly releases `AGENTS.md` and both workflows. Core root does not take over those paths beforehand.
2. **R1/R3/R5:** after handoff and planning/task activation, root adds the missing README rule, executes the final UI-copy plan, and completes user READMEs plus `docs/development.md`; preserve concurrent drafts and validate code changes via green PR checks.
3. **R6:** after handoff, Core root refreshes the existing ledger/state, remotely tags the two historical tips, verifies targets, and only then retires those historical refs. w6D:p1 separately retires the feature ref/worktree after its own preservation and cleanup checks.
4. **Final R7:** after all changes/retirements, root records exact final main SHA and terminal checks, clean/live-main equality, branch inventory and open-PR state. Current SHA `acf0720...` is green, but it does not validate later R3/R5 changes or prove final cleanup acceptance.
5. Cross-app contract implementation remains blocked on w6D:p1's explicit `契约冻结` notice.

No Git or source writes, task start, workflow edits, branch operations or local product commands were performed. This report is the sole assigned output; root reviews and commits it.
