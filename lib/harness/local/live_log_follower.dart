/// 跟踪直播会话对应的日志文件。
///
/// 外部 harness 把结构化对话写进自己的日志，但启动时我们拿不到它的会话
/// id。因此这里按“工作目录一致、修改时间晚于启动时刻”找最近的日志文件，
/// 之后按尾部窗口增量读取。
///
/// 轮询间隔固定且不密集；[stop] 之后不再读盘。只读，不写日志。
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../harness_host.dart';
import 'transcript_log_reader.dart';

/// A small source stamp used only for legacy readers that cannot expose a
/// cursor. A stable stamp avoids asking those readers to decode the same file
/// on every poll while preserving their existing [read] fallback.
class _LegacyFileStamp {
  const _LegacyFileStamp({
    required this.size,
    required this.modified,
    required this.changed,
  });

  final int size;
  final DateTime modified;
  final DateTime changed;

  bool matches(_LegacyFileStamp other) =>
      size == other.size &&
      modified == other.modified &&
      changed == other.changed;
}

class _LegacyReadBatch {
  const _LegacyReadBatch({required this.events, required this.stamp});

  final List<TranscriptEvent> events;
  final _LegacyFileStamp? stamp;
}

/// 直播会话的日志跟随器。
class LiveLogFollower {
  LiveLogFollower({
    required this.reader,
    required this.workingDirectory,
    required this.since,
    this.pollInterval = const Duration(seconds: 2),
    this.maxEvents = 2000,
    this.matchWindow = const Duration(seconds: 5),
  });

  final TranscriptLogReader reader;
  final String workingDirectory;

  /// 会话启动时刻。早于该时刻的日志不属于这个会话。
  final DateTime since;
  final Duration pollInterval;
  final int maxEvents;

  /// 文件修改时间允许提前的量，用来容忍时钟偏差。
  final Duration matchWindow;

  final StreamController<TranscriptEvent> _events =
      StreamController<TranscriptEvent>.broadcast();
  Timer? _timer;
  String? _path;

  /// Legacy readers still return a bounded tail, so retain the old window IDs
  /// only for that compatibility path. Cursor readers never deduplicate by
  /// count or by a sliding tail.
  final Set<String> _deliveredIds = <String>{};
  LogReadCursor? _cursor;
  _LegacyFileStamp? _legacyStamp;
  int _delivered = 0;
  int _generation = 0;
  bool _polling = false;
  bool _started = false;
  bool _active = true;
  bool _stopped = false;

  /// 已发现并跟随的日志文件；尚未发现时为 null。
  String? get logPath => _path;

  /// 增量事件流。广播流，只推送发现之后的新事件。
  Stream<TranscriptEvent> get events => _events.stream;

  /// 已推送的事件总数。
  int get delivered => _delivered;

  /// 开始轮询。
  void start() {
    if (_started || _stopped) return;
    _started = true;
    _schedule(const Duration());
  }

  /// Retained views can pause file work without disposing the follower. An
  /// in-flight read keeps its old generation and therefore cannot publish or
  /// advance the cursor after the view becomes hidden.
  void setViewActive(bool active) {
    if (_stopped || active == _active) return;
    _active = active;
    _generation++;
    if (!active) {
      _cancelTimer();
    } else if (_started) {
      _schedule(const Duration());
    }
  }

