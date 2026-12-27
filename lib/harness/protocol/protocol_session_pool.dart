import 'dart:async';
import 'dart:convert';

import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';

import 'protocol_types.dart';

export 'protocol_types.dart'
    show ProtocolOpenMode, ProtocolSessionKey, ProtocolSessionPool;

/// Shares an exact runtime and issues independent view leases.
///
/// Detaching the last view does not stop a running provider. Runtimes stay
/// owned by this pool until [dispose]; the limit fails explicitly instead of
/// evicting or killing another session.
class SharedProtocolSessionPool implements ProtocolSessionPool {
  SharedProtocolSessionPool({
    this.maxRuntimes = 32,
    this.maxBufferedEventsPerLease = 512,
  }) {
    if (maxRuntimes < 1) throw RangeError.value(maxRuntimes, 'maxRuntimes');
    if (maxBufferedEventsPerLease < 1) {
      throw RangeError.value(maxBufferedEventsPerLease, 'maxBufferedEvents');
    }
  }

  final int maxRuntimes;

  /// Startup events one lease may hold before its first listener attaches.
  /// Exceeding the limit reports [ProtocolReplayOverflowException].
  final int maxBufferedEventsPerLease;
  final Map<String, _RuntimeEntry> _entries = <String, _RuntimeEntry>{};
  bool _disposed = false;
  Future<void>? _disposeFuture;

  int get runtimeCount => _entries.length;
  int get activeLeaseCount => _entries.values.fold<int>(
    0,
    (count, entry) => count + entry.leases.length,
  );

  @override
  Future<ProtocolSession> acquire({
    required ProtocolSessionKey key,
    required AgentProtocolAdapter adapter,
    required ProtocolSessionRef session,
    required ProtocolOpenMode mode,
  }) async {
    if (_disposed) throw StateError('Protocol session pool is disposed.');
    if (key.providerId != adapter.providerId ||
        key.providerId != session.providerId ||
        key.sessionId != session.sessionId ||
        key.cwd != session.cwd ||
        session.identity.providerId != key.providerId ||
        session.identity.sessionId != key.sessionId) {
      throw ArgumentError(
        'Runtime key, adapter, and session must match exactly.',
      );
    }
    final valueKey = key.valueKey;
    var entry = _entries[valueKey];
    if (entry == null) {
      if (_entries.length >= maxRuntimes) {
        throw StateError('Protocol session pool reached its runtime limit.');
      }
      entry = _RuntimeEntry(
        identity: session.identity,
        adapter: adapter,
        runtime: _open(adapter, session, mode),
      );
      _entries[valueKey] = entry;
    } else if (entry.identity != session.identity ||
        !identical(entry.adapter, adapter)) {
      throw StateError(
        'An exact runtime key was rebound to another identity or adapter.',
      );
    }
    final acquiredEntry = entry;
    ProtocolSession runtime;
    try {
      runtime = await acquiredEntry.runtime;
    } catch (_) {
      if (identical(_entries[valueKey], acquiredEntry)) {
        _entries.remove(valueKey);
      }
      rethrow;
    }
    if (_disposed || acquiredEntry.closing) {
      throw StateError(
        'Protocol session pool closed before the view was ready.',
      );
    }
    // Register the lease before the relay starts. Every runtime event then
    // reaches a lease that holds it until that lease's first listener attaches,
    // so startup permission and initialization events survive the interval
    // between acquire and the transcript subscription.
    final lease = _ProtocolSessionLease(
      acquiredEntry,
      runtime,
      maxBufferedEvents: maxBufferedEventsPerLease,
    );
    acquiredEntry.leases.add(lease);
    acquiredEntry.startRelay(runtime);
    return lease;
  }

  Future<ProtocolSession> _open(
    AgentProtocolAdapter adapter,
    ProtocolSessionRef session,
    ProtocolOpenMode mode,
  ) async {
    final runtime = switch (mode) {
      ProtocolOpenMode.open => await adapter.openSession(session),
      ProtocolOpenMode.resume => await adapter.resumeSession(session),
    };
    try {
      if (runtime.identity != session.identity) {
        throw StateError(
          'Provider returned a different protocol session identity.',
        );
      }
      if (runtime case final ProtocolSessionReadiness readiness) {
        await readiness.ready;
      }
      return runtime;
    } catch (_) {
      await runtime.release();
      rethrow;
    }
  }

