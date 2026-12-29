/// 运行时 PATH/PATHEXT 视图。
///
/// Windows 上重新读取 Machine 与 User 注册表值，避免沿用 Explorer 启动时
/// 继承的旧 PATH。注册表访问、进程启动与环境来源都可注入，测试不触碰本机
/// 状态。
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/process_supervisor.dart';

/// 一个只读的注册表访问器。
///
/// 真实实现走 `reg query`；测试注入内存表。值名比较不区分大小写由调用方
/// 负责，读取器只需按给定名字返回。
abstract interface class WindowsRegistryReader {
  /// 读取一个可展开字符串值；不存在或读取失败返回 null。
  Future<String?> readValue({
    required String keyPath,
    required String valueName,
  });

  /// 读取整个键下的字符串值；读取失败返回空表。
  Future<Map<String, String>> readValues({required String keyPath});
}

/// Windows 系统环境键。
const String kMachineEnvironmentKey =
    r'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment';

/// 当前用户环境键。
const String kUserEnvironmentKey = r'HKCU\Environment';

/// 当前登录会话的易变环境键。
const String kVolatileEnvironmentKey = r'HKCU\Volatile Environment';

/// 一次注册表查询的输出。
class RegistryQueryOutput {
  const RegistryQueryOutput({
    required this.exitCode,
    required this.stdout,
    this.timedOut = false,
    this.outputLimitExceeded = false,
  });

  /// 子进程退出码；超时或输出超界为 -1。
  final int exitCode;

  /// 已按上限截断的 stdout。
  final String stdout;

  /// 是否超时。
  final bool timedOut;

  /// 是否因输出超界而取消。
  final bool outputLimitExceeded;

  bool get succeeded => !timedOut && !outputLimitExceeded && exitCode == 0;
}

/// 执行一次 `reg query` 的底座。
///
/// 抽出来是为了让真实实现走受监督子进程（超时可取消），测试直接给固定
/// 输出，不启动任何进程。
abstract interface class RegistryQueryRunner {
  Future<RegistryQueryOutput> run(
    List<String> arguments, {
    required Duration timeout,
    required int maxOutputBytes,
  });
}

/// 通过受监督子进程执行 `reg query`。
///
/// 超时后调用 `cancel()`：子进程被结束，不会留下孤儿 `reg.exe`；输出按
/// [maxOutputBytes] 截断并报 `outputLimitExceeded`，不无限读入内存。
class SupervisedRegistryQueryRunner implements RegistryQueryRunner {
  SupervisedRegistryQueryRunner({
    ProcessSupervisor? supervisor,
    this.executable = 'reg',
  }) : _supervisor = supervisor ?? ProcessSupervisor(),
       _ownsSupervisor = supervisor == null;

  final ProcessSupervisor _supervisor;
  final bool _ownsSupervisor;

  /// 注册表工具可执行文件。
  final String executable;

  @override
  Future<RegistryQueryOutput> run(
    List<String> arguments, {
    required Duration timeout,
    required int maxOutputBytes,
  }) async {
    final buffer = <int>[];
    var overflow = false;
    void append(List<int> chunk) {
      if (overflow || chunk.isEmpty) return;
      final remaining = maxOutputBytes - buffer.length;
      if (remaining <= 0) {
        overflow = true;
        return;
      }
      final take = chunk.length <= remaining ? chunk.length : remaining;
      buffer.addAll(chunk.take(take));
      if (take < chunk.length) overflow = true;
    }

    final done = Completer<void>();
    final subscriptions = <StreamSubscription<List<int>>>[];
    void completeQuietly() {
      if (!done.isCompleted) done.complete();
    }

    ManagedProcess process;
    try {
      // 注册后、启动前订阅：一次很快的 reg 查询可能在 start() 返回前就
      // 写完输出，之后再订阅拿不到字节。
      process = await _supervisor.start(
        executable,
        arguments,
        runInShell: false,
        onRegistered: (ManagedProcess managed) {
          subscriptions
            ..add(
              managed.stdout.listen(
                append,
                onDone: completeQuietly,
                onError: (Object _) {
                  completeQuietly();
                },
              ),
            )
            // stderr 也要读：不读就等于让管道背压挂住子进程。
            ..add(managed.stderr.listen((_) {}, onError: (Object _) {}));
        },
      );
    } on Object {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      return const RegistryQueryOutput(exitCode: -1, stdout: '');
    }

    var timedOut = false;
    var exitCode = -1;
    try {
      exitCode = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      try {
        await process.cancel();
      } on Object {
        // 取消失败仍返回本次结论，不向界面抛。
      }
      exitCode = -1;
    } on Object {
      exitCode = -1;
    }

    try {
      await done.future.timeout(const Duration(seconds: 1));
    } on Object {
      // 保留已读到的部分输出。
    }
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }

