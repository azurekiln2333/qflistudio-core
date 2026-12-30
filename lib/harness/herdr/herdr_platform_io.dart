// Desktop/CLI platform layer for Herdr: executable discovery and process runs.
//
// Two rules shape this file:
//
//   * Discovery describes reality. The host must be able to say "Herdr is not
//     installed" instead of offering a menu that fails on click, so nothing is
//     guessed: a candidate is returned only when the probe succeeds.
//   * Every argument is one argv element. Herdr is started with `runInShell:
//     false`, so text containing spaces or quotes reaches it literally and can
//     never become shell syntax.
//
// Process ownership follows `process-lifecycle.md`: runs go through
// [ProcessSupervisor] (Windows tree kill, drain both streams, await exit), and
// [HerdrCliRunner.dispose] releases whatever is still alive.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../services/process_supervisor.dart';
import '../cli_tools/cli_tools.dart';
import 'herdr_cli.dart';

/// Refuse to hold more than this per stream; a runaway command must not
/// exhaust memory. Real Herdr JSON for a few dozen agents is far below it.
const int _maxCapturedBytes = 2 * 1024 * 1024;

/// Where the user may point Studio at a Herdr build that is not on PATH.
const String herdrPathEnvironmentVariable = 'QFLI_HERDR_PATH';

/// Locates the Herdr executable.
///
/// Order: explicit user setting → `QFLI_HERDR_PATH` → `PATH` → the platform's
/// usual install directories. Returns null when Herdr is not installed; the
/// host then reports `unsupported` with an install hint.
Future<String?> locateHerdrExecutable({
  String? explicitPath,
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
  Future<Map<String, String>> Function()? readEnvironment,
  Future<String?> Function()? readOverride,
}) async {
  final env =
      environment ?? await (readEnvironment ?? _readCurrentEnvironment)();
  final windows = isWindows ?? Platform.isWindows;
  final macos = isMacOS ?? Platform.isMacOS;

  final saved = readOverride != null
      ? await readOverride()
      : environment == null
      ? await _readHerdrOverride()
      : null;
  final explicit = (saved ?? explicitPath)?.trim() ?? '';

  // 未注入同步测试探针时，整段磁盘探测放进后台 isolate：默认探针会同步
  // 扫 ProgramFiles / PATH，绝不能卡在 UI 主线程（Windows 高频卡死根因）。
  if (isExecutable == null && listDirectory == null) {
    return Isolate.run<String?>(
      () => _locateHerdrExecutableSync(
        env: env,
        windows: windows,
        macos: macos,
        explicit: explicit,
      ),
    );
  }

  // 注入了自定义探针（测试或调用方自备文件系统）：保持原同步路径 100%
  // 兼容，测试注入的闭包不能跨 isolate。
  final probe = isExecutable ?? _defaultIsExecutable;
  final lister = listDirectory ?? _defaultListDirectory;
  return _locateHerdrExecutableWith(
    env: env,
    windows: windows,
    macos: macos,
    explicit: explicit,
    probe: probe,
    listDirectory: lister,
  );
}

/// 用默认（真实磁盘）探针同步完成发现；只从后台 isolate 调用。
String? _locateHerdrExecutableSync({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required String explicit,
}) => _locateHerdrExecutableWith(
  env: env,
  windows: windows,
  macos: macos,
  explicit: explicit,
  probe: _defaultIsExecutable,
  listDirectory: _defaultListDirectory,
);

/// 发现的公共实现：顺序固定，探针与目录列举都可注入。
String? _locateHerdrExecutableWith({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required String explicit,
  required HerdrPathProbe probe,
  required HerdrDirectoryLister listDirectory,
}) {
  const binary = 'herdr';
  if (explicit.isNotEmpty) {
    return probe(explicit) ? explicit : null;
  }

  final fromEnv = env[herdrPathEnvironmentVariable]?.trim() ?? '';
  if (fromEnv.isNotEmpty && probe(fromEnv)) return fromEnv;

  final fromPath = _findOnPath(
    binary,
    env: env,
    probe: probe,
    windows: windows,
  );
  if (fromPath != null) return fromPath;

  for (final candidate in _commonHerdrLocations(
    env: env,
    windows: windows,
    macos: macos,
    listDirectory: listDirectory,
  )) {
    if (probe(candidate)) return candidate;
  }
  return null;
}