  @override
  Future<void> dispose() {
    if (_disposeFuture != null) return _disposeFuture!;
    _disposed = true;
    final entries = _entries.values.toList(growable: false);
    for (final entry in entries) {
      entry.closing = true;
    }
    return _disposeFuture = _disposeEntries(entries);
  }

  Future<void> _disposeEntries(List<_RuntimeEntry> entries) async {
    try {
      await Future.wait<void>(
        entries.map((entry) => entry.close()),
        eagerError: false,
      );
    } finally {
      _entries.clear();
    }
  }
}

class _RuntimeEntry {
  _RuntimeEntry({
    required this.identity,
    required this.adapter,
    required this.runtime,
  });

  final AgentSessionIdentity identity;
  final AgentProtocolAdapter adapter;
  final Future<ProtocolSession> runtime;
  final Set<_ProtocolSessionLease> leases = <_ProtocolSessionLease>{};
  final StreamController<ProtocolEvent> relay =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  StreamSubscription<ProtocolEvent>? _subscription;
  Future<void>? _closeFuture;
  bool closing = false;
  bool _relayStarted = false;

  void startRelay(ProtocolSession session) {
    if (_relayStarted) return;
    _relayStarted = true;
    // A provider may expose a single-subscription stream. Only the runtime
    // listens to it; each view listens independently to the broadcast relay.
    _subscription = session.events.listen(
      relay.add,
      onError: relay.addError,
      onDone: () => unawaited(relay.close()),
      cancelOnError: false,
    );
  }

  Future<void> close() => _closeFuture ??= _close();

  Future<void> _close() async {
    closing = true;
    final views = leases.toList(growable: false);
    for (final view in views) {
      await view.release();
    }
    await _subscription?.cancel();
    _subscription = null;
    if (!relay.isClosed) unawaited(relay.close());
    // A pending open still belongs to the pool. Its eventual runtime is
    // released here; disposing never calls adapter.dispose on other sessions.
    final session = await runtime;
    await session.release();
  }
}

class _ProtocolSessionLease implements ProtocolSession {
  _ProtocolSessionLease(
    this._entry,
    this._runtime, {
    required this.maxBufferedEvents,
  }) {
    _subscription = _entry.relay.stream.listen(
      _onRelayEvent,
      onError: _onRelayError,
      onDone: _onRelayDone,
      cancelOnError: false,
    );
  }

  final _RuntimeEntry _entry;
  final ProtocolSession _runtime;

  /// Startup events held until this lease's first listener attaches.
  final int maxBufferedEvents;
  final List<ProtocolEvent> _startupEvents = <ProtocolEvent>[];
  final List<Object> _startupErrors = <Object>[];
  bool _startupDone = false;
  bool _startupOverflow = false;

  /// True only after the deferred fold delivered the held startup window.
  bool _listening = false;

  /// True from the first `listen` until that deferred fold finishes, so
  /// arrivals in that interval still queue behind the held startup events.
  bool _pendingListen = false;
  StackTrace? _startupErrorsStack;
  late final StreamController<ProtocolEvent> _events =
      StreamController<ProtocolEvent>.broadcast(
        sync: true,
        onListen: _onFirstListen,
      );
  StreamSubscription<ProtocolEvent>? _subscription;
  bool _released = false;
  Future<void>? _releaseFuture;

  @override
  AgentSessionIdentity get identity => _runtime.identity;
  @override
  ProtocolCapabilities get capabilities => _runtime.capabilities;
  @override
  Stream<ProtocolEvent> get events => _events.stream;

  void _onRelayEvent(ProtocolEvent event) {
    if (_released) return;
    if (_listening) {
      _events.add(event);
      return;
    }
    if (_startupEvents.length >= maxBufferedEvents) {
      _startupOverflow = true;
      _startupEvents.clear();
      return;
    }
    _startupEvents.add(event);
  }

