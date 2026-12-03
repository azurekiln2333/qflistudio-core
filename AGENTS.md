<!-- TRELLIS:START -->
# Trellis Instructions

These instructions are for AI assistants working in this project.

This project is managed by Trellis. The working knowledge you need lives under `.trellis/`:

- `.trellis/workflow.md` — development phases, when to create tasks, skill routing
- `.trellis/spec/` — package- and layer-scoped coding guidelines (read before writing code in a given layer)
- `.trellis/workspace/` — per-developer journals and session traces
- `.trellis/tasks/` — active and archived tasks (PRDs, research, jsonl context)

If a Trellis command is available on your platform (e.g. `/trellis:finish-work`, `/trellis:continue`), prefer it over manual steps. Not every platform exposes every command.

If you're using Codex or another agent-capable tool, additional project-scoped helpers may live in:
- `.agents/skills/` — reusable Trellis skills
- `.codex/agents/` — optional custom subagents

Managed by Trellis. Edits outside this block are preserved; edits inside may be overwritten by a future `trellis update`.

<!-- TRELLIS:END -->

# QFLI product workspace rules

These rules apply to every agent and every repository under this directory.
The user requires all builds and tests to run on GitHub-hosted runners.

- Do not run local builds, tests, benchmarks, emulators, or native compilation.
- Do not run dependency installation, SDK installation, or dependency restore.
- Do not download build artifacts, installers, SDKs, or build caches to this workspace.
- Do not run Flutter, Dart, Gradle, CMake, Ninja, Xcode, Hvigor, or package-manager commands that generate output.
- Read and edit source locally. Inspect Git metadata and text without creating build or test outputs.
- Run validation through the repository's GitHub Actions workflows. Read results through GitHub API or log output.
- Keep artifacts on GitHub. Record immutable source revisions, run IDs, job conclusions, checksums, and signing limitations in Trellis.
- Keep durable Trellis tasks, specs, research, journals, and project instructions in version control. Keep local runtime/session state and secrets ignored.
- Use GitHub as the sole remote for migrated clones. Check both fetch and push URLs.
- Preserve another agent's work. Coordinate repository ownership and handoff through Herdr.
- Do not delete shared WSL distributions or old source workspaces without the owning coordinators' preservation decision.
- Folder names follow GitHub repository names. Shared core is `qflistudio-core`; its Dart package name remains `qfli_studio_core`.

Each repository must also commit these restrictions in its own AGENTS.md or project policy so fresh clones on another PC retain the rules. This parent file is a convenience copy, not a substitute for versioned repository policy.

Initial coordinated writer: SQL coordinator, Herdr w62:p1, 2026-11-26.

## Cloud-only execution policy

The user approved this rule on 2026-11-26 for every agent and human workflow.
It overrides older task notes, specs, skills and examples that suggest local validation.

- Do not run builds, tests, analyzers, dependency resolution or package installs on this PC.
- Do not run Flutter/Dart/Gradle/CMake/Ninja/Cargo/npm/hvigor build or test commands locally.
- Do not create native or Flutter intermediates, dependency caches, coverage, test output, simulators, containers or WSL build environments locally.
- Do not download GitHub installer artifacts into this checkout.
- Do not download or extract native build artifacts locally.
- Do not start WSL distributions for project work. `--no-pub` is not an exception to the local test ban.
- Run project validation, packaging and artifact generation only in GitHub Actions. Inspect remote jobs and logs with GitHub tools.
- Local work is limited to source editing, Git operations, text/metadata/hash inspection and herdr coordination.
- Disable IDE auto-build, auto-test and automatic dependency setup when opening this workspace.
- Keep portable Trellis tasks, research summaries, specs, journals and support scripts in Git. Exclude runtime state, raw agent transcripts, caches, generated staging copies and downloaded artifacts.
- Never commit signing keys, signing passwords, tokens or machine-specific overrides.
- Treat GitHub `main` as the integration source. Audit branch/worktree changes before merging or cleaning.
- Coordinate with other product owners through herdr. Do not delete shared WSL distributions or sibling worktrees.

## Temporary worktree location

- Create temporary Git worktrees only under `E:/MyNewProjects/Temp/`.
- Apply the cloud-only execution policy to every temporary worktree and delegated agent.

