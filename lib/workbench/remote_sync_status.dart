/// 「远端与同步」卡的最小异步 remotes 接口（用户 2026-12-30）。
///
/// 背景的性能要求（导入后频繁卡死的根因是 build 里重建扫描器、git 探测
/// 不取消）：
/// - 全部异步：不在 UI 线程同步跑 git，也不许在 build 里触发；
/// - 每次 git 调用带 [timeout]，超时杀进程；
/// - [cancel] 取消在飞的查询（杀当前进程），切项目/卡片折叠时用；
/// - 结果由调用方按项目 id 缓存（右栏 _SideStackState 持有）。
///
/// 只做本地查询（remote / remote get-url / rev-parse / rev-list），永不
/// 触网：不 fetch、不 pull、不带凭据。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// 一条远端：名称、脱敏后的 URL、当前分支对它的跟踪与领先/落后。
class RemoteSyncEntry {
  const RemoteSyncEntry({
    required this.name,
    required this.url,
    required this.tracked,
    this.ahead,
    this.behind,
  });

  final String name;

  /// 已脱敏的 URL（[RemoteSyncInspector.redactRemoteUrl] 的输出）。
  final String url;

  /// 当前分支在该 remote 有没有对应的远端分支（refs/remotes/<name>/<branch>）。
  final bool tracked;

  /// 当前分支领先该 remote 的提交数；未跟踪为 null。
  final int? ahead;

  /// 当前分支落后该 remote 的提交数；未跟踪为 null。
  final int? behind;
}

/// 一次 remotes 查询的结果。
class RemoteSyncReport {
  const RemoteSyncReport({required this.remotes});

  final List<RemoteSyncEntry> remotes;
}

/// 查询被取消（切项目或卡片折叠）：调用方吞掉即可。
class RemoteSyncCancelled implements Exception {
  const RemoteSyncCancelled();

  @override
  String toString() => 'RemoteSyncCancelled';
}

/// git 子进程执行器（测试注入用）。
typedef RemoteGitRunner =
    Future<({int code, String out, String err})> Function(
      String cwd,
      List<String> args,
    );

class RemoteSyncInspector {
  RemoteSyncInspector({RemoteGitRunner? runner, Duration? timeout})
    : _runner = runner,
      _timeout = timeout ?? const Duration(seconds: 8);

  final RemoteGitRunner? _runner;
  final Duration _timeout;

  /// 查询代数：每次新查询与每次 [cancel] 都加一；在飞查询拿着自己的代
  /// 数，对不上就抛 [RemoteSyncCancelled]。同一个实例可以反复用。
  int _generation = 0;
  Process? _active;
  Timer? _activeTimer;
  Completer<int>? _activeExitCompleter;

  /// 取消在飞的查询：杀掉当前 git 子进程，在飞的 [inspect] 抛
  /// [RemoteSyncCancelled]。幂等，不影响之后再开新查询。
  void cancel() {
    _generation++;
    _activeTimer?.cancel();
    _activeTimer = null;
    final exitCompleter = _activeExitCompleter;
    _activeExitCompleter = null;
    if (exitCompleter != null && !exitCompleter.isCompleted) {
      exitCompleter.completeError(const RemoteSyncCancelled());
    }
    final process = _active;
    if (process != null) {
      try {
        process.kill();
      } on ProcessException {
        // 进程刚好退出，杀不到就算了。
      }
    }
  }

  void _checkCancelled(int generation) {
    if (generation != _generation) throw const RemoteSyncCancelled();
  }

