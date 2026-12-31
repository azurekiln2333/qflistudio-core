// Desktop/CLI platform layer for the Herdr App (`herdr-core`, short name
// `hc`): executable discovery and process runs. `herdr_app_platform.dart`
// selects this file on io platforms and the stub on web.
//
// This mirrors herdr_platform_io.dart with two deliberate differences:
//
//   * The binary is discovered under two names (`herdr-core` first, then the
//     `hc` alias), and the override environment variable is
//     `QFLI_HERDR_APP_PATH`, so a user can point Studio at the App and the TUI
//     independently.
//   * The runner spawns the resolved path directly under [ProcessSupervisor]
//     instead of resolving through the 13-tool CLI catalog, which does not
//     know `herdr-core`. The same safety rules apply: the resolved path must
//     probe as an executable file, and a `cmd.exe` shim is rejected so prompt
//     text never passes through a shell.

import 'dart:async';
import 'dart:isolate';

import '../../services/process_supervisor.dart';
import 'herdr_cli.dart';
import 'herdr_platform_io.dart' as tui;

/// Where the user may point Studio at a Herdr App build that is not on PATH.
const String herdrAppPathEnvironmentVariable = 'QFLI_HERDR_APP_PATH';

/// Binary names in lookup order: the full name wins over the short alias.
const List<String> herdrAppBinaryNames = <String>['herdr-core', 'hc'];

typedef HerdrAppExecutableLocator =
    Future<String?> Function({String? explicitPath});

/// Locates the Herdr App executable.
///
/// Order: explicit user setting → `QFLI_HERDR_APP_PATH` → `herdr-core` on PATH
/// → `hc` on PATH → the platform's usual install directories (both names).
/// Returns null when the Herdr App is not installed; the host then reports
/// `unsupported` with an install hint.
Future<String?> locateHerdrAppExecutable({
  String? explicitPath,
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
  Future<Map<String, String>> Function()? readEnvironment,
}) async {
  final env =
      environment ??
      await (readEnvironment ?? tui.readCurrentHerdrEnvironment)();
  final windows = isWindows ?? _platformIsWindows;
  final macos = isMacOS ?? _platformIsMacOS;

  final explicit = explicitPath?.trim() ?? '';

  // 未注入同步测试探针时，整段磁盘探测放进后台 isolate：默认探针会同步
  // 扫 PATH 与常见安装目录，绝不能卡在 UI 主线程。做法与
  // herdr_platform_io.dart 的 locateHerdrExecutable 一致。
  if (isExecutable == null && listDirectory == null) {
    return Isolate.run<String?>(
      () => _locateHerdrAppExecutableSync(
        env: env,
        windows: windows,
        macos: macos,
        explicit: explicit,
      ),
    );
  }

  // 注入了自定义探针（测试或调用方自备文件系统）：保持原同步路径 100%
  // 兼容，测试注入的闭包不能跨 isolate。
  final probe = isExecutable ?? tui.defaultHerdrExecutableProbe;
  return _locateHerdrAppExecutableWith(
    env: env,
    windows: windows,
    macos: macos,
    explicit: explicit,
    probe: probe,
  );
}

/// 用默认（真实磁盘）探针同步完成发现；只从后台 isolate 调用。
String? _locateHerdrAppExecutableSync({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required String explicit,
}) => _locateHerdrAppExecutableWith(
  env: env,
  windows: windows,
  macos: macos,
  explicit: explicit,
  probe: tui.defaultHerdrExecutableProbe,
);

/// 发现的公共实现：顺序固定，探针可注入。
String? _locateHerdrAppExecutableWith({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
  required String explicit,
  required HerdrPathProbe probe,
}) {
  if (explicit.isNotEmpty) {
    return probe(explicit) ? explicit : null;
  }

  final fromEnv = env[herdrAppPathEnvironmentVariable]?.trim() ?? '';
  if (fromEnv.isNotEmpty && probe(fromEnv)) return fromEnv;

  for (final binary in herdrAppBinaryNames) {
    final fromPath = tui.findExecutableOnPath(
      binary,
      env: env,
      probe: probe,
      windows: windows,
    );
    if (fromPath != null) return fromPath;
  }

  for (final candidate in _commonHerdrAppLocations(
    env: env,
    windows: windows,
    macos: macos,
  )) {
    if (probe(candidate)) return candidate;
  }
  return null;
}

bool get _platformIsWindows => tui.platformIsWindows;
bool get _platformIsMacOS => tui.platformIsMacOS;

