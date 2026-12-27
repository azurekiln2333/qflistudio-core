// Official fixtures: openai/codex@fcff6f6317b59220fa4a928b10c8f75cc706960d
// (rust-v0.173.0), schema/typescript/{ClientRequest,ServerRequest}.ts and v2.
// The official tag object 1920a2494b8717bb64337a9b49a3fac4af586109
// resolves to this full commit through GitHub's git/tags API.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/protocol/codex.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart'
    show ProtocolHistoryLimitException;
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

void main() {
  group('Codex app-server adapter', () {
    test('lists, opens, resumes, creates and controls exact threads', () async {
      final harness = _CodexHarness();
      addTearDown(harness.adapter.dispose);

      await harness.adapter.initialize();
      final listed = await harness.adapter.listSessions(cwd: '/work', limit: 2);
      expect(listed.sessions, hasLength(1));
      final ref = listed.sessions.single;
      expect(ref.sessionId, 'thread-1');
      expect(ref.cwd, '/work');
      expect(ref.identity.sessionId, 'thread-1');
      expect(
        harness
            .transportFor(0)
            .calls
            .where((call) => call.method == 'thread/list')
            .single
            .method,
        'thread/list',
      );
      expect(
        harness
            .transportFor(0)
            .calls
            .where((call) => call.method == 'thread/list')
            .single
            .params,
        <String, Object?>{'cwd': '/work', 'limit': 2, 'sortDirection': 'desc'},
      );

      final opened = await harness.adapter.openSession(ref);
      final openTransport = harness.transportFor(1);
      expect(openTransport.calls.map((call) => call.method), <String>[
        'initialize',
        'thread/read',
        'thread/resume',
      ]);
      expect(openTransport.calls[1].params, <String, Object?>{
        'threadId': 'thread-1',
        'includeTurns': false,
      });

      const prompt = r'Do not expand $(touch x) & keep this exact text';
      await opened.sendPrompt(prompt);
      expect(openTransport.calls.last.method, 'turn/start');
      expect(openTransport.calls.last.params, <String, Object?>{
        'threadId': 'thread-1',
        'input': <Object?>[
          <String, Object?>{
            'type': 'text',
            'text': prompt,
            'text_elements': <Object?>[],
          },
        ],
      });
      await opened.interrupt();
      expect(openTransport.calls.last.method, 'turn/interrupt');
      expect(openTransport.calls.last.params, <String, Object?>{
        'threadId': 'thread-1',
        'turnId': 'turn-running',
      });
      await opened.release();

      final resumed = await harness.adapter.resumeSession(ref);
      final resumeTransport = harness.transportFor(2);
      expect(resumeTransport.calls[1].method, 'thread/read');
      expect(resumeTransport.calls[2].method, 'thread/resume');
      expect(resumeTransport.calls[2].params, <String, Object?>{
        'threadId': 'thread-1',
        'excludeTurns': true,
      });
      await resumed.release();

      final created = await harness.adapter.createSession(
        cwd: '/work',
        title: 'Created thread',
      );
      final createTransport = harness.transportFor(3);
      expect(created.identity.sessionId, 'created-thread');
      expect(createTransport.calls.map((call) => call.method), <String>[
        'initialize',
        'thread/start',
        'thread/name/set',
      ]);
      expect(createTransport.calls[2].params, <String, Object?>{
        'threadId': 'created-thread',
        'name': 'Created thread',
      });
      await created.release();

      expect(harness.resolver.invocationCalls, 4);
      expect(harness.factory.invocations, hasLength(4));
      for (final invocation in harness.factory.invocations) {
        expect(invocation.arguments, <String>['app-server', '--stdio']);
        expect(invocation.runInShell, isFalse);
        expect(invocation.support, CliInvocationSupport.supported);
      }
    });

    test(
      'reads bounded history in source order and projects summaries only',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.openSession(ref);
        final page = await session.readRecentHistory(limit: 3);

        expect(
          page.events.map((event) => event.conversationEvent.kind),
          <AgentEventKind>[AgentEventKind.assistant, AgentEventKind.reasoning],
        );
        expect(page.events.first.conversationEvent.text, 'visible answer');
        expect(
          page.events.first.conversationEvent.at,
          DateTime.fromMillisecondsSinceEpoch(20, isUtc: true),
        );
        expect(
          page.events.last.conversationEvent.at,
          DateTime.fromMillisecondsSinceEpoch(40, isUtc: true),
        );
        expect(
          page.events.last.conversationEvent.text,
          'visible reasoning summary',
        );
        expect(
          page.events.last.conversationEvent.summary,
          'visible reasoning summary',
        );
        final serialized = jsonEncode(<Object?>[
          for (final event in page.events) event.conversationEvent.toJson(),
        ]);
        expect(serialized, isNot(contains('encrypted_content')));
        expect(serialized, isNot(contains('encryptedContent')));
        expect(serialized, isNot(contains('private chain')));
        expect(serialized, isNot(contains('opaque-secret')));
        expect(
          page.events.every((event) => event.conversationEvent.extra.isEmpty),
          isTrue,
        );
        await session.release();
      },
    );

    test(
      'preserves numeric and string approval IDs and rejects stale choices',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.openSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);

        transport.emit(_approval(id: 1, itemId: 'command-number'));
        transport.emit(_approval(id: '1', itemId: 'command-string'));
        await pumpEventQueue();
        expect(events, hasLength(2));
        final numberRequest = events[0].permissionRequest!;
        final stringRequest = events[1].permissionRequest!;
        expect(numberRequest.decisions, <String>[
          'accept',
          'acceptForSession',
          'decline',
          'cancel',
        ]);
        expect(stringRequest.decisions, numberRequest.decisions);
        expect(numberRequest.requestId, isNot(stringRequest.requestId));
        expect(
          session.capabilities.permissionKinds,
          contains(numberRequest.kind),
        );
        final beforeInvalid = transport.sent.length;
        await session.respond(
          ProtocolPermissionDecision(
            requestId: numberRequest.requestId,
            decision: 'allow',
          ),
        );
        expect(transport.sent.length, beforeInvalid);

        await session.respond(
          ProtocolPermissionDecision(
            requestId: numberRequest.requestId,
            decision: 'accept',
          ),
        );
        await session.respond(
          ProtocolPermissionDecision(
            requestId: stringRequest.requestId,
            decision: 'decline',
          ),
        );
        final replies = transport.sent
            .where((value) => value['result'] is Map)
            .toList(growable: false);
        expect(replies.map((value) => value['id']), <Object?>[1, '1']);
        expect((replies[0]['result'] as Map)['decision'], 'accept');
        expect((replies[1]['result'] as Map)['decision'], 'decline');

        final before = transport.sent.length;
        await session.respond(
          const ProtocolPermissionDecision(
            requestId: 'stale-request',
            decision: 'accept',
          ),
        );
        expect(transport.sent.length, before);
        await subscription.cancel();
        await session.release();
      },
    );

    test(
      'dispose during discovery prevents initialization and later launch',
      () async {
        for (final operation in <String>[
          'initialize',
          'list',
          'global',
          'create',
          'open',
          'resume',
        ]) {
          final harness = _CodexHarness();
          addTearDown(harness.adapter.dispose);
          final gate = Completer<void>();
          final entered = Completer<void>();
          harness.resolver.resolveDelay = gate.future;
          harness.resolver.resolveEntered = entered;
          final pending = _startLifecycleOperation(harness.adapter, operation);
          final rejected = expectLater(pending, throwsStateError);
          await entered.future;
          await harness.adapter.dispose();
          gate.complete();
          await rejected;
          expect(harness.resolver.invocationCalls, 0, reason: operation);
          expect(harness.factory.transports, isEmpty, reason: operation);
          await expectLater(harness.adapter.initialize(), throwsStateError);
          await expectLater(
            harness.adapter.createSession(cwd: '/work'),
            throwsStateError,
          );
          expect(harness.resolver.resolveCalls, 1, reason: operation);
        }
      },
    );

    test('dispose during invocation resolution starts no late child', () async {
      for (final operation in <String>[
        'list',
        'global',
        'create',
        'open',
        'resume',
      ]) {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        await harness.adapter.initialize();
        final gate = Completer<void>();
        final entered = Completer<void>();
        harness.resolver.invocationDelay = gate.future;
        harness.resolver.invocationEntered = entered;
        final pending = _startLifecycleOperation(harness.adapter, operation);
        final rejected = expectLater(pending, throwsStateError);
        await entered.future;
        await harness.adapter.dispose();
        gate.complete();
        await rejected;
        expect(harness.factory.invocations, isEmpty, reason: operation);
        expect(harness.factory.transports, isEmpty, reason: operation);
        await expectLater(harness.adapter.initialize(), throwsStateError);
      }
    });

    test(
      'dispose closes a delayed factory child exactly once before registration',
      () async {
        for (final operation in <String>[
          'list',
          'global',
          'create',
          'open',
          'resume',
        ]) {
          final harness = _CodexHarness();
          addTearDown(harness.adapter.dispose);
          await harness.adapter.initialize();
          final gate = Completer<void>();
          final entered = Completer<void>();
          harness.factory.startDelay = gate.future;
          harness.factory.startEntered = entered;
          final pending = _startLifecycleOperation(harness.adapter, operation);
          final rejected = expectLater(pending, throwsStateError);
          await entered.future;
          final transport = harness.transportFor(0);
          await harness.adapter.dispose();
          expect(transport.closeCalls, 0, reason: operation);
          gate.complete();
          await rejected;
          expect(transport.closeCalls, 1, reason: operation);
          expect(transport.closed, isTrue, reason: operation);
          expect(transport.calls, isEmpty, reason: operation);
          expect(transport.sent, isEmpty, reason: operation);
          await harness.adapter.dispose();
          expect(transport.closeCalls, 1, reason: operation);
          await expectLater(
            harness.adapter.createSession(cwd: '/work'),
            throwsStateError,
          );
          expect(harness.factory.transports, hasLength(1), reason: operation);
        }
      },
    );

    test(
      'dispose during initialize RPC cannot revive a registered session',
      () async {
        for (final operation in <String>['create', 'open', 'resume']) {
          final gate = Completer<Object?>();
          final entered = Completer<void>();
          final harness = _CodexHarness(
            configure: (transport) {
              transport.handleRequest = (method, params) {
                if (method == 'initialize') {
                  entered.complete();
                  return gate.future;
                }
                return transport.defaultResponse(method, params);
              };
            },
          );
          addTearDown(harness.adapter.dispose);
          final pending = _startLifecycleOperation(harness.adapter, operation);
          final rejected = expectLater(pending, throwsStateError);
          await entered.future;
          await harness.adapter.dispose();
          final transport = harness.transportFor(0);
          expect(transport.closeCalls, 1, reason: operation);
          gate.complete(<String, Object?>{});
          await rejected;
          expect(transport.calls.map((call) => call.method), <String>[
            'initialize',
          ]);
          expect(transport.sent, isEmpty, reason: operation);
          await harness.adapter.dispose();
          expect(transport.closeCalls, 1, reason: operation);
        }
      },
    );

    test(
      'held turn/start rejects after dispose or release without reviving state',
      () async {
        for (final disposeAdapter in <bool>[true, false]) {
          final harness = _CodexHarness();
          addTearDown(harness.adapter.dispose);
          final session = await harness.adapter.createSession(cwd: '/work');
          final transport = harness.transportFor(0);
          final gate = Completer<Object?>();
          final entered = Completer<void>();
          transport.handleRequest = (method, params) {
            if (method == 'turn/start') {
              entered.complete();
              return gate.future;
            }
            return transport.defaultResponse(method, params);
          };
          final pending = session.sendPrompt('held prompt');
          final rejected = expectLater(pending, throwsStateError);
          await entered.future;
          if (disposeAdapter) {
            await harness.adapter.dispose();
          } else {
            await session.release();
          }
          expect(transport.closeCalls, 1);
          final callsBeforeCompletion = transport.calls.length;
          gate.complete(transport.defaultResponse('turn/start', null));
          await rejected;
          await expectLater(session.interrupt(), throwsStateError);
          await expectLater(
            session.sendPrompt('must not send'),
            throwsStateError,
          );
          expect(transport.calls.length, callsBeforeCompletion);
          expect(
            transport.calls.any((call) => call.method == 'turn/interrupt'),
            isFalse,
          );
          await session.release();
          expect(transport.closeCalls, 1);
        }
      },
    );

    test(
      'held thread start/read/resume/name responses cannot return disposed sessions',
      () async {
        for (final method in <String>[
          'thread/start',
          'thread/read',
          'thread/resume',
          'thread/name/set',
        ]) {
          final operations =
              method == 'thread/start' || method == 'thread/name/set'
              ? <String>['create']
              : <String>['open', 'resume'];
          for (final operation in operations) {
            final gate = Completer<Object?>();
            final entered = Completer<void>();
            final harness = _CodexHarness(
              configure: (transport) {
                transport.handleRequest = (calledMethod, params) {
                  if (calledMethod == method) {
                    entered.complete();
                    return gate.future;
                  }
                  return transport.defaultResponse(calledMethod, params);
                };
              },
            );
            addTearDown(harness.adapter.dispose);
            final pending = operation == 'create'
                ? harness.adapter.createSession(
                    cwd: '/work',
                    title: 'Held title',
                  )
                : _startLifecycleOperation(harness.adapter, operation);
            final rejected = expectLater(pending, throwsStateError);
            await entered.future;
            final transport = harness.transportFor(0);
            final expectedCalls = method == 'thread/start'
                ? <String>['initialize', 'thread/start']
                : method == 'thread/name/set'
                ? <String>['initialize', 'thread/start', 'thread/name/set']
                : method == 'thread/read'
                ? <String>['initialize', 'thread/read']
                : <String>['initialize', 'thread/read', 'thread/resume'];
            expect(transport.calls.map((call) => call.method), expectedCalls);
            await harness.adapter.dispose();
            expect(transport.closeCalls, 1);
            gate.complete(transport.defaultResponse(method, null));
            await rejected;
            expect(transport.calls.map((call) => call.method), expectedCalls);
            await harness.adapter.dispose();
            expect(transport.closeCalls, 1);
            await expectLater(harness.adapter.initialize(), throwsStateError);
            expect(harness.factory.transports, hasLength(1));
          }
        }
      },
    );

    test(
      'dispose releases every child before reporting a close failure',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final sessions = <ProtocolSession>[
          await harness.adapter.createSession(cwd: '/work'),
          await harness.adapter.createSession(cwd: '/work'),
          await harness.adapter.createSession(cwd: '/work'),
        ];
        harness.transportFor(0).closeError = StateError('First close failed');
        harness.transportFor(1).closeError = StateError('Second close failed');
        await expectLater(harness.adapter.dispose(), throwsStateError);
        for (var index = 0; index < sessions.length; index++) {
          final transport = harness.transportFor(index);
          expect(transport.closeCalls, 1, reason: 'child $index');
          expect(transport.closed, isTrue, reason: 'child $index');
          final calls = transport.calls.length;
          await expectLater(
            sessions[index].sendPrompt('must not send'),
            throwsStateError,
          );
          expect(transport.calls.length, calls);
        }
        await harness.adapter.dispose();
        expect(
          harness.factory.transports.map((transport) => transport.closeCalls),
          <int>[1, 1, 1],
        );
      },
    );

    test(
      'global listing omits cwd and preserves cross-project pages and IDs',
      () async {
        const launchDirectory = '/launch directory';
        const nextCursor = ' opaque:next/01 ';
        final harness = _CodexHarness(
          configure: (transport) {
            transport.handleRequest = (method, params) {
              if (method != 'thread/list') {
                return transport.defaultResponse(method, params);
              }
              final cursor = (params as Map)['cursor'];
              return <String, Object?>{
                'data': cursor == null
                    ? <Object?>[
                        <String, Object?>{
                          ..._thread('01'),
                          'cwd': '/project-a',
                        },
                        <String, Object?>{..._thread('1'), 'cwd': '/project-b'},
                      ]
                    : <Object?>[
                        <String, Object?>{
                          ..._thread('12345678901234567890'),
                          'cwd': '/project-c',
                        },
                      ],
                'nextCursor': cursor == null ? nextCursor : null,
              };
            };
          },
        );
        addTearDown(harness.adapter.dispose);
        final AgentProtocolAdapter adapter = harness.adapter;
        expect(adapter, isA<GlobalProtocolSessionListingAdapter>());
        final global = adapter as GlobalProtocolSessionListingAdapter;
        final first = await global.listGlobalSessions(
          workingDirectory: launchDirectory,
          limit: 2,
        );
        expect(first.sessions.map((session) => session.cwd), <String>[
          '/project-a',
          '/project-b',
        ]);
        expect(first.sessions.map((session) => session.sessionId), <String>[
          '01',
          '1',
        ]);
        for (final session in first.sessions) {
          expect(session.identity.sessionId, session.sessionId);
          expect(session.identity.hostId, 'local-host');
          expect(session.identity.providerId, 'codex');
          expect(session.identity.sourceKind, 'codex-app-server');
        }
        expect(
          first.sessions.first.identity,
          isNot(first.sessions.last.identity),
        );
        expect(first.nextCursor, nextCursor);
        expect(first.hasMore, isTrue);
        final second = await global.listGlobalSessions(
          workingDirectory: launchDirectory,
          cwd: null,
          cursor: first.nextCursor,
          limit: 2,
        );
        expect(second.sessions.single.cwd, '/project-c');
        expect(second.sessions.single.sessionId, '12345678901234567890');
        expect(
          second.sessions.single.identity.sessionId,
          '12345678901234567890',
        );
        expect(second.nextCursor, isNull);
        expect(second.hasMore, isFalse);
        expect(harness.transportFor(0).calls.last.params, <String, Object?>{
          'limit': 2,
          'sortDirection': 'desc',
        });
        expect(harness.transportFor(1).calls.last.params, <String, Object?>{
          'limit': 2,
          'sortDirection': 'desc',
          'cursor': nextCursor,
        });
        for (final invocation in harness.factory.invocations) {
          expect(invocation.workingDirectory, launchDirectory);
        }
        for (final transport in harness.factory.transports) {
          expect(transport.closed, isTrue);
          expect(transport.closeCalls, 1);
        }
      },
    );

    test(
      'global filter is exact and legacy listing remains filtered',
      () async {
        const filter = '/project with spaces ';
        const cursor = ' cursor/01 ';
        final harness = _CodexHarness(
          configure: (transport) {
            transport.handleRequest = (method, params) {
              if (method != 'thread/list') {
                return transport.defaultResponse(method, params);
              }
              return <String, Object?>{
                'data': <Object?>[
                  <String, Object?>{..._thread('01'), 'cwd': filter},
                  <String, Object?>{..._thread('1'), 'cwd': '/other-project'},
                ],
                'nextCursor': 'next-filtered',
              };
            };
          },
        );
        addTearDown(harness.adapter.dispose);
        final global = await harness.adapter.listGlobalSessions(
          workingDirectory: '/launch',
          cwd: filter,
          cursor: cursor,
          limit: 2,
        );
        final legacy = await harness.adapter.listSessions(
          cwd: filter,
          cursor: cursor,
          limit: 2,
        );
        expect(global.sessions.single.cwd, filter);
        expect(global.sessions.single.sessionId, '01');
        expect(
          legacy.sessions.single.identity,
          global.sessions.single.identity,
        );
        expect(legacy.nextCursor, 'next-filtered');
        expect(legacy.hasMore, isTrue);
        expect(
          harness.factory.invocations.map(
            (invocation) => invocation.workingDirectory,
          ),
          <String>['/launch', filter],
        );
        for (final transport in harness.factory.transports) {
          expect(transport.calls.last.params, <String, Object?>{
            'cwd': filter,
            'limit': 2,
            'sortDirection': 'desc',
            'cursor': cursor,
          });
          expect(transport.closeCalls, 1);
        }
      },
    );

    test(
      'global listing rejects blank directories and filters before I/O',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        for (final blank in <String>['', ' \t\n']) {
          await expectLater(
            harness.adapter.listGlobalSessions(workingDirectory: blank),
            throwsArgumentError,
          );
          await expectLater(
            harness.adapter.listGlobalSessions(
              workingDirectory: '/launch',
              cwd: blank,
            ),
            throwsArgumentError,
          );
          await expectLater(
            harness.adapter.listSessions(cwd: blank),
            throwsArgumentError,
          );
        }
        for (final limit in <int>[0, 201]) {
          await expectLater(
            harness.adapter.listGlobalSessions(
              workingDirectory: '/launch',
              limit: limit,
            ),
            throwsRangeError,
          );
        }
        expect(harness.resolver.resolveCalls, 0);
        expect(harness.resolver.invocationCalls, 0);
        expect(harness.factory.transports, isEmpty);
      },
    );

    test(
      'held global listing rejects after dispose and closes its transport once',
      () async {
        final gate = Completer<Object?>();
        final entered = Completer<void>();
        final harness = _CodexHarness(
          configure: (transport) {
            transport.handleRequest = (method, params) {
              if (method == 'thread/list') {
                entered.complete();
                return gate.future;
              }
              return transport.defaultResponse(method, params);
            };
          },
        );
        addTearDown(harness.adapter.dispose);
        final pending = harness.adapter.listGlobalSessions(
          workingDirectory: '/launch',
        );
        final rejected = expectLater(pending, throwsStateError);
        await entered.future;
        final transport = harness.transportFor(0);
        expect(transport.calls.last.params, <String, Object?>{
          'limit': 80,
          'sortDirection': 'desc',
        });
        await harness.adapter.dispose();
        gate.complete(<String, Object?>{
          'data': <Object?>[
            <String, Object?>{..._thread('01'), 'cwd': '/different-project'},
          ],
          'nextCursor': null,
        });
        await rejected;
        expect(transport.closeCalls, 1);
        expect(transport.closed, isTrue);
        await harness.adapter.dispose();
        expect(transport.closeCalls, 1);
      },
    );

    test('global listing enforces its page bound without truncation', () async {
      final harness = _CodexHarness(
        configure: (transport) {
          transport.handleRequest = (method, params) {
            if (method != 'thread/list') {
              return transport.defaultResponse(method, params);
            }
            return <String, Object?>{
              'data': <Object?>[
                <String, Object?>{..._thread('01'), 'cwd': '/project-a'},
                <String, Object?>{..._thread('1'), 'cwd': '/project-b'},
              ],
              'nextCursor': 'not-truncated',
            };
          };
        },
      );
      addTearDown(harness.adapter.dispose);
      await expectLater(
        harness.adapter.listGlobalSessions(
          workingDirectory: '/launch',
          limit: 1,
        ),
        throwsA(isA<ProtocolHistoryLimitException>()),
      );
      expect(harness.transportFor(0).closeCalls, 1);
    });

    test('uses the pinned initialize and pagination schemas', () async {
      final harness = _CodexHarness(
        configure: (transport) {
          transport.handleRequest = (method, params) {
            if (method == 'thread/list') {
              return <String, Object?>{
                'data': <Object?>[
                  _thread('thread-1'),
                  <String, Object?>{..._thread('other-cwd'), 'cwd': '/other'},
                ],
                'nextCursor': 'opaque-next',
              };
            }
            return transport.defaultResponse(method, params);
          };
        },
      );
      addTearDown(harness.adapter.dispose);
      final caps = await harness.adapter.initialize();
      expect(harness.factory.transports, isEmpty);
      expect(caps.permissionKinds, <String>{
        'item/commandExecution/requestApproval',
        'item/fileChange/requestApproval',
        'item/tool/requestUserInput',
      });
      final listed = await harness.adapter.listSessions(
        cwd: '/work',
        cursor: 'opaque-before',
        limit: 2,
      );
      expect(listed.sessions.single.sessionId, 'thread-1');
      expect(listed.nextCursor, 'opaque-next');
      expect(listed.hasMore, isTrue);
      final transport = harness.transportFor(0);
      expect(transport.calls.first.params, <String, Object?>{
        'clientInfo': <String, Object?>{
          'name': 'qfli_studio_core',
          'title': 'QFLI Studio Core',
          'version': '1.0.0',
        },
        'capabilities': <String, Object?>{
          'experimentalApi': true,
          'requestAttestation': false,
          'requiredHumanApproval': true,
        },
      });
      expect(transport.sent.single, <String, Object?>{
        'jsonrpc': '2.0',
        'method': 'initialized',
      });
      expect(transport.calls.last.params, <String, Object?>{
        'cwd': '/work',
        'limit': 2,
        'sortDirection': 'desc',
        'cursor': 'opaque-before',
      });
      expect(transport.closed, isTrue);
      final session = await harness.adapter.openSession(listed.sessions.single);
      final page = await session.readRecentHistory(
        limit: 3,
        beforeCursor: 'opaque-item',
      );
      expect(harness.transportFor(1).calls.last.params, <String, Object?>{
        'threadId': 'thread-1',
        'limit': 3,
        'sortDirection': 'desc',
        'cursor': 'opaque-item',
      });
      expect(page.beforeCursor, 'before-first');
      expect(page.hasEarlier, isTrue);
      expect(
        page.events.every((event) => event.hasMatchingTranscriptProjection),
        isTrue,
      );
    });

    test(
      'rejects mismatched identity and cwd without replacing a thread',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        for (final identity in <AgentSessionIdentity>[
          const AgentSessionIdentity(
            hostId: 'other',
            providerId: 'codex',
            sessionId: 'thread-1',
            sourceKind: 'codex-app-server',
          ),
          const AgentSessionIdentity(
            hostId: 'local-host',
            providerId: 'codex',
            sessionId: 'thread-2',
            sourceKind: 'codex-app-server',
          ),
          const AgentSessionIdentity(
            hostId: 'local-host',
            providerId: 'claude',
            sessionId: 'thread-1',
            sourceKind: 'codex-app-server',
          ),
          const AgentSessionIdentity(
            hostId: 'local-host',
            providerId: 'codex',
            sessionId: 'thread-1',
            sourceKind: 'file',
            sourceRef: '/private/file',
          ),
        ]) {
          await expectLater(
            harness.adapter.resumeSession(
              ProtocolSessionRef(
                providerId: ref.providerId,
                sessionId: ref.sessionId,
                cwd: ref.cwd,
                title: ref.title,
                identity: identity,
              ),
            ),
            throwsArgumentError,
          );
        }
        expect(harness.factory.transports, hasLength(1));
        for (final field in <String>['id', 'cwd']) {
          harness.factory.configure = (transport) {
            transport.handleRequest = (method, params) {
              if (method == 'thread/read') {
                return <String, Object?>{
                  'thread': <String, Object?>{
                    ..._thread('thread-1'),
                    field: 'different',
                  },
                };
              }
              return transport.defaultResponse(method, params);
            };
          };
          await expectLater(
            harness.adapter.resumeSession(ref),
            throwsStateError,
          );
          expect(
            harness.factory.transports.last.calls.any(
              (call) => call.method == 'thread/resume',
            ),
            isFalse,
          );
        }
        for (final changeOnResume in <bool>[false, true]) {
          harness.factory.configure = (transport) {
            transport.handleRequest = (method, params) {
              if (method ==
                  (changeOnResume ? 'thread/resume' : 'thread/read')) {
                return <String, Object?>{
                  'thread': <String, Object?>{
                    ..._thread('thread-1'),
                    'cwd': '/elsewhere',
                  },
                };
              }
              return transport.defaultResponse(method, params);
            };
          };
          await expectLater(harness.adapter.openSession(ref), throwsStateError);
          final transport = harness.factory.transports.last;
          expect(transport.closed, isTrue);
          expect(
            transport.calls.any((call) => call.method == 'thread/start'),
            isFalse,
          );
          if (!changeOnResume) {
            expect(
              transport.calls.any((call) => call.method == 'thread/resume'),
              isFalse,
            );
          }
        }
      },
    );

    test(
      'buffers early sanitized events until the first listener in order',
      () async {
        final harness = _CodexHarness(
          configure: (transport) {
            transport.beforeRequest = (method, params) {
              if (method == 'thread/start') {
                final summary = <String>['public summary'];
                transport.emit(
                  _itemNotice(
                    threadId: 'created-thread',
                    item: <String, Object?>{
                      'type': 'reasoning',
                      'id': 'early',
                      'summary': summary,
                      'content': <String>['private chain'],
                      'encrypted_content': 'opaque-secret',
                    },
                  ),
                );
                // The pre-bind cache must own only copied public schema fields.
                summary[0] = 'private chain';
                transport.emit(
                  _itemNotice(
                    threadId: 'created-thread',
                    item: <String, Object?>{
                      'type': 'unknown',
                      'id': 'unknown',
                      'text': 'opaque-secret',
                      'encrypted_content': 'opaque-secret',
                    },
                  ),
                );
              }
            };
          },
        );
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        transport.emit(
          _itemNotice(
            threadId: 'created-thread',
            item: <String, Object?>{
              'type': 'agentMessage',
              'id': 'second',
              'text': 'answer',
              'phase': 'final_answer',
              'encrypted_content': 'opaque-secret',
            },
          ),
        );
        await pumpEventQueue();
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        await pumpEventQueue();
        expect(events.map((event) => event.conversationEvent.text), <String>[
          'public summary',
          'answer',
        ]);
        expect(
          events.every((event) => event.hasMatchingTranscriptProjection),
          isTrue,
        );
        final projection = _serializeEvents(events);
        expect(projection, isNot(contains('private chain')));
        expect(projection, isNot(contains('opaque-secret')));
        expect(projection, isNot(contains('encrypted_content')));
        await subscription.cancel();
      },
    );

    test('keeps notifications emitted while a saved thread resumes', () async {
      final harness = _CodexHarness(
        configure: (transport) {
          transport.beforeRequest = (method, params) {
            if (method != 'thread/resume') return;
            transport.emit(
              _itemNotice(
                threadId: 'thread-1',
                item: <String, Object?>{
                  'id': 'early-resume',
                  'type': 'agentMessage',
                  'text': 'early answer',
                },
              ),
            );
          };
        },
      );
      addTearDown(harness.adapter.dispose);
      final ref = (await harness.adapter.listSessions(
        cwd: '/work',
      )).sessions.single;
      final session = await harness.adapter.resumeSession(ref);
      await pumpEventQueue();
      final events = <ProtocolEvent>[];
      final subscription = session.events.listen(events.add);
      await pumpEventQueue();
      expect(events.single.conversationEvent.text, 'early answer');
      await subscription.cancel();
    });

    test(
      'bounds sanitized notifications before a new identity is bound',
      () async {
        final harness = _CodexHarness(
          configure: (transport) {
            transport.beforeRequest = (method, params) {
              if (method != 'thread/start') return;
              for (var i = 0; i < 513; i++) {
                transport.emit(
                  _itemNotice(
                    threadId: 'created-thread',
                    item: <String, Object?>{
                      'id': 'early-$i',
                      'type': 'agentMessage',
                      'text': 'visible',
                      'encrypted_content': 'opaque-secret',
                    },
                  ),
                );
              }
            };
          },
        );
        addTearDown(harness.adapter.dispose);
        await expectLater(
          harness.adapter.createSession(cwd: '/work'),
          throwsStateError,
        );
        expect(harness.transportFor(0).closed, isTrue);
      },
    );

    test(
      'bounds events before the first listener and reports overflow',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        for (var i = 0; i < 513; i++) {
          transport.emit(
            _itemNotice(
              threadId: 'created-thread',
              item: <String, Object?>{
                'type': 'agentMessage',
                'id': 'item-$i',
                'text': 'visible',
              },
            ),
          );
        }
        await pumpEventQueue();
        final errors = <Object>[];
        final subscription = session.events.listen((_) {}, onError: errors.add);
        await pumpEventQueue();
        expect(
          errors.whereType<ProtocolReplayOverflowException>(),
          hasLength(1),
        );
        expect(transport.closed, isTrue);
        await subscription.cancel();
      },
    );

    test(
      'uses official file approval and question methods with exact wire IDs',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.resumeSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(<String, Object?>{
          'id': 20,
          'method': 'item/fileChange/requestApproval',
          'params': <String, Object?>{
            'threadId': 'thread-1',
            'turnId': 'turn-1',
            'itemId': 'file',
            'startedAtMs': 100,
            'reason': 'Write file',
          },
        });
        transport.emit(_question(id: '20'));
        await pumpEventQueue();
        expect(events, hasLength(2));
        final approval = events.first.permissionRequest!;
        expect(session.capabilities.permissionKinds, contains(approval.kind));
        expect(events.first.transcriptEvent!.options, approval.decisions);
        final question = events.last.questionRequest!;
        expect(question.options, <String>['Keep', 'Change']);
        await session.respond(
          ProtocolPermissionDecision(
            requestId: approval.requestId,
            decision: 'acceptForSession',
          ),
        );
        await session.respond(
          ProtocolPermissionDecision(
            requestId: question.requestId,
            decision: 'Keep',
          ),
        );
        final replies = transport.sent
            .where((value) => value.containsKey('result'))
            .toList();
        expect(replies, <Map<String, Object?>>[
          <String, Object?>{
            'jsonrpc': '2.0',
            'id': 20,
            'result': <String, Object?>{'decision': 'acceptForSession'},
          },
          <String, Object?>{
            'jsonrpc': '2.0',
            'id': '20',
            'result': <String, Object?>{
              'answers': <String, Object?>{
                'question-1': <String, Object?>{
                  'answers': <String>['Keep'],
                },
              },
            },
          },
        ]);
        await session.respond(
          ProtocolPermissionDecision(
            requestId: question.requestId,
            decision: 'Change',
          ),
        );
        expect(
          transport.sent.where((value) => value.containsKey('result')),
          hasLength(2),
        );
        await subscription.cancel();
      },
    );

    test(
      'consumed approvals and questions retire once even when response writes fail',
      () async {
        for (final kind in <String>['command', 'file', 'question']) {
          for (final id in <Object>[1, '1']) {
            for (final failWrite in <bool>[false, true]) {
              final harness = _CodexHarness();
              addTearDown(harness.adapter.dispose);
              final ref = (await harness.adapter.listSessions(
                cwd: '/work',
              )).sessions.single;
              final session = await harness.adapter.resumeSession(ref);
              final transport = harness.transportFor(1);
              final events = <ProtocolEvent>[];
              final subscription = session.events.listen(events.add);
              final frame = kind == 'question'
                  ? _question(id: id)
                  : _approval(id: id, itemId: 'command');
              if (kind == 'file') {
                frame['method'] = 'item/fileChange/requestApproval';
              }
              transport.emit(frame);
              await pumpEventQueue();
              final request = events.single;
              final decision = ProtocolPermissionDecision(
                requestId: request.transcriptEvent!.requestId!,
                decision: kind == 'question' ? 'Keep' : 'accept',
              );
              await session.respond(
                ProtocolPermissionDecision(
                  requestId: decision.requestId,
                  decision: 'not-advertised',
                ),
              );
              expect(events, hasLength(1));
              transport.beforeSend = (_) {
                // Every observer sees the exact control retired before I/O,
                // even if that write then throws or remains in flight.
                expect(events, hasLength(2));
                final resolved = events.last;
                expect(
                  resolved.conversationEvent.id,
                  request.conversationEvent.id,
                );
                expect(
                  resolved.conversationEvent.at,
                  request.conversationEvent.at,
                );
                expect(
                  resolved.conversationEvent.text,
                  request.conversationEvent.text,
                );
                expect(
                  resolved.conversationEvent.status,
                  AgentEventStatus.completed,
                );
                expect(resolved.transcriptEvent!.requestId, isNull);
                expect(resolved.transcriptEvent!.options, isEmpty);
                expect(resolved.permissionRequest, isNull);
                expect(resolved.questionRequest, isNull);
                expect(resolved.hasMatchingTranscriptProjection, isTrue);
              };
              if (failWrite) transport.sendError = StateError('write failed');
              final responding = session.respond(decision);
              if (failWrite) {
                await expectLater(responding, throwsStateError);
              } else {
                await responding;
              }
              expect(events, hasLength(2));
              transport.emit(<String, Object?>{
                'method': 'serverRequest/resolved',
                'params': <String, Object?>{
                  'threadId': 'thread-1',
                  'requestId': id,
                },
              });
              await session.respond(decision);
              await pumpEventQueue();
              expect(events, hasLength(2));
              final responses = transport.sent
                  .where((value) => value.containsKey('result'))
                  .toList(growable: false);
              expect(responses, hasLength(1));
              expect(responses.single['id'], id);
              expect(responses.single['id'].runtimeType, id.runtimeType);
              await subscription.cancel();
            }
          }
        }
      },
    );

    test(
      'rejects cross-session requests and one-time approval escalation',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final first = await harness.adapter.openSession(ref);
        final second = await harness.adapter.openSession(ref);
        final events = <ProtocolEvent>[];
        final subscription = first.events.listen(events.add);
        final transport = harness.transportFor(1);
        final wrong = _approval(id: 'wrong', itemId: 'foreign');
        (wrong['params'] as Map)['threadId'] = 'other-thread';
        transport.emit(wrong);
        final human = _approval(id: 7, itemId: 'human');
        (human['params'] as Map)['kind'] = 'humanCommand';
        transport.emit(human);
        await pumpEventQueue();
        expect(events, hasLength(1));
        final request = events.single.permissionRequest!;
        expect(request.decisions, <String>['accept', 'decline', 'cancel']);
        final decision = ProtocolPermissionDecision(
          requestId: request.requestId,
          decision: 'accept',
        );
        await second.respond(decision);
        expect(
          harness
              .transportFor(2)
              .sent
              .where((value) => value.containsKey('result')),
          isEmpty,
        );
        await first.respond(
          ProtocolPermissionDecision(
            requestId: request.requestId,
            decision: 'acceptForSession',
          ),
        );
        expect(
          transport.sent.where((value) => value.containsKey('result')),
          isEmpty,
        );
        await Future.wait(<Future<void>>[
          first.respond(decision),
          first.respond(decision),
        ]);
        expect(
          transport.sent.where((value) => value.containsKey('result')),
          hasLength(1),
        );
        await subscription.cancel();
      },
    );

    test(
      'bounds history pages and item output without exposing private errors',
      () async {
        final harness = _CodexHarness(maxOutputChars: 8);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        final errors = <Object>[];
        final subscription = session.events.listen((_) {}, onError: errors.add);
        transport.emit(<String, Object?>{
          'method': 'item/agentMessage/delta',
          'params': <String, Object?>{
            'threadId': 'created-thread',
            'turnId': 'turn-1',
            'itemId': 'item',
            'delta': '123456789',
            'encrypted_content': 'opaque-secret',
          },
        });
        await pumpEventQueue();
        expect(errors, hasLength(1));
        expect(errors.single.toString(), isNot(contains('opaque-secret')));
        expect(transport.closed, isTrue);
        await subscription.cancel();

        final bounded = _CodexHarness();
        addTearDown(bounded.adapter.dispose);
        final ref = (await bounded.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final opened = await bounded.adapter.openSession(ref);
        final before = bounded.transportFor(1).calls.length;
        await expectLater(opened.readRecentHistory(limit: 0), throwsRangeError);
        await expectLater(
          opened.readRecentHistory(limit: 201),
          throwsRangeError,
        );
        expect(bounded.transportFor(1).calls.length, before);
        await expectLater(
          opened.readRecentHistory(limit: 1),
          throwsA(isA<ProtocolHistoryLimitException>()),
        );
      },
    );

    test('sanitizes RPC, transport and unsupported-schema failures', () async {
      final harness = _CodexHarness();
      addTearDown(harness.adapter.dispose);
      final ref = (await harness.adapter.listSessions(
        cwd: '/work',
      )).sessions.single;
      final session = await harness.adapter.openSession(ref);
      final transport = harness.transportFor(1);
      transport.handleRequest = (method, params) {
        throw const ProtocolRpcException(
          code: -32601,
          message: 'encrypted_content opaque-secret',
        );
      };
      await expectLater(
        session.readRecentHistory(),
        throwsA(
          isA<ProtocolRpcException>()
              .having((error) => error.code, 'code', -32601)
              .having(
                (error) => error.toString(),
                'sanitized error',
                isNot(contains('opaque-secret')),
              ),
        ),
      );
      transport.handleRequest = (method, params) {
        throw const FormatException('bad', 'encrypted_content opaque-secret');
      };
      await expectLater(
        session.sendPrompt('hello'),
        throwsA(
          isA<StateError>().having(
            (error) => error.toString(),
            'sanitized error',
            isNot(contains('opaque-secret')),
          ),
        ),
      );
      final errors = <Object>[];
      final subscription = session.events.listen((_) {}, onError: errors.add);
      transport.emitError(
        const FormatException('bad', 'encrypted_content opaque-secret'),
      );
      await pumpEventQueue();
      expect(errors.single.toString(), isNot(contains('opaque-secret')));
      expect(transport.closed, isTrue);
      await subscription.cancel();
    });

    test(
      'invalidates provider-resolved approvals without sending a response',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.openSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(_approval(id: 1, itemId: 'number'));
        transport.emit(_approval(id: '1', itemId: 'string'));
        await pumpEventQueue();
        // On the next frame the UI must retire only the numeric request.
        final requests = List<ProtocolEvent>.of(events);
        transport.emit(<String, Object?>{
          'method': 'serverRequest/resolved',
          'params': <String, Object?>{'threadId': 'other', 'requestId': 1},
        });
        expect(events, hasLength(2));
        transport.emit(<String, Object?>{
          'method': 'serverRequest/resolved',
          'params': <String, Object?>{'threadId': 'thread-1', 'requestId': 1},
        });
        await pumpEventQueue();
        final resolved = events.last;
        expect(events, hasLength(3));
        expect(
          resolved.conversationEvent.id,
          requests.first.conversationEvent.id,
        );
        expect(resolved.conversationEvent.status, AgentEventStatus.completed);
        expect(resolved.transcriptEvent!.requestId, isNull);
        expect(resolved.transcriptEvent!.options, isEmpty);
        expect(resolved.hasMatchingTranscriptProjection, isTrue);
        for (final event in requests) {
          await session.respond(
            ProtocolPermissionDecision(
              requestId: event.permissionRequest!.requestId,
              decision: 'accept',
            ),
          );
        }
        final replies = transport.sent.where(
          (value) => value.containsKey('result'),
        );
        expect(replies, hasLength(1));
        expect(replies.single['id'], '1');
        await subscription.cancel();
      },
    );

    test(
      'retires string file approvals without consuming numeric command requests',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.resumeSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(_approval(id: 1, itemId: 'number'));
        final file = _approval(id: '1', itemId: 'file')
          ..['method'] = 'item/fileChange/requestApproval';
        transport.emit(file);
        await pumpEventQueue();
        final numberRequest = events.first.permissionRequest!;
        final fileEvent = events.last;
        transport.emit(<String, Object?>{
          'method': 'serverRequest/resolved',
          'params': <String, Object?>{'threadId': 'thread-1', 'requestId': '1'},
        });
        await pumpEventQueue();
        expect(
          events.last.conversationEvent.id,
          fileEvent.conversationEvent.id,
        );
        expect(
          events.last.conversationEvent.status,
          AgentEventStatus.completed,
        );
        expect(events.last.conversationEvent.toolName, 'fileChange');
        expect(events.last.transcriptEvent!.requestId, isNull);
        final count = events.length;
        transport.emit(<String, Object?>{
          'method': 'serverRequest/resolved',
          'params': <String, Object?>{'threadId': 'thread-1', 'requestId': '1'},
        });
        await pumpEventQueue();
        expect(events, hasLength(count));
        await session.respond(
          ProtocolPermissionDecision(
            requestId: fileEvent.permissionRequest!.requestId,
            decision: 'accept',
          ),
        );
        expect(
          transport.sent.where((frame) => frame.containsKey('result')),
          isEmpty,
        );
        await session.respond(
          ProtocolPermissionDecision(
            requestId: numberRequest.requestId,
            decision: 'decline',
          ),
        );
        final reply = transport.sent.singleWhere(
          (frame) => frame.containsKey('result'),
        );
        expect(reply['id'], 1);
        expect(reply['result'], <String, Object?>{'decision': 'decline'});
        await subscription.cancel();
      },
    );

    test(
      'turn completion retires pending controls on their original event rows',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.resumeSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(_approval(id: 1, itemId: 'pending'));
        await pumpEventQueue();
        final request = events.single;
        transport.emit(<String, Object?>{
          'method': 'turn/completed',
          'params': <String, Object?>{
            'threadId': 'thread-1',
            'turn': <String, Object?>{'id': 'turn-1', 'status': 'interrupted'},
          },
        });
        await pumpEventQueue();
        expect(events, hasLength(3));
        expect(events[1].conversationEvent.id, request.conversationEvent.id);
        expect(events[1].conversationEvent.status, AgentEventStatus.completed);
        expect(events[1].transcriptEvent!.requestId, isNull);
        expect(
          events.last.conversationEvent.status,
          AgentEventStatus.cancelled,
        );
        await session.respond(
          ProtocolPermissionDecision(
            requestId: request.permissionRequest!.requestId,
            decision: 'accept',
          ),
        );
        expect(
          transport.sent.where((frame) => frame.containsKey('result')),
          isEmpty,
        );
        await subscription.cancel();
      },
    );

    test(
      'publishes acknowledged turn activity and interrupts that exact thread and turn',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final ref = (await harness.adapter.listSessions(
          cwd: '/work',
        )).sessions.single;
        final session = await harness.adapter.resumeSession(ref);
        final transport = harness.transportFor(1);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        await session.sendPrompt('continue this thread');
        final started = events.single.conversationEvent;
        expect(started.kind, AgentEventKind.system);
        expect(started.status, AgentEventStatus.running);
        expect(started.turnId, 'turn-running');
        await session.interrupt();
        expect(transport.calls.last.method, 'turn/interrupt');
        expect(transport.calls.last.params, <String, Object?>{
          'threadId': 'thread-1',
          'turnId': 'turn-running',
        });
        transport.emit(<String, Object?>{
          'method': 'turn/completed',
          'params': <String, Object?>{
            'threadId': 'thread-1',
            'turn': <String, Object?>{
              'id': 'turn-running',
              'status': 'interrupted',
            },
          },
        });
        expect(events.last.conversationEvent.id, started.id);
        expect(
          events.last.conversationEvent.status,
          AgentEventStatus.cancelled,
        );
        await subscription.cancel();
      },
    );

    test(
      'does not resurrect a turn completed before turn/start replies',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.beforeRequest = (method, params) {
          if (method != 'turn/start') return;
          for (final phase in <String>['started', 'completed']) {
            transport.emit(<String, Object?>{
              'method': 'turn/$phase',
              'params': <String, Object?>{
                'threadId': 'created-thread',
                'turn': <String, Object?>{
                  'id': 'turn-running',
                  'status': phase == 'started' ? 'inProgress' : 'completed',
                },
              },
            });
          }
        };
        await session.sendPrompt('hello');
        await expectLater(session.interrupt(), throwsStateError);
        expect(
          transport.calls.any((call) => call.method == 'turn/interrupt'),
          isFalse,
        );
        expect(events, hasLength(2));
        await subscription.cancel();
      },
    );

    test(
      'rejects unrepresentable questions without retaining secret text',
      () async {
        for (final secret in <bool>[false, true]) {
          final harness = _CodexHarness();
          addTearDown(harness.adapter.dispose);
          final ref = (await harness.adapter.listSessions(
            cwd: '/work',
          )).sessions.single;
          final session = await harness.adapter.openSession(ref);
          final transport = harness.transportFor(1);
          final errors = <Object>[];
          final events = <ProtocolEvent>[];
          final subscription = session.events.listen(
            events.add,
            onError: errors.add,
          );
          final request = _question(id: 'unsupported');
          final questions = (request['params'] as Map)['questions'] as List;
          if (secret) {
            (questions.single as Map)['isSecret'] = true;
            (questions.single as Map)['question'] = 'opaque-secret';
          } else {
            questions.add(Map<String, Object?>.from(questions.single as Map));
          }
          transport.emit(request);
          await pumpEventQueue();
          expect(events, isEmpty);
          expect(errors.single, isA<ProtocolCapabilityException>());
          expect(errors.single.toString(), isNot(contains('opaque-secret')));
          expect(
            transport.sent.where((value) => value.containsKey('result')),
            isEmpty,
          );
          expect(transport.closed, isTrue);
          await subscription.cancel();
        }
      },
    );

    test(
      'projects plans, file diffs and commands through both typed views',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(
          _itemNotice(
            threadId: 'created-thread',
            item: <String, Object?>{
              'id': 'file',
              'type': 'fileChange',
              'status': 'completed',
              'changes': <Object?>[
                <String, Object?>{
                  'path': 'lib/example.dart',
                  'diff': '@@ -1 +1 @@\n-old\n+new',
                },
              ],
            },
          ),
        );
        transport.emit(
          _itemNotice(
            threadId: 'created-thread',
            item: <String, Object?>{
              'id': 'command',
              'type': 'commandExecution',
              'status': 'failed',
              'command': 'example --fixed',
              'aggregatedOutput': 'command output',
              'durationMs': 90,
            },
          ),
        );
        transport.emit(<String, Object?>{
          'method': 'turn/plan/updated',
          'params': <String, Object?>{
            'threadId': 'created-thread',
            'turnId': 'turn-1',
            'plan': <Object?>[
              <String, Object?>{'step': 'Inspect', 'status': 'completed'},
              <String, Object?>{'step': 'Edit', 'status': 'inProgress'},
            ],
          },
        });
        await pumpEventQueue();
        final file = events[0].conversationEvent.files.single;
        expect(file.path, 'lib/example.dart');
        expect(file.diff, '@@ -1 +1 @@\n-old\n+new');
        expect(file.additions, isNull);
        expect(file.deletions, isNull);
        expect(events[1].command, 'example --fixed');
        expect(events[1].conversationEvent.status, AgentEventStatus.error);
        expect(events[1].conversationEvent.durationMs, 90);
        expect(
          events[2].conversationEvent.plan.map((step) => step.status),
          <AgentEventStatus>[
            AgentEventStatus.completed,
            AgentEventStatus.running,
          ],
        );
        expect(
          events.every((event) => event.hasMatchingTranscriptProjection),
          isTrue,
        );
        await subscription.cancel();
      },
    );

    test(
      'projects only public reasoning on live and unknown item paths',
      () async {
        final harness = _CodexHarness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final transport = harness.transportFor(0);
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        transport.emit(
          _itemNotice(
            threadId: 'created-thread',
            item: <String, Object?>{
              'type': 'reasoning',
              'id': 'reason',
              'summary': <String>['visible summary'],
              'content': <String>['private chain'],
              'encrypted_content': 'opaque-secret',
            },
          ),
        );
        transport.emit(
          _itemNotice(
            threadId: 'created-thread',
            item: <String, Object?>{
              'type': 'unknown',
              'id': 'unknown',
              'text': 'opaque-secret',
              'encrypted_content': 'opaque-secret',
            },
          ),
        );
        transport.emit(<String, Object?>{
          'method': 'item/reasoning/textDelta',
          'params': <String, Object?>{
            'threadId': 'created-thread',
            'turnId': 'turn-1',
            'itemId': 'private',
            'delta': 'private chain',
          },
        });
        await pumpEventQueue();
        expect(events, hasLength(1));
        expect(events.single.conversationEvent.text, 'visible summary');
        final serialized = _serializeEvents(events);
        expect(serialized, isNot(contains('encrypted_content')));
        expect(serialized, isNot(contains('opaque-secret')));
        expect(serialized, isNot(contains('private chain')));
        await subscription.cancel();
      },
    );
  });
}