    return RegistryQueryOutput(
      exitCode: timedOut || overflow ? -1 : exitCode,
      stdout: String.fromCharCodes(buffer),
      timedOut: timedOut,
      outputLimitExceeded: overflow,
    );
  }

  /// 只释放自己创建的 Supervisor。
  Future<void> dispose() async {
    if (_ownsSupervisor) await _supervisor.dispose();
  }
}

/// 通过 `reg query` 读取注册表。
///
/// 只在显式重新检测或真实启动时调用。一次查询有上限时间与输出长度，失败
/// 返回 null，绝不抛出到界面层，也不留下活的子进程。
class RegQueryWindowsRegistryReader implements WindowsRegistryReader {
  RegQueryWindowsRegistryReader({
    RegistryQueryRunner? runner,
    this.timeout = const Duration(seconds: 3),
    this.maxOutputBytes = 128 * 1024,
  }) : _runner = runner ?? SupervisedRegistryQueryRunner();

  final RegistryQueryRunner _runner;

  /// 单次查询上限。
  final Duration timeout;

  /// 保留的 stdout 上限。
  final int maxOutputBytes;

  @override
  Future<String?> readValue({
    required String keyPath,
    required String valueName,
  }) async {
    final values = await _query(<String>['query', keyPath, '/v', valueName]);
    if (values == null) return null;
    for (final entry in values.entries) {
      if (entry.key.toLowerCase() == valueName.toLowerCase())
        return entry.value;
    }
    return null;
  }

  @override
  Future<Map<String, String>> readValues({required String keyPath}) async {
    return await _query(<String>['query', keyPath]) ?? const <String, String>{};
  }

  Future<Map<String, String>?> _query(List<String> arguments) async {
    RegistryQueryOutput result;
    try {
      result = await _runner.run(
        arguments,
        timeout: timeout,
        maxOutputBytes: maxOutputBytes,
      );
    } on Object {
      return null;
    }
    if (!result.succeeded) return null;
    return parseQueryOutput(result.stdout);
  }

  /// 解析 `reg query` 的表格输出。
  ///
  /// 每行形如 `    Path    REG_EXPAND_SZ    C:\Windows`。键名行以 `HKEY_`
  /// 开头，跳过。
  static Map<String, String> parseQueryOutput(String output) {
    final values = <String, String>{};
    for (final line in output.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('HKEY_')) continue;
      final match = _valueLine.firstMatch(trimmed);
      if (match == null) continue;
      final name = match.group(1)!.trim();
      final type = match.group(2)!.toUpperCase();
      final value = match.group(3) ?? '';
      if (name.isEmpty) continue;
      if (!type.startsWith('REG_')) continue;
      // 只接受字符串类型：REG_SZ 与 REG_EXPAND_SZ。
      if (type != 'REG_SZ' && type != 'REG_EXPAND_SZ') continue;
      values[name] = value;
    }
    return values;
  }

  static final RegExp _valueLine = RegExp(r'^(.+?)\s+(REG_[A-Z_]+)\s*(.*)$');
}

/// 提供一次运行时视图的来源。默认实现读取当前平台。
abstract interface class CliEnvironmentSource {
  Future<CliRuntimeEnvironment> read();
}

