import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/agent_conversation_event.dart';
import '../models/agent_conversation_page.dart';
import '../models/agent_session_identity.dart';

/// Fetches one source-ordered page. A null cursor means the recent tail.
///
/// Implementations must bound source I/O and decoding, not read all history and
/// then take [limit] events. Cursors belong to the complete [session] identity.
/// Throw for malformed/truncated responses; do not silently skip source data.
typedef AgentConversationPageLoader =
    Future<AgentConversationPage> Function({
      required AgentSessionIdentity session,
      required int limit,
      String? beforeCursor,
    });

/// A source adapter violated the bounded page/cursor/identity contract.
class AgentConversationPageException implements Exception {
  const AgentConversationPageException(this.message);

  final String message;

  @override
  String toString() => 'AgentConversationPageException: $message';
}

/// Owns only conversation view state, never processes, transports or files.
///
/// [open] synchronously advances [generation] before starting source work.
/// Every asynchronous result and live delivery is fenced by that generation
/// and the full session binding, including an A-B-A session switch. Concurrent
/// opens of the same active session and concurrent earlier loads are shared.
///
/// History grows only after explicit [loadEarlier] calls. Every read is capped
/// by [pageSize] and [maxPageSize]; loaded/live content is never silently evicted.
/// Adapters retain persistence, byte/record bounds and subscription ownership.
class AgentConversationController extends ChangeNotifier {
  AgentConversationController({
    required AgentConversationPageLoader loadPage,
    this.pageSize = 80,
    this.maxPageSize = 200,
  }) : _loadPage = loadPage {
    if (pageSize <= 0 || maxPageSize <= 0 || pageSize > maxPageSize) {
      throw ArgumentError('Require 0 < pageSize <= maxPageSize.');
    }
  }

  final AgentConversationPageLoader _loadPage;
  final int pageSize;
  final int maxPageSize;

  AgentSessionIdentity? _session;
  int _generation = 0;
  bool _disposed = false;
  bool _opened = false;
  bool _loading = false;
  bool _loadingEarlier = false;
  bool _hasEarlier = false;
  String? _beforeCursor;
  Object? _error;
  Object? _earlierError;
  StackTrace? _errorStackTrace;
  StackTrace? _earlierErrorStackTrace;
  Future<void>? _opening;
  Future<void>? _earlier;
  Map<String, AgentConversationEvent> _byId = {};
  List<AgentConversationEvent> _events = const [];
  final Set<String> _seenCursors = {};

  AgentSessionIdentity? get session => _session;
  int get generation => _generation;
  List<AgentConversationEvent> get events => _events;
  bool get loading => _loading;
  bool get loadingEarlier => _loadingEarlier;
  bool get hasEarlier => _hasEarlier;
  String? get beforeCursor => _beforeCursor;
  Object? get error => _error;
  Object? get earlierError => _earlierError;
  StackTrace? get errorStackTrace => _errorStackTrace;
  StackTrace? get earlierErrorStackTrace => _earlierErrorStackTrace;

  /// Selects an exact session and immediately removes the previous transcript.
  ///
  /// An already loaded active session is retained. [force] explicitly reopens
  /// it with a new generation, invalidating callbacks from its old binding.
  /// Source failures complete normally and are exposed through [error]. Calling
  /// this again after a failed open starts a new, retryable generation.
  Future<void> open(AgentSessionIdentity session, {bool force = false}) {
    _ensureActive();
    if (!force && _session == session) {
      final opening = _opening;
      if (opening != null) return opening;
      if (_opened && _error == null) return Future<void>.value();
    }

    final generation = ++_generation;
    final completion = Completer<void>();
    _session = session;
    _opened = false;
    _loading = true;
    _loadingEarlier = false;
    _hasEarlier = false;
    _beforeCursor = null;
    _error = null;
    _earlierError = null;
    _errorStackTrace = null;
    _earlierErrorStackTrace = null;
    _byId = {};
    _events = const [];
    _seenCursors.clear();
    _opening = completion.future;
    _earlier = null;
    notifyListeners();
    unawaited(_readLatest(session, generation, completion));
    return completion.future;
  }

  Future<void> _readLatest(
    AgentSessionIdentity session,
    int generation,
    Completer<void> completion,
  ) async {
    try {
      // A synchronous listener may have switched sessions during notification.
      if (!_current(session, generation)) return;
      final page = await _loadPage(session: session, limit: pageSize);
      if (!_current(session, generation)) return;
      _validatePage(page);
      _mergeHistory(page.events, initial: true);
      _acceptCursor(page);
      _opened = true;
    } on Object catch (error, stackTrace) {
      if (!_current(session, generation)) return;
      _error = error;
      _errorStackTrace = stackTrace;
    } finally {
      if (_current(session, generation)) {
        _loading = false;
        _opening = null;
        notifyListeners();
      }
      completion.complete();
    }
  }