  /// 立即读一次。测试直接调用它，不必等定时器。
  Future<void> poll() async {
    if (_polling || !_canWork) return;
    final generation = _generation;
    _polling = true;
    var nextDelay = pollInterval;
    try {
      var path = _path;
      if (path == null) {
        path = await _findLogFile();
        if (!_isCurrent(generation)) return;
        if (path == null) return;
        // Discovery is intentionally legacy. Once selected, this exact path
        // remains bound; later polls never guess another source.
        _path = path;
      }

      if (reader.supportsRecordParsing) {
        final cursor = _cursor;
        if (cursor == null) {
          final page = await reader.readPage(
            path,
            limit: _pageLimit,
          );
          if (!_isCurrent(generation)) return;
          final liveCursor = page.liveCursor ?? await reader.startDelta(path);
          if (!_isCurrent(generation)) return;
          _cursor = liveCursor;
          _deliver(page.events, generation);
          return;
        }

        final delta = await reader.readDelta(
          path,
          cursor,
          maxRecords: _pageLimit,
        );
        if (!_isCurrent(generation)) return;
        // A replacement/truncation is a source error, not permission to mix
        // a newly guessed file into this live conversation. Retain the old
        // cursor so the caller can retry or reopen explicitly.
        if (delta.reset) {
          throw StateError('Transcript source changed; reopen this view.');
        }
        _cursor = delta.cursor;
        _deliver(delta.events, generation);
        if (delta.hasMore) {
          // Drain a producer burst with short continuations. The cursor from
          // this batch is retained before scheduling, so no append is dropped.
          nextDelay = const Duration(milliseconds: 50);
        }
        return;
      }

      final batch = await _readLegacy(path);
      if (!_isCurrent(generation)) return;
      if (batch != null) {
        // Commit the source stamp only after this generation accepted and
        // delivered the decoded batch. A hidden completion must be replayed
        // after resume rather than being mistaken for an unchanged file.
        _legacyStamp = batch.stamp;
        _deliverLegacy(batch.events, generation);
      }
    } on Object catch (error, stackTrace) {
      // Surface actual discovery/read errors. The cursor and selected path are
      // retained, so the next scheduled poll is a real retry.
      if (_isCurrent(generation) && !_events.isClosed) {
        _events.addError(error, stackTrace);
      }
    } finally {
      _polling = false;
      if (_canWork) {
        // A view may have been hidden and shown while this generation was
        // awaiting I/O. A resume timer can race with the old lane and return
        // while [_polling] is still true. Hand the lane to the current
        // generation when the old operation ends instead of letting polling
        // die permanently.
        _schedule(
          generation == _generation
              ? nextDelay
              : const Duration(),
        );
      }
    }
  }

  int get _pageLimit => maxEvents.clamp(1, 200).toInt();

  bool get _canWork =>
      !_stopped &&
      _active &&
      !_events.isClosed;

  bool _isCurrent(int generation) =>
      generation == _generation && _canWork;

  void _schedule(Duration delay) {
    if (!_started || !_canWork || _timer != null) return;
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(poll());
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _deliver(List<TranscriptEvent> events, int generation) {
    if (!_isCurrent(generation) || _events.isClosed) return;
    for (final event in events) {
      if (!_isCurrent(generation) || _events.isClosed) return;
      _events.add(event);
      _delivered++;
    }
  }

  void _deliverLegacy(List<TranscriptEvent> events, int generation) {
    if (!_isCurrent(generation) || _events.isClosed) return;
    final windowIds = <String>{};
    for (final event in events) {
      windowIds.add(event.id);
      if (_deliveredIds.contains(event.id)) continue;
      if (!_isCurrent(generation) || _events.isClosed) return;
      _events.add(event);
      _delivered++;
    }
    // Keep only the current bounded window. Events that leave the window can
    // never return from a legacy tail read unless the source is replaced.
    _deliveredIds
      ..clear()
      ..addAll(windowIds);
  }

  Future<_LegacyReadBatch?> _readLegacy(String path) async {
    final stamp = await _tryFileStamp(path);
    if (stamp != null && _legacyStamp?.matches(stamp) == true) {
      // The custom reader owns decoding. No unchanged-file call means no
      // repeated decode when the source has not changed.
      return null;
    }
    final events = await reader.read(path, maxEvents: maxEvents);
    // Do not commit the stamp here. The caller must accept this batch under
    // the current generation before an unchanged-file poll can skip it.
    return _LegacyReadBatch(events: events, stamp: stamp);
  }

  static Future<_LegacyFileStamp?> _tryFileStamp(String path) async {
    try {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) return null;
      return _LegacyFileStamp(
        size: stat.size,
        modified: stat.modified,
        changed: stat.changed,
      );
    } on FileSystemException {
      // Custom readers may expose virtual paths. Preserve their old fallback
      // instead of turning a local stat optimization into a new requirement.
      return null;
    }
  }

  Future<String?> _findLogFile() async {
    final sessions = await reader.listSessions(maxSessions: 20);
    final earliest = since.subtract(matchWindow);
    for (final session in sessions) {
      if (session.updatedAt.isBefore(earliest)) continue;
      final cwd = session.workingDirectory;
      if (cwd != null &&
          workingDirectory.isNotEmpty &&
          !_sameDirectory(cwd, workingDirectory)) {
        continue;
      }
      return session.filePath;
    }
    return null;
  }

  static bool _sameDirectory(String left, String right) {
    final a = p.normalize(left.replaceAll('\\', '/')).toLowerCase();
    final b = p.normalize(right.replaceAll('\\', '/')).toLowerCase();
    return a == b;
  }

  /// 停止轮询并关闭事件流。
  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _generation++;
    _cancelTimer();
    if (!_events.isClosed) await _events.close();
  }
}
