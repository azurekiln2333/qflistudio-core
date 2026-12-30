/// CLI 可执行文件解析与启动绑定。
///
/// 解析顺序固定：命令行工具页覆盖路径 → 旧的 `qfli_harness_providers.json`
/// executable → 运行时 PATH。Windows 每次解析都重新读取 Machine/User 注册表
/// PATH/PATHEXT，并按 PATHEXT 顺序补全扩展名。
///
/// 真实启动必须调用 [resolveInvocation]：设置页保存的结果只是显示缓存。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../../services/local_store_backend.dart';
import '../../services/process_supervisor.dart';
import 'cli_tool_result.dart';
import 'cli_tool_spec.dart';
import 'windows_environment.dart';

/// 文件系统探测，注入后测试不触碰本机磁盘。
class CliFileSystem {
  CliFileSystem({
    bool Function(String path)? fileExists,
    List<String>? Function(String directory)? listDirectory,
  }) : fileExists = fileExists ?? _defaultFileExists,
       listDirectory = listDirectory ?? _defaultListDirectory;

  /// 路径是否是普通文件（跟随链接）。
  final bool Function(String path) fileExists;

  /// 目录下的条目名；不可读返回 null。
  final List<String>? Function(String directory) listDirectory;

  static bool _defaultFileExists(String path) {
    if (path.isEmpty) return false;
    final type = FileSystemEntity.typeSync(path, followLinks: true);
    return type == FileSystemEntityType.file;
  }

  static List<String>? _defaultListDirectory(String directory) {
    try {
      return <String>[
        for (final entity in Directory(directory).listSync(followLinks: false))
          p.basename(entity.path),
      ];
    } on Object {
      return null;
    }
  }
}

/// 一次磁盘探测请求，交给后台 isolate 批量执行。
typedef _CliFsRequest = ({List<String> exists, List<String> lists});

/// 批量探测的返回类型。
typedef _CliFsBatchResult = ({
  Map<String, bool> exists,
  Map<String, List<String>?> lists,
});

/// 在后台 isolate 里批量跑真实磁盘探测，避免在 UI 主线程同步扫 PATH /
/// ProgramFiles（Windows 高频卡死根因）。返回 (path→是否存在, dir→条目)。
Future<_CliFsBatchResult> _probeFileSystemBatch(_CliFsRequest request) {
  return Isolate.run<_CliFsBatchResult>(() {
    final exists = <String, bool>{};
    for (final path in request.exists) {
      exists[path] = CliFileSystem._defaultFileExists(path);
    }
    final lists = <String, List<String>?>{};
    for (final directory in request.lists) {
      lists[directory] = CliFileSystem._defaultListDirectory(directory);
    }
    return (exists: exists, lists: lists);
  });
}

/// 一次版本探测的结果。
class CliProbeOutput {
  const CliProbeOutput({
    required this.exitCode,
    required this.output,
    this.timedOut = false,
    this.outputLimitExceeded = false,
    this.startFailed = false,
  });

  /// 子进程退出码；超时、输出超界或启动失败时为 -1。
  final int exitCode;

  /// 合并后的 stdout 与 stderr，已按上限截断。
  final String output;

  /// 是否超时。
  final bool timedOut;

  /// 是否因输出超过上限而中止。
  final bool outputLimitExceeded;

  /// 子进程未能启动。
  final bool startFailed;
}

/// 版本探测契约。
abstract interface class CliVersionProbe {
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  });
}

/// 用受监督子进程执行版本探测。
///
/// 只跑固定参数，限定时间与输出长度。stdout 与 stderr 都读，Node 版 CLI
/// 常把版本写进其中任意一个。
class SupervisedCliVersionProbe implements CliVersionProbe {
  SupervisedCliVersionProbe({
    ProcessSupervisor? supervisor,
    Duration timeout = const Duration(seconds: 5),
    int maxOutputBytes = 8 * 1024,
  }) : _supervisor = supervisor ?? ProcessSupervisor(),
       _ownsSupervisor = supervisor == null,
       timeout = timeout,
       maxOutputBytes = maxOutputBytes;

  final ProcessSupervisor _supervisor;
  final bool _ownsSupervisor;

  /// 单次探测上限。
  final Duration timeout;