Future<Object?> _startLifecycleOperation(
  CodexAppServerAdapter adapter,
  String operation,
) {
  const ref = ProtocolSessionRef(
    providerId: 'codex',
    sessionId: 'thread-1',
    cwd: '/work',
    title: 'Saved thread',
    identity: AgentSessionIdentity(
      hostId: 'local-host',
      providerId: 'codex',
      sessionId: 'thread-1',
      sourceKind: 'codex-app-server',
    ),
  );
  return switch (operation) {
    'initialize' => adapter.initialize(),
    'list' => adapter.listSessions(cwd: '/work'),
    'global' => adapter.listGlobalSessions(workingDirectory: '/launch'),
    'create' => adapter.createSession(cwd: '/work'),
    'open' => adapter.openSession(ref),
    'resume' => adapter.resumeSession(ref),
    _ => throw ArgumentError.value(operation, 'operation'),
  };
}

String _serializeEvents(List<ProtocolEvent> events) => jsonEncode(<Object?>[
  for (final event in events)
    <String, Object?>{
      'conversation': event.conversationEvent.toJson(),
      'transcript': event.transcriptEvent?.text,
      'command': event.command,
      'permission': event.permissionRequest?.displaySummary,
      'question': event.questionRequest?.prompt,
    },
]);

Map<String, Object?> _itemNotice({
  required String threadId,
  required Map<String, Object?> item,
}) => <String, Object?>{
  'method': 'item/completed',
  'params': <String, Object?>{
    'threadId': threadId,
    'turnId': 'turn-1',
    'item': item,
    'completedAtMs': 40,
  },
};

