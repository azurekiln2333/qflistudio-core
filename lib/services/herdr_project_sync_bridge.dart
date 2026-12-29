import 'dart:async';

import '../harness/harness_host.dart';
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
  }) : _hub = hub,
       _store = store,
       _settleDelay = settleDelay;

  final HarnessHub _hub;
  final ProjectStore _store;
  final Duration _settleDelay;

  bool _started = false;
  bool _disposed = false;
  void Function()? _listener;

  /// 正在等待防抖窗口结束的项目根（canonicalPathKey 集合）。
  final Set<String> _queuedRoots = <String>{};

  /// 已经触发过登记的项目根（canonicalPathKey 集合），防同一根反复入队。
  final Set<String> _seenRoots = <String>{};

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
  }

  void _scanSessions() {
    if (_disposed) return;
    for (final session in _hub.allSessions) {
      final cwd = session.cwd;
      if (cwd == null || cwd.trim().isEmpty) continue;
      final root = ProjectAgentMatcher.resolveProjectRootForCwd(cwd);
      if (root == null) continue;
      final key = canonicalPathKey(root);
      if (key.isEmpty) continue;
      if (_seenRoots.contains(key) || _queuedRoots.contains(key)) continue;
      // 已在总表里的不重复登记（总表可能经扫描或手动添加收录过）。
      if (_storeHasRoot(key)) {
        _seenRoots.add(key);
        continue;
      }
      _queuedRoots.add(key);
      _rootByKey[key] = root;
    }
    if (_queuedRoots.isNotEmpty) _scheduleSettle();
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