/// Versioned install directories of the Herdr App, per platform.
///
/// Windows: `%ProgramFiles%\Herdr\herdr-core.exe` and
/// `%LOCALAPPDATA%\Programs\Herdr\herdr-core.exe`, plus cargo's bin. The
/// `hc.exe` alias sits beside `herdr-core.exe` when the installer provides it,
/// so only the full name is probed in fixed directories.
List<String> _commonHerdrAppLocations({
  required Map<String, String> env,
  required bool windows,
  required bool macos,
}) {
  final home = tui.herdrHomeDirectory(env, windows);
  if (windows) {
    return <String>[
      for (final base in <String?>[
        env['ProgramFiles'],
        env['ProgramFiles(x86)'],
        env['LOCALAPPDATA'] == null
            ? null
            : tui.joinHerdrPath(env['LOCALAPPDATA']!, 'Programs', windows),
      ])
        if (base != null && base.isNotEmpty)
          tui.joinHerdrPath(base, 'Herdr', windows, 'herdr-core.exe'),
      if (home != null)
        tui.joinHerdrPath(home, '.cargo/bin/herdr-core.exe', windows),
    ];
  }
  return <String>[
    if (macos) '/opt/homebrew/bin/herdr-core',
    '/usr/local/bin/herdr-core',
    if (home != null) tui.joinHerdrPath(home, '.local/bin/herdr-core', windows),
    if (home != null) tui.joinHerdrPath(home, '.cargo/bin/herdr-core', windows),
  ];
}

/// Runs `herdr-core` under [ProcessSupervisor].
///
/// One instance per host, so a host disposal cannot disturb another host's
/// child processes. Unlike the TUI runner this spawns the discovered path
/// directly: discovery already probed it as a real executable file, and the
/// 13-tool CLI catalog has no `herdr-core` entry. Environment handling matches
/// the TUI runner (fresh registry-backed read with the same 30 s cache).
class HerdrAppCliRunner {
  HerdrAppCliRunner({
    ProcessSupervisor? supervisor,
    Map<String, String>? environment,
    Future<Map<String, String>> Function()? readEnvironment,
    HerdrPathProbe? isExecutable,
    HerdrDirectoryLister? listDirectory,
    bool? isWindows,
    bool? isMacOS,
    this.explicitPath,
  }) : _supervisor = supervisor ?? ProcessSupervisor(),
       _environment = environment,
       _readEnvironment = readEnvironment ?? tui.readCurrentHerdrEnvironment,
       _isExecutable = isExecutable,
       _listDirectory = listDirectory,
       _isWindows = isWindows ?? _platformIsWindows,
       _isMacOS = isMacOS ?? _platformIsMacOS;

  final ProcessSupervisor _supervisor;
  final Map<String, String>? _environment;
  final Future<Map<String, String>> Function() _readEnvironment;
  final HerdrPathProbe? _isExecutable;
  final HerdrDirectoryLister? _listDirectory;
  final bool _isWindows;
  final bool _isMacOS;

  /// 显式路径；null 表示每次启动重新探测（环境变量、PATH、常见安装目录）。
  final String? explicitPath;
  bool _disposed = false;

  /// Resolves the executable against one fresh environment.
  ///
  /// The resolved path is re-probed per call: a path returned by PATH lookup
  /// could have vanished between discovery and launch, and a stale hit must
  /// surface as `ENOENT` instead of a confusing spawn error.
  Future<String> _resolveExecutable() async {
    if (_disposed) throw StateError('Herdr App runner disposed');
    final environment = Map<String, String>.unmodifiable(
      _environment ?? await _readEnvironment(),
    );
    if (_disposed) throw StateError('Herdr App runner disposed');
    final executable = await locateHerdrAppExecutable(
      explicitPath: explicitPath,
      environment: environment,
      isExecutable: _isExecutable,
      listDirectory: _listDirectory,
      isWindows: _isWindows,
      isMacOS: _isMacOS,
    );
    if (_disposed) throw StateError('Herdr App runner disposed');
    if (executable == null) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        '没有找到 Herdr App（herdr-core）。安装后刷新即可管理 Herdr App 终端。',
        herdrCode: 'ENOENT',
      );
    }
    // Prompt text must never pass through a shell.
    if (executable.toLowerCase().endsWith('cmd.exe')) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        'Herdr App 必须使用可直接执行的程序。',
        herdrCode: 'unsupported_shell_shim',
      );
    }
    return executable;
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
    final String executable;
    final Map<String, String> environment;
    try {
      executable = await _resolveExecutable();
      environment = Map<String, String>.unmodifiable(
        _environment ?? await _readEnvironment(),
      );
      if (_disposed) throw StateError('Herdr App runner disposed');
    } on HerdrException catch (error) {
      return HerdrProcessResult(exitCode: -1, spawnError: error.herdrCode);
    } on StateError {
      return const HerdrProcessResult(exitCode: -1, spawnError: 'disposed');
    }
    return tui.runSupervisedHerdrProcess(
      _supervisor,
      executable: executable,
      // 第一个 argv 元素是历史上的发现结果，从不作为覆盖；与 TUI 一致，
      // 实际参数从 argv[1] 开始。
      arguments: argv.sublist(1),
      workingDirectory: workingDirectory,
      environment: environment,
      timeout: timeout,
    );
  }

  /// Releases children still running. Idempotent.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _supervisor.dispose();
  }
}
