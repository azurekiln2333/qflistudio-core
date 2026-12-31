// 首页「大小」一列的数据：本机项目目录占多少地方。
//
// 目录可能很大，所以一次只量一个，在后台 isolate 里量，量过的不再量；用户
// 主动刷新（revision 前进）才重新量。没量到的格子留空。

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/project.dart';
import 'local_copy.dart';

class LocalCopySizes extends ChangeNotifier {
  LocalCopySizes({Future<int> Function(String path)? measure})
    : _measure = measure ?? LocalCopyInspector.measure;

  final Future<int> Function(String path) _measure;
  final Map<String, int> _sizes = {};
  final Set<String> _measured = {};
  List<Project> _pending = const [];
  int _revision = -1;
  bool _running = false;
  bool _disposed = false;

  /// 项目 id → 字节数。还没量到的不在里面。
  Map<String, int> get sizes => _sizes;

  /// 换一批项目。可以在 build 里调：开始量和通知都在之后的异步里。
  ///
  /// 只量确定在本机的本地项目；云项目和还没读到状态的先不量。
  void update(
    List<Project> projects,
    Map<String, LocalCopyStatus> statuses, {
    required int revision,
  }) {
    if (_disposed) return;
    if (revision != _revision) {
      _revision = revision;
      _measured.clear();
    }
    _pending = [
      for (final project in projects)
        if (!project.isCloud &&
            !_measured.contains(project.id) &&
            _onDisk(statuses[project.id]))
          project,
    ];
    if (_running || _pending.isEmpty) return;
    _running = true;
    unawaited(_drain());
  }

  static bool _onDisk(LocalCopyStatus? status) =>
      status?.phase == LocalCopyPhase.complete ||
      status?.phase == LocalCopyPhase.partial;

  Future<void> _drain() async {
    // 先让出这一帧：update 可能正被 build 调用。
    await Future<void>.value();
    while (!_disposed && _pending.isNotEmpty) {
      final project = _pending.first;
      _pending = _pending.sublist(1);
      _measured.add(project.id);
      try {
        final bytes = await _measure(project.path);
        if (_disposed) return;
        if (_sizes[project.id] != bytes) {
          _sizes[project.id] = bytes;
          notifyListeners();
        }
      } on Object {
        // 量不出来就留空，下次刷新再试。
      }
    }
    _running = false;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
