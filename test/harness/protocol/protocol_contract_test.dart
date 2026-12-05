import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/protocol/adapter_registry.dart';
import 'package:qfli_studio_core/harness/protocol/agent_protocol.dart'
    as legacy_agent_protocol;
import 'package:qfli_studio_core/harness/protocol/protocol_registry.dart'
    as legacy_protocol_registry;
import 'package:qfli_studio_core/harness/protocol/protocol_session.dart'
    as legacy_protocol_session;
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_transport.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';
import 'package:qfli_studio_core/services/process_supervisor.dart';

void main() {
  test(
    'compatibility shims export the canonical adapter, session, and registry types',
    () {
      final adapters = <legacy_agent_protocol.AgentProtocolAdapter>[];
      final sessions = <legacy_protocol_session.ProtocolSession>[];
      final registries = <legacy_protocol_registry.AgentProtocolRegistry>[];
      expect(adapters, isEmpty);
      expect(sessions, isEmpty);
      expect(registries, isEmpty);
    },
  );

  group('typed request identities', () {
    test('numeric 1 and string 1 round-trip without wire ID exposure', () {
      final ids = InMemoryRpcRequestIdMap();
      final numberKey = ids.register(const RpcRequestId.number(1));
      final stringKey = ids.register(const RpcRequestId.string('1'));
      expect(numberKey, isNot(stringKey));
      expect(numberKey, isNot('1'));
      expect(ids.resolve(numberKey).toJsonValue(), isA<num>());
      expect(ids.resolve(numberKey).toJsonValue(), 1);
      expect(ids.resolve(stringKey).toJsonValue(), isA<String>());
      expect(ids.resolve(stringKey).toJsonValue(), '1');
      expect(ids.resolve(numberKey).correlationKey, '["number",1]');
      expect(ids.resolve(stringKey).correlationKey, '["string","1"]');
    });

    test(
      'clear invalidates a generation and re-registration gets a new UI key',
      () {
        final ids = InMemoryRpcRequestIdMap(maxOutstanding: 2);
        final first = ids.register(const RpcRequestId.number(1));
        ids.clear();
        expect(() => ids.resolve(first), throwsStateError);
        final second = ids.register(const RpcRequestId.number(1));
        final otherGeneration = InMemoryRpcRequestIdMap();
        final third = otherGeneration.register(const RpcRequestId.number(1));
        expect(<String>{first, second, third}, hasLength(3));
        expect(
          () => ids.register(const RpcRequestId.number(1)),
          throwsStateError,
        );
        expect(
          () => ids.register(RpcRequestId.number(double.nan)),
          throwsArgumentError,
        );
      },
    );

    test('cross-session and unadvertised decisions send no response', () async {
      final ids = InMemoryRpcRequestIdMap();
      final gate = ProtocolRequestDecisionGate(requestIds: ids);
      final session = _identity('session');
      final numberKey = gate.register(
        wireId: const RpcRequestId.number(1),
        session: session,
        advertisedDecisions: const <String>['acceptForSession', 'decline'],
      );
      final stringKey = gate.register(
        wireId: const RpcRequestId.string('1'),
        session: session,
        advertisedDecisions: const <String>['accept', 'decline'],
      );
      final sent = <Map<String, Object?>>[];
      void reply(String key, AgentSessionIdentity active, String choice) {
        final id = gate.consume(
          uiRequestId: key,
          activeSession: active,
          decision: choice,
        );
        if (id != null) {
          sent.add(<String, Object?>{
            'id': id.toJsonValue(),
            'result': <String, String>{'decision': choice},
          });
        }
      }

      reply(numberKey, _identity('other'), 'acceptForSession');
      reply(numberKey, session, 'allow');
      reply('unknown', session, 'accept');
      expect(sent, isEmpty);
      reply(numberKey, session, 'acceptForSession');
      reply(stringKey, session, 'accept');
      reply(numberKey, session, 'acceptForSession');
      expect(sent, <Map<String, Object?>>[
        <String, Object?>{
          'id': 1,
          'result': <String, String>{'decision': 'acceptForSession'},
        },
        <String, Object?>{
          'id': '1',
          'result': <String, String>{'decision': 'accept'},
        },
      ]);
      expect(ids.length, 0);
    });

    test('transport map invalidation makes retained gate entries stale', () {
      final ids = InMemoryRpcRequestIdMap();
      final gate = ProtocolRequestDecisionGate(requestIds: ids);
      final key = gate.register(
        wireId: const RpcRequestId.string('request'),
        session: _identity('session'),
        advertisedDecisions: const <String>['deny'],
      );
      ids.clear();
      expect(
        gate.consume(
          uiRequestId: key,
          activeSession: _identity('session'),
          decision: 'deny',
        ),
        isNull,
      );
    });
  });

  group('rich projections', () {
    test('retains source facts and matching approval/question identities', () {
      final permission = ProtocolPermissionRequest(
        requestId: 'local-approval',
        kind: 'command',
        displaySummary: 'Inspect changes',
        decisions: const <String>['accept', 'decline'],
      );
      final conversation = AgentConversationEvent(
        id: 'source-id',
        kind: AgentEventKind.approval,
        text: 'Inspect changes',
        at: DateTime.utc(2026, 12, 2),
        status: AgentEventStatus.running,
        durationMs: 42,
        toolCallId: 'tool-id',
        toolName: 'apply_patch',
        plan: const <AgentPlanStep>[
          AgentPlanStep(
            text: 'Apply changes',
            status: AgentEventStatus.running,
          ),
        ],
        files: const <AgentFileChange>[
          AgentFileChange(
            path: 'lib/a.dart',
            additions: 3,
            deletions: 1,
            diff: '+a\n-b',
          ),
          AgentFileChange(path: 'lib/unknown.dart'),
        ],
      );
      final transcript = TranscriptEvent(
        id: conversation.id,
        role: TranscriptRole.tool,
        text: conversation.text,
        at: conversation.at,
        requestId: permission.requestId,
        options: permission.decisions,
        conversationEvent: conversation,
      );
      final event = ProtocolEvent(
        conversationEvent: conversation,
        transcriptEvent: transcript,
        command: 'git diff --stat',
        permissionRequest: permission,
      );
      expect(event.hasMatchingTranscriptProjection, isTrue);
      expect(transcript.conversationEvent, same(conversation));
      expect(event.conversationEvent.files.first.additions, 3);
      expect(event.conversationEvent.files.first.deletions, 1);
      expect(event.conversationEvent.files.first.diff, '+a\n-b');
      expect(event.conversationEvent.files.last.additions, isNull);
      expect(
        event.conversationEvent.plan.single.status,
        AgentEventStatus.running,
      );
      expect(event.command, 'git diff --stat');
      expect(() => permission.decisions.add('new'), throwsUnsupportedError);

      final question = ProtocolQuestionRequest(
        requestId: 'local-question',
        prompt: 'Which target?',
        options: const <String>['desktop', 'mobile'],
      );
      final questionEvent = _event(
        'question',
        question.prompt,
      ).conversationEvent;
      final questionProjection = ProtocolEvent(
        conversationEvent: questionEvent,
        questionRequest: question,
        transcriptEvent: TranscriptEvent(
          id: questionEvent.id,
          role: TranscriptRole.system,
          text: question.prompt,
          at: questionEvent.at,
          requestId: question.requestId,
          options: question.options,
          conversationEvent: questionEvent,
        ),
      );
      expect(questionProjection.transcriptEvent!.requestId, question.requestId);
      expect(questionProjection.transcriptEvent!.options, question.options);
    });

    test(
      'rejects mismatched projections and raw extension-preserving maps',
      () {
        final rich = _event('rich', 'hello').conversationEvent;
        expect(
          () => ProtocolEvent(
            conversationEvent: rich,
            transcriptEvent: const TranscriptEvent(
              id: 'other',
              role: TranscriptRole.assistant,
              text: 'hello',
            ),
          ),
          throwsArgumentError,
        );
        expect(
          () => ProtocolEvent(
            conversationEvent: const AgentConversationEvent(
              id: 'private',
              kind: AgentEventKind.assistant,
              extra: <String, Object?>{'encrypted_content': 'private-marker'},
            ),
          ),
          throwsArgumentError,
        );
        expect(
          () => ProtocolEvent(
            conversationEvent: const AgentConversationEvent(
              id: 'file-private',
              kind: AgentEventKind.fileChange,
              files: <AgentFileChange>[
                AgentFileChange(
                  path: 'a',
                  extra: <String, Object?>{'private': 'marker'},
                ),
              ],
            ),
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('history readiness and replay', () {
    test(
      'subscribes before history, preserves source order and live wins',
      () async {
        final pending = Completer<ProtocolHistoryPage>();
        final session = _FakeSession(
          _identity('session'),
          historyCompleter: pending,
        );
        final delivered = <ProtocolEvent>[];
        final replay = ProtocolHistoryReplay(
          session: session,
          onLiveEvent: delivered.add,
          onError: (error, stack) => fail('Unexpected replay failure: $error'),
        );
        final reading = replay.load();
        session.emit(_event('first', 'live revision'));
        session.emit(_event('third', 'new live'));
        pending.complete(
          ProtocolHistoryPage(
            events: <ProtocolEvent>[
              _event('first', 'old history', at: DateTime.utc(2026, 12, 3)),
              _event('second', 'second', at: DateTime.utc(2026, 12, 1)),
            ],
            beforeCursor: 'exclusive-before-first',
            hasEarlier: true,
          ),
        );
        final page = await reading;
        expect(page.events.map((event) => event.conversationEvent.id), [
          'first',
          'second',
          'third',
        ]);
        expect(page.events.first.conversationEvent.text, 'live revision');
        expect(delivered, isEmpty); // The host has not applied its page yet.
        session.emit(_event('fourth', 'between page and activation'));
        replay.activate();
        expect(delivered.map((event) => event.conversationEvent.id), [
          'first',
          'third',
          'fourth',
        ]);
        session.emit(_event('fifth', 'after activation'));
        expect(delivered.last.conversationEvent.id, 'fifth');
        await replay.dispose();
        await session.closeEvents();
      },
    );

    test(
      'full page stays bounded and every concurrent live event is delivered',
      () async {
        final pending = Completer<ProtocolHistoryPage>();
        final session = _FakeSession(
          _identity('session'),
          historyCompleter: pending,
        );
        final live = <ProtocolEvent>[];
        final replay = ProtocolHistoryReplay(
          session: session,
          onLiveEvent: live.add,
          onError: (_, _) {},
        );
        final reading = replay.load(limit: 1);
        session.emit(_event('new', 'live'));
        pending.complete(
          ProtocolHistoryPage(
            events: <ProtocolEvent>[_event('old', 'history')],
          ),
        );
        final page = await reading;
        expect(page.events, hasLength(1));
        expect(page.events.single.conversationEvent.id, 'old');
        replay.activate();
        expect(live.single.conversationEvent.id, 'new');
        await replay.dispose();
        await session.closeEvents();
      },
    );

    test(
      'activation callback failures reach onError and stop replay delivery',
      () async {
        final pending = Completer<ProtocolHistoryPage>();
        final session = _FakeSession(
          _identity('session'),
          historyCompleter: pending,
        );
        final delivered = <String>[];
        final failures = <Object>[];
        final replay = ProtocolHistoryReplay(
          session: session,
          onLiveEvent: (event) {
            delivered.add(event.conversationEvent.id);
            throw StateError('view callback failed');
          },
          onError: (error, stack) => failures.add(error),
        );
        final reading = replay.load();
        session.emit(_event('buffered', 'during history'));
        pending.complete(const ProtocolHistoryPage(events: <ProtocolEvent>[]));
        await reading;

        replay.activate();
        session.emit(_event('after-failure', 'ignored'));
        expect(delivered, <String>['buffered']);
        expect(failures, hasLength(1));
        expect(failures.single, isA<StateError>());
        await replay.dispose();
        await session.closeEvents();
      },
    );

    test(
      'overflow is explicit and disposal invalidates pending history',
      () async {
        final session = _FakeSession(
          _identity('session'),
          historyCompleter: Completer<ProtocolHistoryPage>(),
        );
        final replay = ProtocolHistoryReplay(
          session: session,
          maxBufferedEvents: 1,
          onLiveEvent: (_) {},
          onError: (_, _) {},
        );
        final reading = replay.load();
        final assertion = expectLater(
          reading,
          throwsA(isA<ProtocolReplayOverflowException>()),
        );
        session.emit(_event('one', 'one'));
        session.emit(_event('two', 'two'));
        await assertion;
        await replay.dispose();
        await session.closeEvents();

        final pending = Completer<ProtocolHistoryPage>();
        final other = _FakeSession(
          _identity('other'),
          historyCompleter: pending,
        );
        final stale = ProtocolHistoryReplay(
          session: other,
          onLiveEvent: (_) {},
          onError: (_, _) {},
        );
        final staleRead = stale.load();
        final staleAssertion = expectLater(staleRead, throwsStateError);
        await stale.dispose();
        pending.complete(const ProtocolHistoryPage(events: <ProtocolEvent>[]));
        await staleAssertion;
        await other.closeEvents();
      },
    );

    test('unsupported history degrades only when explicitly allowed', () async {
      for (final allowUnavailable in <bool>[false, true]) {
        final pending = Completer<ProtocolHistoryPage>();
        final session = _FakeSession(
          _identity('session'),
          historyCompleter: pending,
        );
        final delivered = <ProtocolEvent>[];
        final failures = <Object>[];
        final replay = ProtocolHistoryReplay(
          session: session,
          onLiveEvent: delivered.add,
          onError: (error, stack) => failures.add(error),
        );
        final unavailable = UnsupportedError('Recent history is unavailable.');
        final reading = replay.load(allowHistoryUnavailable: allowUnavailable);
        final rejection = allowUnavailable
            ? null
            : expectLater(reading, throwsA(same(unavailable)));
        session.emit(_event('buffered', 'during history'));
        pending.completeError(unavailable);

        if (allowUnavailable) {
          final page = await reading;
          expect(page.events, isEmpty);
          expect(page.beforeCursor, isNull);
          expect(page.hasEarlier, isFalse);
          expect(replay.historyUnavailable, isTrue);
          expect(replay.historyError, same(unavailable));
          expect(delivered, isEmpty);
          replay.activate();
          session.emit(_event('live', 'after activation'));
          expect(delivered.map((event) => event.conversationEvent.id), <String>[
            'buffered',
            'live',
          ]);
        } else {
          await rejection!;
          expect(replay.historyUnavailable, isFalse);
          expect(replay.historyError, isNull);
          expect(replay.activate, throwsStateError);
          session.emit(_event('ignored', 'after rejection'));
          expect(delivered, isEmpty);
        }
        expect(failures, isEmpty);
        await replay.dispose();
        await session.closeEvents();
      }
    });

    for (final disposed in <bool>[true, false]) {
      test(
        'late unsupported history cannot revive ${disposed ? 'disposed' : 'failed'} replay',
        () async {
          final session = _SettlingHistoryFakeSession(_identity('session'));
          final delivered = <ProtocolEvent>[];
          final failures = <Object>[];
          final replay = ProtocolHistoryReplay(
            session: session,
            onLiveEvent: delivered.add,
            onError: (error, stack) => failures.add(error),
          );
          final streamFailure = UnsupportedError('The live stream failed.');
          Future<void>? disposing;
          session.beforeHistorySettles = () {
            if (disposed) {
              disposing = replay.dispose();
            } else {
              session.controller.addError(streamFailure);
            }
          };
          final reading = replay.load(allowHistoryUnavailable: true);
          final rejection = disposed
              ? throwsStateError
              : throwsA(same(streamFailure));
          final assertion = expectLater(reading, rejection);
          session.emit(_event('buffered', 'must not be activated'));
          session.pendingHistory.completeError(
            UnsupportedError('Recent history became unavailable.'),
          );
          await assertion;
          if (disposed) await disposing!;

          expect(replay.historyUnavailable, isFalse);
          expect(replay.historyError, isNull);
          expect(replay.activate, rejection);
          session.emit(_event('ignored', 'after invalidation'));
          expect(delivered, isEmpty);
          expect(failures, isEmpty);
          await replay.dispose();
          await session.closeEvents();
        },
      );
    }

    test(
      'rejects invalid limits, repeated exclusive cursors and duplicate IDs',
      () {
        expect(() => ProtocolHistoryPage.validateLimit(0), throwsRangeError);
        expect(() => ProtocolHistoryPage.validateLimit(201), throwsRangeError);
        ProtocolHistoryPage.validateLimit(1);
        ProtocolHistoryPage.validateLimit(200);
        expect(
          () => validateProtocolHistoryPage(
            const ProtocolHistoryPage(
              events: <ProtocolEvent>[],
              beforeCursor: 'same',
              hasEarlier: true,
            ),
            limit: 80,
            beforeCursor: 'same',
          ),
          throwsFormatException,
        );
        expect(
          () => validateProtocolHistoryPage(
            ProtocolHistoryPage(
              events: <ProtocolEvent>[
                _event('same', 'one'),
                _event('same', 'two'),
              ],
            ),
            limit: 80,
          ),
          throwsFormatException,
        );
      },
    );
  });

  group('independent session view leases', () {
    test(
      'concurrent acquire shares one runtime and last detach never stops it',
      () async {
        final pending = Completer<ProtocolSession>();
        final runtime = _FakeSession(_identity('session'));
        final adapter = _FakeAdapter(() => pending.future);
        final pool = SharedProtocolSessionPool();
        final firstFuture = _acquire(pool, adapter);
        final secondFuture = _acquire(pool, adapter);
        pending.complete(runtime);
        final first = await firstFuture;
        final second = await secondFuture;
        expect(adapter.resumeCalls, 1);
        expect(identical(first, second), isFalse);
        final firstEvents = <ProtocolEvent>[];
        final secondEvents = <ProtocolEvent>[];
        final firstDelivered = Completer<void>();
        final secondDelivered = Completer<void>();
        final firstSubscription = first.events.listen((event) {
          firstEvents.add(event);
          if (!firstDelivered.isCompleted) firstDelivered.complete();
        });
        final secondSubscription = second.events.listen((event) {
          secondEvents.add(event);
          if (!secondDelivered.isCompleted) secondDelivered.complete();
        });
        runtime.emit(_event('one', 'first'));
        // Releasing a lease before its startup flush intentionally drops it.
        await Future.wait<void>([
          firstDelivered.future,
          secondDelivered.future,
        ]).timeout(const Duration(seconds: 5));
        await first.release();
        runtime.emit(_event('two', 'second'));
        expect(firstEvents, hasLength(1));
        expect(secondEvents, hasLength(2));
        await expectLater(first.sendPrompt('stale'), throwsStateError);
        await second.sendPrompt('active');
        expect(runtime.prompts, ['active']);
        await second.release();
        expect(runtime.releaseCalls, 0);
        expect(pool.runtimeCount, 1);
        expect(pool.activeLeaseCount, 0);
        final reopened = await _acquire(
          pool,
          adapter,
          mode: ProtocolOpenMode.open,
        );
        expect(
          adapter.openCalls,
          0,
        ); // Already-owned exact runtime, not a replacement.
        await reopened.release();
        await pool.dispose();
        await pool.dispose();
        expect(runtime.releaseCalls, 1);
        expect(adapter.disposeCalls, 0);
        await firstSubscription.cancel();
        await secondSubscription.cancel();
      },
    );

    test(
      'launch arguments and cwd participate in the exact sharing key',
      () async {
        final runtimes = <_FakeSession>[];
        final adapter = _FakeAdapter(() async {
          final runtime = _FakeSession(_identity('session'));
          runtimes.add(runtime);
          return runtime;
        });
        final pool = SharedProtocolSessionPool();
        final first = await _acquire(pool, adapter);
        final second = await _acquire(
          pool,
          adapter,
          arguments: const <String>['other-rpc'],
        );
        final third = await _acquire(pool, adapter, cwd: '/other');
        expect(pool.runtimeCount, 3);
        expect(adapter.resumeCalls, 3);
        await first.release();
        await second.release();
        await third.release();
        await pool.dispose();
        expect(runtimes.map((runtime) => runtime.releaseCalls), [1, 1, 1]);
      },
    );

    test(
      'released view cannot deliver an old A response after A-B-A reopen',
      () async {
        final history = Completer<ProtocolHistoryPage>();
        final runtime = _FakeSession(
          _identity('session'),
          historyCompleter: history,
        );
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final oldA = await _acquire(pool, adapter);
        final reading = oldA.readRecentHistory();
        final staleAssertion = expectLater(reading, throwsStateError);
        await oldA.release();
        final newA = await _acquire(pool, adapter);
        history.complete(
          ProtocolHistoryPage(
            events: <ProtocolEvent>[_event('event', 'history')],
          ),
        );
        await staleAssertion;
        final currentPage = await newA.readRecentHistory();
        expect(currentPage.events.single.conversationEvent.text, 'history');
        await newA.release();
        await pool.dispose();
      },
    );

    test(
      'waits for readiness and releases an open that finishes after shutdown',
      () async {
        final runtime = _ReadyFakeSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        var acquired = false;
        final opening = _acquire(pool, adapter).then((value) {
          acquired = true;
          return value;
        });
        final assertion = expectLater(opening, throwsStateError);
        await _tick();
        expect(acquired, isFalse);
        final stopping = pool.dispose();
        runtime.readyCompleter.complete();
        await assertion;
        await stopping;
        expect(runtime.releaseCalls, 1);
      },
    );

    test(
      'capability and identity failures never forward or create replacements',
      () async {
        final runtime = _FakeSession(_identity('session'))
          ..capabilitiesValue = const ProtocolCapabilities(
            values: <ProtocolCapability>{},
          );
        final adapter = _FakeAdapter(() async => runtime);
        final pool = SharedProtocolSessionPool();
        final lease = await _acquire(pool, adapter);
        await expectLater(
          lease.sendPrompt('text'),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(runtime.prompts, isEmpty);
        await expectLater(
          _acquire(pool, adapter, sessionId: 'wrong'),
          throwsStateError,
        );
        expect(adapter.resumeCalls, 2);
        expect(adapter.createCalls, 0);
        await lease.release();
        await pool.dispose();
      },
    );
  });

  group('verified adapter registry', () {
    test(
      'only exact provider IDs and verified executable bindings select adapters',
      () async {
        final runtime = _FakeSession(_identity('session'));
        final adapter = _FakeAdapter(() async => runtime);
        final registry = VerifiedAgentProtocolRegistry(
          isWindows: true,
          definitions: <AgentProtocolLaunchDefinition>[
            AgentProtocolLaunchDefinition(
              providerId: 'fixture',
              executable: r'C:\Tools\fixture.exe',
              adapter: adapter,
            ),
            AgentProtocolLaunchDefinition(
              providerId: 'unverified',
              executable: 'future',
              adapter: adapter,
              verified: false,
            ),
          ],
        );
        expect(
          registry.adapterFor(
            providerId: 'fixture',
            executable: r'c:\tools\FIXTURE.EXE',
          ),
          same(adapter),
        );
        expect(
          registry.adapterFor(
            providerId: 'FIXTURE',
            executable: r'C:\Tools\fixture.exe',
          ),
          isNull,
        );
        expect(
          registry.adapterFor(providerId: 'fixture', executable: 'fixture'),
          isNull,
        );
        expect(
          registry.adapterFor(providerId: 'unverified', executable: 'future'),
          isNull,
        );
        await runtime.closeEvents();
      },
    );
  });

  group('supervised JSONL transport', () {
    test(
      'registration subscriptions retain stdout and stderr emitted inside attach',
      () async {
        final process = _FakeProcess(
          pid: 52,
          plannedExitCode: 0,
          initialStdout: '{"startup":"ready"}\n',
          initialStderr: 'startup diagnostic\n',
        );
        final supervisor = ProcessSupervisor(
          isWindows: true,
          windowsProcessTreeTerminator: (_) async {
            process.complete();
            return true;
          },
          processStarter:
              (
                String executable,
                List<String> arguments, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async => process,
        );
        final transport = await SupervisedProtocolTransportFactory(
          supervisor: supervisor,
        ).start(invocation: _invocation());
        final records = <Object?>[];
        final stderr = <String>[];
        final messages = transport.messages.listen(records.add);
        final diagnostics = transport.stderr.listen(stderr.add);
        await _tick();
        expect(records, <Object?>[
          <String, Object?>{'startup': 'ready'},
        ]);
        expect(stderr, <String>['startup diagnostic']);
        await transport.close();
        await messages.cancel();
        await diagnostics.cancel();
        expect(supervisor.activeCount, 0);
      },
    );

    test(
      'starter error after registration returns no transport and cleans up',
      () async {
        final failure = ProcessException(
          'fixture',
          const <String>[],
          'start failed',
        );
        final supervisor = ProcessSupervisor(
          processStarter:
              (
                String executable,
                List<String> arguments, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async => throw failure,
        );
        await expectLater(
          SupervisedProtocolTransportFactory(
            supervisor: supervisor,
          ).start(invocation: _invocation()),
          throwsA(same(failure)),
        );
        expect(supervisor.activeCount, 0);
        expect(supervisor.activeProcesses, isEmpty);
        await supervisor.dispose();
        expect(supervisor.activeCount, 0);
      },
    );

    test(
      'uses exact fresh invocation, keeps prompts on stdin and drains stderr',
      () async {
        final harness = _TransportHarness();
        String? executable;
        List<String>? arguments;
        Map<String, String>? environment;
        String? cwd;
        bool? parentEnvironment;
        bool? shell;
        final supervisor = ProcessSupervisor(
          isWindows: true,
          windowsProcessTreeTerminator: (_) async {
            harness.process.complete();
            return true;
          },
          processStarter:
              (
                String file,
                List<String> args, {
                String? workingDirectory,
                Map<String, String>? environment,
                bool includeParentEnvironment = true,
                bool runInShell = false,
                ProcessStartMode mode = ProcessStartMode.normal,
              }) async {
                executable = file;
                arguments = args;
                // Capture this parameter without shadowing the outer recording map.
                harness.environment = environment;
                cwd = workingDirectory;
                parentEnvironment = includeParentEnvironment;
                shell = runInShell;
                return harness.process;
              },
        );
        final transport = await SupervisedProtocolTransportFactory(
          supervisor: supervisor,
        ).start(invocation: _invocation());
        final diagnostics = <String>[];
        final errors = transport.stderr.listen(diagnostics.add);
        await transport.send(<String, Object?>{
          'type': 'prompt',
          'text': 'text & not a shell argument',
        });
        environment = harness.environment;
        expect(executable, '/resolved/tool');
        expect(arguments, ['app-server']);
        expect(cwd, '/project');
        expect(environment, <String, String>{
          'PATH': '/fresh/path',
          'FRESH': 'value',
        });
        expect(parentEnvironment, isFalse);
        expect(shell, isFalse);
        expect(
          (harness.process.frames.single as Map<String, Object?>)['text'],
          'text & not a shell argument',
        );
        harness.process.emitStderr('diagnostic\npartial');
        await _tick();
        await transport.close();
        expect(diagnostics, ['diagnostic', 'partial']);
        expect(supervisor.activeCount, 0);
        await errors.cancel();
      },
    );

    test('fragmented UTF-8 and multiple records retain source order', () async {
      final harness = _TransportHarness();
      final transport = await harness.start();
      final records = <Object?>[];
      final subscription = transport.messages.listen(records.add);
      final bytes = utf8.encode('{"text":"你好"}\r\n{"n":2}\n');
      harness.process.emitBytes(bytes.sublist(0, 11));
      harness.process.emitBytes(bytes.sublist(11, 13));
      harness.process.emitBytes(bytes.sublist(13));
      await _tick();
      expect(records, <Object?>[
        <String, Object?>{'text': '你好'},
        <String, Object?>{'n': 2},
      ]);
      await subscription.cancel();
      await transport.close();
    });

    test(
      'numeric requests ignore string-ID responses and server requests',
      () async {
        final harness = _TransportHarness();
        final transport = await harness.start();
        final records = <Object?>[];
        final subscription = transport.messages.listen(records.add);
        var firstCompleted = false;
        final first = transport.request('first').then((value) {
          firstCompleted = true;
          return value;
        });
        final second = transport.request('second');
        await harness.process.waitForFrames(2);
        harness.process.emitStdout('{"id":"1","result":"wrong type"}\n');
        harness.process.emitStdout(
          '{"id":1,"method":"permission","params":{}}\n',
        );
        harness.process.emitStdout('{"id":2,"result":"second"}\n');
        await _tick();
        expect(firstCompleted, isFalse);
        expect(await second, 'second');
        harness.process.emitStdout('{"id":1,"result":"first"}\n');
        expect(await first, 'first');
        expect(records, hasLength(4));
        await subscription.cancel();
        await transport.close();
      },
    );

    test(
      'replays early records before later records and reports startup overflow',
      () async {
        final harness = _TransportHarness();
        final transport = await harness.start();
        harness.process.emitStdout('{"sequence":1}\n');
        await _tick();
        final records = <Object?>[];
        final subscription = transport.messages.listen(records.add);
        harness.process.emitStdout('{"sequence":2}\n');
        await _tick();
        expect(records, <Object?>[
          <String, Object?>{'sequence': 1},
          <String, Object?>{'sequence': 2},
        ]);
        await subscription.cancel();
        await transport.close();

        final overflowing = _TransportHarness();
        final bounded = await overflowing.start(maxBufferedMessages: 1);
        overflowing.process.emitStdout('{"sequence":1}\n{"sequence":2}\n');
        await _tick();
        final failures = <Object>[];
        final errorSubscription = bounded.messages.listen(
          (_) {},
          onError: failures.add,
        );
        await _tick();
        expect(
          failures,
          contains(isA<ProtocolTransportBufferOverflowException>()),
        );
        await bounded.close();
        await errorSubscription.cancel();
      },
    );

    test(
      'malformed/private and oversized records fail without leaking payload',
      () async {
        for (final oversized in <bool>[false, true]) {
          final harness = _TransportHarness();
          final transport = await harness.start(
            maxFrameBytes: oversized ? 8 : 1024,
          );
          final failures = <Object>[];
          final subscription = transport.messages.listen(
            (_) {},
            onError: failures.add,
          );
          harness.process.emitStdout(
            oversized
                ? '123456789\n'
                : '{"encrypted_content":"private-marker" broken}\n',
          );
          await _tick();
          expect(failures, isNotEmpty);
          expect(
            failures.map((error) => error.toString()).join(),
            isNot(contains('private-marker')),
          );
          expect(
            failures.first,
            oversized
                ? isA<ProtocolFrameTooLargeException>()
                : isA<FormatException>(),
          );
          await transport.close();
          await subscription.cancel();
          expect(harness.supervisor.activeCount, 0);
        }
      },
    );

    test(
      'close clears request IDs, rejects pending RPC and is idempotent',
      () async {
        final harness = _TransportHarness();
        final transport = await harness.start();
        final ids = (transport as ProtocolTransportRequestIds).requestIds;
        final key = ids.register(const RpcRequestId.number(1));
        final pending = transport.request('pending');
        final assertion = expectLater(pending, throwsStateError);
        final first = transport.close();
        final second = transport.close();
        expect(identical(first, second), isTrue);
        expect(() => ids.resolve(key), throwsStateError);
        await assertion;
        await first;
        expect(harness.treeCalls, 1);
        expect(harness.supervisor.activeCount, 0);
      },
    );

    test('early nonzero exit rejects pending RPC with exact code', () async {
      final harness = _TransportHarness(exitCode: 7);
      final transport = await harness.start();
      final failures = <Object>[];
      final subscription = transport.messages.listen(
        (_) {},
        onError: failures.add,
      );
      final pending = transport.request('pending');
      final assertion = expectLater(
        pending,
        throwsA(
          isA<ProtocolProcessExitException>().having(
            (error) => error.exitCode,
            'exitCode',
            7,
          ),
        ),
      );
      await harness.process.waitForFrames(1);
      harness.process.complete();
      await assertion;
      expect(await transport.exitCode, 7);
      await _tick();
      expect(failures, contains(isA<ProtocolProcessExitException>()));
      await subscription.cancel();
    });

    test('startup timeout cancels only its eventual owned child', () async {
      final pendingStart = Completer<Process>();
      final process = _FakeProcess(pid: 999, plannedExitCode: 0);
      var treeCalls = 0;
      final supervisor = ProcessSupervisor(
        isWindows: true,
        processStarter:
            (
              String executable,
              List<String> arguments, {
              String? workingDirectory,
              Map<String, String>? environment,
              bool includeParentEnvironment = true,
              bool runInShell = false,
              ProcessStartMode mode = ProcessStartMode.normal,
            }) => pendingStart.future,
        windowsProcessTreeTerminator: (pid) async {
          expect(pid, 999);
          treeCalls++;
          process.complete();
          return true;
        },
      );
      await expectLater(
        SupervisedProtocolTransportFactory(
          supervisor: supervisor,
          startupTimeout: const Duration(milliseconds: 5),
        ).start(invocation: _invocation()),
        throwsA(isA<TimeoutException>()),
      );
      expect(supervisor.activeCount, 1);
      pendingStart.complete(process);
      for (var index = 0; index < 20 && supervisor.activeCount != 0; index++) {
        await _tick();
      }
      expect(treeCalls, 1);
      expect(supervisor.activeCount, 0);
    });

    test(
      'short requests keep their bound while an explicit turn waits without a deadline',
      () async {
        final harness = _TransportHarness();
        final transport = await harness.start(
          requestTimeout: const Duration(milliseconds: 20),
        );
        final records = <Object?>[];
        final subscription = transport.messages.listen(records.add);
        // Even the ACP prompt method stays bounded through the normal API.
        await expectLater(
          transport.request('session/prompt'),
          throwsA(
            isA<TimeoutException>().having(
              (error) => error.duration,
              'duration',
              const Duration(milliseconds: 20),
            ),
          ),
        );
        expect(harness.process.frames, hasLength(1));
        final turnTransport = transport as ProtocolTurnRequestTransport;
        final prompt = turnTransport.requestTurn('session/prompt');
        var settled = false;
        unawaited(
          prompt.then<void>(
            (_) => settled = true,
            onError: (Object _) => settled = true,
          ),
        );
        await harness.process.waitForFrames(2);
        await Future<void>.delayed(_unboundedProbe);
        expect(settled, isFalse);
        harness.process.emitStdout(
          '{"id":"2","result":"wrong ID type"}\n'
          '{"id":2,"method":"session/request_permission","params":{}}\n'
          '{"id":1,"result":"late short reply"}\n',
        );
        await _tick();
        expect(settled, isFalse);
        harness.process.emitStdout(
          '{"id":2,"result":{"stopReason":"end_turn"}}\n',
        );
        expect(await prompt, <String, Object?>{'stopReason': 'end_turn'});
        expect(records, hasLength(4));
        await subscription.cancel();
        await transport.close();
        expect(harness.supervisor.activeCount, 0);
      },
    );

    test('matching provider error rejects an explicit turn', () async {
      final harness = _TransportHarness();
      final transport = await harness.start();
      final subscription = transport.messages.listen((_) {});
      final prompt = (transport as ProtocolTurnRequestTransport).requestTurn(
        'session/prompt',
      );
      final failure = expectLater(
        prompt,
        throwsA(
          isA<ProtocolRpcException>()
              .having((error) => error.code, 'code', -32000)
              .having(
                (error) => error.message,
                'message',
                'Provider rejected the protocol request.',
              ),
        ),
      );
      await harness.process.waitForFrames(1);
      harness.process.emitStdout(
        '{"id":1,"error":{"code":-32000,"message":"private detail"}}\n',
      );
      await failure;
      await subscription.cancel();
      await transport.close();
      expect(harness.supervisor.activeCount, 0);
    });

    test('transport close and owned-child exit end a waiting turn', () async {
      final closingHarness = _TransportHarness();
      final closing = await closingHarness.start(
        requestTimeout: const Duration(seconds: 1),
      );
      final closingMessages = closing.messages.listen((_) {}, onError: (_) {});
      final turn = closing as ProtocolTurnRequestTransport;
      final prompt = turn.requestTurn('session/prompt');
      final promptFailure = expectLater(prompt, throwsStateError);
      await closingHarness.process.waitForFrames(1);
      await closing.close();
      await promptFailure;
      await closingMessages.cancel();
      expect(closingHarness.treeCalls, 1);
      expect(closingHarness.supervisor.activeCount, 0);

      final exitHarness = _TransportHarness();
      final exiting = await exitHarness.start(
        requestTimeout: const Duration(seconds: 1),
      );
      final exitErrors = <Object>[];
      final exitMessages = exiting.messages.listen(
        (_) {},
        onError: exitErrors.add,
      );
      final pending = (exiting as ProtocolTurnRequestTransport).requestTurn(
        'session/prompt',
      );
      final exitFailure = expectLater(
        pending,
        throwsA(isA<ProtocolProcessExitException>()),
      );
      await exitHarness.process.waitForFrames(1);
      exitHarness.process.complete();
      await exitFailure;
      expect(await exiting.exitCode, 0);
      expect(
        exitErrors,
        contains(
          isA<ProtocolProcessExitException>().having(
            (error) => error.exitCode,
            'exitCode',
            0,
          ),
        ),
      );
      await exitMessages.cancel();
    });

    test(
      'unsafe shim starts no process and outgoing oversized frame writes nothing',
      () async {
        final harness = _TransportHarness();
        await expectLater(
          SupervisedProtocolTransportFactory(
            supervisor: harness.supervisor,
          ).start(
            invocation: _invocation(
              support: CliInvocationSupport.unsupportedShellShim,
            ),
          ),
          throwsStateError,
        );
        expect(harness.starts, 0);
        final transport = await harness.start(maxFrameBytes: 8);
        await expectLater(
          transport.send(<String, Object?>{'long': 'more than eight bytes'}),
          throwsA(isA<ProtocolFrameTooLargeException>()),
        );
        expect(harness.process.frames, isEmpty);
        await transport.close();
      },
    );
  });
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

/// Comfortably longer than the short request bound used by the probe below.
const Duration _unboundedProbe = Duration(milliseconds: 120);

AgentSessionIdentity _identity(String id) =>
    AgentSessionIdentity(hostId: 'local', providerId: 'fixture', sessionId: id);

ProtocolEvent _event(String id, String text, {DateTime? at}) {
  final rich = AgentConversationEvent(
    id: id,
    kind: AgentEventKind.assistant,
    text: text,
    at: at ?? DateTime.utc(2026, 12, 2),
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

Future<ProtocolSession> _acquire(
  SharedProtocolSessionPool pool,
  AgentProtocolAdapter adapter, {
  String sessionId = 'session',
  String cwd = '/project',
  List<String> arguments = const <String>['rpc'],
  ProtocolOpenMode mode = ProtocolOpenMode.resume,
}) => pool.acquire(
  key: ProtocolSessionKey(
    providerId: 'fixture',
    executable: '/resolved/tool',
    arguments: arguments,
    cwd: cwd,
    sessionId: sessionId,
  ),
  adapter: adapter,
  session: ProtocolSessionRef(
    providerId: 'fixture',
    sessionId: sessionId,
    cwd: cwd,
    title: sessionId,
    identity: _identity(sessionId),
  ),
  mode: mode,
);

CliToolInvocation _invocation({
  CliInvocationSupport support = CliInvocationSupport.supported,
}) => CliToolInvocation(
  id: CliToolId.codex,
  executable: '/resolved/tool',
  arguments: const <String>['app-server'],
  workingDirectory: '/project',
  environment: const <String, String>{'PATH': '/fresh/path', 'FRESH': 'value'},
  runInShell: false,
  support: support,
);

class _FakeAdapter implements AgentProtocolAdapter {
  _FakeAdapter(this.openRuntime);
  final Future<ProtocolSession> Function() openRuntime;
  int openCalls = 0;
  int resumeCalls = 0;
  int createCalls = 0;
  int disposeCalls = 0;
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
  Future<ProtocolSession> openSession(ProtocolSessionRef session) {
    openCalls++;
    return openRuntime();
  }

  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) {
    resumeCalls++;
    return openRuntime();
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) {
    createCalls++;
    return openRuntime();
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }
}

class _FakeSession implements ProtocolSession {
  _FakeSession(this.identity, {this.historyCompleter});
  @override
  final AgentSessionIdentity identity;
  final Completer<ProtocolHistoryPage>? historyCompleter;
  final StreamController<ProtocolEvent> controller =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  final List<String> prompts = <String>[];
  int releaseCalls = 0;
  ProtocolCapabilities capabilitiesValue = const ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.sendPrompt,
      ProtocolCapability.interrupt,
      ProtocolCapability.respondToPermission,
    },
  );
  @override
  ProtocolCapabilities get capabilities => capabilitiesValue;
  @override
  Stream<ProtocolEvent> get events => controller.stream;
  void emit(ProtocolEvent event) => controller.add(event);
  Future<void> closeEvents() async {
    if (!controller.isClosed) await controller.close();
  }

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    final pending = historyCompleter;
    if (pending != null) return pending.future;
    return const ProtocolHistoryPage(events: <ProtocolEvent>[]);
  }

  @override
  Future<void> sendPrompt(String text) async {
    prompts.add(text);
  }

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

class _SettlingHistoryFakeSession extends _FakeSession {
  _SettlingHistoryFakeSession(super.identity);

  final Completer<ProtocolHistoryPage> pendingHistory =
      Completer<ProtocolHistoryPage>();
  void Function()? beforeHistorySettles;

  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) {
    return pendingHistory.future.whenComplete(() {
      // Invalidate the replay before its pending history result is forwarded.
      beforeHistorySettles?.call();
    });
  }
}

class _ReadyFakeSession extends _FakeSession
    implements ProtocolSessionReadiness {
  _ReadyFakeSession(super.identity);
  final Completer<void> readyCompleter = Completer<void>();
  @override
  Future<void> get ready => readyCompleter.future;
}

class _TransportHarness {
  _TransportHarness({int exitCode = 0})
    : process = _FakeProcess(pid: 51, plannedExitCode: exitCode) {
    supervisor = ProcessSupervisor(
      isWindows: true,
      windowsProcessTreeTerminator: (pid) async {
        treeCalls++;
        process.complete();
        return true;
      },
      processStarter:
          (
            String executable,
            List<String> arguments, {
            String? workingDirectory,
            Map<String, String>? environment,
            bool includeParentEnvironment = true,
            bool runInShell = false,
            ProcessStartMode mode = ProcessStartMode.normal,
          }) async {
            starts++;
            return process;
          },
    );
  }
  final _FakeProcess process;
  late final ProcessSupervisor supervisor;
  int starts = 0;
  int treeCalls = 0;
  Map<String, String>? environment;
  Future<ProtocolTransport> start({
    int maxFrameBytes = 1024,
    int maxBufferedMessages = 256,
    Duration requestTimeout = const Duration(seconds: 30),
  }) => SupervisedProtocolTransportFactory(
    supervisor: supervisor,
    maxFrameBytes: maxFrameBytes,
    maxBufferedMessages: maxBufferedMessages,
    requestTimeout: requestTimeout,
  ).start(invocation: _invocation());
}

class _ImmediateOutputStream extends Stream<List<int>> {
  _ImmediateOutputStream(this.initial, this.remaining);
  final List<int> initial;
  final Stream<List<int>> remaining;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final subscription = remaining.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
    onData?.call(List<int>.of(initial));
    return subscription;
  }
}

class _FakeProcess implements Process {
  _FakeProcess({
    required this.pid,
    required this.plannedExitCode,
    String? initialStdout,
    String? initialStderr,
  }) {
    _stdout = initialStdout == null
        ? _out.stream
        : _ImmediateOutputStream(utf8.encode(initialStdout), _out.stream);
    _stderr = initialStderr == null
        ? _err.stream
        : _ImmediateOutputStream(utf8.encode(initialStderr), _err.stream);
    stdin = IOSink(_input.sink);
    _input.stream.listen((bytes) => _written.addAll(bytes));
  }
  @override
  final int pid;
  final int plannedExitCode;
  final Completer<int> _exit = Completer<int>();
  final StreamController<List<int>> _out = StreamController<List<int>>();
  final StreamController<List<int>> _err = StreamController<List<int>>();
  final StreamController<List<int>> _input = StreamController<List<int>>();
  final List<int> _written = <int>[];
  @override
  late final IOSink stdin;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Stream<List<int>> get stdout => _stdout;
  @override
  Stream<List<int>> get stderr => _stderr;
  late final Stream<List<int>> _stdout;
  late final Stream<List<int>> _stderr;
  List<Object?> get frames => <Object?>[
    for (final line in utf8.decode(_written).split('\n'))
      if (line.isNotEmpty) jsonDecode(line),
  ];
  Future<void> waitForFrames(int count) async {
    for (var index = 0; index < 500; index++) {
      if (frames.length >= count) return;
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    throw StateError('Fake process did not receive the expected input frames.');
  }

  void emitStdout(String text) => _out.add(utf8.encode(text));
  void emitBytes(List<int> bytes) => _out.add(bytes);
  void emitStderr(String text) => _err.add(utf8.encode(text));
  void complete() {
    if (!_exit.isCompleted) _exit.complete(plannedExitCode);
    if (!_out.isClosed) unawaited(_out.close());
    if (!_err.isClosed) unawaited(_err.close());
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    complete();
    return true;
  }
}