Map<String, Object?> _question({required Object id}) => <String, Object?>{
  'id': id,
  'method': 'item/tool/requestUserInput',
  'params': <String, Object?>{
    'threadId': 'thread-1',
    'turnId': 'turn-1',
    'itemId': 'question',
    'isBlocking': true,
    'autoResolutionMs': null,
    'questions': <Object?>[
      <String, Object?>{
        'id': 'question-1',
        'header': 'Choice',
        'question': 'Which change?',
        'isSecret': false,
        'isOther': false,
        'options': <Object?>[
          <String, Object?>{'label': 'Keep', 'description': 'Keep current'},
          <String, Object?>{'label': 'Change', 'description': 'Apply change'},
        ],
      },
    ],
  },
};

Map<String, Object?> _approval({required Object id, required String itemId}) =>
    <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      'method': 'item/commandExecution/requestApproval',
      'params': <String, Object?>{
        'kind': 'command',
        'threadId': 'thread-1',
        'turnId': 'turn-1',
        'itemId': itemId,
        'startedAtMs': 100,
        'command': 'git status',
      },
    };

class _CodexHarness {
  _CodexHarness({
    void Function(_FakeTransport)? configure,
    int maxOutputChars = 256 * 1024,
  }) {
    resolver = _FakeResolver();
    factory = _FakeFactory(configure: configure);
    adapter = CodexAppServerAdapter(
      resolver: resolver,
      transportFactory: factory,
      hostId: 'local-host',
      maxOutputChars: maxOutputChars,
    );
  }