  void _onRelayError(Object error, StackTrace stack) {
    if (_released) return;
    if (_listening) {
      _events.addError(error, stack);
      return;
    }
    // A held overflow stays explicit and hides later error/event noise.
    if (_startupOverflow || _startupErrors.isNotEmpty) return;
    _startupErrors.add(error);
    _startupErrorsStack = stack;
  }

  void _onRelayDone() {
    if (_released) return;
    if (_listening) {
      if (!_events.isClosed) unawaited(_events.close());
      return;
    }
    _startupDone = true;
  }

  /// Flushes held typed events, error and completion in source order.
  ///
  /// A synchronous broadcast controller must not deliver data before `listen`
  /// returns, so the flush waits one microtask. A lease whose first listener
  /// arrives late sees the same held order before any live event.
  void _onFirstListen() {
    if (_released || _pendingListen || _listening) return;
    _pendingListen = true;
    scheduleMicrotask(_flushStartup);
  }

  void _flushStartup() {
    _pendingListen = false;
    if (_released) {
      _clearStartup();
      return;
    }
    _listening = true;
    if (_startupOverflow) {
      _clearStartup();
      _events.addError(
        ProtocolReplayOverflowException(maxBufferedEvents),
        StackTrace.current,
      );
      return;
    }
    final events = List<ProtocolEvent>.of(_startupEvents);
    final error = _startupErrors.isEmpty ? null : _startupErrors.first;
    final stack = _startupErrorsStack ?? StackTrace.current;
    final done = _startupDone;
    _clearStartup();
    for (final event in events) {
      if (_released || _events.isClosed) return;
      _events.add(event);
    }
    if (_released || _events.isClosed) return;
    if (error != null) {
      _events.addError(error, stack);
      return;
    }
    if (done) unawaited(_events.close());
  }

  void _clearStartup() {
    _startupEvents.clear();
    _startupErrors.clear();
    _startupErrorsStack = null;
    _startupDone = false;
    _startupOverflow = false;
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    _ensureActive();
    ProtocolHistoryPage.validateLimit(limit);
    final page = await _runtime.readRecentHistory(
      limit: limit,
      beforeCursor: beforeCursor,
    );
    // A released A view cannot deliver an old page after an A-B-A switch.
    _ensureActive();
    validateProtocolHistoryPage(page, limit: limit, beforeCursor: beforeCursor);
    return page;
  }

  @override
  Future<void> sendPrompt(String text) async {
    _ensureActive();
    _require(ProtocolCapability.sendPrompt);
    await _runtime.sendPrompt(text);
  }

  @override
  Future<void> interrupt() async {
    _ensureActive();
    _require(ProtocolCapability.interrupt);
    await _runtime.interrupt();
  }

  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {
    _ensureActive();
    _require(ProtocolCapability.respondToPermission);
    await _runtime.respond(decision);
  }

  void _ensureActive() {
    if (_released || _entry.closing) {
      throw StateError('Protocol session view lease is released.');
    }
  }

  void _require(ProtocolCapability capability) {
    if (!capabilities.supports(capability)) {
      throw ProtocolCapabilityException(capability);
    }
  }

  @override
  Future<void> release() {
    if (_releaseFuture != null) return _releaseFuture!;
    _released = true;
    _entry.leases.remove(this);
    return _releaseFuture = _release();
  }

  Future<void> _release() async {
    // Only this lease stops. The shared runtime and other leases continue.
    _clearStartup();
    _listening = false;
    _pendingListen = false;
    await _subscription?.cancel();
    _subscription = null;
    // Paused listeners cannot hold process ownership or another view hostage.
    if (!_events.isClosed) unawaited(_events.close());
  }
}

