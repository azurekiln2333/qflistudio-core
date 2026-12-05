import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

/// Focused regression for the lease first-subscription boundary.
///
/// Callers acquire a lease and resume history before the transcript subscribes.
/// A provider may emit a startup permission or initialization event inside that
/// interval. These tests prove each lease holds its own typed startup events,
/// errors and completion in source order until its first listener, that the
/// buffer is bounded and explicit on overflow, and that releasing one lease
/// never stops the shared runtime or another lease.
void main() {
  group('lease startup buffering', () {
    test('startup permission survives until the first listener', () async {
      final runtime = _RecordingSession(_identity('session'));
      final adapter = _FakeAdapter(() async => runtime);
      final pool = SharedProtocolSessionPool();
      final lease = await _acquire(pool, adapter);

      // Emitted after acquire and before subscribe, as history replay does.
      runtime.emit(_permission('startup-permission'));
      runtime.emit(_event('init', 'initialized'));

      final received = <ProtocolEvent>[];
      final subscription = lease.events.listen(received.add);
      await _tick();

      expect(received.map((event) => event.conversationEvent.id), <String>[
        'perm-startup-permission',
        'init',
      ]);
      expect(received.first.permissionRequest?.requestId, 'startup-permission');
      expect(received.first.permissionRequest?.decisions, <String>[
        'allow',
        'deny',
      ]);
      expect(
        received.every((event) => event.hasMatchingTranscriptProjection),
        isTrue,
      );
      // Live events after the flush keep source order.
      runtime.emit(_event('live', 'later'));
      expect(received.last.conversationEvent.id, 'live');

      await subscription.cancel();
      await lease.release();
      await pool.dispose();
    });

    test(
      'delayed first listener replays held order before live events',
      () async {
        final runtime = _RecordingSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final lease = await _acquire(pool, adapter);

        runtime.emit(_event('a', 'first'));
        runtime.emit(_event('b', 'second'));
        final pending = Completer<void>();
        // Hold the first listener deliberately; nothing must reach it early.
        final received = <ProtocolEvent>[];
        final subscription = lease.events.listen((event) {
          received.add(event);
          if (!pending.isCompleted) pending.complete();
        });
        expect(received, isEmpty);
        runtime.emit(_event('c', 'third'));
        await pending.future.timeout(const Duration(seconds: 5));
        await _tick();

        expect(received.map((event) => event.conversationEvent.id), <String>[
          'a',
          'b',
          'c',
        ]);

        await subscription.cancel();
        await lease.release();
        await pool.dispose();
      },
    );

    test('independent leases each buffer their own startup window', () async {
      final runtime = _RecordingSession(_identity('session'));
      final adapter = _FakeAdapter(() async => runtime);
      final pool = SharedProtocolSessionPool();
      final first = await _acquire(pool, adapter);
      // Each lease buffers only events emitted after its acquisition.
      final second = await _acquire(pool, adapter);
      runtime.emit(_event('boot', 'shared startup'));

      final firstEvents = <ProtocolEvent>[];
      final firstStartup = Completer<void>();
      final firstSubscription = first.events.listen((event) {
        firstEvents.add(event);
        if (!firstStartup.isCompleted) firstStartup.complete();
      });
      await firstStartup.future.timeout(const Duration(seconds: 5));
      runtime.emit(_event('drained', 'after first listener'));

      // The second lease subscribes later and must still see both events.
      final secondEvents = <ProtocolEvent>[];
      final secondStartup = Completer<void>();
      final secondSubscription = second.events.listen((event) {
        secondEvents.add(event);
        if (secondEvents.length == 2 && !secondStartup.isCompleted) {
          secondStartup.complete();
        }
      });
      await secondStartup.future.timeout(const Duration(seconds: 5));

      expect(firstEvents.map((event) => event.conversationEvent.id), <String>[
        'boot',
        'drained',
      ]);
      expect(secondEvents.map((event) => event.conversationEvent.id), <String>[
        'boot',
        'drained',
      ]);
      expect(identical(first, second), isFalse);

      await firstSubscription.cancel();
      await secondSubscription.cancel();
      await first.release();
      await second.release();
      await pool.dispose();
      expect(runtime.releaseCalls, 1);
    });

    test(
      'releasing this lease before its first listen clears its window',
      () async {
        final runtime = _RecordingSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final lease = await _acquire(pool, adapter);
        runtime.emit(_permission('dropped'));

        await lease.release();
        // The shared runtime and its lease chain are untouched.
        expect(runtime.releaseCalls, 0);
        expect(pool.runtimeCount, 1);
        expect(pool.activeLeaseCount, 0);

        final reopened = await _acquire(pool, adapter);
        runtime.emit(_permission('next'));
        final received = <ProtocolEvent>[];
        final subscription = reopened.events.listen(received.add);
        await _tick();
        expect(
          received.map((event) => event.permissionRequest?.requestId),
          <String>['next'],
        );

        await subscription.cancel();
        await reopened.release();
        await pool.dispose();
      },
    );

    test(
      'startup error reaches the first listener as the same error',
      () async {
        final runtime = _RecordingSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final lease = await _acquire(pool, adapter);

        final failure = StateError('startup failed');
        runtime.fail(failure);

        final received = <ProtocolEvent>[];
        final errors = <Object>[];
        final subscription = lease.events.listen(
          received.add,
          onError: errors.add,
        );
        await _tick();

        expect(received, isEmpty);
        expect(errors.single, same(failure));

        await subscription.cancel();
        await lease.release();
        await pool.dispose();
      },
    );

    test(
      'startup completion reaches the first listener after held events',
      () async {
        final runtime = _RecordingSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final lease = await _acquire(pool, adapter);

        runtime.emit(_event('last', 'final event'));
        await runtime.closeEvents();

        final received = <ProtocolEvent>[];
        var done = false;
        final subscription = lease.events.listen(
          received.add,
          onDone: () => done = true,
        );
        await _tick();

        expect(received.map((event) => event.conversationEvent.id), <String>[
          'last',
        ]);
        expect(done, isTrue);

        await subscription.cancel();
        await lease.release();
        await pool.dispose();
      },
    );

    test('overflow is explicit instead of dropping a startup event', () async {
      final runtime = _RecordingSession(_identity('session'));
      final adapter = _FakeAdapter(() async => runtime);
      final pool = SharedProtocolSessionPool(maxBufferedEventsPerLease: 2);
      final lease = await _acquire(pool, adapter);

      runtime.emit(_event('one', 'one'));
      runtime.emit(_event('two', 'two'));
      runtime.emit(_event('three', 'over budget'));

      final received = <ProtocolEvent>[];
      final errors = <Object>[];
      final subscription = lease.events.listen(
        received.add,
        onError: errors.add,
      );
      await _tick();

      expect(received, isEmpty);
      expect(errors.single, isA<ProtocolReplayOverflowException>());
      expect(
        (errors.single as ProtocolReplayOverflowException).maxBufferedEvents,
        2,
      );

      await subscription.cancel();
      await lease.release();
      await pool.dispose();
    });
  });
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

AgentSessionIdentity _identity(String id) =>
    AgentSessionIdentity(hostId: 'local', providerId: 'fixture', sessionId: id);

ProtocolEvent _event(String id, String text) {
  final rich = AgentConversationEvent(
    id: id,
    kind: AgentEventKind.assistant,
    text: text,
    at: DateTime.utc(2026, 12, 2),
  );
  return ProtocolEvent(
    conversationEvent: rich,
    transcriptEvent: TranscriptEvent(
      id: rich.id,
      role: TranscriptRole.assistant,
      text: text,
      at: rich.at,
      conversationEvent: rich,
    ),
  );
}

ProtocolEvent _permission(String requestId) {
  final rich = AgentConversationEvent(
    id: 'perm-$requestId',
    kind: AgentEventKind.approval,
    text: 'permission',
    at: DateTime.utc(2026, 12, 2),
  );
  final request = ProtocolPermissionRequest(
    requestId: requestId,
    kind: 'can_use_tool',
    displaySummary: 'Allow the tool call?',
    decisions: <String>['allow', 'deny'],
  );
  return ProtocolEvent(
    conversationEvent: rich,
    transcriptEvent: TranscriptEvent(
      id: rich.id,
      role: TranscriptRole.assistant,
      text: 'permission',
      at: rich.at,
      requestId: requestId,
      options: request.decisions,
      conversationEvent: rich,
    ),
    permissionRequest: request,
  );
}

Future<ProtocolSession> _acquire(
  SharedProtocolSessionPool pool,
  AgentProtocolAdapter adapter, {
  String sessionId = 'session',
}) => pool.acquire(
  key: ProtocolSessionKey(
    providerId: 'fixture',
    executable: '/resolved/tool',
    arguments: const <String>['rpc'],
    cwd: '/project',
    sessionId: sessionId,
  ),
  adapter: adapter,
  session: ProtocolSessionRef(
    providerId: 'fixture',
    sessionId: sessionId,
    cwd: '/project',
    title: sessionId,
    identity: _identity(sessionId),
  ),
  mode: ProtocolOpenMode.resume,
);

class _FakeAdapter implements AgentProtocolAdapter {
  _FakeAdapter(this.openRuntime);
  final Future<ProtocolSession> Function() openRuntime;
  @override
  String get providerId => 'fixture';
  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: <ProtocolCapability>{ProtocolCapability.resumeSession},
  );
  @override
  Future<ProtocolCapabilities> initialize() async => capabilities;
  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) async => const ProtocolSessionPage(sessions: <ProtocolSessionRef>[]);
  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      openRuntime();
  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      openRuntime();
  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) => openRuntime();
  @override
  Future<void> dispose() async {}
}

class _RecordingSession implements ProtocolSession {
  _RecordingSession(this.identity);

  @override
  final AgentSessionIdentity identity;
  final StreamController<ProtocolEvent> controller =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  int releaseCalls = 0;

  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.sendPrompt,
      ProtocolCapability.interrupt,
      ProtocolCapability.respondToPermission,
    },
  );
  @override
  Stream<ProtocolEvent> get events => controller.stream;

  void emit(ProtocolEvent event) => controller.add(event);
  void fail(Object error) => controller.addError(error, StackTrace.current);
  Future<void> closeEvents() async {
    if (!controller.isClosed) await controller.close();
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async => const ProtocolHistoryPage(events: <ProtocolEvent>[]);

  @override
  Future<void> sendPrompt(String text) async {}
  @override
  Future<void> interrupt() async {}
  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {}
  @override
  Future<void> release() async {
    releaseCalls++;
    await closeEvents();
  }
}