Canonical migrated checkout: `E:/MyNewProjects/QFLIProjects/qflistudio-core`.
Canonical App sibling: `../qflistudio-next`; Core Dart package name remains `qfli_studio_core`.
Migration evidence: App `.trellis/tasks/11-26-github-main-migration/`.
The Chinese lint command below must also run only in GitHub Actions.

改写中文技术文本时套用受控中文规则：一句一动作、主动语态、一词一义（同一概念全篇同一个词）、不用分号连接动作、句长（指令 ≤ 25 字、说明 ≤ 40 字）、去掉虚动词（进行 / 加以 + 名词）、套话（需要注意的是、在一定程度上）、营销形容词（无缝、强大、赋能、闭环）与含糊词（若干、一些、相关）； 不得改动情态（可能 / 也许）：置信度是内容。机械首查用 python <repo>/scripts/ste-lint-zh.py <文件>。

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
- Required CI workflow success is the merge gate. Tag-only publication jobs remain intentionally skipped on non-tag runs; this does not fail that gate.
- 构建和测试工作流必须有 `pull_request` 触发，保证 PR 上能跑 CI。
- 只保留 `main` 一个分支。分支合入 main 后，删除本地分支和远端分支，把对应的 worktree 移到 `E:\MyNewProjects\Temp\ARecyclerBin\`。
- CI 状态用 gh 读：`gh run list --branch main`。main 最新提交的全部工作流都要是 success。
- 在 Git Bash 里用 herdr 发 `/new`、`/model`、`/thinking` 这类斜杠命令时，先设 `MSYS_NO_PATHCONV=1`，或改用 PowerShell。否则 Git Bash 会把 `/new` 改写成 `D:/ProgramFiles/Git/new`。
- README 只写给用户：英文 README.md，简繁中文放 docs/。构建、测试、CI、签名和验收记录写进 docs/development.md。

## 提交与分支收尾细则

- 提交信息用 Conventional Commits：`type(scope): subject`，英文祈使句，首行不超过 72 个字符。
- 提交信息和 PR 描述不加 AI 署名。不写 `Co-Authored-By`、`Generated with` 这类行。
- 提交前看 `git status`。只提交本次改动的文件，保留其他 agent 的未提交改动。
- 提交后推送到 GitHub。
- Git、云端派发和 PR 操作遵守主 agent 的分工。指定只写文件的 Pi 先交付改动，由主 agent 提交和推送。
- 已合入 main 的临时 worktree 先执行 `git switch --detach`，再用 `git worktree move` 移到 `E:\MyNewProjects\Temp\ARecyclerBin\`，然后删除本地和远端分支引用。
- `E:\MyNewProjects\Temp` 之外的 worktree 只报告路径，不要移动。不要用 `git worktree remove` 或文件删除操作代替移动。
- 未合入的分支：工作还需要，就完成后开 PR，CI 全绿再合入。已过时，就打 `archive/<分支名>` tag 推到远端保留提交，再删除分支。把 SHA 记进 Trellis。
- 打开的 PR 要合入或关闭。关闭时写明原因。
- 收尾时核对：`git branch -a` 只剩 `main` 和 `origin/main`，`gh pr list` 为空。用 `gh run list --branch main --commit <SHA>` 核对 main 最新提交的全部工作流都是 success。

## Herdr 主 agent 与 Pi 恢复规则

- 主 agent 用 gpt-6-astra，推理强度 ultra 或 xhigh。
- 同工作区的 Pi 子 agent 用 `newapi/gpt-6.1-sol`、thinking `max`。切换命令：`/model newapi/gpt-6.1-sol`，再发 `/thinking max`。
- 用 `herdr pane read` 看页脚确认 Pi 的模型和推理强度。
- Pi 出现断流、429、断开连接，或会话超过 100 轮：发 `/new` 开新会话，再把任务完整重新派一次。
- Pi 遇到并发限制，重开会话并重派 3 次仍失败时，切到 `newapi/deepseek-v4.1-flash` 后重派。下一项任务先切回 `newapi/gpt-6.1-sol`。
- 本机端口耗尽出现 `EADDRINUSE`、`ENOBUFS` 或 `ECONNREFUSED` 时，保留当前模型，等 30 秒再给受影响的 Pi 发 `continue`。
- 给 Pi 派任务时写清仓库、目标、验收条件和上面这些规则。

