/// Independently owned, read-only views of an explicitly bound local log.
///
/// Resolution uses the exact source tuple only. A directory, title or a newest
/// file is never substituted for the selected provider session.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../agent_ui/models/agent_session_identity.dart';
import '../harness_host.dart';
import 'exact_source_resolver.dart';
import 'log_reader_factory.dart';
import 'transcript_log_reader.dart';

/// Opens explicitly supported local bindings. Unknown bindings remain
/// available to their caller's terminal fallback. Read errors are not fallback.
Future<LocalTranscriptSessionHandle?> openExactLocalTranscript({
  required HarnessSessionSource source,
  required HarnessSessionInfo info,
}) async {
  final resolved = await resolveExactLocalTranscriptSource(source: source);
  if (resolved == null) return null;
  final reader = createLogReader(
    providerId: source.agent,
    format: resolved.format,
    rootPath: p.dirname(resolved.filePath),
    source: source,
  );
  if (reader == null) {
    throw StateError('The resolved transcript format has no local reader.');
  }
  // The resolver already checked readability/metadata. Do not repeat that I/O
  // or pre-read a tail: page and stream startup share the lease's first read.
  return ExactLocalTranscriptLease(
    reader: reader,
    source: source,
    filePath: resolved.filePath,
    info: info,
  );
}

/// One view's reader, continuation and activity state. A host with an already
/// resolved [TranscriptLogReader] can use this for custom provider formats too.
/// The reader is stateless; no process or shared follower belongs to this lease.
class ExactLocalTranscriptLease implements LocalTranscriptSessionHandle {
  ExactLocalTranscriptLease({
    required TranscriptLogReader reader,
    required this.source,
    required this.filePath,
    required HarnessSessionInfo info,
    this.pollInterval = const Duration(seconds: 2),
  }) : _reader = reader,
       _status = ValueNotifier<HarnessSessionStatus>(info.status),
       _info = HarnessSessionInfo(
         id: info.id,
         hostId: info.hostId,
         providerId: info.providerId,
         title: info.title,
         status: info.status,
         capabilities: const <HarnessCapability>{HarnessCapability.transcript},
         cwd: info.cwd,
         updatedAt: info.updatedAt,
         sourceRef: source.value,
         source: source,
       );

  final TranscriptLogReader _reader;
  final HarnessSessionSource source;

  /// Resolved I/O location, not the opaque source value (which may be an ID).
  final String filePath;
  final HarnessSessionInfo _info;
  final ValueNotifier<HarnessSessionStatus> _status;
  final Duration pollInterval;
  final Map<String, Future<HarnessTranscriptPage>> _pageReads = {};
  final Set<String> _earlierCursors = {};
  StreamController<TranscriptEvent>? _events;
  Future<HarnessTranscriptPage>? _initialPage;
  Future<HarnessTranscriptPage>? _earlierRead;
  Future<void>? _streamStarting;
  LogReadCursor? _liveCursor;
  Timer? _timer;
  String? _beforeCursor;
  int _initialLimit = 80;
  int _generation = 0;
  bool _hasEarlier = false;
  bool _initialized = false;
  bool _initialEmitted = false;
  bool _initialPageReturned = false;
  bool _active = true;
  bool _listening = false;
  bool _paused = false;
  bool _polling = false;
  bool _released = false;
  bool _invalidated = false;

  @override
  HarnessSessionInfo get info => _info;

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  @override
  AgentSessionIdentity get sessionIdentity => AgentSessionIdentity(
    hostId: info.hostId,
    providerId: source.agent,
    sessionId: jsonEncode([
      source.agent,
      source.kind,
      source.source,
      source.value,
    ]),
    sourceKind: source.kind,
    sourceRef: source.value,
  );

  @override
  HarnessTerminalChannel? get terminal => null;

  @override
  bool get hasEarlier => _hasEarlier;

  @override
  String? get beforeCursor => _beforeCursor;

