# Agent and service messages at the PR #1 merge

The Next audit groups C6–C12 refer to Core `acf0720a4b75f2b27ce800b0f7259be0ae68f0c6`. The merged feature changed some call sites. These references use the merged source.

| Group | Source | Observation and display rule |
| --- | --- | --- |
| C6 | `lib/editor/agent/agent_dock.dart:295` | With a null runtime and a recorded initialization error, show “Agent 加载失败” / “Agent 載入失敗” / “Agent loading failed.” Retain the retry action when its callback exists. |
| C7 | `lib/harness/ui/hub_session_list.dart:378` and `:444` | For a session-list error, say that reading the list failed and offer refresh. For unsupported or unrecorded host state, say that session management is unavailable on this host. Keep connecting, offline and online states. |
| C8 | `lib/chat/composer_card.dart:660` and `:712`, `lib/shell/workbench_agent_pane.dart:241` | Bind the current-model label to the persisted selection. Keep the selected ID when the list is loading, empty, failed, or omits that ID. When the ID is null, show the settings default. Use a separate loading, empty, failure or sign-in reason in the menu. Keep the retry action. |
| C9 | `lib/harness/herdr/herdr_cli.dart:644`, `herdr_host.dart:247`, `lib/harness/remote/remote_harness_host.dart:291` and `:317`, `lib/remote_control/pages/session_screen.dart:875` | Identify the missing agent, pane or session by the predicate that failed. Preserve the existing server detail and typed failure. The gone flag supplies no cause. Keep resume controls conditional on the existing capability. |
| C10 | `lib/terminal/shell/local_shell_io.dart:270` | A process start failed. Keep the executable and OS error. Offer the sandbox terminal in the same locale as the host UI. |
| C11 | `lib/vibe_coding/vibe_agent_facade.dart:653` | A connect-phase failure supports “TCP connection failed. Check the server address, port and network.” Keep the measured phase, safe details and certificate-date branch. |
| C12 | `lib/github/github_api.dart:320` | Include the actual HTTP status in a server-error message. Keep 401, 403, 404 and 429 distinctions. Preserve generic sanitization for arbitrary errors. |

## Text for the three Studio locales

| Observation | 简体中文 | 繁體中文 | English |
| --- | --- | --- | --- |
| Session list failure | 会话列表读取失败，请刷新 | 工作階段清單讀取失敗，請重新整理 | Session list loading failed. Refresh the list. |
| Unsupported session management | 当前主机的会话管理不可用 | 目前主機的工作階段管理無法使用 | Session management is unavailable for this host. |
| Model list loading | 模型列表加载中 | 模型清單載入中 | Loading models. |
| Empty model list | 模型列表为空 | 模型清單為空 | The model list is empty. |
| Model list error | 模型列表读取失败，请重试 | 模型清單讀取失敗，請重試 | Model list loading failed. Try again. |
| Selected ID | 当前模型：{id} | 目前模型：{id} | Current model: {id} |
| Settings default | 使用设置中的默认模型 | 使用設定中的預設模型 | Using the model from settings. |
| Missing agent | 未找到该 Agent，请刷新列表 | 找不到此 Agent，請重新整理清單 | Agent not found. Refresh the list. |
| Missing pane | 未找到该 Herdr 面板，请刷新列表 | 找不到此 Herdr 面板，請重新整理清單 | Herdr pane not found. Refresh the list. |
| Missing session | 当前电脑的会话列表中没有此会话 | 目前電腦的工作階段清單沒有此工作階段 | This session is absent from this computer’s session list. |
| Shell alternative | 可改用「沙盒终端」。 | 可改用「沙盒終端機」。 | Use the sandbox terminal instead. |
| TCP failure | TCP 连接失败，请检查服务器地址、端口和网络 | TCP 連線失敗，請檢查伺服器位址、連接埠和網路 | TCP connection failed. Check the server address, port and network. |
| GitHub server error | GitHub 返回服务器错误（HTTP {status}），请重试 | GitHub 回傳伺服器錯誤（HTTP {status}），請重試 | GitHub returned HTTP {status}. Try again. |

## Caller boundaries and hosted verification

Use StudioLocalizations at widget boundaries. For diagnostics composed without a BuildContext, use an existing host locale or supply a narrow formatter from the owning caller. Production construction must select the active locale. Reuse one translation for identical session lookup results. Keep the exception class, safe server detail and machine-readable code available to non-widget callers.

For C8 the chip, disabled menu row and send request must agree when an ID is missing from the list. Never assign modelId during rendering or list refresh. Its setter clears reasoning effort. Check the late-list and sending cases in `test/chat_composer_card_test.dart` and `test/workbench_agent_pane_test.dart` and extend existing coverage for the retained ID.

For C12 inspect the actual error presentation path through `lib/github/github_auth_controller.dart`. Where a widget currently hides exceptions, display only an allowlisted numeric server status for the typed API error. Keep the generic fallback for unknown errors. The clone failure case in `test/github_workbench_widgets_test.dart:416` must continue to hide arbitrary error text.

Cloud checks also cover the existing runtime, harness and connection cases. Preserve retry callbacks, not-found types/codes, server messages, certificate timing branches and redaction. Use the approved PR workflow and record its immutable candidate and all job conclusions.