  /// Fetches one earlier page. Repeated taps share the same in-flight request.
  ///
  /// Failure retains all events and the previous cursor so [retry] or a later
  /// call can retry the exact same page. It never turns a failure into EOF.
  Future<void> loadEarlier() {
    _ensureActive();
    final earlier = _earlier;
    if (earlier != null) return earlier;
    if (_loading) return _opening ?? Future<void>.value();
    final session = _session;
    final cursor = _beforeCursor;
    if (!_opened || !_hasEarlier || session == null || cursor == null) {
      return Future<void>.value();
    }

    final completion = Completer<void>();
    final generation = _generation;
    _earlier = completion.future;
    _loadingEarlier = true;
    _earlierError = null;
    _earlierErrorStackTrace = null;
    notifyListeners();
    unawaited(_readEarlier(session, generation, cursor, completion));
    return completion.future;
  }

  Future<void> _readEarlier(
    AgentSessionIdentity session,
    int generation,
    String cursor,
    Completer<void> completion,
  ) async {
    try {
      if (!_current(session, generation)) return;
      final page = await _loadPage(
        session: session,
        limit: pageSize,
        beforeCursor: cursor,
      );
      if (!_current(session, generation)) return;
      _validatePage(page);
      _mergeHistory(page.events, initial: false);
      _acceptCursor(page);
    } on Object catch (error, stackTrace) {
      if (!_current(session, generation)) return;
      _earlierError = error;
      _earlierErrorStackTrace = stackTrace;
    } finally {
      if (_current(session, generation)) {
        _loadingEarlier = false;
        _earlier = null;
        notifyListeners();
      }
      completion.complete();
    }
  }

  /// Retries only the failed operation. Initial retries start a new generation.
  Future<void> retry() {
    _ensureActive();
    final session = _session;
    if (session == null) return Future<void>.value();
    if (_error != null) return open(session, force: true);
    if (_earlierError != null) return loadEarlier();
    return _opening ?? _earlier ?? Future<void>.value();
  }

  /// Merges complete event snapshots from a captured session generation.
  ///
  /// Returns false for disposed/stale bindings, including the same session ID
  /// from an earlier generation. A replay replaces an ID in place, never adds
  /// another row. Unknown IDs append in source delivery order. Existing live
  /// content wins if an older history request subsequently overlaps those IDs.
  /// Capture the generation immediately after calling [open], before awaiting
  /// its future. Do not read the current generation inside an old callback.
  bool applyLive(
    AgentSessionIdentity session,
    Iterable<AgentConversationEvent> events, {
    required int generation,
  }) {
    if (!_current(session, generation)) return false;
    final batch = events.toList(growable: false);
    _validateEvents(batch);
    var changed = false;
    for (final event in batch) {
      if (!identical(_byId[event.id], event)) {
        _byId[event.id] = event;
        changed = true;
      }
    }
    if (changed) {
      _events = List<AgentConversationEvent>.unmodifiable(_byId.values);
      notifyListeners();
    }
    return true;
  }

  void _validatePage(AgentConversationPage page) {
    if (page.events.length > pageSize || page.events.length > maxPageSize) {
      throw const AgentConversationPageException(
        'Source returned more events than the requested limit.',
      );
    }
    _validateEvents(page.events);
    if (page.hasEarlier) {
      final cursor = page.beforeCursor;
      if (cursor == null || _seenCursors.contains(cursor)) {
        throw const AgentConversationPageException(
          'An earlier page requires a new, non-null beforeCursor.',
        );
      }
    }
  }

  static void _validateEvents(Iterable<AgentConversationEvent> events) {
    for (final event in events) {
      if (event.id.isEmpty) {
        throw const AgentConversationPageException(
          'Every event requires a nonempty, stable source ID.',
        );
      }
    }
  }

  void _mergeHistory(
    List<AgentConversationEvent> history, {
    required bool initial,
  }) {
    // Initial history supplies source order for IDs that may already have
    // arrived live; addAll retains their newer content at those positions.
    // Earlier history may only prepend unseen IDs. Re-inserting an overlap
    // from that page would move a visible row ahead of unrelated current rows.
    final merged = <String, AgentConversationEvent>{
      for (final event in history)
        if (initial || !_byId.containsKey(event.id)) event.id: event,
    };
    merged.addAll(_byId);
    _byId = merged;
    _events = List<AgentConversationEvent>.unmodifiable(merged.values);
  }

  void _acceptCursor(AgentConversationPage page) {
    _beforeCursor = page.beforeCursor;
    _hasEarlier = page.hasEarlier;
    final cursor = page.beforeCursor;
    if (cursor != null) _seenCursors.add(cursor);
  }

  bool _current(AgentSessionIdentity session, int generation) =>
      !_disposed && _generation == generation && _session == session;

  /// Invalidates outstanding loads/live callbacks without stopping their owner.
  void clear() {
    _ensureActive();
    ++_generation;
    _session = null;
    _opened = false;
    _loading = false;
    _loadingEarlier = false;
    _hasEarlier = false;
    _beforeCursor = null;
    _error = null;
    _earlierError = null;
    _errorStackTrace = null;
    _earlierErrorStackTrace = null;
    _opening = null;
    _earlier = null;
    _byId = {};
    _events = const [];
    _seenCursors.clear();
    notifyListeners();
  }

  void _ensureActive() {
    if (_disposed) throw StateError('Conversation controller is disposed.');
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    _session = null;
    _opening = null;
    _earlier = null;
    _byId.clear();
    _events = const [];
    _seenCursors.clear();
    super.dispose();
  }
}