  late final _FakeResolver resolver;
  late final _FakeFactory factory;
  late final CodexAppServerAdapter adapter;

  _FakeTransport transportFor(int index) => factory.transports[index];
}

class _FakeResolver implements CliToolResolver {
  int resolveCalls = 0;
  int invocationCalls = 0;
  Future<void>? resolveDelay;
  Future<void>? invocationDelay;
  Completer<void>? resolveEntered;
  Completer<void>? invocationEntered;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    resolveCalls++;
    resolveEntered?.complete();
    final delay = resolveDelay;
    if (delay != null) await delay;
    return CliToolResult(
      id: tool.id,
      status: CliDiscoveryStatus.available,
      resolvedPath: '/tools/codex',
      version: 'codex 0.173.0',
      pathSource: CliPathSource.system,
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    invocationCalls++;
    invocationEntered?.complete();
    final delay = invocationDelay;
    if (delay != null) await delay;
    return CliToolInvocation(
      id: tool.id,
      executable: '/tools/codex',
      arguments: List<String>.unmodifiable(arguments),
      workingDirectory: workingDirectory,
      environment: const <String, String>{'PATH': '/tools'},
      runInShell: false,
      support: CliInvocationSupport.supported,
    );
  }
}

class _FakeFactory implements ProtocolTransportFactory {
  _FakeFactory({this.configure});