/// Bridges a bounded history snapshot to live events without a subscription
/// gap. [load] is the readiness gate. Apply its returned page, then call
/// [activate] to deliver buffered updates and continue live delivery.
class ProtocolHistoryReplay {
  ProtocolHistoryReplay({
    required ProtocolSession session,
    required this.onLiveEvent,
    required this.onError,
    this.maxBufferedEvents = 512,
  }) : _session = session {
    if (maxBufferedEvents < 1) {
      throw RangeError.value(maxBufferedEvents, 'maxBufferedEvents');
    }
  }

  final ProtocolSession _session;
  final void Function(ProtocolEvent event) onLiveEvent;
  final void Function(Object error, StackTrace stack) onError;
  final int maxBufferedEvents;
  final List<ProtocolEvent> _buffer = <ProtocolEvent>[];
  final Completer<void> _failed = Completer<void>();
  StreamSubscription<ProtocolEvent>? _subscription;
  Object? _failure;
  StackTrace? _failureStack;
  Object? _historyError;
  bool _historyUnavailable = false;
  int _generation = 0;
  bool _loadStarted = false;
  bool _historyReady = false;
  bool _active = false;
  bool _draining = false;
  bool _disposed = false;

  bool get historyUnavailable => _historyUnavailable;
  Object? get historyError => _historyError;

  Future<ProtocolHistoryPage> load({
    int limit = 80,
    String? beforeCursor,
    bool allowHistoryUnavailable = false,
  }) async {
    _ensureUsable();
    if (_loadStarted) throw StateError('Protocol replay can load only once.');
    ProtocolHistoryPage.validateLimit(limit);
    _loadStarted = true;
    final generation = ++_generation;
    // Subscribe first, including providers that emit while history is read.
    _subscription = _session.events.listen(
      (event) {
        if (!_disposed && generation == _generation) _receive(event);
      },
      onError: (Object error, StackTrace stack) {
        if (!_disposed && generation == _generation) _fail(error, stack);
      },
    );
    try {
      final history = Future<ProtocolHistoryPage>.sync(
        () => _session.readRecentHistory(
          limit: limit,
          beforeCursor: beforeCursor,
        ),
      );
      final page = await Future.any<ProtocolHistoryPage>(
        <Future<ProtocolHistoryPage>>[
          history,
          _failed.future.then<ProtocolHistoryPage>((_) => _throwFailure()),
        ],
      );
      _ensureUsable();
      if (generation != _generation)
        throw StateError('Protocol replay is stale.');
      validateProtocolHistoryPage(
        page,
        limit: limit,
        beforeCursor: beforeCursor,
      );
      final merged = _mergeReplay(page.events, _buffer, limit);
      _historyReady = true;
      return ProtocolHistoryPage(
        events: List<ProtocolEvent>.unmodifiable(merged),
        beforeCursor: page.beforeCursor,
        hasEarlier: page.hasEarlier,
      );
    } catch (error) {
      if (allowHistoryUnavailable && error is UnsupportedError) {
        _ensureUsable();
        if (generation != _generation)
          throw StateError('Protocol replay is stale.');
        // Some documented providers can resume and stream new events without
        // exposing a recent-history page. Keep the live subscription active;
        // never substitute a file transcript for this missing capability.
        _historyUnavailable = true;
        _historyError = error;
        _historyReady = true;
        return const ProtocolHistoryPage(events: <ProtocolEvent>[]);
      }
      await _subscription?.cancel();
      _subscription = null;
      _buffer.clear();
      rethrow;
    }
  }

  /// Call only after applying the page returned by [load]. Buffered live
  /// updates then win over the older history, including overlapping IDs.
  void activate() {
    _ensureUsable();
    if (!_historyReady) throw StateError('Protocol history is not ready.');
    if (_active) return;
    _active = true;
    _draining = true;
    try {
      while (_buffer.isNotEmpty && !_disposed && _failure == null) {
        final batch = List<ProtocolEvent>.of(_buffer);
        _buffer.clear();
        for (final event in batch) {
          if (_disposed || _failure != null) break;
          try {
            onLiveEvent(event);
          } catch (error, stack) {
            _fail(error, stack);
          }
        }
      }
    } finally {
      _draining = false;
    }
  }