  @override
  Stream<TranscriptEvent> get transcript {
    if (_released) return const Stream<TranscriptEvent>.empty();
    return (_events ??= StreamController<TranscriptEvent>(
      onListen: () {
        _listening = true;
        _beginStream();
      },
      onPause: () {
        _paused = true;
        _cancelTimer();
      },
      onResume: () {
        _paused = false;
        _beginStream();
      },
      onCancel: () {
        _listening = false;
        _cancelTimer();
      },
    )).stream;
  }

  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _checkAvailable();
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    if (beforeCursor != null) {
      // Validate even when an identical request is already in flight.
      final cursor = _decodeCursor(beforeCursor);
      final key = jsonEncode([beforeCursor, limit]);
      return _pageReads[key] ??= Future<HarnessTranscriptPage>.microtask(
        () => _readEarlier(key, beforeCursor, cursor, limit),
      );
    }
    // Initial page and stream startup share both the read and live cursor.
    // Later explicit tail requests must see newly appended data even when the
    // stream is inactive. They never reset the live or oldest-history cursor.
    if (!_initialPageReturned || !_initialized) {
      final page = await _ensureInitialPage(limit);
      _checkAvailable();
      if (_initialLimit == limit) {
        _initialPageReturned = true;
        return page;
      }
    }
    final key = jsonEncode([null, limit]);
    return _pageReads[key] ??= Future<HarnessTranscriptPage>.microtask(
      () => _readFreshTail(key, limit),
    );
  }

  Future<HarnessTranscriptPage> _ensureInitialPage(int limit) {
    _checkAvailable();
    final initial = _initialPage;
    if (initial != null) return initial;
    _initialLimit = limit;
    return _initialPage = Future<HarnessTranscriptPage>.microtask(
      () => _readTail(limit, initial: true),
    );
  }

  Future<HarnessTranscriptPage> _readTail(
    int limit, {
    required bool initial,
  }) async {
    final generation = _generation;
    try {
      _checkGeneration(generation);
      final page = await _reader.readPage(filePath, limit: limit);
      _checkGeneration(generation);
      // Empty files may have no page continuation. Starting at zero retains
      // the first append instead of skipping bytes written during startup.
      final liveCursor = initial
          ? page.liveCursor ?? await _reader.startDelta(filePath, fromOffset: 0)
          : null;
      _checkGeneration(generation);
      final result = _projectPage(page);
      if (initial) {
        _liveCursor = liveCursor;
        _initialized = true;
        _setEarlier(result);
        _beginStream();
      }
      return result;
    } on Object {
      if (initial && generation == _generation) _initialPage = null;
      rethrow;
    }
  }

  Future<HarnessTranscriptPage> _readFreshTail(String key, int limit) async {
    try {
      final page = await _readTail(limit, initial: false);
      if (!_initialPageReturned) {
        _initialPageReturned = true;
        // A stream-first open may have used a different page size. Its live
        // continuation and already loaded history remain independently owned.
      }
      return page;
    } finally {
      _pageReads.remove(key);
    }
  }

  Future<HarnessTranscriptPage> _readEarlier(
    String key,
    String requested,
    String readerCursor,
    int limit,
  ) async {
    final generation = _generation;
    try {
      _checkGeneration(generation);
      final page = await _reader.readPage(
        filePath,
        limit: limit,
        beforeCursor: readerCursor,
      );
      _checkGeneration(generation);
      final result = _projectPage(page);
      if (result.hasEarlier &&
          (result.beforeCursor == requested ||
              (requested == _beforeCursor &&
                  _earlierCursors.contains(result.beforeCursor)))) {
        throw const FormatException('Transcript cursor did not advance.');
      }
      // An overlapping older request must not move an already advanced cursor.
      if (requested == _beforeCursor) _setEarlier(result);
      return result;
    } finally {
      _pageReads.remove(key);
    }
  }

  HarnessTranscriptPage _projectPage(LogTranscriptPage page) {
    if (page.hasEarlier && page.beforeCursor == null) {
      throw const FormatException('Earlier transcript page has no cursor.');
    }
    return HarnessTranscriptPage(
      events: List<TranscriptEvent>.unmodifiable(page.events),
      beforeCursor: page.hasEarlier ? _encodeCursor(page.beforeCursor!) : null,
      hasEarlier: page.hasEarlier,
    );
  }

  void _setEarlier(HarnessTranscriptPage page) {
    _hasEarlier = page.hasEarlier;
    _beforeCursor = page.beforeCursor;
    final cursor = page.beforeCursor;
    if (cursor != null) _earlierCursors.add(cursor);
  }

  @override
  Future<HarnessTranscriptPage> loadEarlier() {
    _checkAvailable();
    return _earlierRead ??= Future<HarnessTranscriptPage>.microtask(
      _loadEarlier,
    );
  }

  Future<HarnessTranscriptPage> _loadEarlier() async {
    try {
      if (!_initialized) await _ensureInitialPage(80);
      _checkAvailable();
      final cursor = _beforeCursor;
      if (!_hasEarlier || cursor == null) {
        return const HarnessTranscriptPage(events: <TranscriptEvent>[]);
      }
      return await readTranscriptPage(beforeCursor: cursor);
    } finally {
      _earlierRead = null;
    }
  }

  String _encodeCursor(String cursor) => base64Url.encode(
    utf8.encode(
      jsonEncode({
        'version': 1,
        'identity': sessionIdentity.key,
        'cursor': cursor,
      }),
    ),
  );

  String _decodeCursor(String cursor) {
    try {
      final decoded = jsonDecode(utf8.decode(base64Url.decode(cursor)));
      if (decoded is Map &&
          decoded['version'] == 1 &&
          decoded['identity'] == sessionIdentity.key &&
          decoded['cursor'] is String &&
          (decoded['cursor'] as String).isNotEmpty) {
        return decoded['cursor'] as String;
      }
    } on FormatException {
      // Do not echo a cursor containing a private source path.
    }
    throw const FormatException('Transcript cursor does not match this view.');
  }

  bool get _canPoll =>
      !_released && !_invalidated && _active && _listening && !_paused;

  void _beginStream() {
    if (!_canPoll || _streamStarting != null) return;
    _streamStarting = Future<void>.microtask(_startStream);
  }

  Future<void> _startStream() async {
    try {
      if (!_canPoll) return;
      if (!_initialEmitted) {
        final page = await _ensureInitialPage(80);
        if (_released || _invalidated) return;
        // One bounded initial page is retained by the stream if visibility
        // changes during the read; no historical events are reconstructed.
        for (final event in page.events) {
          _events?.add(event);
        }
        _initialEmitted = true;
      }
      _schedulePoll(Duration.zero);
    } on Object catch (error, stackTrace) {
      if (!_released && !_invalidated) _events?.addError(error, stackTrace);
    } finally {
      _streamStarting = null;
    }
  }

  void _schedulePoll(Duration delay) {
    if (!_canPoll || !_reader.supportsRecordParsing || _timer != null) return;
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(_poll());
    });
  }

  Future<void> _poll() async {
    if (!_canPoll || _polling) return;
    final cursor = _liveCursor;
    if (cursor == null) return;
    final generation = _generation;
    _polling = true;
    var delay = pollInterval;
    try {
      final delta = await _reader.readDelta(filePath, cursor);
      if (_released || generation != _generation) return;
      if (delta.reset) {
        // A replaced file is not proof of the same conversation. Never mix
        // its rows/cursors into the already visible source generation.
        _invalidated = true;
        _generation++;
        _events?.addError(
          StateError('Transcript source changed; reopen this view.'),
        );
        return;
      }
      _liveCursor = delta.cursor;
      // Preserve an in-flight final batch even if the retained view was hidden.
      // Only later work is paused. Raw approvals and stable IDs pass unchanged.
      for (final event in delta.events) {
        _events?.add(event);
      }
      if (delta.hasMore) delay = const Duration(milliseconds: 50);
    } on Object catch (error, stackTrace) {
      if (!_released && generation == _generation) {
        _events?.addError(error, stackTrace);
      }
    } finally {
      _polling = false;
      _schedulePoll(delay);
    }
  }

  @override
  void setViewActive(bool active) {
    if (_released || _invalidated || active == _active) return;
    _active = active;
    if (active) {
      _beginStream();
    } else {
      _cancelTimer();
    }
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _checkAvailable() {
    if (_released) throw StateError('Transcript view has been released.');
    if (_invalidated) {
      throw StateError('Transcript source changed; reopen this view.');
    }
  }

  void _checkGeneration(int generation) {
    _checkAvailable();
    if (generation != _generation) {
      throw StateError('Transcript view changed while reading.');
    }
  }

  @override
  Future<void> sendPrompt(String text) async {
    throw UnsupportedError('Recorded local transcripts are read-only.');
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    throw UnsupportedError(
      'Recorded local transcripts cannot answer approvals.',
    );
  }

  @override
  Future<void> stop() async {
    throw UnsupportedError(
      'A transcript lease does not own the agent process.',
    );
  }

  @override
  Future<void> detach() async {
    if (_released) return;
    _released = true;
    _generation++;
    _cancelTimer();
    _pageReads.clear();
    _earlierCursors.clear();
    _status.dispose();
    // close() may await a paused/never-listened subscription. Releasing this
    // lease must not wait on a widget resuming, or affect any other lease.
    final events = _events;
    if (events != null && !events.isClosed) unawaited(events.close());
  }
}
