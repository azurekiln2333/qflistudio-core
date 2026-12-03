/// 命令行工具发现。
///
/// 这一层只做路径/版本检查与启动绑定，不启动 host、PTY、mux 或协议会话。
library;

export 'cli_tool_catalog.dart';
export 'cli_tool_controller.dart';
export 'cli_tool_resolver.dart';
export 'cli_tool_result.dart';
export 'cli_tool_spec.dart';
export 'cli_tool_store.dart';
export 'windows_environment.dart';