  void _receive(ProtocolEvent event) {
    if (_failure != null) return;
    if (_active && !_draining) {
      try {
        onLiveEvent(event);
      } catch (error, stack) {
        _fail(error, stack);
      }
      return;
    }
    if (_buffer.length >= maxBufferedEvents) {
      _fail(
        ProtocolReplayOverflowException(maxBufferedEvents),
        StackTrace.current,
      );
      return;
    }
    _buffer.add(event);
  }

  void _fail(Object error, StackTrace stack) {
    if (_failure != null) return;
    _failure = error;
    _failureStack = stack;
    if (!_failed.isCompleted) _failed.complete();
    if (_historyReady || _active) onError(error, stack);
    unawaited(_subscription?.cancel());
  }

  Never _throwFailure() => Error.throwWithStackTrace(
    _failure ?? StateError('Protocol replay is disposed.'),
    _failureStack ?? StackTrace.current,
  );

  void _ensureUsable() {
    if (_disposed) throw StateError('Protocol replay is disposed.');
    if (_failure != null) _throwFailure();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    ++_generation;
    if (!_failed.isCompleted) _failed.complete();
    _buffer.clear();
    await _subscription?.cancel();
    _subscription = null;
  }
}

List<ProtocolEvent> _mergeReplay(
  List<ProtocolEvent> history,
  List<ProtocolEvent> live,
  int limit,
) {
  final result = List<ProtocolEvent>.of(history);
  final indexes = <String, int>{
    for (var index = 0; index < result.length; index++)
      result[index].conversationEvent.id: index,
  };
  for (final event in live) {
    final id = event.conversationEvent.id;
    final index = indexes[id];
    if (index != null) {
      result[index] = event;
    } else if (result.length < limit) {
      indexes[id] = result.length;
      result.add(event);
    }
    // Every buffered event is also delivered by activate(), so exceeding the
    // returned page capacity never silently drops a live event.
  }
  return result;
}

void validateProtocolHistoryPage(
  ProtocolHistoryPage page, {
  required int limit,
  String? beforeCursor,
}) {
  ProtocolHistoryPage.validateLimit(limit);
  if (page.events.length > limit) {
    throw ProtocolHistoryLimitException(limit, page.events.length);
  }
  final ids = <String>{};
  for (final event in page.events) {
    if (!ids.add(event.conversationEvent.id)) {
      throw const FormatException(
        'Protocol history contains duplicate event IDs.',
      );
    }
  }
  if (page.hasEarlier &&
      (page.beforeCursor == null || page.beforeCursor == beforeCursor)) {
    throw const FormatException('Protocol history cursor did not advance.');
  }
}

class ProtocolHistoryLimitException implements Exception {
  const ProtocolHistoryLimitException(this.limit, this.actual);

  final int limit;
  final int actual;

  @override
  String toString() =>
      'Protocol returned $actual events for a $limit-event page.';
}

/// Retained compatibility helper. Provider cursors remain provider-owned and
/// must bind the exact identity; this wrapper never resolves a file or session.
class ProtocolOffsetCursor {
  const ProtocolOffsetCursor({required this.offset, this.sourceToken});

  final int offset;
  final String? sourceToken;

  String encode() => jsonEncode(<String, Object?>{
    'offset': offset,
    if (sourceToken != null) 'sourceToken': sourceToken,
  });

  static ProtocolOffsetCursor decode(String value) {
    final decoded = jsonDecode(value);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Protocol cursor must be a JSON object.');
    }
    final offset = decoded['offset'];
    final token = decoded['sourceToken'];
    if (offset is! int || offset < 0 || (token != null && token is! String)) {
      throw const FormatException('Protocol cursor fields are invalid.');
    }
    return ProtocolOffsetCursor(offset: offset, sourceToken: token as String?);
  }
}

void validateProtocolSessionIdentity({
  required AgentSessionIdentity expected,
  required ProtocolSession session,
}) {
  if (session.identity != expected) {
    throw StateError(
      'Provider returned a different protocol session identity.',
    );
  }
}
