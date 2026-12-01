# Core product rollout

## Goal and approval

Apply the approved product-rollout sections 0, 1 and 5 to QFLIStudio Core: portable collaboration rules, factual UI text, readable user documentation, green PR checks and preserved branch history. Core is a shared library, so section 2 application packaging does not apply. The user authorized task creation, changes, individual commits/pushes, PRs, archival tags and branch retirement. The active workflow still requires review of these final artifacts before `task.py start`; this task remains planning.

Authoritative source: `E:/MyNewProjects/QFLIProjects/qflistudio-next/.trellis/tasks/12-02-product-rollout/prd.md`, including the later README, recycler and Pi concurrency-fallback amendments supplied on 2026-12-02.

## Confirmed facts and dependencies

- Initial product baseline `bdf86f922eb259f191f4313508ed7156493b0cf1` passed core-check `46083260928` and consumer `46083260917`. Planning SHA `285747a00c2b3e4b7b15f54c417bb4aeb20e5501` subsequently passed `46724771637` and `46724771883`. Later documentation SHAs require their own cloud evidence.
- Main model was verified as gpt-6-astra / ultra; all four workspace Pi were switched to newapi/gpt-6.1-sol / max. Recovery uses `/new` and full reassignment, with the approved three-failure concurrency fallback. See `research/collaboration-rules.md` and the global rules.
- Trellis 0.6.17 durable files and reviewed adapters already exist in main. The ignored template manifest describes local Claude outputs and stays ignored; `research/trellis-ci.md` records blob/provenance evidence.
- Next coordinator **w6D:p1 owns Core PR #1**, `feat/agent-conversation-ui`, and `E:/MyNewProjects/Temp/agent-conversation-ui-20261201/qflistudio-core`, including its Git, merge, recycling and App pins. The owner's latest reported head is `d58631c`; source product work remains based on `cc67cea`. The owner is adopting AGENTS rules and both workflow triggers. **Freeze AGENTS.md and both workflow files until that integration/handoff.**
- The same owner will reconcile main before merging PR #1. Rollout code work depends on that merge and a refreshed ownership/file review; standalone planning and README documents are independent. Main-source additions must be rechecked before README claims.
- Inventory found ten contained remote feature/history heads, two archive candidates and the active PR #1 branch. `research/branch-inventory.md` freezes exact tips and dirty-work evidence; its earlier owner-unknown observation is superseded by the explicit handoff above.
- Core has no top-level license file or Core screenshots. User README text must report the license state accurately and omit invented screenshots. The minimal consumer dependency example requires the re_editor override; see `research/readme-plan.md`.

## Requirements and acceptance mapping

| ID | Requirement | Observable acceptance |
| --- | --- | --- |
| R1 | Reconcile repository AGENTS with approved section 1.1, README rule and Pi fallback after PR #1 owner releases those paths. | Committed rules include slash-command handling, PR success gates, hosted-only verification, single-main refs and recycler preservation; no competing policy edit. |
| R2 | Preserve durable Trellis context and publish the provenance review. | Existing 0.6.17 version/adapters remain tracked; local hashes, runtime data, secrets and user icon sources remain excluded. No bulk hidden-directory staging. |
| R3 | Replace the exact factual-copy candidates in `research/ui-copy.md`, final planning disposition, across existing language variants. | Read failures/unknown states and last-complete-cache coverage are direct; bundled fallback, ZIP/source preservation, real runtime/tutorial/security limits and locale behavior remain intact. Existing matching widget assertions are updated; no tests merely duplicating string implementation. |
| R4 | Verify PR #1's two workflow triggers and PR changed-Dart formatting; coordinate any residual fix with its owner. | Both workflows run on PRs to main; current owner uses main-only push to avoid duplicate branch-push jobs. All existing jobs/matrices remain. Actual changed PR Dart files reach formatting, including merge-ref runs. No new aggregate jobs or GitHub settings changes. |
| R5 | Rewrite README.md, docs/README.zh-CN.md and docs/README.zh-TW.md for users; relocate developer notes to docs/development.md. | Same QFLIStudio Core title, facts/order and language links; 40–100 body lines each. Used by and How to use replace app-specific sections. No CI/build/signing/evidence content in user READMEs. All original developer information survives or links to existing specs. Each document has its own prescribed commit. |
| R6 | Finish branch/PR retirement with immutable preservation and owner handoffs. | Archive tags for ci/mobile-diag and wsui/integration resolve to reviewed exact tips before branch retirement. PR #1 owner completes its merge/ref/worktree cleanup. Only main/origin/main branch refs remain and open PR list is empty. |
| R7 | Commit/push every completed change and validate only on GitHub-hosted Actions. | English imperative Conventional Commits, no AI attribution, only owned paths staged. Code/workflows use green PRs. Final clean main equals GitHub and every workflow/job on that SHA succeeds, with run IDs recorded. |

## Execution boundaries and retained facts

- Scope is source text, documentation, policy, CI-trigger correctness and history retirement. No feature redesign, new localization architecture, package/API rename, dependency change, or weakened check.
- Preserve comments/tutorial facts, JWT signature and TLS trust limits, binary/size restrictions, unknown delivery/install state, server error details and backup/source integrity.
- New temporary worktrees/files live only under `E:/MyNewProjects/Temp/qflistudio-core-<purpose>-20261202`. After acceptance, detach and use `git worktree move` into `ARecyclerBin`; never delete files. Outside-Temp worktrees are report-only. Preserve concurrent dirty bytes.
- No application packaging, signing-secret work, sibling mutation, local product build/test/analyze/format/install/download, WSL operation or cleanup deletion.
- Queued after this rollout: the user-approved cross-app-toolchains task at `qflistudio-next/.trellis/tasks/12-02-cross-app-toolchains/prd.md`, Core scope section 4. Implementation must wait for **w6D:p1's explicit contract-freeze notice**. It is not implementation scope of this task.

## Planning readiness

Research is complete for policy, Trellis/CI, UI text, history and README structure. `design.md`, `implement.md`, `implement.jsonl` and `check.jsonl` are curated. No user-owned product choice remains unresolved. The remaining gates are final artifact review, PR #1 integration/ownership handoff, exact-candidate cloud checks and branch preservation verification.
