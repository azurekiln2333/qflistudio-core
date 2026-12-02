# Claude Code 规则（用户 2026-12-02 要求）

本文件只约束 Claude Code。Codex、Pi 等其他 agent 不受影响。

- 不自行开子 agent。不调用 Agent、Workflow 工具，包括 Explore、Plan、general-purpose 和 fork。
- 查代码、改代码、执行任务，都用 herdr 派给对应工作区的主 Codex agent：`herdr agent prompt <工作区>:p1 "<任务>"`。
- Claude Code 只做规划、派发和汇报。回复要省 token。
- 用户在当次对话里明确要求开子 agent 时，才可以开。