/// 合并后的环境视图。
///
/// [environment] 已包含展开后的 PATH/PATHEXT，可直接交给子进程工厂。
class CliRuntimeEnvironment {
  CliRuntimeEnvironment({
    required this.isWindows,
    required Map<String, String> environment,
    required this.pathValue,
    required this.pathExtValue,
    List<String> diagnostics = const <String>[],
  }) : environment = Map<String, String>.unmodifiable(environment),
       diagnostics = List<String>.unmodifiable(diagnostics);

  /// 按继承环境构造，不读注册表。
  factory CliRuntimeEnvironment.inherited(
    Map<String, String> inherited, {
    required bool isWindows,
  }) {
    final variables = Map<String, String>.from(inherited);
    final pathValue = inherited['PATH'] ?? inherited['Path'] ?? '';
    final pathExtValue =
        inherited['PATHEXT'] ?? inherited['PathExt'] ?? _defaultPathExt;
    if (isWindows) {
      variables['PATH'] = pathValue;
      variables['PATHEXT'] = pathExtValue;
    }
    return CliRuntimeEnvironment(
      isWindows: isWindows,
      environment: variables,
      pathValue: pathValue,
      pathExtValue: isWindows ? pathExtValue : '',
    );
  }

  /// 合并 Machine 与 User 注册表值，并展开百分号变量。
  ///
  /// 任一字段读取失败时按字段回落到继承值；两个作用域都失败时整段使用
  /// 继承值，因此不会凭空丢掉用户可用的目录。
  factory CliRuntimeEnvironment.fromWindowsRegistry({
    required Map<String, String> inherited,
    required Map<String, String>? machineValues,
    required Map<String, String>? userValues,
    required Map<String, String>? volatileValues,
    List<String> diagnostics = const <String>[],
  }) {
    final diagnosticsOut = <String>[...diagnostics];
    final variables = <String, String>{
      for (final entry in inherited.entries)
        entry.key.toUpperCase(): entry.value,
    };
    // 注册表里的其他变量也参与展开：Machine 定义 SystemRoot，User 定义
    // 自己的工具目录。优先级 inherited < Machine < User < volatile。
    machineValues?.forEach((String key, String value) {
      variables[key.toUpperCase()] = value;
    });
    userValues?.forEach((String key, String value) {
      variables[key.toUpperCase()] = value;
    });
    volatileValues?.forEach((String key, String value) {
      variables[key.toUpperCase()] = value;
    });

    String expand(String value) =>
        expandWindowsVariables(value, variables, diagnostics: diagnosticsOut);

    final machinePath = _caseInsensitive(machineValues, 'Path');
    final userPath = _caseInsensitive(userValues, 'Path');
    final inheritedPath = inherited['PATH'] ?? inherited['Path'] ?? '';
    String combinedPath;
    if (machinePath == null && userPath == null) {
      combinedPath = inheritedPath;
      diagnosticsOut.add('registry_path_unavailable');
    } else {
      combinedPath = <String>[
        if (machinePath != null) machinePath,
        if (userPath != null) userPath,
      ].where((String part) => part.trim().isNotEmpty).join(';');
    }

    final machinePathExt = _caseInsensitive(machineValues, 'PATHEXT');
    final userPathExt = _caseInsensitive(userValues, 'PATHEXT');
    final inheritedPathExt =
        inherited['PATHEXT'] ?? inherited['PathExt'] ?? _defaultPathExt;
    String combinedPathExt;
    if (machinePathExt == null && userPathExt == null) {
      combinedPathExt = inheritedPathExt;
      diagnosticsOut.add('registry_pathext_unavailable');
    } else {
      combinedPathExt = <String>[
        if (machinePathExt != null) machinePathExt,
        if (userPathExt != null) userPathExt,
      ].where((String part) => part.trim().isNotEmpty).join(';');
    }

    final expandedPath = expand(combinedPath);
    final expandedPathExt = expand(combinedPathExt);
    // Drop every inherited spelling of PATH/PATHEXT. Keeping `Path` next to
    // `PATH` would hand the child two different values in one environment
    // block, and which one wins is undefined.
    final environment = <String, String>{
      for (final entry in inherited.entries)
        if (!_isPathVariable(entry.key)) entry.key: entry.value,
      'PATH': expandedPath,
      'PATHEXT': expandedPathExt,
    };
    return CliRuntimeEnvironment(
      isWindows: true,
      environment: environment,
      pathValue: expandedPath,
      pathExtValue: expandedPathExt,
      diagnostics: diagnosticsOut,
    );
  }