  void Function(_FakeTransport)? configure;
  Future<void>? startDelay;
  Completer<void>? startEntered;
  final List<_FakeTransport> transports = <_FakeTransport>[];
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];

  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    invocations.add(invocation);
    final transport = _FakeTransport();
    configure?.call(transport);
    transports.add(transport);
    startEntered?.complete();
    final delay = startDelay;
    if (delay != null) await delay;
    return transport;
  }
}

class _FakeCall {
  const _FakeCall(this.method, this.params);

  final String method;
  final Object? params;
}

class _FakeTransport implements ProtocolTransport {
  final StreamController<Object?> _messages =
      StreamController<Object?>.broadcast(sync: true);
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );
  final List<_FakeCall> calls = <_FakeCall>[];
  final List<Map<String, Object?>> sent = <Map<String, Object?>>[];
  bool closed = false;
  int closeCalls = 0;
  Object? closeError;
  Object? sendError;
  void Function(Object jsonValue)? beforeSend;
  FutureOr<Object?> Function(String method, Object? params)? handleRequest;
  void Function(String method, Object? params)? beforeRequest;

  @override
  Stream<Object?> get messages => _messages.stream;

  @override
  Stream<String> get stderr => _stderr.stream;

  @override
  Future<int> get exitCode async => 0;

  @override
  Future<void> send(Object jsonValue) async {
    sent.add(Map<String, Object?>.from(jsonValue as Map));
    beforeSend?.call(jsonValue);
    final error = sendError;
    if (error != null) throw error;
  }

  @override
  Future<Object?> request(String method, {Object? params}) async {
    calls.add(_FakeCall(method, params));
    beforeRequest?.call(method, params);
    if (handleRequest != null) return handleRequest!(method, params);
    return defaultResponse(method, params);
  }

  Object? defaultResponse(String method, Object? params) {
    switch (method) {
      case 'initialize':
        return <String, Object?>{
          'userAgent': 'codex/0.173.0',
          'codexHome': '/home/codex',
          'platformFamily': 'unix',
          'platformOs': 'linux',
        };
      case 'thread/list':
        return <String, Object?>{
          'data': <Object?>[_thread('thread-1')],
          'nextCursor': null,
          'backwardsCursor': null,
        };
      case 'thread/read':
        return <String, Object?>{'thread': _thread('thread-1')};
      case 'thread/resume':
        return <String, Object?>{'thread': _thread('thread-1'), 'cwd': '/work'};
      case 'thread/start':
        return <String, Object?>{
          'thread': _thread('created-thread'),
          'cwd': '/work',
        };
      case 'thread/name/set':
        return <String, Object?>{};
      case 'thread/items/list':
        return <String, Object?>{
          'data': <Object?>[
            <String, Object?>{
              'turnId': 'turn-1',
              'startedAtMs': 30,
              'completedAtMs': 40,
              'item': <String, Object?>{
                'type': 'reasoning',
                'id': 'reason-1',
                'summary': <String>['visible reasoning summary'],
                'content': <String>['private chain'],
                'encrypted_content': 'opaque-secret',
              },
            },
            <String, Object?>{
              'turnId': 'turn-1',
              'startedAtMs': 10,
              'completedAtMs': 20,
              'item': <String, Object?>{
                'type': 'agentMessage',
                'id': 'assistant-1',
                'text': 'visible answer',
                'phase': 'final_answer',
                'encrypted_content': 'opaque-secret',
              },
            },
          ],
          'nextCursor': 'before-first',
          'backwardsCursor': 'before-first',
        };
      case 'turn/start':
        return <String, Object?>{
          'turn': <String, Object?>{
            'id': 'turn-running',
            'status': 'inProgress',
            'items': <Object?>[],
          },
        };
      case 'turn/interrupt':
        return <String, Object?>{};
      default:
        throw StateError('Unexpected fake Codex method: $method');
    }
  }

  void emit(Object value) => _messages.add(value);

  void emitError(Object error) => _messages.addError(error);

  @override
  Future<void> close() async {
    closeCalls++;
    if (closed) return;
    closed = true;
    await _messages.close();
    await _stderr.close();
    final error = closeError;
    if (error != null) throw error;
  }
}

Map<String, Object?> _thread(String id) => <String, Object?>{
  'id': id,
  'sessionId': 'session-$id',
  'preview': id,
  'name': id,
  'cwd': '/work',
  'updatedAt': 1,
  'turns': <Object?>[],
};