  /// 保留的输出字节上限。
  final int maxOutputBytes;

  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async {
    final output = <int>[];
    var overflow = false;
    void completeQuietly(Completer<void> completer) {
      if (!completer.isCompleted) completer.complete();
    }

    void append(List<int> chunk) {
      if (overflow || chunk.isEmpty) return;
      final remaining = maxOutputBytes - output.length;
      if (remaining <= 0) {
        overflow = true;
        return;
      }
      final take = chunk.length <= remaining ? chunk.length : remaining;
      output.addAll(chunk.take(take));
      if (take < chunk.length) overflow = true;
    }

    // 两个管道都要读完：CLI 常把版本写进 stderr，退出后管道里还有尾巴。
    final stdoutDone = Completer<void>();
    final stderrDone = Completer<void>();
    final subscriptions = <StreamSubscription<List<int>>>[];

    ManagedProcess process;
    try {
      // 在注册后、子进程启动前订阅：极短的版本命令可能在 start() 返回前
      // 就已经写完输出，之后再订阅会丢掉它。
      process = await _supervisor.start(
        executable,
        arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        includeParentEnvironment: false,
        runInShell: runInShell,
        onRegistered: (ManagedProcess managed) {
          subscriptions.addAll(<StreamSubscription<List<int>>>[
            managed.stdout.listen(
              append,
              onDone: () {
                completeQuietly(stdoutDone);
              },
              onError: (Object _) {
                completeQuietly(stdoutDone);
              },
            ),
            managed.stderr.listen(
              append,
              onDone: () {
                completeQuietly(stderrDone);
              },
              onError: (Object _) {
                completeQuietly(stderrDone);
              },
            ),
          ]);
        },
      );
    } on Object {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
      return const CliProbeOutput(exitCode: -1, output: '', startFailed: true);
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
        // 取消失败也要返回本次结论，不向界面抛。
      }
      exitCode = -1;
    } on Object {
      exitCode = -1;
    }

    // 等两个管道关闭，再结束订阅。超过上限后不再追加，读到的内容已经够
    // 判定 probeFailed；子进程仍有总时限，不会无限运行。
    try {
      await Future.wait<void>(<Future<void>>[
        stdoutDone.future,
        stderrDone.future,
      ]).timeout(const Duration(seconds: 2));
    } on Object {
      // 保留已收到的部分输出。
    }
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }

    return CliProbeOutput(
      exitCode: timedOut || overflow ? -1 : exitCode,
      output: String.fromCharCodes(output),
      timedOut: timedOut,
      outputLimitExceeded: overflow,
    );
  }

  /// 只释放自己创建的 Supervisor。
  Future<void> dispose() async {
    if (_ownsSupervisor) await _supervisor.dispose();
  }
}

/// 旧提供方配置里的启动信息。
class CliLegacyLaunch {
  const CliLegacyLaunch({
    required this.executable,
    this.detectPaths = const <String>[],
  });

  /// 配置里的 executable，可以是名字或路径。
  final String executable;

  /// 配置里的额外探测路径。
  final List<String> detectPaths;
}

/// 只读的旧提供方配置来源。
///
/// 只读取 `executable` 与 `detectPaths`，不重写文件，也不复制其他字段。
abstract interface class CliLegacyProviderSource {
  Future<CliLegacyLaunch?> forTool(CliToolId id);
}

/// 读取同一目录下的 `qfli_harness_providers.json`。
class JsonLegacyProviderSource implements CliLegacyProviderSource {
  JsonLegacyProviderSource({
    LocalStoreBackend? backend,
    this.maxBytes = 64 * 1024,
  }) : _backend =
           backend ?? const LocalFileBackend('qfli_harness_providers.json');

  final LocalStoreBackend _backend;
  final int maxBytes;

  @override
  Future<CliLegacyLaunch?> forTool(CliToolId id) async {
    String? raw;
    try {
      raw = await _backend.read();
    } on Object {
      return null;
    }
    if (raw == null || raw.trim().isEmpty || raw.length > maxBytes) return null;
    return parse(raw, id);
  }

