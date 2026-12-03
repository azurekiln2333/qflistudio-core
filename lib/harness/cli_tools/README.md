# CLI tool discovery (`lib/harness/cli_tools`)

命令行工具页与协议适配器共用的路径/版本发现层。它不启动 host、PTY、mux
或协议会话；打开设置页只读 `qfli_cli_tools.json`。

## 文件

| 文件 | 职责 |
| --- | --- |
| `cli_tool_spec.dart` | `CliToolId`、`CliDiscoveryStatus`、`CliPathSource`、`CliInvocationSupport`、`CliToolSpec` |
| `cli_tool_catalog.dart` | 唯一 13 项 `kCliToolCatalog`，顺序与 PRD 一致 |
| `cli_tool_result.dart` | `CliToolResult`（显示缓存）、`CliToolInvocation`（启动绑定）、`CliToolSettingsSnapshot` |
| `windows_environment.dart` | `reg query` 读取 Machine/User/Volatile，PATH+PATHEXT 合并与 `%VAR%` 展开 |
| `cli_tool_store.dart` | `qfli_cli_tools.json` 的 `CliToolStore` 与 `JsonCliToolStore` |
| `cli_tool_controller.dart` | `CliToolController`（`ChangeNotifier`） |
| `cli_tool_resolver.dart` | `CliToolResolver` 与 `LocalCliToolResolver`、版本探测、垫片安全检查 |

## 调用约定

```dart
final controller = CliToolController(
  resolver: LocalCliToolResolver(
    legacyProviders: JsonLegacyProviderSource(),
  ),
  store: JsonCliToolStore(),
);
await controller.load(); // 只读盘，不探测
await controller.redetect(tool.id); // 用户显式点 Recheck 才启动
```

真实启动永远重新解析：

```dart
final invocation = await resolver.resolveInvocation(
  spec,
  arguments: const <String>['app-server'],
  workingDirectory: cwd,
  overridePath: controller.overrideFor(spec.id),
);
if (!invocation.canLaunch) return; // unsupportedShellShim：不启动
await supervisor.start(
  invocation.executable,
  invocation.arguments,
  workingDirectory: invocation.workingDirectory,
  environment: invocation.environment,
  includeParentEnvironment: false,
  runInShell: invocation.runInShell,
);
```

## 不变量

1. 设置页保存的 `CliToolResult` 只是显示缓存，禁止当作可执行文件启动。
2. `load()` 只读存储；只有 `redetect` / `redetectAll` 才会创建子进程。
3. 覆盖路径只按路径解释。无效路径保留原文并返回 `invalidOverride`，不回落
   到 PATH。
4. Windows 每次解析与每次启动都重新读注册表 PATH/PATHEXT；读取失败按字段
   回落到继承值。写回子进程环境时只保留一个 `PATH` 和一个 `PATHEXT`。
5. 版本探测与真实启动走同一个 `_launchFor` 决定：`.cmd` / `.bat` 只在固定
   参数向量通过引用检查时经 `cmd.exe /s /c` 启动；否则返回
   `unsupportedShellShim`（探测侧为 `shell_shim_unsupported`）并且不创建
   子进程。用户文本永远走协议 stdin。
6. 探测与 `reg query` 在注册后、子进程启动前订阅 stdout/stderr，极短的命令
   不会丢失输出。
7. 文件只写覆盖路径与紧凑结果：不写 PATH、命令输出、凭据、协议事件或
   对话内容。写入前确认存储目录存在；`LocalFileBackend` 无声跳过时按
   `CliToolPersistenceException` 报告，不把未落盘改动当成功。
8. 覆盖路径与检测结果是两类独立写入，各自保留失败：一次成功的结果写回
   不会抹掉“覆盖路径没保存”的提示。