/// Whether [name] (an agent CLI, not Herdr itself) can be launched.
///
/// 与 [locateHerdrExecutable] 同一条规矩：未注入探针时同步磁盘探测会扫
/// PATH 与各包管理器 bin 目录，不能跑在 UI 主线程。请用
/// [executableOnPathAsync]；本同步版只在已注入探针（测试/调用方自备文件
/// 系统）时不触盘、可直接调用。
bool executableOnPath(
  String name, {
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
}) {
  if (name.trim().isEmpty) return false;
  final env = environment ?? Platform.environment;
  final windows = isWindows ?? Platform.isWindows;
  final macos = isMacOS ?? Platform.isMacOS;
  final probe = isExecutable ?? _defaultIsExecutable;
  final lister = listDirectory ?? _defaultListDirectory;
  return _executableOnPathWith(
    name,
    env: env,
    windows: windows,
    macos: macos,
    probe: probe,
    listDirectory: lister,
  );
}

/// 异步版 [executableOnPath]：未注入探针时把整段默认磁盘探测放进后台
/// isolate，避免在 UI 主线程同步扫 PATH / ProgramFiles。注入了探针则走
/// 原同步路径（测试闭包不能跨 isolate）。
Future<bool> executableOnPathAsync(
  String name, {
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
}) async {
  if (name.trim().isEmpty) return false;
  final env = environment ?? Platform.environment;
  final windows = isWindows ?? Platform.isWindows;
  final macos = isMacOS ?? Platform.isMacOS;
  if (isExecutable == null && listDirectory == null) {
    return Isolate.run<bool>(
      () => _executableOnPathWith(
        name,
        env: env,
        windows: windows,
        macos: macos,
        probe: _defaultIsExecutable,
        listDirectory: _defaultListDirectory,
      ),
    );
  }
  return _executableOnPathWith(
    name,
    env: env,
    windows: windows,
    macos: macos,
    probe: isExecutable ?? _defaultIsExecutable,
    listDirectory: listDirectory ?? _defaultListDirectory,
  );
}

/// 判定的公共实现：PATH 先行，再各包管理器 bin 目录，探针可注入。
bool _executableOnPathWith(
  String name, {
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required HerdrPathProbe probe,
  required HerdrDirectoryLister listDirectory,
}) {
  if (_findOnPath(name, env: env, probe: probe, windows: windows) != null) {
    return true;
  }
  for (final directory in _agentBinDirectories(
    env: env,
    windows: windows,
    macos: macos,
    listDirectory: listDirectory,
  )) {
    for (final candidate in _executableNames(name, windows, env)) {
      if (probe(_join(directory, candidate, windows))) return true;
    }
  }
  return false;
}

List<String> _commonHerdrLocations({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required HerdrDirectoryLister listDirectory,
}) {
  final home = _home(env, windows);
  if (windows) {
    final locations = <String>[];
    // `herdr update` installs beside the running binary, e.g.
    // `%ProgramFiles%\herdr-windows-x86_64\herdr.exe`, and a version bump adds
    // a new suffixed directory instead of overwriting the old one.
    for (final base in <String?>[
      env['ProgramFiles'],
      env['ProgramFiles(x86)'],
      env['LOCALAPPDATA'] == null
          ? null
          : _join(env['LOCALAPPDATA']!, 'Programs', windows),
    ]) {
      if (base == null || base.isEmpty) continue;
      for (final entry in listDirectory(base)) {
        final leaf = entry.split(RegExp(r'[/\\]')).last;
        if (leaf.toLowerCase().startsWith('herdr-')) {
          locations.add(_join(entry, 'herdr.exe', windows));
        }
      }
    }
    for (final directory in <String?>[
      env['LOCALAPPDATA'] == null
          ? null
          : _join(env['LOCALAPPDATA']!, 'Programs', windows),
      env['USERPROFILE'] == null
          ? null
          : _join(env['USERPROFILE']!, 'scoop', windows, 'shims'),
      home == null ? null : _join(home, '.cargo', windows, 'bin'),
    ]) {
      if (directory != null && directory.isNotEmpty) {
        locations.add(_join(directory, 'herdr.exe', windows));
      }
    }
    return locations;
  }
  return <String>[
    if (macos) '/opt/homebrew/bin/herdr',
    '/usr/local/bin/herdr',
    '/usr/bin/herdr',
    if (!macos) '/bin/herdr',
    if (home != null) _join(home, '.local/bin/herdr', windows),
    if (home != null) _join(home, '.cargo/bin/herdr', windows),
  ];
}