  /// 从配置文本里取出某个内置 id 的启动信息。
  static CliLegacyLaunch? parse(String raw, CliToolId id) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return null;
    }
    final rawProviders = decoded is Map ? decoded['providers'] : decoded;
    if (rawProviders is! List) return null;
    for (final item in rawProviders) {
      if (item is! Map) continue;
      final rawId = item['id'];
      if (rawId is! String || rawId.trim() != id.id) continue;
      final rawExecutable = item['executable'];
      if (rawExecutable is! String || rawExecutable.trim().isEmpty) return null;
      final detectPaths = <String>[];
      final rawDetect = item['detectPaths'];
      if (rawDetect is List) {
        for (final value in rawDetect) {
          if (value is String && value.trim().isNotEmpty) {
            detectPaths.add(value.trim());
          }
        }
      }
      return CliLegacyLaunch(
        executable: rawExecutable.trim(),
        detectPaths: List<String>.unmodifiable(detectPaths),
      );
    }
    return null;
  }
}

/// 解析失败的稳定异常，携带失败状态。
class CliToolResolutionException implements Exception {
  const CliToolResolutionException({
    required this.id,
    required this.status,
    required this.message,
  });

  /// 目录里的工具。
  final CliToolId id;

  /// 失败状态，与 [CliToolResult.status] 同义。
  final CliDiscoveryStatus status;

  /// 面向日志的说明，不拼接用户文本。
  final String message;

  @override
  String toString() =>
      'CliToolResolutionException(${id.id}, ${status.name}): $message';
}

/// 发现与启动绑定契约。
abstract interface class CliToolResolver {
  /// 解析路径与版本。不抛异常：失败通过状态返回。
  Future<CliToolResult> resolve(CliToolSpec tool, {String? overridePath});

  /// 解析一次真实启动。每次调用都重新读取运行时环境。
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  });
}

/// 默认解析器。
class LocalCliToolResolver implements CliToolResolver {
  LocalCliToolResolver({
    CliEnvironmentSource? environmentSource,
    CliVersionProbe? versionProbe,
    CliLegacyProviderSource? legacyProviders,
    CliFileSystem? fileSystem,
    bool? isWindows,
    bool? isDesktop,
    String? homeDirectory,
    List<String> additionalSearchDirectories = const <String>[],
    Duration probeTimeout = const Duration(seconds: 5),
  }) : _environmentSource = environmentSource ?? ProcessCliEnvironmentSource(),
       _versionProbe =
           versionProbe ?? SupervisedCliVersionProbe(timeout: probeTimeout),
       _ownsVersionProbe = versionProbe == null,
       _legacyProviders = legacyProviders,
       _fileSystem = fileSystem ?? CliFileSystem(),
       _defaultFileSystem = fileSystem == null,
       isWindows = isWindows ?? Platform.isWindows,
       isDesktop =
           isDesktop ??
           (Platform.isWindows || Platform.isMacOS || Platform.isLinux),
       homeDirectory =
           homeDirectory ??
           Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'],
       additionalSearchDirectories = List<String>.unmodifiable(
         additionalSearchDirectories,
       );

  final CliEnvironmentSource _environmentSource;
  final CliVersionProbe _versionProbe;
  final bool _ownsVersionProbe;
  final CliLegacyProviderSource? _legacyProviders;
  final CliFileSystem _fileSystem;
  final bool _defaultFileSystem;

  /// 默认文件系统探测的后台预取缓存。命中即走缓存，不再同步触盘；缓存未
  /// 命中（漏收集的边角）才回落到注入/默认回调。
  final Map<String, bool> _fsExistsCache = <String, bool>{};
  final Map<String, List<String>?> _fsListCache = <String, List<String>?>{};
  bool _fsPrefetched = false;
  final Map<String, ({DateTime at, CliToolResult result})> _probeCache =
      <String, ({DateTime at, CliToolResult result})>{};
  static const Duration _probeCacheTtl = Duration(minutes: 5);

  /// 目标平台是否 Windows。
  final bool isWindows;

  /// 当前平台是否能执行本机 CLI。
  final bool isDesktop;

  /// 展开 `~` 用的主目录。
  final String? homeDirectory;

  /// PATH 之后继续探测的目录，默认不额外搜索。
  final List<String> additionalSearchDirectories;

