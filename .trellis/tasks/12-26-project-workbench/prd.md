# QFLI 项目工作台：Core 部分

规划在 `qflistudio-next`，这里只指路，不写第二份。

先读 `qflistudio-next/.trellis/tasks/12-26-project-workbench/prd.md`：
<https://github.com/azurekiln2333/qflistudio-next/tree/main/.trellis/tasks/12-26-project-workbench>

## 第一期底层已经写好，别重写

2026-12-26 写完，所有者叫停了写代码。四个 PR 都没合并。所有者说开工之前，不写代码，不跑构建。

| PR | 内容 | 检查 |
| --- | --- | --- |
| [core #13](https://github.com/azurekiln2333/qflistudio-core/pull/13) | GitHub 登录续期，用已登录的账号推送 | `af67c37` 全绿 |
| [core #14](https://github.com/azurekiln2333/qflistudio-core/pull/14) | `lib/host` 接口和 GitHub 适配器 | `828f6cb` 全绿 |
| [core #15](https://github.com/azurekiln2333/qflistudio-core/pull/15) | 账号项目清单：模型、合并、本机状态、同步 | `6b15efa` 全绿，[run 51942538030](https://github.com/azurekiln2333/qflistudio-core/actions/runs/51942538030)。之后的 `ed48cad` 只加交接记录，没有自己的检查 |
| [server #3](https://github.com/azurekiln2333/azurekiln-qfli-server/pull/3) | 项目清单表和接口 | `ba1e84c` 全绿 |

- server #3 只有项目清单。工作区表和卡片归属表还没做，要另开 PR 补。
- 交接记录：core 分支 `feat/account-projects` 的 [`.trellis/tasks/12-26-phase1-foundation/implement.md`](https://github.com/azurekiln2333/qflistudio-core/blob/feat/account-projects/.trellis/tasks/12-26-phase1-foundation/implement.md)。先读它再动手。
- 合并顺序：core #13、#14、#15，再合 server #3。每个都要所有者点头。合 server #3 前先备份数据库。

## Core 要做的

| 期 | Core 里动哪里 | 子任务（在 next） |
| --- | --- | --- |
| 1 | `lib/github`、`lib/git`、`lib/vibe_coding`、首页、`lib/shell`，新增 `lib/host`、`lib/workbench` | `12-26-workbench-p1-loop` |
| 1 之后 | `lib/github`，鸿蒙的安全存储 | `12-26-workbench-ohos-storage` |
| 2 | `lib/harness/remote`、`lib/remote_control`，把内置 AI 拆出不带界面的程序 | `12-26-workbench-p2-devices` |
| 3 | `lib/harness` | `12-26-workbench-p3-agent-team` |
| 4 | 新增 `lib/deploy` | `12-26-workbench-p4-deploy` |
| 5 | `lib/host`、`lib/sync` | `12-26-workbench-p5-multi-host` |
| 6 | `lib/host` | `12-26-workbench-p6-runners` |
| UI | 首页和各页面 | `12-26-workbench-ui` |

## 规则

- 动手前读 next 里的 `security.md`。标了这一期的规则没做完，不能发布。
- 2026-12-27 所有者批准直接实现正式界面。真机预览不再是开工门槛。具体设计和验收以 next 的 `12-26-workbench-ui` 为准。
- 改了规划就改 next 里的文件，这里只更新链接。