List<String> _agentBinDirectories({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required HerdrDirectoryLister listDirectory,
}) {
  final home = _home(env, windows);
  return <String>[
    if (windows && env['APPDATA'] != null)
      _join(env['APPDATA']!, 'npm', windows),
    if (windows && env['LOCALAPPDATA'] != null)
      _join(env['LOCALAPPDATA']!, 'Programs', windows),
    if (home != null) _join(home, '.local', windows, 'bin'),
    if (home != null) _join(home, '.bun', windows, 'bin'),
    if (home != null) _join(home, '.cargo', windows, 'bin'),
    if (home != null) _join(home, '.volta', windows, 'bin'),
    if (macos) '/opt/homebrew/bin',
  ];
}

String? _findOnPath(
  String name, {
  required Map<String, String> env,
  required HerdrPathProbe probe,
  required bool windows,
}) {
  final path = env['PATH'] ?? env['Path'] ?? '';
  if (path.isEmpty) return null;
  final separator = windows ? ';' : ':';
  for (final rawDirectory in path.split(separator)) {
    var directory = rawDirectory.trim();
    if (directory.isEmpty) continue;
    if (directory.length > 1 &&
        directory.startsWith('"') &&
        directory.endsWith('"')) {
      directory = directory.substring(1, directory.length - 1);
    }
    for (final candidate in _executableNames(name, windows, env)) {
      final full = _join(directory, candidate, windows);
      if (probe(full)) return full;
    }
  }
  return null;
}

List<String> _executableNames(
  String name,
  bool windows,
  Map<String, String> environment,
) {
  if (!windows) return <String>[name];
  if (name.contains('.')) return <String>[name];
  final extensions = environment.entries
      .where((entry) => entry.key.toUpperCase() == 'PATHEXT')
      .map((entry) => entry.value)
      .firstOrNull;
  return <String>[
    for (final extension in (extensions ?? '.COM;.EXE;.BAT;.CMD').split(';'))
      if (LocalCliToolResolver.runnableWindowsExtensions.contains(
        extension.trim().toLowerCase(),
      ))
        '$name${extension.trim().toLowerCase()}',
  ];
}

Future<Map<String, String>> _readCurrentEnvironment() =>
    readCurrentHerdrEnvironment();

/// Registry-backed current environment (30 s cache), shared by the TUI and
/// the Herdr App runners so both read the same PATH snapshot.
Future<Map<String, String>> readCurrentHerdrEnvironment() async =>
    (await ProcessCliEnvironmentSource().read()).toProcessEnvironment();

Future<String?> _readHerdrOverride() async =>
    (await JsonCliToolStore().load()).overrides[CliToolId.herdr];

String? _home(Map<String, String> env, bool windows) =>
    herdrHomeDirectory(env, windows);

/// Home directory for discovery, following the platform casing rules.
String? herdrHomeDirectory(Map<String, String> env, bool windows) {
  final value = windows
      ? (env['USERPROFILE'] ?? env['HOMEDRIVE'])
      : env['HOME'];
  return value == null || value.isEmpty ? null : value;
}

