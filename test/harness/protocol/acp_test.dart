import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/protocol/acp.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

import 'protocol_adapter_fakes.dart';

// Official ACP v1 fixture shapes pinned to agentclientprotocol/agent-client-protocol
// c2e6d27765cd1636d6ded46bf51197271621a915, schema/v1/schema.json:
// AgentCapabilities, SessionCapabilities, RequestPermissionRequest/Response,
// ContentChunk, ToolCallUpdate, ListSessionsRequest and ResumeSessionRequest.
// ListSessionsRequest at schema lines 6248-6269 has no required fields; cwd is
// an optional nullable absolute-directory filter, not a process launch setting.
const _baseline = <String, Object?>{
  'protocolVersion': 1,
  'agentCapabilities': <String, Object?>{},
};
const _all = <String, Object?>{
  'protocolVersion': 1,
  'agentCapabilities': <String, Object?>{
    'loadSession': true,
    'sessionCapabilities': <String, Object?>{
      'list': <String, Object?>{},
      'resume': <String, Object?>{},
    },
  },
};

void main() {
  group('negotiated ACP v1', () {
    test(
      'only mandatory methods survive absent optional capabilities',
      () async {
        final h = _Harness(initialize: (_) => _baseline);
        addTearDown(h.adapter.dispose);
        final caps = await h.adapter.initialize();
        expect(caps.supports(ProtocolCapability.createSession), isTrue);
        expect(caps.supports(ProtocolCapability.sendPrompt), isTrue);
        expect(caps.supports(ProtocolCapability.interrupt), isTrue);
        expect(caps.supports(ProtocolCapability.respondToPermission), isTrue);
        expect(caps.permissionKinds, <String>{'session/request_permission'});
        expect(caps.supports(ProtocolCapability.resumeSession), isFalse);
        expect(caps.supports(ProtocolCapability.listSessions), isFalse);
        await expectLater(
          h.adapter.openSession(_ref()),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        await expectLater(
          h.adapter.listSessions(cwd: '/work'),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        await expectLater(
          h.adapter.listGlobalSessions(workingDirectory: '/launch'),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(h.factory.transports, hasLength(1));
        expect(
          h.factory.transports.single.calls.map((call) => call.method),
          <String>['initialize'],
        );
      },
    );

    test(
      'dispose during resolution or transport startup keeps adapter disposed',
      () async {
        final resolver = _GatedResolver();
        final resolution = _Harness(resolver: resolver);
        final resolving = resolution.adapter.initialize();
        await resolver.started.future;
        await resolution.adapter.dispose();
        resolver.proceed.complete();
        await expectLater(resolving, throwsStateError);
        expect(resolution.factory.transports, isEmpty);
        expect(resolution.adapter.capabilities.values, isEmpty);
        expect(resolution.adapter.authMethods, isEmpty);

        final factory = _GatedFactory((_) {
          final transport = AdapterFakeTransport();
          transport.onRequest = (method, _) {
            if (method == 'initialize') return _baseline;
            throw StateError('Unexpected protocol request $method');
          };
          return transport;
        });
        final startup = _Harness(factory: factory);
        final starting = startup.adapter.initialize();
        await factory.started.future;
        await startup.adapter.dispose();
        factory.proceed.complete();
        await expectLater(starting, throwsStateError);
        expect(startup.factory.transports, hasLength(1));
        expect(startup.factory.transports.single.closeCount, 1);
        expect(startup.adapter.capabilities.values, isEmpty);
        expect(startup.adapter.authMethods, isEmpty);
      },
    );

    test(
      'root loadSession and boolean optional objects do not negotiate methods',
      () async {
        final h = _Harness(
          initialize: (_) => <String, Object?>{
            'protocolVersion': 1,
            'loadSession': true,
            'agentCapabilities': <String, Object?>{
              'sessionCapabilities': <String, Object?>{
                'list': true,
                'resume': true,
              },
            },
          },
        );
        addTearDown(h.adapter.dispose);
        final caps = await h.adapter.initialize();
        expect(caps.supports(ProtocolCapability.resumeSession), isFalse);
        expect(caps.supports(ProtocolCapability.listSessions), isFalse);
      },
    );

    test(
      'each new child renegotiates before optional method is sent',
      () async {
        final h = _Harness(
          initialize: (index) => index == 0 ? _all : _baseline,
        );
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        await expectLater(
          h.adapter.listSessions(cwd: '/work'),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(h.transport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
        expect(h.transport.closeCount, 1);
        await expectLater(
          h.adapter.listGlobalSessions(workingDirectory: '/launch'),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(h.transport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
        expect(h.transport.closeCount, 1);
        await expectLater(
          h.adapter.openSession(_ref()),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(h.transport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
        expect(h.transport.closeCount, 1);
      },
    );

    test(
      'list retains exact cursor/filter, no invented page-size parameter',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        h.listReply = <String, Object?>{
          'sessions': <Object?>[
            <String, Object?>{
              'sessionId': 'opaque:session/1',
              'cwd': '/work',
              'title': 'Saved',
              'updatedAt': '2026-12-02T12:00:00Z',
            },
          ],
          'nextCursor': 'opaque next',
        };
        final AgentProtocolAdapter legacy = h.adapter;
        final page = await legacy.listSessions(
          cwd: '/work',
          cursor: 'opaque before',
          limit: 2,
        );
        expect(h.transport.calls.last.method, 'session/list');
        expect(h.transport.calls.last.params, <String, Object?>{
          'cwd': '/work',
          'cursor': 'opaque before',
        });
        expect(page.sessions.single.sessionId, 'opaque:session/1');
        expect(page.nextCursor, 'opaque next');
        expect(page.hasMore, isTrue);
        expect(h.transport.closeCount, 1);
        expect(h.resolver.invocations.map((call) => call.executable), <String>[
          '/fresh/1/opencode',
          '/fresh/2/opencode',
        ]);
        expect(h.resolver.invocations.last.workingDirectory, '/work');
        h.listReply = <String, Object?>{
          'sessions': <Object?>[<String, Object?>{}, <String, Object?>{}],
        };
        await expectLater(
          h.adapter.listSessions(cwd: '/work', limit: 1),
          throwsA(isA<AcpSessionPageLimitException>()),
        );
        expect(h.transport.closeCount, 1);
      },
    );

    test(
      'global list omits cwd and retains mixed-project pages and cursors',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final GlobalProtocolSessionListingAdapter listing = h.adapter;
        h.listReply = <String, Object?>{
          'sessions': <Object?>[
            <String, Object?>{
              'sessionId': 'opaque:first/1',
              'cwd': '/projects/first',
            },
            <String, Object?>{
              'sessionId': 'opaque:second/2',
              'cwd': '/projects/second',
            },
          ],
          'nextCursor': ' opaque next ',
        };
        final first = await listing.listGlobalSessions(
          workingDirectory: '/launch',
          limit: 2,
        );
        expect(h.transport.calls.last.method, 'session/list');
        expect(h.transport.calls.last.params, <String, Object?>{});
        expect(h.resolver.invocations.last.workingDirectory, '/launch');
        expect(first.sessions.map((ref) => ref.cwd), <String>[
          '/projects/first',
          '/projects/second',
        ]);
        expect(first.sessions.map((ref) => ref.sessionId), <String>[
          'opaque:first/1',
          'opaque:second/2',
        ]);
        expect(first.sessions.first.identity, _ref('opaque:first/1').identity);
        expect(first.sessions.last.identity, _ref('opaque:second/2').identity);
        expect(first.nextCursor, ' opaque next ');
        expect(first.hasMore, isTrue);
        expect(h.transport.closeCount, 1);

        h.listReply = <String, Object?>{
          'sessions': <Object?>[
            <String, Object?>{
              'sessionId': 'opaque:third/3',
              'cwd': '/projects/third',
            },
          ],
        };
        final second = await listing.listGlobalSessions(
          workingDirectory: '/launch',
          cwd: null,
          cursor: first.nextCursor,
          limit: 2,
        );
        expect(h.transport.calls.last.params, <String, Object?>{
          'cursor': ' opaque next ',
        });
        expect(h.resolver.invocations.last.workingDirectory, '/launch');
        expect(second.sessions.single.cwd, '/projects/third');
        expect(second.sessions.single.sessionId, 'opaque:third/3');
        expect(second.nextCursor, isNull);
        expect(second.hasMore, isFalse);
        expect(h.transport.closeCount, 1);

        h.listReply = <String, Object?>{
          'sessions': <Object?>[<String, Object?>{}, <String, Object?>{}],
        };
        await expectLater(
          listing.listGlobalSessions(workingDirectory: '/launch', limit: 1),
          throwsA(isA<AcpSessionPageLimitException>()),
        );
        expect(h.transport.calls.last.params, <String, Object?>{});
        expect(h.transport.closeCount, 1);
      },
    );

    test(
      'global list keeps its filter independent from process launch',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        await h.adapter.listGlobalSessions(
          workingDirectory: '/launch',
          cwd: '/filtered project',
          cursor: ' opaque before ',
        );
        expect(h.resolver.invocations.last.workingDirectory, '/launch');
        expect(h.transport.calls.last.params, <String, Object?>{
          'cwd': '/filtered project',
          'cursor': ' opaque before ',
        });
        expect(h.transport.closeCount, 1);
      },
    );

    test('blank listing directories and bad limits start no child', () async {
      final h = _Harness();
      addTearDown(h.adapter.dispose);
      await h.adapter.initialize();
      final starts = h.factory.transports.length;
      final resolutions = h.resolver.invocations.length;
      for (final blank in <String>['', '   ']) {
        await expectLater(
          h.adapter.listGlobalSessions(workingDirectory: blank),
          throwsArgumentError,
        );
        await expectLater(
          h.adapter.listGlobalSessions(workingDirectory: '/launch', cwd: blank),
          throwsArgumentError,
        );
        await expectLater(
          h.adapter.listSessions(cwd: blank),
          throwsArgumentError,
        );
      }
      for (final limit in <int>[0, 201]) {
        await expectLater(
          h.adapter.listGlobalSessions(
            workingDirectory: '/launch',
            limit: limit,
          ),
          throwsRangeError,
        );
      }
      expect(h.factory.transports, hasLength(starts));
      expect(h.resolver.invocations, hasLength(resolutions));
    });

    test(
      'load replays bounded history, cursor is exclusive and live updates replace IDs',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        h.replay = <Map<String, Object?>>[
          _chunk('a', 'first'),
          _chunk('b', 'second'),
          _chunk('c', 'third'),
        ];
        final session = await h.adapter.openSession(_ref());
        expect(session.identity, _ref().identity);
        expect(h.transport.calls.last.method, 'session/load');
        expect(h.transport.calls.last.params, <String, Object?>{
          'sessionId': 'saved-session',
          'cwd': '/work',
          'mcpServers': <Object?>[],
        });
        final recent = await session.readRecentHistory(limit: 2);
        expect(_texts(recent), <String>['second', 'third']);
        expect(recent.hasEarlier, isTrue);
        final earlier = await session.readRecentHistory(
          limit: 2,
          beforeCursor: recent.beforeCursor,
        );
        expect(_texts(earlier), <String>['first']);
        expect(earlier.hasEarlier, isFalse);
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        h.transport.emit(_update(_chunk('c', '!')));
        expect(events.single.conversationEvent.text, 'third!');
        expect(_texts(await session.readRecentHistory()), <String>[
          'first',
          'second',
          'third!',
        ]);
        expect(
          h.transport.calls.where((call) => call.method.contains('history')),
          isEmpty,
        );
        await expectLater(
          session.readRecentHistory(limit: 201),
          throwsRangeError,
        );
        await expectLater(
          session.readRecentHistory(
            beforeCursor: '{"identity":"foreign","offset":0}',
          ),
          throwsFormatException,
        );
        await sub.cancel();
        await session.release();
      },
    );

    test('resume-only peer never fabricates load history', () async {
      final h = _Harness(
        initialize: (_) => <String, Object?>{
          'protocolVersion': 1,
          'agentCapabilities': <String, Object?>{
            'sessionCapabilities': <String, Object?>{
              'resume': <String, Object?>{},
            },
          },
        },
      );
      addTearDown(h.adapter.dispose);
      await h.adapter.initialize();
      final session = await h.adapter.resumeSession(_ref());
      expect(h.transport.calls.map((call) => call.method), <String>[
        'initialize',
        'session/resume',
      ]);
      await expectLater(session.readRecentHistory(), throwsUnsupportedError);
      expect(h.transport.calls, hasLength(2));
      await session.sendPrompt('exact prompt');
      expect(h.transport.calls.last.method, 'session/prompt');
      await session.release();
    });

    test(
      'new session binds returned provider identity, stdin prompt and notification cancel',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.createSession(
          cwd: '/work',
          title: 'local label',
        );
        expect(session.identity.sessionId, 'created-session');
        expect(h.transport.calls.last.params, <String, Object?>{
          'cwd': '/work',
          'mcpServers': <Object?>[],
        });
        const text = 'prompt ; \$(not shell)\nnext';
        await session.sendPrompt(text);
        expect(h.transport.calls.last.params, <String, Object?>{
          'sessionId': 'created-session',
          'prompt': <Object?>[
            <String, Object?>{'type': 'text', 'text': text},
          ],
        });
        expect(h.resolver.invocations.last.arguments, <String>['acp']);
        await session.interrupt();
        expect(h.transport.sent.last, <String, Object?>{
          'jsonrpc': '2.0',
          'method': 'session/cancel',
          'params': <String, Object?>{'sessionId': 'created-session'},
        });
        expect((await session.readRecentHistory()).events, isEmpty);
        await session.release();
        await session.release();
        expect(h.transport.closeCount, 1);
      },
    );

    test(
      'typed permission IDs and exact option IDs, foreign/stale requests send nothing',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        h.transport.emit(_permission(1));
        h.transport.emit(_permission('1'));
        h.transport.emit(_permission(2, sessionId: 'foreign-session'));
        h.transport.emit(<String, Object?>{
          'jsonrpc': '2.0',
          'id': 3,
          'method': 'elicitation/create',
          'params': <String, Object?>{
            'sessionId': 'saved-session',
            'mode': 'form',
            'message': 'not negotiated',
          },
        });
        expect(events, hasLength(2));
        expect(
          events[0].permissionRequest!.requestId,
          isNot(events[1].permissionRequest!.requestId),
        );
        for (final event in events) {
          expect(event.permissionRequest!.decisions, <String>[
            'yes-once',
            'reject-this',
          ]);
          expect(event.hasMatchingTranscriptProjection, isTrue);
        }
        final first = events[0].permissionRequest!.requestId;
        await session.respond(
          ProtocolPermissionDecision(requestId: first, decision: 'allow'),
        );
        expect(h.transport.sent, isEmpty);
        await session.respond(
          ProtocolPermissionDecision(requestId: first, decision: 'yes-once'),
        );
        expect(h.transport.sent.single, <String, Object?>{
          'jsonrpc': '2.0',
          'id': 1,
          'result': <String, Object?>{
            'outcome': <String, Object?>{
              'outcome': 'selected',
              'optionId': 'yes-once',
            },
          },
        });
        await session.respond(
          ProtocolPermissionDecision(requestId: first, decision: 'reject-this'),
        );
        expect(h.transport.sent, hasLength(1));
        await session.respond(
          ProtocolPermissionDecision(
            requestId: events[1].permissionRequest!.requestId,
            decision: 'reject-this',
          ),
        );
        expect((h.transport.sent.last as Map)['id'], '1');
        expect((h.transport.sent.last as Map)['id'], isA<String>());
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'cross-session decisions and transport-close stale IDs send nothing',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final first = await h.adapter.openSession(_ref());
        final transport = h.transport;
        final events = <ProtocolEvent>[];
        final sub = first.events.listen(events.add);
        transport.emit(_permission('p'));
        final second = await h.adapter.openSession(_ref('other-session'));
        await second.respond(
          ProtocolPermissionDecision(
            requestId: events.single.permissionRequest!.requestId,
            decision: 'yes-once',
          ),
        );
        expect(h.transport.sent, isEmpty);
        await transport.end();
        await expectLater(
          first.respond(
            ProtocolPermissionDecision(
              requestId: events.single.permissionRequest!.requestId,
              decision: 'yes-once',
            ),
          ),
          throwsStateError,
        );
        expect(transport.sent, isEmpty);
        await sub.cancel();
        await first.release();
        await second.release();
      },
    );

    test(
      'synchronous request errors and terminal pending sends are observed',
      () async {
        final synchronous = _Harness(
          transportForTest: (index) =>
              _TerminationTransport(throwOnPrompt: index == 1),
        );
        addTearDown(synchronous.adapter.dispose);
        await synchronous.adapter.initialize();
        final requestSession = await synchronous.adapter.openSession(_ref());
        await expectLater(
          requestSession.sendPrompt('fail synchronously'),
          throwsStateError,
        );
        _expectUnavailable(requestSession);
        await requestSession.release();

        final pending = _Harness(
          transportForTest: (index) =>
              _TerminationTransport(holdSends: index == 1),
        );
        addTearDown(pending.adapter.dispose);
        await pending.adapter.initialize();
        final sendSession = await pending.adapter.openSession(_ref());
        final transport = pending.transport as _TerminationTransport;
        final interrupt = sendSession.interrupt();
        final interruptFailure = expectLater(interrupt, throwsStateError);
        await transport.sendStarted.future;
        transport.fail(StateError('private transport detail'));
        _expectUnavailable(sendSession);
        await interruptFailure;
        await sendSession.release();
        transport.pendingSend.complete();
      },
    );

    test(
      'transport done invalidates capabilities and fails pending requests',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final pending = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = pending;
        h.promptStarted = started;

        final prompt = session.sendPrompt('wait for peer');
        final promptFailure = expectLater(prompt, throwsStateError);
        await started.future;
        await h.transport.end();

        _expectUnavailable(session);
        await promptFailure;
        await expectLater(session.interrupt(), throwsStateError);
        await expectLater(
          session.respond(
            const ProtocolPermissionDecision(
              requestId: 'stale',
              decision: 'yes-once',
            ),
          ),
          throwsStateError,
        );
        pending.complete(<String, Object?>{});
        await session.release();
      },
    );

    test(
      'fatal transport error invalidates capabilities and fails pending requests',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final pending = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = pending;
        h.promptStarted = started;

        final events = <ProtocolEvent>[];
        final errors = <Object>[];
        final subscription = session.events.listen(
          events.add,
          onError: errors.add,
        );
        final prompt = session.sendPrompt('wait for error');
        final promptFailure = expectLater(prompt, throwsStateError);
        await started.future;
        h.transport.fail(StateError('private transport detail'));
        h.transport.emit(_permission('after-error'));
        h.transport.emit(_update(_chunk('after-error', 'ignored')));

        _expectUnavailable(session);
        expect(events, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.single, isA<StateError>());
        await promptFailure;
        await expectLater(session.sendPrompt('after error'), throwsStateError);
        pending.complete(<String, Object?>{});
        await subscription.cancel();
        await session.release();
      },
    );

    test(
      'release invalidates capabilities and fails pending requests',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final pending = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = pending;
        h.promptStarted = started;

        final prompt = session.sendPrompt('wait for release');
        final promptFailure = expectLater(prompt, throwsStateError);
        await started.future;
        final release = session.release();
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        h.transport.emit(_permission('after-release'));
        h.transport.emit(_update(_chunk('after-release', 'ignored')));

        _expectUnavailable(session);
        expect(events, isEmpty);
        await promptFailure;
        await expectLater(session.interrupt(), throwsStateError);
        pending.complete(<String, Object?>{});
        await subscription.cancel();
        await release;
      },
    );

    test(
      'turn outlives the short initialize bound while replies and cancel stay exact',
      () async {
        final h = _Harness(
          initializeTimeout: const Duration(milliseconds: 40),
        );
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final turn = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = turn;
        h.promptStarted = started;
        final prompt = session.sendPrompt('long turn');
        var settled = false;
        unawaited(
          prompt.then<void>(
            (_) => settled = true,
            onError: (Object _) => settled = true,
          ),
        );
        await started.future;
        // An approval stays pending inside the same turn; neither the local
        // initialize bound nor the transport default may abandon it.
        h.transport.emit(_permission('approval-during-turn'));
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(settled, isFalse);
        expect(
          h.transport.calls.map((call) => call.method),
          <String>['initialize', 'session/load', 'session/prompt'],
        );
        expect(h.transport.calls.last.params, <String, Object?>{
          'sessionId': 'saved-session',
          'prompt': <Object?>[
            <String, Object?>{'type': 'text', 'text': 'long turn'},
          ],
        });
        await session.interrupt();
        expect(h.transport.sent.last, <String, Object?>{
          'jsonrpc': '2.0',
          'method': 'session/cancel',
          'params': <String, Object?>{'sessionId': 'saved-session'},
        });
        expect(settled, isFalse);
        turn.complete(<String, Object?>{'stopReason': 'cancelled'});
        await prompt;
        await session.release();
      },
    );

    test(
      'transport close ends a waiting turn without a fabricated result',
      () async {
        final h = _Harness(
          initializeTimeout: const Duration(milliseconds: 40),
        );
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final turn = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = turn;
        h.promptStarted = started;
        final prompt = session.sendPrompt('abandoned by exit');
        final promptFailure = expectLater(prompt, throwsStateError);
        await started.future;
        await h.transport.end();
        _expectUnavailable(session);
        await promptFailure;
        turn.complete(<String, Object?>{'stopReason': 'end_turn'});
        await session.release();
        expect(h.transport.closeCount, 1);
      },
    );

    test(
      'short RPC keeps the initialize bound while a turn waits',
      () async {
        final h = _Harness(
          initializeTimeout: const Duration(milliseconds: 20),
        );
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        final turn = Completer<Object?>();
        final started = Completer<void>();
        h.promptResponse = turn;
        h.promptStarted = started;
        final prompt = session.sendPrompt('waiting turn');
        await started.future;
        final turnTransport = h.turnFake!;
        h.hangSessionList = true;
        await expectLater(
          h.adapter.listSessions(cwd: '/work'),
          throwsA(
            isA<TimeoutException>().having(
              (error) => error.duration,
              'duration',
              const Duration(milliseconds: 20),
            ),
          ),
        );
        expect(h.transport.calls.last.method, 'session/list');
        expect(h.transport.closeCount, 1);
        var settled = false;
        unawaited(
          prompt.then<void>(
            (_) => settled = true,
            onError: (Object _) => settled = true,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(settled, isFalse);
        expect(turnTransport.turnMethods, <String>['session/prompt']);
        turn.complete(<String, Object?>{'stopReason': 'end_turn'});
        await prompt;
        h.hangSessionList = false;
        await session.release();
      },
    );

    test(
      'transport without the turn capability fails the prompt explicitly',
      () async {
        final h = _Harness(turnCapable: false);
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        await expectLater(
          session.sendPrompt('no long turn here'),
          throwsA(isA<UnsupportedError>()),
        );
        // No fabricated prompt frame and no local timeout substitution.
        expect(
          h.transport.calls.any((call) => call.method == 'session/prompt'),
          isFalse,
        );
        expect(h.transport, isNot(isA<ProtocolTurnRequestTransport>()));
        expect(h.turnFake, isNull);
        await session.release();
      },
    );

    test(
      'tool partial updates preserve facts, plans and projection exclude private data',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        final session = await h.adapter.openSession(_ref());
        h.transport.emit(
          _update(<String, Object?>{
            'sessionUpdate': 'tool_call',
            'toolCallId': 'tool-1',
            'title': 'Edit file',
            'name': 'edit',
            'status': 'in_progress',
            'timestamp': '2026-12-02T12:00:00Z',
            'rawInput': <String, Object?>{
              'command': 'recorded command',
              'secret': 'private-input',
            },
            'locations': <Object?>[
              <String, Object?>{'path': '/work/a.dart'},
            ],
            'content': <Object?>[
              <String, Object?>{
                'type': 'diff',
                'path': '/work/a.dart',
                'oldText': 'old',
                'newText': 'new',
              },
            ],
            '_meta': <String, Object?>{'private': 'metadata-secret'},
          }),
        );
        h.transport.emit(
          _update(<String, Object?>{
            'sessionUpdate': 'tool_call_update',
            'toolCallId': 'tool-1',
            'status': 'completed',
          }),
        );
        h.transport.emit(
          _update(<String, Object?>{
            'sessionUpdate': 'plan',
            'entries': <Object?>[
              <String, Object?>{
                'content': 'Review',
                'status': 'in_progress',
                'priority': 'high',
              },
            ],
          }),
        );
        h.transport.emit(
          _update(<String, Object?>{
            'sessionUpdate': 'agent_thought_chunk',
            'content': <String, Object?>{
              'type': 'text',
              'text': 'raw-private-thinking',
            },
          }),
        );
        final page = await session.readRecentHistory();
        expect(page.events, hasLength(2));
        final tool = page.events.first;
        expect(tool.command, 'recorded command');
        expect(tool.conversationEvent.status, AgentEventStatus.completed);
        expect(tool.conversationEvent.files.single.path, '/work/a.dart');
        expect(tool.conversationEvent.files.single.diff, contains('old'));
        expect(tool.conversationEvent.files.single.diff, contains('new'));
        expect(tool.conversationEvent.files.single.additions, isNull);
        expect(tool.conversationEvent.files.single.deletions, isNull);
        expect(
          page.events.last.conversationEvent.plan.single.status,
          AgentEventStatus.running,
        );
        expect(
          page.events.every((event) => event.hasMatchingTranscriptProjection),
          isTrue,
        );
        final serialized = jsonEncode(
          page.events.map((event) => event.conversationEvent.toJson()).toList(),
        );
        for (final private in <String>[
          'private-input',
          'metadata-secret',
          'raw-private-thinking',
          'rawInput',
          '_meta',
        ]) {
          expect(serialized, isNot(contains(private)));
        }
        await session.release();
      },
    );

    test(
      'overflow is explicit instead of returning truncated replay',
      () async {
        final h = _Harness(maxHistoryEvents: 1);
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        h.replay = <Map<String, Object?>>[
          _chunk('a', 'one'),
          _chunk('b', 'two'),
        ];
        final session = await h.adapter.openSession(_ref());
        await expectLater(
          session.readRecentHistory(),
          throwsA(isA<ProtocolReplayOverflowException>()),
        );
        await session.release();
      },
    );

    test(
      'agent-owned advertised authentication only, never guess terminal auth',
      () async {
        final h = _Harness(
          authenticationMethodId: 'login',
          initialize: (_) => <String, Object?>{
            ..._all,
            'authMethods': <Object?>[
              <String, Object?>{
                'id': 'login',
                'name': 'Provider login',
                '_meta': <String, Object?>{'token': 'secret'},
              },
            ],
          },
        );
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        expect(h.adapter.authMethods.single.type, 'agent');
        expect(h.transport.calls.last.method, 'authenticate');
        expect(h.transport.calls.last.params, <String, Object?>{
          'methodId': 'login',
        });
        final terminal = _Harness(
          authenticationMethodId: 'login',
          initialize: (_) => <String, Object?>{
            ..._baseline,
            'authMethods': <Object?>[
              <String, Object?>{
                'id': 'login',
                'name': 'Terminal login',
                'type': 'terminal',
                'args': <String>['login'],
                'env': <String, String>{'TOKEN': 'secret'},
              },
            ],
          },
        );
        addTearDown(terminal.adapter.dispose);
        await expectLater(
          terminal.adapter.initialize(),
          throwsUnsupportedError,
        );
        expect(terminal.transport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
        expect(terminal.transport.closeCount, 1);
      },
    );

    test(
      'failed load keeps exact identity retryable and never creates replacement',
      () async {
        final h = _Harness();
        addTearDown(h.adapter.dispose);
        await h.adapter.initialize();
        h.failLoad = true;
        await expectLater(h.adapter.openSession(_ref()), throwsStateError);
        expect(h.transport.calls.map((call) => call.method), <String>[
          'initialize',
          'session/load',
        ]);
        expect(h.transport.closeCount, 1);
        h.failLoad = false;
        final session = await h.adapter.openSession(_ref());
        expect(session.identity, _ref().identity);
        expect(
          h.transport.calls.any((call) => call.method == 'session/new'),
          isFalse,
        );
        await session.release();
      },
    );

    test(
      'unsupported protocol version closes child without session methods',
      () async {
        final h = _Harness(
          initialize: (_) => <String, Object?>{'protocolVersion': 2},
        );
        addTearDown(h.adapter.dispose);
        await expectLater(h.adapter.initialize(), throwsFormatException);
        expect(h.transport.closeCount, 1);
        expect(h.transport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
      },
    );
  });
}

ProtocolSessionRef _ref([String id = 'saved-session']) => ProtocolSessionRef(
  providerId: 'opencode',
  sessionId: id,
  cwd: '/work',
  title: 'Saved',
  identity: AgentSessionIdentity(
    hostId: 'local',
    providerId: 'opencode',
    sessionId: id,
    sourceKind: 'acp-v1',
  ),
);
Map<String, Object?> _chunk(String id, String text) => <String, Object?>{
  'sessionUpdate': 'agent_message_chunk',
  'messageId': id,
  'content': <String, Object?>{'type': 'text', 'text': text},
};
Map<String, Object?> _update(
  Map<String, Object?> update, {
  String sessionId = 'saved-session',
}) => <String, Object?>{
  'jsonrpc': '2.0',
  'method': 'session/update',
  'params': <String, Object?>{'sessionId': sessionId, 'update': update},
};
Map<String, Object?> _permission(
  Object id, {
  String sessionId = 'saved-session',
}) => <String, Object?>{
  'jsonrpc': '2.0',
  'id': id,
  'method': 'session/request_permission',
  'params': <String, Object?>{
    'sessionId': sessionId,
    'toolCall': <String, Object?>{
      'toolCallId': 'tool-1',
      'title': 'Write file',
    },
    'options': <Object?>[
      <String, Object?>{
        'optionId': 'yes-once',
        'name': 'Allow once',
        'kind': 'allow_once',
      },
      <String, Object?>{
        'optionId': 'reject-this',
        'name': 'Reject',
        'kind': 'reject_once',
      },
    ],
  },
};
List<String> _texts(ProtocolHistoryPage page) =>
    page.events.map((event) => event.conversationEvent.text).toList();

void _expectUnavailable(ProtocolSession session) {
  expect(session.capabilities.values, isEmpty);
  expect(session.capabilities.permissionKinds, isEmpty);
}

class _TurnFakeTransport extends AdapterFakeTransport
    implements ProtocolTurnRequestTransport {
  final List<String> turnMethods = <String>[];

  @override
  Future<Object?> requestTurn(String method, {Object? params}) {
    turnMethods.add(method);
    return request(method, params: params);
  }
}

class _TerminationTransport extends _TurnFakeTransport {
  _TerminationTransport({this.throwOnPrompt = false, this.holdSends = false});

  final bool throwOnPrompt;
  final bool holdSends;
  final Completer<void> sendStarted = Completer<void>();
  final Completer<void> pendingSend = Completer<void>();

  @override
  Future<Object?> request(String method, {Object? params}) {
    if (throwOnPrompt && method == 'session/prompt') {
      calls.add(AdapterFakeCall(method, params));
      this.fail(StateError('private transport detail'));
      throw StateError('Synchronous transport failure.');
    }
    return super.request(method, params: params);
  }

  @override
  Future<void> send(Object jsonValue) {
    if (!holdSends) return super.send(jsonValue);
    sent.add(jsonValue);
    sendStarted.complete();
    return pendingSend.future;
  }
}

class _GatedResolver extends AdapterFakeResolver {
  final Completer<void> started = Completer<void>();
  final Completer<void> proceed = Completer<void>();

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    started.complete();
    await proceed.future;
    return super.resolveInvocation(
      tool,
      arguments: arguments,
      workingDirectory: workingDirectory,
      overridePath: overridePath,
    );
  }
}

class _GatedFactory extends AdapterFakeFactory {
  _GatedFactory(super.create);

  final Completer<void> started = Completer<void>();
  final Completer<void> proceed = Completer<void>();

  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    started.complete();
    await proceed.future;
    return super.start(invocation: invocation);
  }
}

class _Harness {
  _Harness({
    Map<String, Object?> Function(int)? initialize,
    int maxHistoryEvents = 4000,
    String? authenticationMethodId,
    Duration initializeTimeout = const Duration(seconds: 20),
    bool turnCapable = true,
    AdapterFakeResolver? resolver,
    AdapterFakeFactory? factory,
    AdapterFakeTransport Function(int index)? transportForTest,
  }) : resolver = resolver ?? AdapterFakeResolver() {
    this.factory =
        factory ??
        AdapterFakeFactory((index) {
          final transport =
              transportForTest?.call(index) ??
              (turnCapable ? _TurnFakeTransport() : AdapterFakeTransport());
          turnFake = transport is _TurnFakeTransport ? transport : null;
          transport.onRequest = (method, params) {
            switch (method) {
              case 'initialize':
                return initialize?.call(index) ?? _all;
              case 'authenticate':
                return <String, Object?>{};
              case 'session/new':
                return <String, Object?>{'sessionId': 'created-session'};
              case 'session/list':
                // Only the adapter's short-RPC bound can settle this silence.
                if (hangSessionList) return Completer<Object?>().future;
                return listReply;
              case 'session/load':
                if (failLoad) throw StateError('Exact session is unavailable.');
                for (final update in replay) {
                  transport.emit(
                    _update(
                      update,
                      sessionId: (params as Map)['sessionId'] as String,
                    ),
                  );
                }
                return <String, Object?>{};
              case 'session/resume':
                return <String, Object?>{};
              case 'session/prompt':
                promptStarted?.complete();
                return promptResponse?.future ??
                    <String, Object?>{'stopReason': 'end_turn'};
              default:
                throw StateError('Unnegotiated or invented method: $method');
            }
          };
          return transport;
        });
    adapter = AcpProtocolAdapter(
      resolver: this.resolver,
      transportFactory: this.factory,
      providerId: 'opencode',
      launchArguments: <String>['acp'],
      workingDirectory: '/work',
      authenticationMethodId: authenticationMethodId,
      maxHistoryEvents: maxHistoryEvents,
      initializeTimeout: initializeTimeout,
    );
  }
  final AdapterFakeResolver resolver;
  late final AdapterFakeFactory factory;
  late final AcpProtocolAdapter adapter;
  Map<String, Object?> listReply = <String, Object?>{'sessions': <Object?>[]};
  List<Map<String, Object?>> replay = <Map<String, Object?>>[];
  bool failLoad = false;
  bool hangSessionList = false;
  _TurnFakeTransport? turnFake;
  Completer<Object?>? promptResponse;
  Completer<void>? promptStarted;
  AdapterFakeTransport get transport => factory.transports.last;
}