  /// 查询 [rootPath] 的远端清单与当前分支（[branch]，可空）对每个远端的
  /// 跟踪与领先/落后。不是仓库、没装 git、没有远端都返回空清单，不报错。
  /// 同一实例上后开的查询自动取消先开的（代数失效）。
  Future<RemoteSyncReport> inspect(String rootPath, {String? branch}) async {
    final generation = ++_generation;
    _checkCancelled(generation);
    // Skip spawning a Git child for a folder without a `.git` entry so plain
    // directories do not fork `git remote` or leave fake-async timeout timers
    // pending in widget tests (mirrors LocalCopyInspector.inspect).
    if (_runner == null) {
      final gitMarker = p.join(rootPath, '.git');
      final isGitCheckout =
          await Directory(gitMarker).exists() || await File(gitMarker).exists();
      _checkCancelled(generation);
      if (!isGitCheckout) return const RemoteSyncReport(remotes: []);
    }
    final runner = _runner ?? _runGit;
    final remotesResult = await runner(rootPath, const ['remote']);
    _checkCancelled(generation);
    if (remotesResult.code != 0) {
      return const RemoteSyncReport(remotes: []);
    }
    final names = [
      for (final line in const LineSplitter().convert(remotesResult.out))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    final entries = <RemoteSyncEntry>[];
    for (final name in names) {
      _checkCancelled(generation);
      final urlResult = await runner(rootPath, [
        'remote',
        'get-url',
        '--',
        name,
      ]);
      final url = urlResult.code == 0
          ? redactRemoteUrl(urlResult.out.trim())
          : '';
      var tracked = false;
      int? ahead;
      int? behind;
      final currentBranch = branch;
      if (currentBranch != null && currentBranch.isNotEmpty) {
        final remoteBranch = '$name/$currentBranch';
        final verify = await runner(rootPath, [
          'rev-parse',
          '--verify',
          '--quiet',
          'refs/remotes/$remoteBranch',
        ]);
        _checkCancelled(generation);
        tracked = verify.code == 0;
        if (tracked) {
          final aheadResult = await runner(rootPath, [
            'rev-list',
            '--count',
            '$remoteBranch..HEAD',
          ]);
          final behindResult = await runner(rootPath, [
            'rev-list',
            '--count',
            'HEAD..$remoteBranch',
          ]);
          _checkCancelled(generation);
          if (aheadResult.code == 0 && behindResult.code == 0) {
            ahead = int.tryParse(aheadResult.out.trim());
            behind = int.tryParse(behindResult.out.trim());
          }
        }
      }
      entries.add(
        RemoteSyncEntry(
          name: name,
          url: url,
          tracked: tracked,
          ahead: ahead,
          behind: behind,
        ),
      );
    }
    return RemoteSyncReport(remotes: entries);
  }

  Future<({int code, String out, String err})> _runGit(
    String cwd,
    List<String> args,
  ) async {
    final generation = _generation;
    _checkCancelled(generation);
    Process process;
    try {
      process = await Process.start('git', args, workingDirectory: cwd);
    } on ProcessException {
      return (code: 1, out: '', err: 'git unavailable');
    }
    if (generation != _generation) {
      try {
        process.kill();
      } on ProcessException {
        // 进程刚好退出，杀不到就算了。
      }
      throw const RemoteSyncCancelled();
    }
    _active = process;
    final exitCompleter = Completer<int>();
    _activeExitCompleter = exitCompleter;
    final timer = Timer(_timeout, () {
      if (exitCompleter.isCompleted) return;
      try {
        process.kill();
      } on ProcessException {
        // 进程刚好退出，杀不到就算了。
      }
      exitCompleter.completeError(
        TimeoutException('git ${args.join(' ')} timed out'),
      );
    });
    _activeTimer = timer;
    try {
      final out = StringBuffer();
      final err = StringBuffer();
      final outDone = process.stdout
          .transform(utf8.decoder)
          .forEach(out.write)
          .catchError((Object _) {});
      final errDone = process.stderr
          .transform(utf8.decoder)
          .forEach(err.write)
          .catchError((Object _) {});
      unawaited(
        process.exitCode.then(
          (value) {
            if (!exitCompleter.isCompleted) exitCompleter.complete(value);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!exitCompleter.isCompleted) {
              exitCompleter.completeError(error, stackTrace);
            }
          },
        ),
      );
      final code = await exitCompleter.future;
      await Future.wait([outDone, errDone]);
      _checkCancelled(generation);
      return (code: code, out: out.toString(), err: err.toString());
    } finally {
      timer.cancel();
      if (identical(_activeTimer, timer)) _activeTimer = null;
      if (identical(_activeExitCompleter, exitCompleter)) {
        _activeExitCompleter = null;
      }
      if (identical(_active, process)) _active = null;
    }
  }

  /// 脱敏远端 URL：只留 host/路径，丢掉用户名、token、密码（用户原话：
  /// 「URL 里的用户名、token、密码必须脱敏，只显示 host/路径」）。
  ///
  /// - `https://oauth2:TOKEN@gitlab.com/g/p.git` → `gitlab.com/g/p.git`
  /// - `https://github.com/me/app.git` → `github.com/me/app.git`
  /// - `ssh://git@github.com/me/app.git` → `github.com/me/app.git`
  /// - `git@github.com:me/app.git`（scp 写法）→ `github.com:me/app.git`
  /// - 本地路径没有凭据可泄，原样返回。
  static String redactRemoteUrl(String url) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.scheme.isNotEmpty &&
        (uri.scheme == 'http' ||
            uri.scheme == 'https' ||
            uri.scheme == 'ssh' ||
            uri.scheme == 'git')) {
      final host = uri.host;
      if (host.isEmpty) return '[redacted]';
      final path = uri.path;
      return path.isEmpty || path == '/' ? host : '$host$path';
    }
    // scp 写法 user@host:path：去掉 user@。
    final scpLike = RegExp(r'^[^\s/@:]+@([^\s/:]+:.+)$');
    final scpMatch = scpLike.firstMatch(trimmed);
    if (scpMatch != null) return scpMatch.group(1)!;
    return trimmed;
  }
}
