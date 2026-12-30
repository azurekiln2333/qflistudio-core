/// CLI 工具的标识、发现状态与静态描述。
///
/// 这一层只有纯数据：不读平台环境、不启动进程。目录、解析器、store 和
/// 设置页共用同一组类型。
library;

/// 命令行工具页展示的工具，顺序与 PRD 一致。
///
/// 持久化使用 [id] 字符串，枚举顺序调整不会改变已存数据。
enum CliToolId {
  herdr('herdr'),
  codex('codex'),
  claude('claude'),
  pi('pi'),
  gemini('gemini'),
  opencode('opencode'),
  agy('agy'),
  qwen('qwen'),
  kimi('kimi'),
  cursorAgent('cursor-agent'),
  copilot('copilot'),
  git('git'),
  gh('gh'),
  node('node');

  const CliToolId(this.id);

  /// 配置与诊断里的稳定字符串。
  final String id;

  /// 解析已持久化的字符串；未知值返回 null。
  ///
  /// 与持久化侧的 [CliDiscoveryStatus.fromName] / [CliPathSource.fromName] 同规则，
  /// 两侧一起修改，避免一个枚举能存不能读。
  static CliToolId? fromId(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    for (final tool in CliToolId.values) {
      if (tool.id == normalized) return tool;
    }
    return null;
  }
}

/// 一次路径/版本检查的结论。
///
/// 它只描述可执行文件与版本，不表示认证状态或协议可用性。
enum CliDiscoveryStatus {
  /// 正在重新检查；界面保留上一次的路径与版本。
  checking,

  /// 路径已解析，版本命令返回了内容。
  available,

  /// 系统 PATH 中没有这个工具。
  notFound,

  /// 用户填写的覆盖路径不存在或不可执行。
  invalidOverride,

  /// 路径已解析，但版本命令没有返回可识别内容。
  versionUnavailable,

  /// 版本探测超时、启动失败或输出超界。
  probeFailed,

  /// 当前平台不执行本机 CLI 探测（移动端、Web、鸿蒙）。
  unsupportedPlatform;

  /// 解析持久化的字符串；未知值返回 null。
  ///
  /// 输入不区分大小写，所以两侧都转小写再比：`name` 是 camelCase
  /// （`notFound`、`versionUnavailable`），只把输入转小写再与原文比，
  /// 会让多词状态在重读时全部丢失。
  static CliDiscoveryStatus? fromName(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    for (final status in CliDiscoveryStatus.values) {
      if (status.name.toLowerCase() == normalized) return status;
    }
    return null;
  }
}

/// 解析出的可执行文件来自哪一层。
enum CliPathSource {
  /// 运行时 PATH/PATHEXT。
  system,

  /// 命令行工具页保存的覆盖路径。
  manualOverride,

  /// 旧的 `qfli_harness_providers.json` 中的 executable。
  legacyProviderConfig;

  /// 解析持久化的字符串；未知值返回 null。
  ///
  /// 与 [CliDiscoveryStatus.fromName] 同一规则：输入与 `name` 都转小写，
  /// 否则 `manualOverride` / `legacyProviderConfig` 重读后变 null。
  static CliPathSource? fromName(Object? value) {
    if (value is! String) return null;
    final normalized = value.trim().toLowerCase();
    for (final source in CliPathSource.values) {
      if (source.name.toLowerCase() == normalized) return source;
    }
    return null;
  }
}

/// 一次真实启动是否可用。
enum CliInvocationSupport {
  /// 固定参数向量可以直接交给受监督进程工厂。
  supported,

  /// Windows 批处理垫片无法安全引用，禁止启动子进程。
  unsupportedShellShim,
}

/// 一个 CLI 的静态描述。目录里每个工具恰好一条。
class CliToolSpec {
  const CliToolSpec({
    required this.id,
    required this.label,
    required this.executableNames,
    required this.versionArguments,
    this.desktopOnly = true,
  });

  /// 稳定的工具标识。
  final CliToolId id;

  /// 设置页显示的名字。
  final String label;

  /// 按优先级尝试的可执行文件名，不带扩展名。
  final List<String> executableNames;

  /// 只用于版本探测的固定参数。
  final List<String> versionArguments;

  /// 仅桌面平台执行探测。
  final bool desktopOnly;

  /// 首选可执行文件名。
  String get primaryExecutableName => executableNames.first;
}