  /// 当前平台是否 Windows。
  final bool isWindows;

  /// 已合并的环境变量。
  final Map<String, String> environment;

  /// 展开后的 PATH 原文。
  final String pathValue;

  /// 展开后的 PATHEXT 原文；非 Windows 为空串。
  final String pathExtValue;

  /// 读取失败的字段代码，例如 `registry_path_unavailable`。
  final List<String> diagnostics;

  /// 大小写不敏感地读变量；Windows 上不区分，POSIX 上区分。
  String? variable(String name) {
    if (!isWindows) return environment[name];
    final upper = name.toUpperCase();
    for (final entry in environment.entries) {
      if (entry.key.toUpperCase() == upper) return entry.value;
    }
    return null;
  }

  /// PATH 目录，保持原文顺序并按平台大小写规则去重。
  List<String> get pathDirectories {
    final raw = pathValue.split(isWindows ? ';' : ':');
    final seen = <String>{};
    final result = <String>[];
    for (final entry in raw) {
      final trimmed = entry.trim();
      if (trimmed.isEmpty) continue;
      final withoutQuotes = _stripQuotes(trimmed);
      if (withoutQuotes.isEmpty) continue;
      final key = isWindows ? withoutQuotes.toLowerCase() : withoutQuotes;
      if (!seen.add(key)) continue;
      result.add(withoutQuotes);
    }
    return result;
  }

  /// PATHEXT 扩展名，保持声明顺序并按大小写去重。
  List<String> get pathExtensions {
    if (!isWindows) return const <String>[];
    final seen = <String>{};
    final result = <String>[];
    for (final entry in pathExtValue.split(';')) {
      final trimmed = entry.trim();
      if (trimmed.isEmpty) continue;
      final normalized = trimmed.startsWith('.') ? trimmed : '.$trimmed';
      if (!seen.add(normalized.toLowerCase())) continue;
      result.add(normalized);
    }
    return result;
  }

  /// 交给子进程工厂的环境；PATH/PATHEXT 是本次刚读取的值。
  Map<String, String> toProcessEnvironment() =>
      Map<String, String>.unmodifiable(environment);

  static const String _defaultPathExt = '.COM;.EXE;.BAT;.CMD';

  /// PATH and PATHEXT in any casing the inherited environment may use.
  static bool _isPathVariable(String key) {
    final upper = key.toUpperCase();
    return upper == 'PATH' || upper == 'PATHEXT';
  }

  static String? _caseInsensitive(Map<String, String>? values, String name) {
    if (values == null) return null;
    for (final entry in values.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
    }
    return null;
  }

  static String _stripQuotes(String value) {
    if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
      return value.substring(1, value.length - 1).trim();
    }
    return value;
  }
}

/// 读取当前平台环境。
class ProcessCliEnvironmentSource implements CliEnvironmentSource {
  ProcessCliEnvironmentSource({
    Map<String, String>? inherited,
    WindowsRegistryReader? registry,
    bool? isWindows,
  }) : _inherited = inherited ?? Platform.environment,
       _usesDefaultInherited = inherited == null,
       _registry = registry,
       isWindows = isWindows ?? Platform.isWindows;

  final Map<String, String> _inherited;
  final bool _usesDefaultInherited;
  final WindowsRegistryReader? _registry;

  /// 目标平台。
  final bool isWindows;

  static CliRuntimeEnvironment? _sharedCached;
  static DateTime? _sharedCachedAt;
  static Future<CliRuntimeEnvironment>? _sharedInFlight;
  static const Duration _cacheTtl = Duration(seconds: 30);

