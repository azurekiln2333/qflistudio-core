# Collaboration rules: source and adoption research

## Conclusion

Append the approved section 1.1 block below verbatim to the end of **`qflistudio-core/AGENTS.md` only**. The current core repository instructions are compatible with it; they do not already contain the PR, branch-retirement, recycler, or Herdr slash-command rules. The parent `QFLIProjects/AGENTS.md` already has the block, but explicitly says it is a convenience copy and not a substitute for each repository's committed policy, so it does not replace the core append.

Core is explicitly a shared library and is scoped to section 1; the application packaging requirements in section 2 do not apply. Do not copy section 2 or central-release section 3 into core policy. One rollout gap to account for separately: neither current core workflow declares `pull_request`, and the branch-protection API reports the branch as unprotected. The approved block requires both PR CI and PR gating, so a workflow change and a verified PR-check strategy are needed; the new trigger should not be assumed to validate itself before it exists on the default branch.

## Approved source and exact block

The authoritative source is `E:/MyNewProjects/QFLIProjects/qflistudio-next/.trellis/tasks/12-02-product-rollout/prd.md`, section 1.1. The first inspection matched approved commit `b0cd70cc0a6a08c437032249c9b1980d25a6b089`, blob `5918c77f415362cd90f58ef68ccf3ebb04922456`. Subsequent user amendments add section 5 and Pi fallback rules; the block below is the unchanged section 1.1 payload, not a claim that the whole current PRD still matches that earlier blob.

```markdown
## 协作规则（用户 2026-12-02 批准）

- 回答先给结论，再给证据（file:line、命令输出、SHA、run ID）。不写防御性、含糊的话。真不知道的事只说一句，并写明用什么检查解决。
- 界面文案直接陈述事实和数据范围，例如"统计从 {date} 开始"。不写"可能未包含……"这类提醒。
- 每完成一处改动就提交。提交信息用 Conventional Commits，英文祈使句。不加 AI 署名。
- 临时 worktree、仓库副本和临时文件只建在 `E:\MyNewProjects\Temp\<仓库>-<用途>-<YYYYMMDD>`。
- 校验通过并合入 main 后，把它们移到 `E:\MyNewProjects\Temp\ARecyclerBin\`。worktree 用 `git worktree move` 移动。不要自行删除任何文件，回收目录由用户清空。
- 不在仓库和工作区目录放临时文件。不提交缓存、日志、下载产物和密钥。
- 本机不跑构建、测试、分析和依赖安装。全部在 GitHub Actions 跑。gh 已登录，直接读 run 状态和日志。
- 每次推送后修到 CI 全绿再汇报。
- 仓库不放签名密钥。正式签名由私有仓 `qflistudio-release` 统一完成。仓库 CI 只产出未签名或 debug 签名的包。
- 改代码或工作流：先推到分支并开 PR。PR 上的 CI 全部 success 后才能合入 main。只改文档和 Trellis 记录可以直接推 main。
- 构建和测试工作流必须有 `pull_request` 触发，保证 PR 上能跑 CI。
- 只保留 `main` 一个分支。分支合入 main 后，删除本地分支和远端分支，把对应的 worktree 移到 `E:\MyNewProjects\Temp\ARecyclerBin\`。
- CI 状态用 gh 读：`gh run list --branch main`。main 最新提交的全部工作流都要是 success。
- 在 Git Bash 里用 herdr 发 `/new`、`/model`、`/thinking` 这类斜杠命令时，先设 `MSYS_NO_PATHCONV=1`，或改用 PowerShell。否则 Git Bash 会把 `/new` 改写成 `D:/ProgramFiles/Git/new`。
```

The slash-command instruction was verified verbatim. This research used PowerShell for inspection and did not send Herdr slash commands.

## Scope decision

- The approved rollout PRD says core (`w6A`) is a library and “这两个只做第 1 节” for core and git, at `qflistudio-next/.../prd.md:138`. Section 2 begins at line 85 and its application-repository list omits core.
- The core task records its scope as sections 0/1, says core is a shared library, and excludes application packaging/signing at `.trellis/tasks/12-02-product-rollout/prd.md:3-4,26-27`.
- Apply the section 1.1 collaboration block to core's repository-level `AGENTS.md`; do not edit the workspace parent policy as part of this assignment. Do not include section 2's OHOS/Android artifacts or release-artifacts manifest, or section 3's central signing repository work, in core's scope.

## Existing instructions and conflicts

`qflistudio-core/AGENTS.md` at baseline `bdf86f922eb259f191f4313508ed7156493b0cf1` contains the Trellis header and the QFLI product rules at lines 23–43. Its current requirements are consistent with the approved block:

- Lines 28–33 already prohibit local product execution/install/restore and direct validation to GitHub Actions.
- Lines 34–38 already require durable Trellis evidence, ignored runtime state/secrets, GitHub remotes, and preserving other agents' work through Herdr.
- Lines 41–43 state that every repository must commit its own restrictions and identify the workspace parent as convenience-only.

No conflicting repository instruction was found. The core `AGENTS.md` ends at line 43 and has no collaboration section yet. The workspace parent `E:/MyNewProjects/QFLIProjects/AGENTS.md:23–38` already carries the approved block; its presence is consistent with, but cannot satisfy, the repository-level requirement. A recursive inspection found no other uppercase `AGENTS.md` in core; the lowercase `agents.md` files are Trellis skill reference documents, not another repository policy file.

## PR, CI, and branch-gate findings

- The approved requirements are in the exact block above: code/workflow changes go through a branch and PR with every PR CI check successful before merge; documentation/Trellis-only changes may go directly to main; build/test workflows require `pull_request`; merged branches are retired; latest-main CI is read with `gh run list --branch main`.
- At core baseline `bdf86f922eb259f191f4313508ed7156493b0cf1`, `.github/workflows/core-check.yml:3–7` and `.github/workflows/core-consumer-check.yml:3–7` declare `push` and `workflow_dispatch`, but no `pull_request`. This is a workflow-policy gap, not a conflicting instruction.
- `gh run list --repo azurekiln2333/qflistudio-core --branch main --commit bdf86f922eb259f191f4313508ed7156493b0cf1` returned exactly two latest-SHA workflows, both successful: `core-consumer-check` run `46083260917` and `core-check` run `46083260928` (both `push` events). Run/job details were successful. These are baseline push results, not PR-trigger evidence.
- `gh pr list --repo azurekiln2333/qflistudio-core --state open` returned `[]` at inspection time.
- `gh api repos/azurekiln2333/qflistudio-core/branches/main/protection` returned HTTP 404, “Branch not protected.” The approved manual merge gate therefore must be followed by the coordinator; don't infer required checks are enforced by branch protection. This endpoint result alone does not assess other GitHub ruleset settings.
- Inspect actual PR-triggered runs after opening the workflow PR. Do not infer event behavior from the absence of the trigger on current main, or merge without successful checks for both workflows.

## Later approved additions and coordinator scope

- Append the section 5 README policy line after the copied block: `- README 只写给用户：英文 README.md，简繁中文放 docs/。构建、测试、CI、签名和验收记录写进 docs/development.md。`
- Include the global Pi recovery rule: after three failed `/new` reassignments for concurrency errors, switch that Pi to `newapi/deepseek-v4.1-flash`; start its next task on `newapi/gpt-6.1-sol`. Use PowerShell or `MSYS_NO_PATHCONV=1` for slash commands.
- Main coordinator enforces the approved all-success PR merge gate. Changing GitHub protection/rulesets or adding aggregate gate jobs is outside this rollout's planned implementation.
- Later live inspection found PR #1 for `feat/agent-conversation-ui`, head `cfd2317cc47b66248ab670be59a93d12b6440393`. The empty-PR observation above is historical. Preserve this active branch and dirty worktree until its owner completes and validates the PR.

## Preservation/recycler snapshot

- Core main worktree is at `E:/MyNewProjects/QFLIProjects/qflistudio-core`, HEAD `bdf86f922eb259f191f4313508ed7156493b0cf1`, tracking `origin/main`; its only reported untracked entry is the rollout task directory. Do not stage unrelated task files.
- A second registered worktree is `E:/MyNewProjects/Temp/agent-conversation-ui-20261201/qflistudio-core`, branch `feat/agent-conversation-ui`, HEAD `cc67ceafc97cf20df07b4868946a5ff875815e8d`. It has a modified `AGENTS.md`; preserve it and have the coordinator review ownership/status before branch or worktree retirement.
- `E:/MyNewProjects/Temp/ARecyclerBin` exists and was empty at inspection. No worktree was moved and nothing was deleted.
- Core remote fetch and push URLs both resolve to `https://github.com/azurekiln2333/qflistudio-core.git`.

## Inspection boundary

Read-only inspection only: task artifacts, source policy/workflow text, Git status/ref/log metadata, and GitHub PR/run/API metadata. No product build/test/analysis/format/install, dependency operation, Git write, AGENTS edit, sibling mutation, worktree move, or deletion was performed. The only assigned write for this worker is this research Markdown file.
