import 'dart:async';

import 'package:flutter/foundation.dart';

import '../store/project_store.dart';
import 'project_scanner.dart';

/// 批量导入的全局指挥台：扫描弹窗把导入交给它，右栏卡片读它，弹窗可以
/// 随时收起（隐藏到后台）再展开，进度与日志不断线。
///
/// 单例走 [instance]（右栏卡片与弹窗共用）；单测构造独立实例互不影响。
class ProjectImportController extends ChangeNotifier {
  ProjectImportController();

  /// 全局单例：弹窗与右栏卡片共用的那一个。
  static final ProjectImportController instance = ProjectImportController();

  bool _running = false;
  bool _completed = false;
  bool _dismissed = false;
  int _done = 0;
  int _total = 0;
  int _imported = 0;
  int _skipped = 0;
  int _failed = 0;
  String _currentItem = '';
  final List<String> _logs = [];
  final Stopwatch _watch = Stopwatch();
  bool _disposed = false;

  /// 右栏卡片点击时重新展开导入进度弹窗。由弹窗在启动导入时绑定。
  VoidCallback? onReopenDialog;

  /// 右栏是否该显示导入卡片：跑着，或跑完还没被关掉。
  bool get hasCard => _running || (_completed && !_dismissed);

  bool get isRunning => _running;
  bool get isCompleted => _completed;
  int get done => _done;
  int get total => _total;
  int get imported => _imported;
  int get skipped => _skipped;
  int get failed => _failed;

  /// 0.0–1.0；没有任务时为 0。
  double get progress =>
      _total == 0 ? 0.0 : (_done / _total).clamp(0.0, 1.0).toDouble();

  /// 正在处理的项目名。
  String get currentItem => _currentItem;

  /// 卡片与弹窗共用的一行摘要。
  String get summaryLine {
    if (_running) return '正在导入 $_done / $_total…';
    if (!_completed) return '';
    return '已完成：成功 $_imported · 跳过 $_skipped · 失败 $_failed';
  }

  /// 带时间戳的日志行，不可变视图。
  List<String> get logs => List.unmodifiable(_logs);

  /// 启动一批导入。正在跑时忽略新的启动（弹窗层已禁用，双保险）。
  ///
  /// 真正的磁盘 IO 在 `ProjectStore.addExistingBatch` 的后台 isolate 里；
  /// 本方法只转发进度与落点，绝不阻塞 UI。整个批次落盘一次。
  void startBatch(ProjectStore store, List<ScannedProject> targets) {
    if (_running || targets.isEmpty) return;
    _running = true;
    _completed = false;
    _dismissed = false;
    _done = 0;
    _total = targets.length;
    _imported = 0;
    _skipped = 0;
    _failed = 0;
    _currentItem = '';
    _logs.clear();
    _watch
      ..reset()
      ..start();
    _log('开始导入 $_total 个项目');
    _notify();

    final items = [
      for (final target in targets)
        (path: target.path, name: target.name, language: target.language),
    ];
    unawaited(
      store
          .addExistingBatch(
            items,
            onItem: (done, total, outcome) {
              _done = done;
              _currentItem = outcome.name.isNotEmpty
                  ? outcome.name
                  : outcome.path;
              if (outcome.imported) {
                _imported++;
                _log(
                  '✓ $_currentItem'
                  '${outcome.language.isNotEmpty ? '（${outcome.language}）' : ''}',
                );
              } else if (outcome.skipped) {
                _skipped++;
                _log('· 跳过已存在：$_currentItem');
              } else {
                _failed++;
                _log('✗ $_currentItem：${outcome.error ?? '未知错误'}');
              }
              _notify();
            },
          )
          .then((result) {
            _finish();
          })
          .catchError((Object error) {
            _log('✗ 批量导入失败：$error');
            _failed = _total - _imported - _skipped;
            if (_failed < 0) _failed = 0;
            _finish();
          }),
    );
  }

  void _finish() {
    _running = false;
    _completed = true;
    _watch.stop();
    final seconds = (_watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    _log('完成：成功 $_imported · 跳过 $_skipped · 失败 $_failed，用时 ${seconds}s');
    _currentItem = '';
    _notify();
  }

  /// 完成后允许关掉右栏卡片。
  void dismissCard() {
    if (!_completed || _dismissed) return;
    _dismissed = true;
    _notify();
  }

  void _log(String message) {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    _logs.add(
      '[${two(now.hour)}:${two(now.minute)}:${two(now.second)}] $message',
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
