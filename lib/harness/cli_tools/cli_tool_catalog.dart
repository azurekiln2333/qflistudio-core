/// 命令行工具目录：唯一一份 14 项不可变列表。
library;

import 'cli_tool_spec.dart';

/// 每个工具的版本参数固定，不接收用户文本。
///
/// `node` 与 `npm` 系工具的垫片来自同一目录，所以 `node` 也可能命中
/// `node.cmd`；解析器按 PATHEXT 顺序与垫片安全检查决定能否启动。
const List<CliToolSpec> kCliToolCatalog = <CliToolSpec>[
  CliToolSpec(
    id: CliToolId.herdr,
    label: 'herdr',
    executableNames: <String>['herdr'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.codex,
    label: 'Codex',
    executableNames: <String>['codex'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.claude,
    label: 'Claude Code',
    executableNames: <String>['claude'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.pi,
    label: 'Pi',
    executableNames: <String>['pi'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.gemini,
    label: 'Gemini CLI',
    executableNames: <String>['gemini'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.opencode,
    label: 'OpenCode',
    executableNames: <String>['opencode'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.agy,
    label: 'Antigravity (AGY)',
    executableNames: <String>['agy', 'agy.exe'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.qwen,
    label: 'Qwen Code',
    executableNames: <String>['qwen'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.kimi,
    label: 'Kimi CLI',
    executableNames: <String>['kimi'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.cursorAgent,
    label: 'Cursor Agent',
    executableNames: <String>['cursor-agent', 'cursor-agent.cmd'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.copilot,
    label: 'GitHub Copilot CLI',
    executableNames: <String>['copilot'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.git,
    label: 'Git',
    executableNames: <String>['git'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.gh,
    label: 'GitHub CLI',
    executableNames: <String>['gh'],
    versionArguments: <String>['--version'],
  ),
  CliToolSpec(
    id: CliToolId.node,
    label: 'Node.js',
    executableNames: <String>['node'],
    versionArguments: <String>['--version'],
  ),
];

/// 按 id 查目录项；不在目录里返回 null。
CliToolSpec? cliToolSpecFor(CliToolId id) {
  for (final spec in kCliToolCatalog) {
    if (spec.id == id) return spec;
  }
  return null;
}

/// 目录里全部工具 id，顺序与目录一致。
List<CliToolId> get kCliToolOrder => <CliToolId>[
  for (final spec in kCliToolCatalog) spec.id,
];