  /// Windows 上可执行的扩展名，按 PATHEXT 声明顺序过滤。
  static const Set<String> runnableWindowsExtensions = <String>{
    '.exe',
    '.com',
    '.cmd',
    '.bat',
  };

  p.Context get _path => isWindows ? p.windows : p.posix;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    final checkedAt = DateTime.now();
    if (!isDesktop) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.unsupportedPlatform,
        checkedAt: checkedAt,
        diagnosticCode: tool.desktopOnly
            ? 'desktop_only'
            : 'platform_unsupported',
      );
    }
    return _resolveWith(
      tool,
      environment: await _readEnvironment(),
      overridePath: overridePath,
      checkedAt: checkedAt,
    );
  }

  /// 用一份环境快照完成路径解析。
  ///
  /// 探测与真实启动共用同一份 PATH/PATHEXT，避免两次读取之间 PATH 变化。
  Future<CliToolResult> _resolveWith(
    CliToolSpec tool, {
    required CliRuntimeEnvironment environment,
    required String? overridePath,
    required DateTime checkedAt,
  }) async {
    final location = await _locateWith(
      tool,
      environment: environment,
      overridePath: overridePath,
    );
    final path = location.path;
    if (path == null) {
      return CliToolResult(
        id: tool.id,
        status: location.failure ?? CliDiscoveryStatus.notFound,
        checkedAt: checkedAt,
        resolvedPath: location.overrideText,
        pathSource: location.source,
        diagnosticCode: location.diagnostic,
      );
    }
    return _probe(tool, path, location.source!, environment, checkedAt);
  }

  /// 只解析路径，不跑版本命令。
  ///
  /// `resolveInvocation` 走这里：真实启动只关心路径与环境，设置页保存的
  /// 版本结果是显示缓存。
  Future<_CliLocation> _locateWith(
    CliToolSpec tool, {
    required CliRuntimeEnvironment environment,
    required String? overridePath,
  }) async {
    // 默认真实文件系统：先把本次会探测的候选全部收集，放进后台 isolate
    // 批量预取，之后的探测回调只读缓存，UI 主线程零同步 IO。注入了自定义
    // 文件系统（测试）则跳过，保持原同步回调路径。
    if (_defaultFileSystem) {
      await _prefetchFileSystem(tool, environment, overridePath);
    }
    final manual = _trimmed(overridePath);
    if (manual != null) {
      // 覆盖路径只解释成路径：名字不落到 PATH，避免拼写错误静默命中另一个
      // 已安装版本。
      final hit = _probePath(_expand(manual, environment), environment);
      if (hit == null) {
        return _CliLocation.failure(
          status: CliDiscoveryStatus.invalidOverride,
          diagnostic: 'override_missing',
          source: CliPathSource.manualOverride,
          overrideText: manual,
        );
      }
      return _CliLocation.found(hit, CliPathSource.manualOverride);
    }

    final legacy = await _legacyFor(tool.id);
    if (legacy != null) {
      for (final detectPath in <String>[
        ...legacy.detectPaths,
        legacy.executable,
      ]) {
        final expanded = _expand(detectPath, environment);
        final hit = _locateCandidate(expanded, environment, includePath: true);
        if (hit == null) continue;
        return _CliLocation.found(hit, CliPathSource.legacyProviderConfig);
      }
    }

    for (final name in tool.executableNames) {
      final hit = _locateCandidate(name, environment, includePath: false);
      if (hit == null) continue;
      return _CliLocation.found(hit, CliPathSource.system);
    }

    return _CliLocation.failure(
      status: CliDiscoveryStatus.notFound,
      diagnostic: 'path_not_found',
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    if (!isDesktop) {
      throw CliToolResolutionException(
        id: tool.id,
        status: CliDiscoveryStatus.unsupportedPlatform,
        message: '本平台不执行本机 CLI',
      );
    }
    // 真实启动只读一次环境，也不跑版本探测：路径与环境必须来自同一快照。
    final environment = await _readEnvironment();
    final location = await _locateWith(
      tool,
      environment: environment,
      overridePath: overridePath,
    );
    final path = location.path;
    if (path == null) {
      throw CliToolResolutionException(
        id: tool.id,
        status: location.failure ?? CliDiscoveryStatus.notFound,
        message:
            location.diagnostic ??
            (location.failure ?? CliDiscoveryStatus.notFound).name,
      );
    }

    if (isWindows && isWindowsBatchFile(path)) {
      final launch = _launchFor(path, arguments, environment);
      if (launch.support != CliInvocationSupport.supported) {
        // 垫片不安全：暴露能力缺口，不尝试启动。
        return CliToolInvocation(
          id: tool.id,
          executable: path,
          arguments: List<String>.unmodifiable(arguments),
          workingDirectory: workingDirectory,
          environment: environment.toProcessEnvironment(),
          runInShell: false,
          support: CliInvocationSupport.unsupportedShellShim,
        );
      }
      return CliToolInvocation(
        id: tool.id,
        executable: launch.executable,
        arguments: launch.arguments,
        workingDirectory: workingDirectory,
        environment: environment.toProcessEnvironment(),
        runInShell: false,
        support: CliInvocationSupport.supported,
      );
    }

    return CliToolInvocation(
      id: tool.id,
      executable: path,
      arguments: List<String>.unmodifiable(arguments),
      workingDirectory: workingDirectory,
      environment: environment.toProcessEnvironment(),
      runInShell: false,
      support: CliInvocationSupport.supported,
    );
  }

  /// 决定一次启动的可执行文件与参数向量。
  ///
  /// 版本探测与真实启动共用这一个判断：Dart 的 `Process.start` 不能直接执行
  /// 批处理文件，所以 `.cmd`/`.bat` 必须经 `cmd.exe /s /c`。垫片引用不安全时
  /// 返回 `unsupportedShellShim`，两侧都不启动子进程。
  _CliLaunch _launchFor(
    String path,
    List<String> arguments,
    CliRuntimeEnvironment environment,
  ) {
    if (!isWindows || !isWindowsBatchFile(path)) {
      return _CliLaunch(
        executable: path,
        arguments: List<String>.unmodifiable(arguments),
        support: CliInvocationSupport.supported,
      );
    }
    final shim = windowsShellShimInvocation(
      scriptPath: path,
      arguments: arguments,
    );
    if (shim == null) {
      return _CliLaunch(
        executable: path,
        arguments: List<String>.unmodifiable(arguments),
        support: CliInvocationSupport.unsupportedShellShim,
      );
    }
    return _CliLaunch(
      executable: _commandProcessorPath(environment) ?? 'cmd.exe',
      arguments: List<String>.unmodifiable(shim),
      support: CliInvocationSupport.supported,
    );
  }

  Future<CliRuntimeEnvironment> _readEnvironment() async {
    try {
      return await _environmentSource.read();
    } on Object {
      return CliRuntimeEnvironment.inherited(
        const <String, String>{},
        isWindows: isWindows,
      );
    }
  }

  Future<CliLegacyLaunch?> _legacyFor(CliToolId id) async {
    final source = _legacyProviders;
    if (source == null) return null;
    try {
      return await source.forTool(id);
    } on Object {
      return null;
    }
  }

  Future<CliToolResult> _probe(
    CliToolSpec tool,
    String path,
    CliPathSource source,
    CliRuntimeEnvironment environment,
    DateTime checkedAt,
  ) async {
    final cacheKey = '${tool.id.id}\n${isWindows ? path.toLowerCase() : path}';
    if (_ownsVersionProbe) {
      final cached = _probeCache[cacheKey];
      if (cached != null && checkedAt.difference(cached.at) < _probeCacheTtl) {
        return cached.result;
      }
    }
    final workingDirectory = _probeWorkingDirectory(path);
    // 同一个启动决策：`.cmd` 垫片必须走 cmd.exe，否则真实环境里每次
    // 探测都会失败，界面会把已安装的工具报成 probeFailed。
    final launch = _launchFor(
      path,
      List<String>.unmodifiable(tool.versionArguments),
      environment,
    );
    if (launch.support != CliInvocationSupport.supported) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'shell_shim_unsupported',
      );
    }
    CliProbeOutput output;
    try {
      output = await _versionProbe.run(
        executable: launch.executable,
        arguments: launch.arguments,
        workingDirectory: workingDirectory,
        environment: environment.toProcessEnvironment(),
        runInShell: false,
      );
    } on Object {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'probe_start_failed',
      );
    }

    if (output.startFailed) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'probe_start_failed',
      );
    }
    if (output.outputLimitExceeded) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'version_output_too_long',
      );
    }
    if (output.timedOut) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'version_probe_timeout',
      );
    }
    final version = _firstLine(output.output);
    if (output.exitCode != 0) {
      return CliToolResult(
        id: tool.id,
        status: version == null
            ? CliDiscoveryStatus.probeFailed
            : CliDiscoveryStatus.versionUnavailable,
        checkedAt: checkedAt,
        resolvedPath: path,
        version: version,
        pathSource: source,
        diagnosticCode: 'version_command_failed',
      );
    }
    if (version == null) {
      return CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.versionUnavailable,
        checkedAt: checkedAt,
        resolvedPath: path,
        pathSource: source,
        diagnosticCode: 'version_empty',
      );
    }
    final resolved = CliToolResult(
      id: tool.id,
      status: CliDiscoveryStatus.available,
      checkedAt: checkedAt,
      resolvedPath: path,
      version: version,
      pathSource: source,
      diagnosticCode: isWindowsBatchFile(path) ? 'shell_shim' : null,
    );
    if (_ownsVersionProbe) {
      _probeCache[cacheKey] = (at: checkedAt, result: resolved);
    }
    return resolved;
  }

  String _probeWorkingDirectory(String executable) {
    try {
      final current = Directory.current.path;
      if (current.isNotEmpty && Directory(current).existsSync()) return current;
    } on Object {
      // 忽略：回落到可执行文件目录。
    }
    return _path.dirname(executable);
  }

  /// 解析一个候选：路径或 PATH 中的名字。
  String? _locateCandidate(
    String raw,
    CliRuntimeEnvironment environment, {
    required bool includePath,
  }) {
    if (raw.isEmpty) return null;
    final expanded = _expand(raw, environment);
    if (_looksLikePath(expanded)) {
      return _probePath(expanded, environment);
    }
    if (!includePath) {
      return _searchPath(expanded, environment);
    }
    final inPath = _searchPath(expanded, environment);
    if (inPath != null) return inPath;
    // 旧配置里的相对路径也按路径尝试一次。
    return _probePath(expanded, environment);
  }

  String? _searchPath(String name, CliRuntimeEnvironment environment) {
    final extensions = _candidateExtensions(name, environment);
    final directories = <String>[
      ...environment.pathDirectories,
      ...additionalSearchDirectories.map(
        (String dir) => _expand(dir, environment),
      ),
    ];
    for (final directory in directories) {
      for (final extension in extensions) {
        final candidate = _path.normalize(
          '$directory${_path.separator}$name$extension',
        );
        final hit = _probeFile(candidate);
        if (hit != null) return hit;
      }
    }
    return null;
  }

  List<String> _candidateExtensions(
    String name,
    CliRuntimeEnvironment environment,
  ) {
    if (!isWindows) return const <String>[''];
    final lower = name.toLowerCase();
    // 已写可执行扩展名（.exe/.cmd/...）时只试原文。其他扩展名交给 PATH
    // 查找时的原文尝试，避免把 `tool.ps1` 拼成 `tool.ps1.exe`。
    if (lower.contains('.')) return const <String>[''];
    final declared = <String>[
      for (final ext in environment.pathExtensions)
        if (runnableWindowsExtensions.contains(ext.toLowerCase())) ext,
    ];
    // PATHEXT 可能不含任何可运行类型（例如被改成 `.PS1`）。此时用 Windows 默认
    // 集合继续查找，否则整台机器会把已安装的工具全部报成 notFound；查找顺序
    // 仍然优先使用声明过的扩展名。
    final ordered = declared.isEmpty
        ? const <String>['.COM', '.EXE', '.BAT', '.CMD']
        : declared;
    // PATHEXT 之后补一次原文：无扩展名的可执行文件在部分环境里仍可运行。
    return <String>[...ordered, ''];
  }

  String? _probePath(String path, CliRuntimeEnvironment environment) {
    final direct = _probeFile(_path.normalize(path));
    if (direct != null) return direct;
    if (!isWindows) return null;
    if (_path.extension(path).isNotEmpty) return null;
    for (final ext in _candidateExtensions(_path.basename(path), environment)) {
      if (ext.isEmpty) continue;
      final hit = _probeFile(_path.normalize('$path$ext'));
      if (hit != null) return hit;
    }
    return null;
  }

  /// 收集本次解析会触到的全部文件/目录候选，后台批量探测并填缓存。
  Future<void> _prefetchFileSystem(
    CliToolSpec tool,
    CliRuntimeEnvironment environment,
    String? overridePath,
  ) async {
    if (_fsPrefetched) return;
    _fsPrefetched = true;
    final exists = <String>{};
    final lists = <String>{};
    void addPath(String raw) {
      final expanded = _expand(raw, environment);
      if (_looksLikePath(expanded)) {
        exists.add(_path.normalize(expanded));
        if (isWindows && _path.extension(expanded).isEmpty) {
          for (final ext in _candidateExtensions(
            _path.basename(expanded),
            environment,
          )) {
            if (ext.isNotEmpty) {
              exists.add(_path.normalize('$expanded$ext'));
            }
          }
        }
        lists.add(_path.dirname(_path.normalize(expanded)));
      }
    }

    final manual = _trimmed(overridePath);
    if (manual != null) addPath(manual);
    final legacy = await _legacyFor(tool.id);
    if (legacy != null) {
      for (final detectPath in <String>[
        ...legacy.detectPaths,
        legacy.executable,
      ]) {
        addPath(detectPath);
      }
    }
    for (final name in tool.executableNames) {
      for (final ext in _candidateExtensions(name, environment)) {
        for (final directory in <String>[
          ...environment.pathDirectories,
          ...additionalSearchDirectories.map(
            (String dir) => _expand(dir, environment),
          ),
        ]) {
          exists.add(
            _path.normalize('$directory${_path.separator}$name$ext'),
          );
        }
      }
    }
    // cmd.exe 兜底（COMSPEC / SystemRoot）。
    final comspec =
        environment.variable('ComSpec') ?? environment.variable('COMSPEC');
    if (comspec != null) exists.add(comspec);
    final systemRoot =
        environment.variable('SystemRoot') ?? environment.variable('windir');
    if (systemRoot != null) {
      exists.add(_path.join(systemRoot, 'System32', 'cmd.exe'));
    }

    final result = await _probeFileSystemBatch((
      exists: exists.toList(),
      lists: lists.toList(),
    ));
    _fsExistsCache.addAll(result.exists);
    _fsListCache.addAll(result.lists);
  }

  /// 探测一个文件是否存在：默认文件系统先读后台预取缓存，未命中再回落。
  bool _fileExists(String path) {
    final cached = _fsExistsCache[path];
    if (cached != null) return cached;
    return _fileSystem.fileExists(path);
  }

  /// 列目录：默认文件系统先读后台预取缓存，未命中再回落。
  List<String>? _listDirectory(String directory) {
    if (_fsListCache.containsKey(directory)) {
      return _fsListCache[directory];
    }
    return _fileSystem.listDirectory(directory);
  }

  String? _probeFile(String path) {
    if (_fileExists(path)) return path;
    // On real Windows, FileSystemEntity.typeSync is already case-insensitive;
    // listing parent directories (such as System32) on every PATH miss blocks
    // the UI isolate synchronously. Keep directory fallback only for custom
    // or test CliFileSystem implementations.
    if (!isWindows || _defaultFileSystem) return null;
    return _caseInsensitiveFile(path);
  }

  /// Windows 上按目录匹配实际大小写。
  ///
  /// 只列一次父目录：精确探测失败才走到这里，正常命中不会读目录。
  String? _caseInsensitiveFile(String path) {
    final parent = _path.dirname(path);
    final base = _path.basename(path);
    if (base.isEmpty) return null;
    final entries = _listDirectory(parent);
    if (entries == null) return null;
    final wanted = base.toLowerCase();
    for (final entry in entries) {
      if (entry.toLowerCase() != wanted) continue;
      final candidate = _path.normalize(_path.join(parent, entry));
      return _fileExists(candidate) ? candidate : null;
    }
    return null;
  }

  String? _commandProcessorPath(CliRuntimeEnvironment environment) {
    final comspec =
        environment.variable('ComSpec') ?? environment.variable('COMSPEC');
    if (comspec != null && _fileExists(comspec)) return comspec;
    final systemRoot =
        environment.variable('SystemRoot') ?? environment.variable('windir');
    if (systemRoot != null) {
      final candidate = _path.join(systemRoot, 'System32', 'cmd.exe');
      if (_fileExists(candidate)) return candidate;
    }
    return null;
  }

  String _expand(String value, CliRuntimeEnvironment environment) {
    final withHome = expandHomePrefix(value, homeDirectory);
    if (!isWindows || !withHome.contains('%')) return withHome;
    return expandWindowsVariables(withHome, <String, String>{
      for (final entry in environment.environment.entries)
        entry.key.toUpperCase(): entry.value,
    });
  }

  bool _looksLikePath(String value) {
    if (value.isEmpty) return false;
    if (value.startsWith('~')) return true;
    if (value.contains('/') || value.contains('\\')) return true;
    return RegExp(r'^[a-zA-Z]:').hasMatch(value);
  }

  static String? _trimmed(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _firstLine(String output) {
    for (final line in output.split(RegExp(r'[\r\n]'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      return trimmed.length <= CliToolResult.maxVersionLength
          ? trimmed
          : trimmed.substring(0, CliToolResult.maxVersionLength);
    }
    return null;
  }
}

/// 目录解析结果：命中路径或稳定失败状态。
class _CliLocation {
  const _CliLocation._({
    this.path,
    this.source,
    this.failure,
    this.diagnostic,
    this.overrideText,
  });

  factory _CliLocation.found(String path, CliPathSource source) =>
      _CliLocation._(path: path, source: source);

  factory _CliLocation.failure({
    required CliDiscoveryStatus status,
    required String diagnostic,
    CliPathSource? source,
    String? overrideText,
  }) => _CliLocation._(
    failure: status,
    diagnostic: diagnostic,
    source: source,
    overrideText: overrideText,
  );

  final String? path;
  final CliPathSource? source;
  final CliDiscoveryStatus? failure;
  final String? diagnostic;
  final String? overrideText;
}

/// 一次启动的可执行文件与参数向量。
class _CliLaunch {
  const _CliLaunch({
    required this.executable,
    required this.arguments,
    required this.support,
  });

  final String executable;
  final List<String> arguments;
  final CliInvocationSupport support;
}

/// 判断是否 Windows 批处理垫片。
bool isWindowsBatchFile(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.cmd') || lower.endsWith('.bat');
}

/// 生成 `cmd.exe` 的启动参数；不安全时返回 null。
///
/// 规则：
/// - 脚本路径不能含 `"`、`%` 或换行；其余字符在引号里安全。
/// - 每个参数只允许字母、数字、空格和 `_@+=:,./\ -`。出现 `"`、`%`、`!`、
///   `^`、`&`、`|`、`<`、`>`、括号或控制字符就拒绝。
/// - 用 `/s /c` 和唯一一层外层引号，让 cmd 原样执行我们拼好的命令行。
///
/// 因此用户文本（会话内容、提示词）永远无法进入这里：它只走协议 stdin。
List<String>? windowsShellShimInvocation({
  required String scriptPath,
  required List<String> arguments,
  int maxCommandLength = 7000,
}) {
  if (scriptPath.isEmpty) return null;
  if (scriptPath.contains('"') ||
      scriptPath.contains('%') ||
      scriptPath.contains('\r') ||
      scriptPath.contains('\n') ||
      scriptPath.contains('\u0000')) {
    return null;
  }
  final buffer = StringBuffer('"')
    ..write(scriptPath)
    ..write('"');
  for (final argument in arguments) {
    if (!_safeShimArgument.hasMatch(argument)) return null;
    buffer.write(' ');
    if (argument.isEmpty) {
      buffer.write('""');
      continue;
    }
    final needsQuotes = argument.contains(' ');
    if (needsQuotes) buffer.write('"');
    buffer.write(argument);
    if (needsQuotes) buffer.write('"');
  }
  final command = buffer.toString();
  if (command.length > maxCommandLength) return null;
  return <String>['/s', '/c', command];
}

final RegExp _safeShimArgument = RegExp(r'^[A-Za-z0-9 _@+=:,./\\-]*$');
