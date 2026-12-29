import 'dart:async';
import 'dart:io';

/// git 命令结果。
typedef GitResult = ({String stdout, String stderr, int exitCode});

/// 本地 git CLI 封装（`git -C <project> ...`，桌面端）。
/// 移动端没有 git 二进制：云端项目请使用服务器 git（CloudSyncService.git）。
///
/// 探测结果会缓存，且每次进程调用都有超时：UI 链路上的调用不能因为
/// `where`/`git` 不退出而永远等下去。
abstract final class GitService {
  static bool get isSupported =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  /// `where git`/`which git` 探测的超时。
  static const Duration probeTimeout = Duration(seconds: 5);

  /// 单次 git 命令的默认超时；推送/拉取等网络操作用 [networkTimeout]。
  static const Duration defaultTimeout = Duration(minutes: 2);

  /// 网络操作（push/pull）的超时。
  static const Duration networkTimeout = Duration(minutes: 5);

  static Future<bool>? _probe;

  static Future<bool> _exists() =>
      _probe ??= _probeExists().then((found) => found, onError: (_) => false);

  static Future<bool> _probeExists() async {
    try {
      final probe = Platform.isWindows ? 'where' : 'which';
      final result = await Process.run(probe, ['git']).timeout(probeTimeout);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  /// 清掉缓存的探测结果（测试用）。
  static void resetProbeCache() => _probe = null;

  static Future<GitResult> run(
    String projectPath,
    List<String> args, {
    Duration? timeout,
  }) async {
    if (!isSupported) {
      return (stdout: '', stderr: '当前平台不支持本地 git', exitCode: 1);
    }
    if (!await _exists()) {
      return (stdout: '', stderr: '未找到 git，请先安装并加入 PATH', exitCode: 1);
    }
    try {
      final result =
          await Process.run(
            'git',
            args,
            workingDirectory: projectPath,
            runInShell: Platform.isWindows,
            stdoutEncoding: const SystemEncoding(),
            stderrEncoding: const SystemEncoding(),
            // 没有凭据弹窗：挂住的凭据询问会把一次状态查询拖成永远等待。
            environment: const {'GIT_TERMINAL_PROMPT': '0'},
          ).timeout(timeout ?? defaultTimeout);
      return (
        stdout: result.stdout as String,
        stderr: result.stderr as String,
        exitCode: result.exitCode,
      );
    } on ProcessException catch (e) {
      return (stdout: '', stderr: 'git 执行失败：${e.message}', exitCode: 1);
    } on TimeoutException {
      return (stdout: '', stderr: 'git 执行超时', exitCode: 1);
    }
  }

  static Future<GitResult> init(String dir) => run(dir, ['init']);

  static Future<GitResult> status(String dir) =>
      run(dir, ['status', '--porcelain']);

  static Future<GitResult> log(String dir) =>
      run(dir, ['log', '--oneline', '-20']);

  static Future<GitResult> diff(String dir) => run(dir, ['diff', '--stat', 'HEAD']);

  static Future<GitResult> push(String dir) =>
      run(dir, ['push', '-u', 'origin', 'HEAD'], timeout: networkTimeout);

  static Future<GitResult> pull(String dir) =>
      run(dir, ['pull', '--rebase'], timeout: networkTimeout);

  static Future<GitResult> setRemote(String dir, String url) async {
    await run(dir, ['remote', 'remove', 'origin']);
    return run(dir, ['remote', 'add', 'origin', url]);
  }

  static Future<GitResult> commit(String dir, String message) async {
    await run(dir, ['add', '-A']);
    return run(dir, ['commit', '-m', message]);
  }
}
