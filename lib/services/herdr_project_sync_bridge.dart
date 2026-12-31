import 'dart:async';
import 'dart:isolate';

import '../harness/hub/harness_hub.dart';
import '../store/project_store.dart';
import 'path_key.dart';
import 'project_agent_matcher.dart';

/// 项目列表 ↔ Herdr Agent 会话的轻量同步桥接器。
///
/// 订阅 [HarnessHub] 的会话流：当 Herdr（Herdr App / Herdr TUI）或本机
/// 出现带有效 `cwd` 的活跃会话时，经
/// [ProjectAgentMatcher.resolveProjectRootForCwd] 解析出合法项目根目录；
/// 若 [ProjectStore] 尚未登记该根目录，就异步、防抖、去重地调用
/// [ProjectStore.registerDiscoveredProject] 把它加进主程序总表
/// `projects.json`。
///
/// 设计要点：
///
/// * **只在有新项目根时通知**：会话列表每次刷新都会触发回调，但只有在
///   解析出「尚未登记」的项目根时才真正登记，避免对已有项目重复落盘。
/// * **防抖**：连续出现多个新根时合并成一个短延时任务，避免一串
///   `notifyListeners()` 引发的界面连刷。
/// * **去重**：同一项目根（按 canonicalPathKey）在内存里记一次，已在
///   队列或已登记过就不再重复触发。
/// * **不轮询**：只挂 hub 的 `notifyListeners` 回调，不启定时器；
///   [dispose] 完整取消订阅。
/// * **不写原目录**：登记走 [ProjectStore.registerDiscoveredProject]，
///   它只读不写 `.qfli/`，不污染外部 Git 仓库的 `git status`。
class HerdrProjectSyncBridge {
  HerdrProjectSyncBridge({
    required HarnessHub hub,
    required ProjectStore store,
    Duration settleDelay = const Duration(milliseconds: 300),
    Duration unresolvedRetryDelay = const Duration(minutes: 1),
  }) : _hub = hub,
       _store = store,
       _settleDelay = settleDelay,
       _unresolvedRetryDelay = unresolvedRetryDelay;

  final HarnessHub _hub;
  final ProjectStore _store;
  final Duration _settleDelay;

  /// 解析不出项目根的目录隔多久再看一次。
  final Duration _unresolvedRetryDelay;

  bool _started = false;
  bool _disposed = false;
  void Function()? _listener;

  /// 正在等待防抖窗口结束的项目根（canonicalPathKey 集合）。
  final Set<String> _queuedRoots = <String>{};

  /// 已经触发过登记的项目根（canonicalPathKey 集合），防同一根反复入队。
  final Set<String> _seenRoots = <String>{};

  /// 已解析过的 cwd（canonicalPathKey → 项目根；解析不出项目根记 null）。
  ///
  /// [ProjectAgentMatcher.resolveProjectRootForCwd] 对每个 cwd 要做约 25 次
  /// 同步磁盘 existsSync/listSync，而被排除的路径（如家目录）返回 null、永远
  /// 进不了 [_seenRoots]，会被每次会话通知无限重扫。这里把已解析结果（含
  /// null）缓存起来。null 只记 [_unresolvedRetryDelay] 这么久：agent 常在
  /// 空目录里开工，过一会儿那里就有了工程文件。
  final Map<String, String?> _resolvedCwds = <String, String?>{};

  /// 解析不出项目根的 cwd 上次是什么时候看的。
  final Map<String, DateTime> _unresolvedAt = <String, DateTime>{};

  /// 正在后台 isolate 里解析的 cwd（canonicalPathKey 集合），防重复入队。
  final Set<String> _pendingCwds = <String>{};

  Timer? _settleTimer;

  /// 开始订阅 hub 的会话流。重复调用无副作用。
  void start() {
    if (_started || _disposed) return;
    _started = true;
    void onChanged() => _scanSessions();
    _listener = onChanged;
    _hub.addListener(onChanged);
    // 启动时先扫一遍：hub 可能已经有了会话列表。
    _scanSessions();
  }

