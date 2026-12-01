# Core product rollout

## Goal and approval
Execute sections 0 and 1 of the user-approved qflistudio-next rollout PRD, including amendments through b0cd70c on 2026-12-02. Core is a shared library; application packaging and central signing belong to their owning repositories. The user authorized task creation, implementation, individual commits/pushes, PRs, archival tags and branch retirement with worktree preservation.

## Requirements
1. Verify main agent gpt-6-astra with ultra/xhigh; set all four workspace Pi agents to newapi/gpt-6.1-sol with max thinking.
2. Append the latest section 1.1 rules verbatim to AGENTS.md, including PowerShell/MSYS slash commands, PR gates, pull_request triggers, single-main refs, and ARecyclerBin preservation.
3. Audit Trellis 0.6.17 portable outputs against tracked main and local state. Commit reviewed durable files only; protect credentials, runtime state and user icon sources.
4. Replace defensive UI/localization wording with accurate state or coverage in both languages. Preserve tutorial facts, technical limitations and existing behavior.
5. Code/workflow changes require a branch, PR and all successful PR checks before merge. Documentation/Trellis-only changes may go directly to main.
6. Inventory all branches, worktrees and PRs. Finish needed unique work through a green PR; push archive/<branch> tags for superseded unmerged histories before retiring branch refs. Record disposition and SHA.
7. Preserve dirty work and concurrent ownership. Under E:/MyNewProjects/Temp, detach finished worktrees and move with git worktree move into ARecyclerBin before deleting branch refs. Outside-Temp worktrees are report-only. Do not delete files.
8. Commit each completed change using English imperative Conventional Commits without AI attribution. Inspect status and stage owned files only; push and track GitHub Actions until success.

## Acceptance
- AGENTS rules match the latest approved rollout block.
- Model, Trellis provenance, UI review and branch dispositions have durable evidence.
- Only main/origin/main branch refs remain; open PR list is empty; unique retired history survives in pushed archive tags.
- Final main is clean, equals GitHub main, and every applicable latest-SHA workflow concludes success with run/job evidence.
- All product build/test/analysis/format/install operations run on GitHub-hosted runners.

## Baseline
Main bdf86f922eb259f191f4313508ed7156493b0cf1 is clean. Baseline core-check 46083260928 and core-consumer-check 46083260917 succeeded. Current main model is gpt-6-astra / ultra. Four Pi footers now show newapi / gpt-6.1-sol / max. Additional worktree E:/MyNewProjects/Temp/agent-conversation-ui-20261201/qflistudio-core is on feat/agent-conversation-ui and requires preservation review.

## Scope boundaries
No application packaging, signing secrets, sibling modifications, local product execution or WSL work. No file deletion; user empties the recycler.