  @override
  Future<CliRuntimeEnvironment> read() async {
    if (!isWindows) {
      return CliRuntimeEnvironment.inherited(_inherited, isWindows: false);
    }
    if (_registry == null && _usesDefaultInherited) {
      final cached = _sharedCached;
      final cachedAt = _sharedCachedAt;
      if (cached != null &&
          cachedAt != null &&
          DateTime.now().difference(cachedAt) < _cacheTtl) {
        return cached;
      }
      final pending = _sharedInFlight;
      if (pending != null) return pending;
      final future = _readRegistry().then((env) {
        _sharedCached = env;
        _sharedCachedAt = DateTime.now();
        return env;
      });
      _sharedInFlight = future.whenComplete(() {
        if (identical(_sharedInFlight, future)) _sharedInFlight = null;
      });
      return _sharedInFlight!;
    }
    return _readRegistry();
  }

  Future<CliRuntimeEnvironment> _readRegistry() async {
    final registry = _registry ?? RegQueryWindowsRegistryReader();
    final results = await Future.wait<Map<String, String>?>([
      _readValues(registry, kMachineEnvironmentKey),
      _readValues(registry, kUserEnvironmentKey),
      _readValues(registry, kVolatileEnvironmentKey),
    ]);
    final machine = results[0];
    final user = results[1];
    final volatileValues = results[2];
    final diagnostics = <String>[
      if (machine == null) 'machine_environment_unreadable',
      if (user == null) 'user_environment_unreadable',
    ];
    return CliRuntimeEnvironment.fromWindowsRegistry(
      inherited: _inherited,
      machineValues: machine,
      userValues: user,
      volatileValues: volatileValues,
      diagnostics: diagnostics,
    );
  }

  static Future<Map<String, String>?> _readValues(
    WindowsRegistryReader registry,
    String keyPath,
  ) async {
    try {
      final values = await registry.readValues(keyPath: keyPath);
      return values.isEmpty ? null : values;
    } on Object {
      return null;
    }
  }
}

/// 展开 `%NAME%`。
///
/// 最多展开 [maxPasses] 轮，未定义变量保持原文。超长结果直接截断到
/// [maxLength]，避免异常环境把路径字段放大成内存问题。
String expandWindowsVariables(
  String value,
  Map<String, String> variables, {
  List<String>? diagnostics,
  int maxPasses = 8,
  int maxLength = 64 * 1024,
}) {
  if (value.isEmpty || !value.contains('%')) return value;
  var current = value;
  for (var pass = 0; pass < maxPasses; pass++) {
    var changed = false;
    final buffer = StringBuffer();
    var index = 0;
    while (index < current.length) {
      final open = current.indexOf('%', index);
      if (open < 0) {
        buffer.write(current.substring(index));
        break;
      }
      buffer.write(current.substring(index, open));
      final close = current.indexOf('%', open + 1);
      if (close < 0) {
        buffer.write(current.substring(open));
        break;
      }
      final name = current.substring(open + 1, close);
      if (name.isEmpty) {
        // `%%` 是字面百分号。
        buffer.write('%');
        index = close + 1;
        changed = true;
        continue;
      }
      final replacement = variables[name.toUpperCase()];
      if (replacement == null) {
        buffer
          ..write('%')
          ..write(name)
          ..write('%');
      } else {
        buffer.write(replacement);
        changed = true;
      }
      index = close + 1;
    }
    current = buffer.toString();
    if (current.length > maxLength) {
      diagnostics?.add('environment_expansion_too_long');
      return current.substring(0, maxLength);
    }
    if (!changed) break;
  }
  return current;
}

/// 解析可执行文件名里的 `~`。
String expandHomePrefix(String value, String? homeDirectory) {
  if (homeDirectory == null || homeDirectory.isEmpty) return value;
  if (value == '~') return homeDirectory;
  if (value.startsWith('~/') || value.startsWith(r'~\')) {
    return p.join(homeDirectory, value.substring(2));
  }
  return value;
}
