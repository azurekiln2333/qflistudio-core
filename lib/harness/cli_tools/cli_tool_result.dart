/// 一次发现结果与启动描述。
///
/// [CliToolResult] 是显示缓存；[CliToolInvocation] 是实际启动绑定。二者
/// 分开，避免把设置页保存的旧路径当成可执行文件启动。
library;

import 'cli_tool_spec.dart';

/// 一个工具最近一次检查的结论。
class CliToolResult {
  const CliToolResult({
    required this.id,
    required this.status,
    this.checkedAt,
    this.resolvedPath,
    this.version,
    this.pathSource,
    this.diagnosticCode,
  });

  /// 目录里的工具。
  final CliToolId id;

  /// 路径/版本检查结论。
  final CliDiscoveryStatus status;

  /// 检查完成的时刻；从未检查为 null。
  final DateTime? checkedAt;

  /// 解析出的可执行文件绝对路径。
  final String? resolvedPath;

  /// 版本命令输出的首个非空行，最长 [maxVersionLength] 个字符。
  final String? version;

  /// 路径来源；未解析时为 null。
  final CliPathSource? pathSource;

  /// 稳定的诊断码，界面据此区分失败类别，不解析自由文本。
  final String? diagnosticCode;

  /// 版本文本上限，防止把整段错误输出当版本。
  static const int maxVersionLength = 160;

  /// 是否已解析到可执行文件。注意这仍然不代表认证或协议就绪。
  bool get hasExecutable => resolvedPath != null;

  /// 是否有可显示版本。
  bool get hasVersion => version != null && version!.isNotEmpty;

  CliToolResult copyWith({
    CliDiscoveryStatus? status,
    DateTime? checkedAt,
    String? resolvedPath,
    String? version,
    CliPathSource? pathSource,
    String? diagnosticCode,
  }) {
    return CliToolResult(
      id: id,
      status: status ?? this.status,
      checkedAt: checkedAt ?? this.checkedAt,
      resolvedPath: resolvedPath ?? this.resolvedPath,
      version: version ?? this.version,
      pathSource: pathSource ?? this.pathSource,
      diagnosticCode: diagnosticCode ?? this.diagnosticCode,
    );
  }

  /// 持久化形式。null 字段省略。
  Map<String, Object?> toJson() => <String, Object?>{
    'id': id.id,
    'status': status.name,
    if (checkedAt != null) 'checkedAt': checkedAt!.toIso8601String(),
    if (resolvedPath != null) 'path': resolvedPath,
    if (version != null) 'version': version,
    if (pathSource != null) 'source': pathSource!.name,
    if (diagnosticCode != null) 'diagnostic': diagnosticCode,
  };

  /// 解析持久化记录；id 或 status 不可识别时返回 null。
  static CliToolResult? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = CliToolId.fromId(value['id']);
    final status = CliDiscoveryStatus.fromName(value['status']);
    if (id == null || status == null) return null;
    return CliToolResult(
      id: id,
      status: status,
      checkedAt: _parseDateTime(value['checkedAt']),
      resolvedPath: _optionalString(value['path']),
      version: _boundedVersion(value['version']),
      pathSource: CliPathSource.fromName(value['source']),
      diagnosticCode: _optionalString(value['diagnostic']),
    );
  }

  static DateTime? _parseDateTime(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  static String? _optionalString(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _boundedVersion(Object? value) {
    final text = _optionalString(value);
    if (text == null) return null;
    final firstLine = text.split(RegExp(r'[\r\n]')).first.trim();
    if (firstLine.isEmpty) return null;
    return firstLine.length <= maxVersionLength
        ? firstLine
        : firstLine.substring(0, maxVersionLength);
  }
}

/// 实际启动绑定。
///
/// 每次启动子进程前重新解析一次。已保存的 [CliToolResult] 永远不会直接
/// 变成这里的 [executable]。
class CliToolInvocation {
  const CliToolInvocation({
    required this.id,
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.environment,
    required this.runInShell,
    required this.support,
  });

  /// 目录里的工具。
  final CliToolId id;

  /// 本次刚解析出的可执行文件绝对路径。
  final String executable;

  /// 固定的 CLI/协议参数；不包含用户文本。
  final List<String> arguments;

  /// 启动工作目录。
  final String workingDirectory;

  /// 合并后的运行时环境。
  final Map<String, String> environment;

  /// 直接二进制为 `false`。批处理垫片走 `cmd.exe /c`，仍为 `false`。
  final bool runInShell;

  /// 是否可以启动。
  final CliInvocationSupport support;

  /// 支持时可直接交给受监督进程工厂。
  bool get canLaunch => support == CliInvocationSupport.supported;
}

/// 设置页需要的全部持久化状态。
class CliToolSettingsSnapshot {
  const CliToolSettingsSnapshot({
    required this.overrides,
    required this.results,
  });

  /// 空快照：没有覆盖，也没有历史检查结果。
  static const CliToolSettingsSnapshot empty = CliToolSettingsSnapshot(
    overrides: <CliToolId, String>{},
    results: <CliToolId, CliToolResult>{},
  );

  /// 用户显式填写的覆盖路径。
  final Map<CliToolId, String> overrides;

  /// 最近一次检查结果。
  final Map<CliToolId, CliToolResult> results;
}