/// Joins path fragments with the separator of the platform under test.
///
/// The separator follows [windows], not `Platform.pathSeparator`: every caller
/// states which platform it is describing, and a probe that mixes separators
/// would never match. That also lets the Windows rules be checked on a Linux
/// runner.
String joinHerdrPath(String base, String leaf, bool windows, [String? more]) {
  final separator = windows ? r'\' : '/';
  final prefix = base.endsWith('/') || base.endsWith(r'\')
      ? base
      : '$base$separator';
  return more == null ? '$prefix$leaf' : '$prefix$leaf$separator$more';
}

String _join(String base, String leaf, bool windows, [String? more]) =>
    joinHerdrPath(base, leaf, windows, more);

/// Platform flags as values, so sibling adapters (Herdr App) branch on the
/// same source instead of importing dart:io Platform themselves.
bool get platformIsWindows => Platform.isWindows;
bool get platformIsMacOS => Platform.isMacOS;

/// Default executable probe: a real file, and on POSIX an executable mode.
bool defaultHerdrExecutableProbe(String path) => _defaultIsExecutable(path);

/// Default directory lister used by discovery: subdirectories only, no links.
List<String> defaultHerdrListDirectory(String path) =>
    _defaultListDirectory(path);

/// PATH lookup shared by the TUI and Herdr App discovery.
String? findExecutableOnPath(
  String name, {
  required Map<String, String> env,
  required HerdrPathProbe probe,
  required bool windows,
}) => _findOnPath(name, env: env, probe: probe, windows: windows);

bool _defaultIsExecutable(String path) {
  try {
    final type = FileSystemEntity.typeSync(path);
    if (type != FileSystemEntityType.file) return false;
    if (Platform.isWindows) return true;
    final mode = FileStat.statSync(path).mode;
    return mode & 0x49 != 0; // owner/group/other execute
  } on FileSystemException {
    return false;
  }
}

List<String> _defaultListDirectory(String path) {
  try {
    return <String>[
      for (final entry in Directory(path).listSync(followLinks: false))
        if (entry is Directory) entry.path,
    ];
  } on FileSystemException {
    return const <String>[];
  }
}

/// Runs `herdr` under [ProcessSupervisor].
///
/// One instance per host, so a host disposal cannot disturb another host's
/// child processes.
class HerdrCliRunner {
  HerdrCliRunner({
    ProcessSupervisor? supervisor,
    CliToolResolver? resolver,
    Future<String?> Function()? readOverride,
    Map<String, String>? environment,
    Future<Map<String, String>> Function()? readEnvironment,
    HerdrPathProbe? isExecutable,
    HerdrDirectoryLister? listDirectory,
    bool? isWindows,
    bool? isMacOS,
    this.explicitPath,
  }) : _supervisor = supervisor ?? ProcessSupervisor(),
       _resolver = resolver,
       _readOverride = readOverride ?? _readHerdrOverride,
       _environment = environment,
       _readEnvironment = readEnvironment ?? _readCurrentEnvironment,
       _isExecutable = isExecutable ?? _defaultIsExecutable,
       _listDirectory = listDirectory ?? _defaultListDirectory,
       _isWindows = isWindows ?? Platform.isWindows,
       _isMacOS = isMacOS ?? Platform.isMacOS;

  final ProcessSupervisor _supervisor;
  final CliToolResolver? _resolver;
  final Future<String?> Function() _readOverride;
  final Future<Map<String, String>> Function() _readEnvironment;
  final HerdrPathProbe _isExecutable;
  final HerdrDirectoryLister _listDirectory;
  final bool _isWindows;
  final bool _isMacOS;

  /// 显式环境快照；null 表示每次启动重新读注册表。
  ///
  /// `QFLI_HERDR_PATH` 必须从同一份新鲜环境里读：从继承的
  /// `Platform.environment` 读，会让刚写入的注册表值被旧值盖掉。
  final Map<String, String>? _environment;
  final String? explicitPath;
  bool _disposed = false;

  /// Prepares both command and PTY launches from one fresh environment.
  /// The first argv element is historical discovery, never an override.
  Future<CliToolInvocation> prepareInvocation(
    List<String> argv, {
    String? workingDirectory,
  }) async {
    if (argv.isEmpty) {
      throw ArgumentError.value(argv, 'argv', 'must not be empty');
    }
    if (_disposed) throw StateError('Herdr runner disposed');
    final override = await _readOverride();
    if (_disposed) throw StateError('Herdr runner disposed');
    final environment = Map<String, String>.unmodifiable(
      _environment ?? await _readEnvironment(),
    );
    if (_disposed) throw StateError('Herdr runner disposed');
    final launchPath = await _launchPath(
      savedOverride: override,
      environment: environment,
    );
    if (_disposed) throw StateError('Herdr runner disposed');
    final resolver =
        _resolver ??
        LocalCliToolResolver(
          environmentSource: _SnapshotEnvironmentSource(
            environment,
            isWindows: _isWindows,
          ),
          legacyProviders: JsonLegacyProviderSource(),
          fileSystem: CliFileSystem(fileExists: _isExecutable),
          isWindows: _isWindows,
          homeDirectory: _home(environment, _isWindows),
        );
    final invocation = await resolver.resolveInvocation(
      cliToolSpecFor(CliToolId.herdr)!,
      arguments: argv.sublist(1),
      workingDirectory: workingDirectory ?? Directory.current.path,
      overridePath: launchPath,
    );
    if (_disposed) throw StateError('Herdr runner disposed');
    // Arbitrary prompt text must never pass through a shell, including PTYs.
    if (invocation.support != CliInvocationSupport.supported ||
        invocation.runInShell ||
        invocation.executable.toLowerCase().endsWith('cmd.exe')) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        'Herdr 必须使用可直接执行的程序。',
        herdrCode: 'unsupported_shell_shim',
      );
    }
    return invocation;
  }

  /// Provider refresh uses the same current environment as command launches.
  Future<Set<String>> availableExecutables(Iterable<String> names) async {
    if (_disposed) return const <String>{};
    final environment = _environment ?? await _readEnvironment();
    if (_disposed) return const <String>{};
    return <String>{
      for (final name in names)
        if (executableOnPath(
          name,
          environment: environment,
          isExecutable: _isExecutable,
          listDirectory: _listDirectory,
          isWindows: _isWindows,
          isMacOS: _isMacOS,
        ))
          name,
    };
  }

  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async {
    if (argv.isEmpty) {
      throw ArgumentError.value(argv, 'argv', 'must not be empty');
    }
    if (_disposed) {
      return const HerdrProcessResult(exitCode: -1, spawnError: 'disposed');
    }
    try {
      final invocation = await prepareInvocation(
        argv,
        workingDirectory: workingDirectory,
      );
      if (_disposed) throw StateError('Herdr runner disposed');
      return runSupervisedHerdrProcess(
        _supervisor,
        executable: invocation.executable,
        arguments: invocation.arguments,
        workingDirectory: invocation.workingDirectory,
        environment: invocation.environment,
        timeout: timeout,
      );
    } on HerdrException catch (error) {
      return HerdrProcessResult(exitCode: -1, spawnError: error.herdrCode);
    } on CliToolResolutionException catch (error) {
      return HerdrProcessResult(
        exitCode: -1,
        spawnError: error.status == CliDiscoveryStatus.notFound
            ? 'ENOENT'
            : error.status.name,
      );
    } on StateError {
      // Supervisor disposed while the call was in flight.
      return const HerdrProcessResult(exitCode: -1, spawnError: 'disposed');
    }
  }

  /// Retain explicit choices; redo automatic PATH/common-directory discovery.
  Future<String?> _launchPath({
    required String? savedOverride,
    required Map<String, String> environment,
  }) async {
    final saved = _trimmed(savedOverride);
    if (saved != null) return saved;
    final explicit = _trimmed(explicitPath);
    if (explicit != null) return explicit;
    final fromEnv = _trimmed(
      _fromEnvironmentVariable(environment, herdrPathEnvironmentVariable),
    );
    if (fromEnv != null) return fromEnv;
    // An injected resolver owns its automatic search and filesystem.
    if (_resolver != null) return null;
    return locateHerdrExecutable(
      environment: environment,
      isExecutable: _isExecutable,
      listDirectory: _listDirectory,
      isWindows: _isWindows,
      isMacOS: _isMacOS,
    );
  }

  static String? _trimmed(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _fromEnvironmentVariable(
    Map<String, String> environment,
    String name,
  ) {
    for (final entry in environment.entries) {
      if (entry.key.toUpperCase() == name.toUpperCase()) return entry.value;
    }
    return null;
  }

  /// Releases children still running. Idempotent.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _supervisor.dispose();
  }

  /// Whether the spawn error means the binary is missing (`ENOENT`).
  static bool looksLikeMissing(ProcessException error) {
    if (error.errorCode == 2) return true;
    final message = error.message.toLowerCase();
    return message.contains('no such file') ||
        message.contains('cannot find the file') ||
        message.contains('not found');
  }
}