  /// 取消订阅并释放资源；之后实例不可再用。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _settleTimer?.cancel();
    _settleTimer = null;
    final listener = _listener;
    if (listener != null) _hub.removeListener(listener);
    _listener = null;
    _queuedRoots.clear();
    _resolvedCwds.clear();
    _unresolvedAt.clear();
    _pendingCwds.clear();
  }

  /// 这个 cwd 已有还算数的解析结果。
  bool _isResolved(String cwdKey) {
    if (_resolvedCwds[cwdKey] != null) return true;
    final checkedAt = _unresolvedAt[cwdKey];
    return checkedAt != null &&
        DateTime.now().difference(checkedAt) < _unresolvedRetryDelay;
  }

  void _scanSessions() {
    if (_disposed) return;
    final toResolve = <String, String>{};
    for (final session in _hub.allSessions) {
      final cwd = session.cwd;
      if (cwd == null || cwd.trim().isEmpty) continue;
      final cwdKey = canonicalPathKey(cwd);
      if (cwdKey.isEmpty) continue;
      // 已解析过（含解析不出项目根的 null）或正在解析的不重复触发，避免
      // 被排除路径在每次会话通知时反复扫盘。
      if (_isResolved(cwdKey) || _pendingCwds.contains(cwdKey)) continue;
      toResolve[cwdKey] = cwd;
    }
    if (toResolve.isEmpty) return;
    _pendingCwds.addAll(toResolve.keys);
    // 同步磁盘探测丢进后台 isolate：只传一份纯净的 cwd 列表，绝不捕获
    // this/ChangeNotifier。
    unawaited(_resolveCwds(toResolve));
  }

  /// 后台解析一批 cwd，回来后按已解析结果登记防抖。
  Future<void> _resolveCwds(Map<String, String> toResolve) async {
    final Map<String, String?> resolved;
    try {
      resolved = await _runResolveCwds(toResolve.values.toList());
    } on Object {
      if (!_disposed) {
        _pendingCwds.removeAll(toResolve.keys);
      }
      return;
    }
    if (_disposed) return;
    var hasNewRoot = false;
    resolved.forEach((cwd, root) {
      final cwdKey = canonicalPathKey(cwd);
      _pendingCwds.remove(cwdKey);
      _resolvedCwds[cwdKey] = root;
      if (root == null) {
        _unresolvedAt[cwdKey] = DateTime.now();
        return;
      }
      final key = canonicalPathKey(root);
      if (key.isEmpty) return;
      if (_seenRoots.contains(key) || _queuedRoots.contains(key)) return;
      // 已在总表里的不重复登记（总表可能经扫描或手动添加收录过）。
      if (_storeHasRoot(key)) {
        _seenRoots.add(key);
        return;
      }
      _queuedRoots.add(key);
      _rootByKey[key] = root;
      hasNewRoot = true;
    });
    if (hasNewRoot) _scheduleSettle();
  }

  bool _storeHasRoot(String key) {
    for (final project in _store.projects) {
      if (canonicalPathKey(project.path) == key) return true;
    }
    return false;
  }

  void _scheduleSettle() {
    _settleTimer?.cancel();
    _settleTimer = Timer(_settleDelay, _flushQueuedRoots);
  }

  void _flushQueuedRoots() {
    if (_disposed) return;
    final pending = _queuedRoots.toList();
    _queuedRoots.clear();
    for (final key in pending) {
      // 防抖窗口内可能已被别处登记；仍按 key 去重，避免并发重复落盘。
      if (_seenRoots.contains(key)) continue;
      _seenRoots.add(key);
      // _queuedRoots 存 canonicalPathKey 去重，登记接口要真实路径，
      // 从 _rootByKey 还原（登记接口内部还会再规范化一次）。
      final root = _rootByKey[key];
      if (root == null) continue;
      unawaited(_register(root, key));
    }
    _rootByKey.clear();
  }

  /// key -> 真实路径的暂存映射，只在防抖窗口内有效。
  final Map<String, String> _rootByKey = <String, String>{};

  Future<void> _register(String root, String key) async {
    if (_disposed) return;
    try {
      await _store.registerDiscoveredProject(root);
    } on Object {
      // 登记失败（存储不可写、并发回滚）不向上抛：这是后台同步，失败
      // 时把 key 从 _seenRoots 摘除，下次会话刷新还能再试一次。
      _seenRoots.remove(key);
    }
  }
}

/// 后台解析 cwd → 项目根。闭包只捕获一份纯 `List<String>`，绝不捕获
/// this/ChangeNotifier，保证能跨 isolate 发送。
Future<Map<String, String?>> _runResolveCwds(List<String> cwds) =>
    Isolate.run(() => _resolveCwdsWorker(cwds));

/// 纯函数：对每个 cwd 调 [ProjectAgentMatcher.resolveProjectRootForCwd]，
/// 返回 cwd → 项目根（解析不出记 null）。只从后台 isolate 调用。
Map<String, String?> _resolveCwdsWorker(List<String> cwds) => <String, String?>{
  for (final cwd in cwds)
    cwd: ProjectAgentMatcher.resolveProjectRootForCwd(cwd),
};