/// Spawns one already-resolved executable under [supervisor] and captures its
/// bounded output. Shared by the TUI and Herdr App runners so both drain both
/// pipes, honour the timeout and map spawn failures to the same codes.
Future<HerdrProcessResult> runSupervisedHerdrProcess(
  ProcessSupervisor supervisor, {
  required String executable,
  required List<String> arguments,
  String? workingDirectory,
  Map<String, String>? environment,
  required Duration timeout,
}) async {
  final stdout = _BoundedBytes(_maxCapturedBytes);
  final stderr = _BoundedBytes(_maxCapturedBytes);
  StreamSubscription<List<int>>? stdoutSubscription;
  StreamSubscription<List<int>>? stderrSubscription;
  final stdoutDone = Completer<void>();
  final stderrDone = Completer<void>();
  void completeQuietly(Completer<void> completer) {
    if (!completer.isCompleted) completer.complete();
  }

  try {
    // 在注册后、子进程启动前订阅：子进程可能极快写完全部输出并退出，
    // start() 返回后再订阅会丢掉它。
    final process = await supervisor.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
      includeParentEnvironment: false,
      runInShell: false,
      onRegistered: (ManagedProcess managed) {
        stdoutSubscription = managed.stdout.listen(
          stdout.add,
          onDone: () {
            completeQuietly(stdoutDone);
          },
          onError: (Object _) {
            completeQuietly(stdoutDone);
          },
        );
        stderrSubscription = managed.stderr.listen(
          stderr.add,
          onDone: () {
            completeQuietly(stderrDone);
          },
          onError: (Object _) {
            completeQuietly(stderrDone);
          },
        );
      },
    );
    var timedOut = false;
    int code;
    try {
      code = await process.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;
      await process.cancel();
      code = await process.exitCode;
    }
    // 两个管道都要读完：退出后字节可能还没交完。
    try {
      await Future.wait<void>(<Future<void>>[
        stdoutDone.future,
        stderrDone.future,
      ]).timeout(const Duration(seconds: 2));
    } on Object {
      // 保留已收到的部分输出。
    }
    await stdoutSubscription?.cancel();
    await stderrSubscription?.cancel();
    return HerdrProcessResult(
      exitCode: code,
      stdout: stdout.decode(),
      stderr: stderr.decode(),
      timedOut: timedOut,
    );
  } on ProcessException catch (error) {
    await stdoutSubscription?.cancel();
    await stderrSubscription?.cancel();
    return HerdrProcessResult(
      exitCode: -1,
      stderr: error.message,
      spawnError: looksLikeMissingProcess(error) ? 'ENOENT' : error.message,
    );
  } on StateError {
    // Supervisor disposed while the call was in flight.
    await stdoutSubscription?.cancel();
    await stderrSubscription?.cancel();
    return const HerdrProcessResult(exitCode: -1, spawnError: 'disposed');
  } on Object catch (error) {
    // 启动失败（回调或 starter）也要释放订阅，并报告真实原因。
    await stdoutSubscription?.cancel();
    await stderrSubscription?.cancel();
    return HerdrProcessResult(
      exitCode: -1,
      stderr: error.toString(),
      spawnError: 'spawn_failed',
    );
  }
}

/// Whether the spawn error means the binary is missing (`ENOENT`).
bool looksLikeMissingProcess(ProcessException error) =>
    HerdrCliRunner.looksLikeMissing(error);

class _SnapshotEnvironmentSource implements CliEnvironmentSource {
  _SnapshotEnvironmentSource(
    Map<String, String> environment, {
    required bool isWindows,
  }) : snapshot = CliRuntimeEnvironment.inherited(
         environment,
         isWindows: isWindows,
       );

  final CliRuntimeEnvironment snapshot;

  @override
  Future<CliRuntimeEnvironment> read() async => snapshot;
}

/// Byte buffer with a hard cap, so a chatty child cannot exhaust memory.
class _BoundedBytes {
  _BoundedBytes(this.limit);

  final int limit;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  bool _overflowed = false;

  void add(List<int> chunk) {
    if (_overflowed) return;
    final remaining = limit - _builder.length;
    if (chunk.length <= remaining) {
      _builder.add(chunk);
      return;
    }
    if (remaining > 0) _builder.add(chunk.sublist(0, remaining));
    _overflowed = true;
  }

  String decode() => utf8.decode(_builder.takeBytes(), allowMalformed: true);
}
