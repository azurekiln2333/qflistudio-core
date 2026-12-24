@Timeout(Duration(seconds: 20))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_store.dart';
import 'package:qfli_studio_core/harness/cli_tools/windows_environment.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/harness_provider.dart';
import 'package:qfli_studio_core/harness/local/local_harness_host.dart';
import 'package:qfli_studio_core/harness/local/protocol_transcript.dart';
import 'package:qfli_studio_core/harness/local/provider_registry.dart';
import 'package:qfli_studio_core/harness/protocol/adapter_registry.dart';
import 'package:qfli_studio_core/harness/protocol/claude.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';

import '../protocol/protocol_adapter_fakes.dart';
import 'support/fake_pty.dart';

const _claudeId = '12345678-1234-4234-8234-123456789012';
const _acpSessionId = 'ses_exact_acp_1';

void main() {
  group('local production protocol wiring', () {
    test(
      'default registry lists, resumes and shares Codex without a PTY',
      () async {
        final resolver = _Resolver('codex');
        final factory = _codexFactory();
        final launcher = FakePtyLauncher(allocatesTerminal: false);
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
          protocolWorkingDirectory: Directory.current.path,
        );
        addTearDown(host.dispose);
        final providers = await host.providers();
        expect(providers.single.available, isTrue);
        expect(
          factory.transports,
          isEmpty,
          reason: 'provider rows do not start a child',
        );

        await host.refreshLogSessions();
        final rows = await host.watchSessions().first;
        expect(rows, hasLength(1));
        expect(rows.single.capabilities, contains(HarnessCapability.prompt));
        final first = await host.open(rows.single.id);
        final second = await host.openView(rows.single.id);
        expect(first, isNot(same(second)));
        expect(
          (first as HarnessBoundSessionHandle).sessionIdentity.sessionId,
          'opaque:thread/1',
        );
        expect(first.terminal, isNull);
        expect(launcher.launches, isEmpty);
        expect(
          factory.transports,
          hasLength(3),
          reason: 'two list-only refresh children and one shared runtime',
        );
        for (final listTransport in factory.transports.take(2)) {
          expect(listTransport.calls.map((call) => call.method), <String>[
            'initialize',
            'thread/list',
          ]);
        }
        final runtimeTransport = factory.transports.last;
        expect(runtimeTransport.calls.map((call) => call.method), <String>[
          'initialize',
          'thread/read',
          'thread/resume',
          'thread/items/list',
          'thread/items/list',
        ]);
        expect(
          runtimeTransport.calls.where(
            (call) => call.method == 'thread/resume',
          ),
          hasLength(1),
        );
        final page = await (first as HarnessPagedTranscriptHandle)
            .readTranscriptPage();
        expect(page.events.single.text, 'provider answer');
        expect(runtimeTransport.calls.map((call) => call.method), <String>[
          'initialize',
          'thread/read',
          'thread/resume',
          'thread/items/list',
          'thread/items/list',
          'thread/items/list',
        ]);
        expect(page.events.single.conversationEvent!.text, 'provider answer');
        expect(resolver.invocations, hasLength(3));
        expect(
          resolver.invocations.every(
            (call) => call.environment['PATH']!.startsWith('/fresh/'),
          ),
          isTrue,
        );
        expect(
          resolver.invocations.every(
            (call) => call.arguments.join(' ') == 'app-server --stdio',
          ),
          isTrue,
        );
        const prompt = r'literal & $(not a shell command)';
        await first.detach();
        expect(factory.transports.last.closeCount, 0);
        await second.sendPrompt(prompt);
        expect(factory.transports.last.calls.last.method, 'turn/start');
        expect(
          jsonEncode(factory.transports.last.calls.last.params),
          contains(prompt),
        );
        expect(
          resolver.invocations.last.arguments.join(' '),
          isNot(contains(prompt)),
        );
        await second.detach();
        expect(factory.transports.last.closeCount, 0);
        await host.dispose();
        expect(factory.transports.last.closeCount, 1);
      },
    );

    test(
      'Codex activity survives item completion until its exact turn completes',
      () async {
        final factory = _codexFactory();
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolResolver: _Resolver('codex'),
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        final handle = await host.openView(row.id);
        await handle.sendPrompt('continue exact thread');
        expect(handle.status.value, HarnessSessionStatus.working);
        final transport = factory.transports.last;
        transport.emit(<String, Object?>{
          'method': 'item/completed',
          'params': <String, Object?>{
            'threadId': 'opaque:thread/1',
            'turnId': 'turn-live',
            'item': <String, Object?>{
              'id': 'tool',
              'type': 'commandExecution',
              'command': 'git status',
              'status': 'completed',
            },
          },
        });
        await pumpEventQueue();
        expect(handle.status.value, HarnessSessionStatus.working);
        await handle.stop();
        expect(transport.calls.last.method, 'turn/interrupt');
        expect(transport.calls.last.params, <String, Object?>{
          'threadId': 'opaque:thread/1',
          'turnId': 'turn-live',
        });
        transport.emit(<String, Object?>{
          'method': 'turn/completed',
          'params': <String, Object?>{
            'threadId': 'opaque:thread/1',
            'turn': <String, Object?>{
              'id': 'turn-live',
              'status': 'interrupted',
            },
          },
        });
        await pumpEventQueue();
        expect(handle.status.value, HarnessSessionStatus.idle);
        await handle.detach();
      },
    );

    test(
      'Codex resolved controls retire across independent leases without a wire reply',
      () async {
        final factory = _codexFactory();
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolResolver: _Resolver('codex'),
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        final first = await host.openView(row.id);
        final second = await host.openView(row.id);
        final events = <TranscriptEvent>[];
        final secondEvents = <TranscriptEvent>[];
        final subscription = first.transcript!.listen(events.add);
        final secondSubscription = second.transcript!.listen(secondEvents.add);
        await pumpEventQueue();
        events.clear();
        secondEvents.clear();
        final transport = factory.transports.last;
        transport.emit(<String, Object?>{
          'method': 'turn/started',
          'params': <String, Object?>{
            'threadId': 'opaque:thread/1',
            'turn': <String, Object?>{
              'id': 'turn-live',
              'status': 'inProgress',
            },
          },
        });
        await pumpEventQueue();
        events.clear();
        secondEvents.clear();
        for (final id in <Object>[1, '1']) {
          transport.emit(<String, Object?>{
            'id': id,
            'method': id is int
                ? 'item/commandExecution/requestApproval'
                : 'item/fileChange/requestApproval',
            'params': <String, Object?>{
              'threadId': 'opaque:thread/1',
              'turnId': 'turn-live',
              'itemId': id is int ? 'command' : 'file',
              'startedAtMs': 100,
              'command': 'git status',
              'reason': 'Write file',
            },
          });
        }
        await pumpEventQueue();
        expect(events, hasLength(2));
        final number = events.first;
        final string = events.last;
        expect(number.requestId, isNot(string.requestId));
        expect(first.status.value, HarnessSessionStatus.blocked);
        for (final id in <Object>[1, '1']) {
          final request = id is int ? number : string;
          transport.emit(<String, Object?>{
            'method': 'serverRequest/resolved',
            'params': <String, Object?>{
              'threadId': 'opaque:thread/1',
              'requestId': id,
            },
          });
          await pumpEventQueue();
          expect(events.last.id, request.id);
          expect(events.last.requestId, isNull);
          expect(events.last.options, isEmpty);
          expect(
            events.last.conversationEvent!.status,
            AgentEventStatus.completed,
          );
          expect(secondEvents.last.id, request.id);
          expect(secondEvents.last.requestId, isNull);
          for (final view in <HarnessSessionHandle>[first, second]) {
            await expectLater(
              view.reply(
                HarnessReply(requestId: request.requestId!, choice: 'accept'),
              ),
              throwsStateError,
            );
          }
          expect(
            first.status.value,
            id is int
                ? HarnessSessionStatus.blocked
                : HarnessSessionStatus.working,
          );
        }
        expect(
          transport.sent.whereType<Map>().where(
            (frame) => frame.containsKey('result'),
          ),
          isEmpty,
        );
        await subscription.cancel();
        await secondSubscription.cancel();
        await first.detach();
        await second.detach();
      },
    );

    for (final kind in <String>['command', 'file', 'question']) {
      test(
        'Codex $kind replies retire both typed requests across independent leases',
        () async {
          final factory = _codexFactory();
          final host = LocalHarnessHost(
            registry: _providers('codex'),
            launcher: FakePtyLauncher(),
            supported: true,
            protocolResolver: _Resolver('codex'),
            protocolTransportFactory: factory,
          );
          addTearDown(host.dispose);
          await host.refreshLogSessions();
          final row = (await host.watchSessions().first).single;
          final first = await host.openView(row.id);
          final second = await host.openView(row.id);
          final events = <TranscriptEvent>[];
          final secondEvents = <TranscriptEvent>[];
          final subscription = first.transcript!.listen(events.add);
          final secondSubscription = second.transcript!.listen(
            secondEvents.add,
          );
          await pumpEventQueue();
          events.clear();
          secondEvents.clear();
          final transport = factory.transports.last;
          for (final id in <Object>[1, '1']) {
            final suffix = id is int ? 'number' : 'string';
            transport.emit(<String, Object?>{
              'id': id,
              'method': switch (kind) {
                'question' => 'item/tool/requestUserInput',
                'file' => 'item/fileChange/requestApproval',
                _ => 'item/commandExecution/requestApproval',
              },
              'params': <String, Object?>{
                'threadId': 'opaque:thread/1',
                'turnId': 'turn-live',
                'itemId': '$kind-$suffix',
                'startedAtMs': 100,
                if (kind == 'command') 'command': 'git status',
                if (kind == 'file') 'reason': 'Write file',
                if (kind == 'question')
                  'questions': <Object?>[
                    <String, Object?>{
                      'id': 'question-$suffix',
                      'header': 'Choice',
                      'question': 'Which change?',
                      'isSecret': false,
                      'isOther': false,
                      'options': <Object?>[
                        <String, Object?>{
                          'label': 'Keep',
                          'description': 'Keep current',
                        },
                      ],
                    },
                  ],
              },
            });
          }
          await pumpEventQueue();
          expect(events, hasLength(2));
          final requests = List<TranscriptEvent>.of(events);
          final choice = kind == 'question' ? 'Keep' : 'accept';
          for (final index in <int>[0, 1]) {
            final id = index == 0 ? 1 : '1';
            final request = requests[index];
            final reply = HarnessReply(
              requestId: request.requestId!,
              choice: choice,
            );
            await first.reply(reply);
            await pumpEventQueue();
            final resolved = secondEvents.last;
            expect(resolved.id, request.id);
            expect(resolved.requestId, isNull);
            expect(resolved.options, isEmpty);
            expect(
              resolved.conversationEvent!.status,
              AgentEventStatus.completed,
            );
            final count = secondEvents.length;
            transport.emit(<String, Object?>{
              'method': 'serverRequest/resolved',
              'params': <String, Object?>{
                'threadId': 'opaque:thread/1',
                'requestId': id,
              },
            });
            await pumpEventQueue();
            expect(secondEvents, hasLength(count));
            final retained = await second.transcript!.firstWhere(
              (event) => event.id == request.id,
            );
            expect(retained.requestId, isNull);
            expect(retained.options, isEmpty);
            await expectLater(second.reply(reply), throwsStateError);
            await expectLater(first.reply(reply), throwsStateError);
            final responses = transport.sent
                .whereType<Map>()
                .where((frame) => frame.containsKey('result'))
                .toList(growable: false);
            expect(responses, hasLength(index + 1));
            expect(responses.last['id'], id);
            expect(responses.last['id'].runtimeType, id.runtimeType);
            final questionId = index == 0
                ? 'question-number'
                : 'question-string';
            expect(
              responses.last['result'],
              kind == 'question'
                  ? <String, Object?>{
                      'answers': <String, Object?>{
                        questionId: <String, Object?>{
                          'answers': <String>['Keep'],
                        },
                      },
                    }
                  : <String, Object?>{'decision': 'accept'},
            );
            if (index == 0) {
              final untouched = await second.transcript!.firstWhere(
                (event) => event.id == requests[1].id,
              );
              expect(untouched.requestId, requests[1].requestId);
              expect(untouched.options, isNotEmpty);
            }
          }
          await subscription.cancel();
          await secondSubscription.cancel();
          await first.detach();
          await second.detach();
        },
      );
    }

    test(
      'default registry uses the current stored override and resolved runtime environment',
      () async {
        final store = JsonCliToolStore(backend: LocalMemoryBackend());
        await store.saveOverride(CliToolId.codex, '/tools/codex-one');
        final resolver = LocalCliToolResolver(
          environmentSource: _SequencedCliEnvironment(<CliRuntimeEnvironment>[
            for (var index = 0; index < 16; index++)
              CliRuntimeEnvironment.inherited(<String, String>{
                'PATH': '/runtime/$index',
                'HOME': '/home/test',
              }, isWindows: false),
          ]),
          versionProbe: _FixedCliVersionProbe(),
          legacyProviders: _NoLegacyCliProviders(),
          fileSystem: CliFileSystem(
            fileExists: (path) => const <String>{
              '/tools/codex',
              '/tools/codex-one',
              '/tools/codex-two',
            }.contains(path),
          ),
          isWindows: false,
          isDesktop: true,
          homeDirectory: '/home/test',
        );
        final factory = _RecordingFactory((_) => _codexFactory().create(0));
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolResolver: resolver,
          protocolToolStore: store,
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);

        await host.providers();
        await store.saveOverride(CliToolId.codex, '/tools/codex-two');
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        final handle = await host.open(row.id);

        expect(factory.transports, hasLength(3));
        for (final listTransport in factory.transports.take(2)) {
          expect(listTransport.calls.map((call) => call.method), <String>[
            'initialize',
            'thread/list',
          ]);
        }
        expect(
          factory.transports.last.calls.map((call) => call.method),
          <String>[
            'initialize',
            'thread/read',
            'thread/resume',
            'thread/items/list',
          ],
        );
        expect(factory.invocations.last.executable, '/tools/codex-two');
        expect(
          factory.invocations.last.environment['PATH'],
          startsWith('/runtime/'),
        );
        expect(factory.invocations.last.arguments, <String>[
          'app-server',
          '--stdio',
        ]);
        expect(
          factory.transports.last.calls.map((call) => call.method),
          contains('thread/resume'),
        );
        await handle.detach();
      },
    );

    test(
      'created runtime enters the same view pool without a second child',
      () async {
        final factory = _codexFactory();
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: launcher,
          supported: true,
          protocolResolver: _Resolver('codex'),
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        final created = await host.launch(
          HarnessLaunchRequest(
            providerId: 'codex',
            cwd: Directory.current.path,
          ),
        );
        final view = await host.openView(created.info.id);
        expect(factory.transports, hasLength(1));
        expect(
          factory.transports.single.calls.where(
            (call) => call.method == 'thread/start',
          ),
          hasLength(1),
        );
        expect(
          factory.transports.single.calls.where(
            (call) => call.method == 'thread/resume',
          ),
          isEmpty,
        );
        await created.detach();
        await view.sendPrompt('the created identity');
        expect(launcher.launches, isEmpty);
        await view.detach();
      },
    );

    test(
      'Claude inventory resumes exact ID live without substituting file history',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'protocol_claude_host_',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final file = File('${directory.path}/$_claudeId.jsonl');
        file.writeAsStringSync(
          jsonEncode(<String, Object?>{
                'type': 'user',
                'sessionId': _claudeId,
                'cwd': Directory.current.path,
                'message': <String, Object?>{
                  'role': 'user',
                  'content': 'file-only transcript must not appear',
                },
              }) +
              '\n',
        );
        final resolver = _Resolver('claude')..version = '2.1.332';
        final factory = _claudeFactory();
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('claude', logRoot: directory.path),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
          protocolRegistry: _claudeRegistry(resolver, factory),
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        expect(row.capabilities, contains(HarnessCapability.prompt));
        final handle =
            await host.open(row.id) as ProtocolTranscriptSessionHandle;
        expect(handle.sessionIdentity.sessionId, _claudeId);
        expect(handle.sessionIdentity.sourceRef, file.path);
        expect(handle.historyUnsupportedError, isA<UnsupportedError>());
        expect(handle.info.capabilities, contains(HarnessCapability.prompt));
        expect(handle.info.capabilities, contains(HarnessCapability.approve));
        await expectLater(handle.readTranscriptPage(), throwsUnsupportedError);
        final events = <TranscriptEvent>[];
        final subscription = handle.transcript!.listen(events.add);
        await handle.sendPrompt('live continuation');
        final userFrame = factory.transports.single.sent.last as Map;
        expect(userFrame['type'], 'user');
        expect(userFrame['session_id'], _claudeId);
        expect(
          resolver.invocations.single.arguments,
          contains('--resume=$_claudeId'),
        );
        factory.transports.single.emit(<String, Object?>{
          'type': 'assistant',
          'session_id': _claudeId,
          'timestamp': '2026-12-02T12:00:00Z',
          'message': <String, Object?>{
            'id': 'live-response',
            'content': 'live continuation response',
          },
        });
        await Future<void>.microtask(() {});
        expect(events.map((event) => event.text), <String>[
          'live continuation response',
        ]);
        expect(launcher.launches, isEmpty);
        await expectLater(
          host.openExactSource(
            HarnessSessionSource(
              agent: 'claude',
              kind: 'file',
              source: 'local',
              value: file.path,
            ),
          ),
          throwsUnsupportedError,
        );
        await subscription.cancel();
        await handle.detach();
      },
    );

    test(
      'Claude startup permissions survive host open with exact typed replies',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'protocol_claude_startup_host_',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        final file = File('${directory.path}/$_claudeId.jsonl');
        file.writeAsStringSync(
          jsonEncode(<String, Object?>{
                'type': 'user',
                'sessionId': _claudeId,
                'cwd': Directory.current.path,
                'message': <String, Object?>{
                  'role': 'user',
                  'content': 'inventory text is not protocol history',
                },
              }) +
              '\n',
        );
        const input = <String, Object?>{
          'file_path': '/tmp/startup.txt',
          'content': 'startup content',
        };
        final resolver = _Resolver('claude')..version = '2.1.332';
        final factory = _claudeFactory(
          startupPermissions: <Map<String, Object?>>[
            for (final id in <Object>[1, '1'])
              <String, Object?>{
                'type': 'control_request',
                'session_id': _claudeId,
                'request_id': id,
                'request': <String, Object?>{
                  'subtype': 'can_use_tool',
                  'tool_name': 'Write',
                  'tool_use_id': id is int
                      ? 'toolu_startup_number'
                      : 'toolu_startup_string',
                  'input': input,
                },
              },
          ],
        );
        final pool = SharedProtocolSessionPool(maxBufferedEventsPerLease: 512);
        addTearDown(pool.dispose);
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('claude', logRoot: directory.path),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
          protocolRegistry: _claudeRegistry(resolver, factory),
          protocolSessionPool: pool,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        expect(factory.transports, isEmpty);

        // The fake emits both permissions inside initialize, before the real
        // pool lease or transcript has its first events listener. Normal open
        // must replay them after applying the unavailable-history snapshot.
        final handle =
            await host.open(row.id) as ProtocolTranscriptSessionHandle;
        addTearDown(handle.detach);
        expect(handle.sessionIdentity.sessionId, _claudeId);
        expect(handle.sessionIdentity.sourceRef, file.path);
        expect(handle.historyUnsupportedError, isA<UnsupportedError>());
        expect(handle.info.capabilities, contains(HarnessCapability.approve));
        expect(handle.status.value, HarnessSessionStatus.blocked);
        expect(handle.terminal, isNull);
        expect(pool.runtimeCount, 1);
        expect(pool.activeLeaseCount, 1);
        expect(factory.transports, hasLength(1));
        expect(
          resolver.invocations.single.arguments,
          contains('--resume=$_claudeId'),
        );
        expect(
          resolver.invocations.single.arguments,
          contains('--permission-prompt-tool=stdio'),
        );

        final events = <TranscriptEvent>[];
        final subscription = handle.transcript!.listen(events.add);
        addTearDown(subscription.cancel);
        await pumpEventQueue();
        expect(events, hasLength(2));
        expect(events.map((event) => event.text), <String>['Write', 'Write']);
        expect(
          events.map((event) => event.conversationEvent!.toolCallId),
          <String>['toolu_startup_number', 'toolu_startup_string'],
        );
        for (final event in events) {
          expect(event.role, TranscriptRole.system);
          expect(event.conversationEvent!.kind, AgentEventKind.approval);
          expect(event.requestId, isNotNull);
          expect(event.options, <String>['allow', 'deny']);
          expect(event.id, 'claude-$_claudeId-permission-${event.requestId}');
        }
        expect(events.first.requestId, isNot(events.last.requestId));
        final transport = factory.transports.single;
        expect(transport.sent, <Object>[
          <String, Object?>{
            'type': 'control_request',
            'request_id': 'qfli-init-1',
            'request': <String, Object?>{
              'subtype': 'initialize',
              'hooks': null,
            },
          },
        ]);

        await handle.reply(
          HarnessReply(requestId: events.first.requestId!, choice: 'allow'),
        );
        await handle.reply(
          HarnessReply(
            requestId: events.last.requestId!,
            choice: 'deny',
            text: 'Do not write during startup.',
          ),
        );
        expect(transport.sent.skip(1), <Object>[
          <String, Object?>{
            'type': 'control_response',
            'response': <String, Object?>{
              'subtype': 'success',
              'request_id': 1,
              'response': <String, Object?>{
                'behavior': 'allow',
                'updatedInput': input,
              },
            },
          },
          <String, Object?>{
            'type': 'control_response',
            'response': <String, Object?>{
              'subtype': 'success',
              'request_id': '1',
              'response': <String, Object?>{
                'behavior': 'deny',
                'message': 'Do not write during startup.',
              },
            },
          },
        ]);
        expect(
          ((transport.sent[1] as Map)['response'] as Map)['request_id'],
          isA<int>(),
        );
        expect(
          ((transport.sent[2] as Map)['response'] as Map)['request_id'],
          isA<String>(),
        );
        expect(launcher.launches, isEmpty);
      },
    );

    test(
      'default ACP route uses reviewed OpenCode arguments and negotiation',
      () async {
        final resolver = _Resolver('opencode');
        final factory = AdapterFakeFactory((_) {
          final transport = AdapterFakeTransport();
          transport.onRequest = (method, params) => switch (method) {
            'initialize' => <String, Object?>{
              'protocolVersion': 1,
              'agentCapabilities': <String, Object?>{
                'loadSession': false,
                'sessionCapabilities': <String, Object?>{
                  'list': <String, Object?>{},
                },
              },
              'authMethods': <Object?>[],
            },
            'session/list' => <String, Object?>{'sessions': <Object?>[]},
            _ => throw StateError('Unexpected ACP method $method'),
          };
          return transport;
        });
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('opencode'),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        expect(host.protocolErrors, isEmpty);
        expect(resolver.invocations, hasLength(2));
        expect(
          resolver.invocations.every((call) => call.arguments.single == 'acp'),
          isTrue,
        );
        expect(factory.transports.last.calls.last.method, 'session/list');
        expect(launcher.launches, isEmpty);
      },
    );

    test(
      'default ACP route resumes a listed session live-only when the peer advertises no load or history',
      () async {
        final resolver = _Resolver('opencode');
        final factory = AdapterFakeFactory((_) => _resumeOnlyAcpTransport());
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('opencode'),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        expect(host.protocolErrors, isEmpty);
        expect(factory.transports, hasLength(2));
        final bootstrapTransport = factory.transports.first;
        final listTransport = factory.transports.last;
        expect(bootstrapTransport.calls.map((call) => call.method), <String>[
          'initialize',
        ]);
        expect(listTransport.calls.map((call) => call.method), <String>[
          'initialize',
          'session/list',
        ]);
        final row = (await host.watchSessions().first).single;
        expect(row.id, _acpIdentity(_acpSessionId).key);
        expect(row.capabilities, contains(HarnessCapability.prompt));
        expect(row.capabilities, contains(HarnessCapability.stop));

        final handle =
            await host.open(row.id) as ProtocolTranscriptSessionHandle;
        // The resume negotiated no replay method, so the view keeps the exact
        // identity and offers no history without inventing session/new.
        expect(handle.sessionIdentity, _acpIdentity(_acpSessionId));
        expect(handle.info.id, row.id);
        expect(
          handle.info.capabilities,
          isNot(contains(HarnessCapability.transcript)),
        );
        expect(handle.info.capabilities, contains(HarnessCapability.prompt));
        expect(handle.info.capabilities, contains(HarnessCapability.stop));
        expect(handle.historyUnsupportedError, isA<UnsupportedError>());
        await expectLater(handle.readTranscriptPage(), throwsUnsupportedError);
        expect(handle.terminal, isNull);

        final resumeTransport = factory.transports.last;
        expect(resumeTransport, isNot(same(listTransport)));
        expect(resumeTransport.calls.map((call) => call.method), <String>[
          'initialize',
          'session/resume',
        ]);
        expect(resumeTransport.calls.last.params, <String, Object?>{
          'sessionId': _acpSessionId,
          'cwd': Directory.current.path,
          'mcpServers': const <Object?>[],
        });
        final created = <Object?>[
          ...listTransport.calls.where((call) => call.method == 'session/new'),
          ...resumeTransport.calls.where(
            (call) => call.method == 'session/new',
          ),
        ];
        expect(created, isEmpty);

        final events = <TranscriptEvent>[];
        final subscription = handle.transcript!.listen(events.add);
        await handle.sendPrompt('continue the live session');
        final prompt = resumeTransport.calls.last;
        expect(prompt.method, 'session/prompt');
        expect(prompt.params, <String, Object?>{
          'sessionId': _acpSessionId,
          'prompt': <Object?>[
            <String, Object?>{
              'type': 'text',
              'text': 'continue the live session',
            },
          ],
        });
        resumeTransport.emit(<String, Object?>{
          'jsonrpc': '2.0',
          'method': 'session/update',
          'params': <String, Object?>{
            'sessionId': _acpSessionId,
            'update': <String, Object?>{
              'sessionUpdate': 'agent_message_chunk',
              'messageId': 'live-answer',
              'content': <String, Object?>{
                'type': 'text',
                'text': 'live-only answer',
              },
            },
          },
        });
        await pumpEventQueue();
        expect(events.map((event) => event.text), <String>['live-only answer']);
        await handle.stop();
        final cancel = resumeTransport.sent.last as Map;
        expect(cancel['method'], 'session/cancel');
        expect((cancel['params'] as Map)['sessionId'], _acpSessionId);
        expect(launcher.launches, isEmpty);
        await subscription.cancel();
        await handle.detach();
      },
    );

    test(
      'ACP resume that replayed history keeps the transcript capability',
      () async {
        final resolver = _Resolver('opencode');
        final factory = AdapterFakeFactory((_) => _acpTransport(canLoad: true));
        final host = LocalHarnessHost(
          registry: _providers('opencode'),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolResolver: resolver,
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        final handle =
            await host.open(row.id) as ProtocolTranscriptSessionHandle;
        expect(handle.historyUnsupportedError, isNull);
        expect(
          handle.info.capabilities,
          contains(HarnessCapability.transcript),
        );
        final page = await handle.readTranscriptPage();
        expect(page.events, isEmpty);
        await handle.detach();
      },
    );

    test('ACP live-only resume keeps transport failures as errors', () async {
      final resolver = _Resolver('opencode');
      final factory = AdapterFakeFactory((_) => _resumeOnlyAcpTransport());
      final host = LocalHarnessHost(
        registry: _providers('opencode'),
        launcher: FakePtyLauncher(),
        supported: true,
        protocolResolver: resolver,
        protocolTransportFactory: factory,
      );
      addTearDown(host.dispose);
      await host.refreshLogSessions();
      final row = (await host.watchSessions().first).single;
      final handle = await host.open(row.id) as ProtocolTranscriptSessionHandle;
      final transport = factory.transports.last;
      final errors = <Object>[];
      final subscription = handle.transcript!.listen(
        (_) {},
        onError: errors.add,
      );
      transport.fail(StateError('transport closed'));
      await pumpEventQueue();
      expect(errors, isNotEmpty);
      expect(errors.last, isNot(isA<UnsupportedError>()));
      await subscription.cancel();
      await handle.detach();
    });

    test(
      'saved overrides are current inputs, never cached launch results',
      () async {
        final store = _Store();
        await store.saveOverride(CliToolId.codex, '/override/one');
        final resolver = _Resolver('codex');
        final factory = _codexFactory();
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolResolver: resolver,
          protocolToolStore: store,
          protocolTransportFactory: factory,
        );
        addTearDown(host.dispose);
        await host.providers();
        expect(resolver.overrides.last, '/override/one');
        await store.saveOverride(CliToolId.codex, '/override/two');
        await host.refreshLogSessions();
        final handle = await host.open(
          (await host.watchSessions().first).single.id,
        );
        expect(resolver.invocations.last.executable, '/override/two');
        expect(store.resultsWrites, 0);
        await handle.detach();
      },
    );

    test(
      'missing built-in protocol executable never falls back to its file inventory or PTY',
      () async {
        final directory = Directory.systemTemp.createTempSync(
          'protocol_missing_host_',
        );
        addTearDown(() => directory.deleteSync(recursive: true));
        File('${directory.path}/2026-12-02.jsonl').writeAsStringSync(
          '{"type":"session_meta","payload":{"cwd":"${Directory.current.path}"}}\n',
        );
        final resolver = _Resolver('codex')
          ..status = CliDiscoveryStatus.notFound;
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('codex', logRoot: directory.path),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
        );
        addTearDown(host.dispose);

        await host.refreshLogSessions();
        expect(await host.watchSessions().first, isEmpty);
        await expectLater(
          host.launch(
            HarnessLaunchRequest(
              providerId: 'codex',
              cwd: Directory.current.path,
            ),
          ),
          throwsA(
            isA<CliToolResolutionException>().having(
              (error) => error.status,
              'status',
              CliDiscoveryStatus.notFound,
            ),
          ),
        );
        expect(launcher.launches, isEmpty);
      },
    );

    test(
      'invalid override never downgrades to the installed legacy PTY',
      () async {
        final resolver = _Resolver('codex')
          ..status = CliDiscoveryStatus.invalidOverride;
        final launcher = FakePtyLauncher();
        final host = LocalHarnessHost(
          registry: _providers('codex'),
          launcher: launcher,
          supported: true,
          protocolResolver: resolver,
        );
        addTearDown(host.dispose);
        await expectLater(
          host.launch(
            HarnessLaunchRequest(
              providerId: 'codex',
              cwd: Directory.current.path,
            ),
          ),
          throwsA(isA<CliToolResolutionException>()),
        );
        expect(launcher.launches, isEmpty);
      },
    );
  });

  group('selected protocol boundaries', () {
    test(
      'global protocol listing preserves sessions from other project directories',
      () async {
        final adapter = _Adapter('codex')
          ..globalReferences = <ProtocolSessionRef>[
            _reference('studio-session', '/studio/project'),
            _reference('other-project-session', '/other/project'),
          ]
          ..globalPageSize = 1;
        final host = _injectedHost(
          adapter,
          maxLogSessions: 2,
          workingDirectory: '/studio/host',
        );
        addTearDown(host.dispose);

        await host.refreshLogSessions();
        final rows = await host.watchSessions().first;

        expect(
          rows.map((row) => row.id),
          containsAll(<String>[
            adapter.globalReferences[0].identity.key,
            adapter.globalReferences[1].identity.key,
          ]),
        );
        expect(adapter.globalListingWorkingDirectories, <String>[
          '/studio/host',
          '/studio/host',
        ]);
        expect(adapter.globalListingCwds, <String?>[null, null]);
        expect(adapter.globalListingCursors, <String?>[null, '1']);
      },
    );

    test(
      'global protocol listing rejects a blank launch directory before listing',
      () async {
        final adapter = _Adapter('codex');
        final host = _injectedHost(adapter, workingDirectory: '  ');
        addTearDown(host.dispose);

        await host.refreshLogSessions();

        expect(adapter.globalListingWorkingDirectories, isEmpty);
        expect(adapter.initializationCalls, 0);
        expect(host.protocolErrors['codex'], isA<ArgumentError>());
      },
    );

    test(
      'resume failure retries the same identity without create or file fallback',
      () async {
        final adapter = _Adapter('codex')
          ..resumeError = StateError('retry this exact ID');
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final row = (await host.watchSessions().first).single;
        await expectLater(host.open(row.id), throwsStateError);
        expect(adapter.created, 0);
        expect(adapter.resumed.single, same(adapter.reference));
        adapter.resumeError = null;
        final handle = await host.open(row.id);
        expect(adapter.resumed.last.identity, adapter.reference.identity);
        expect(handle.terminal, isNull);
        await handle.detach();
      },
    );

    test(
      'list failure stays a protocol error, not a file inventory fallback',
      () async {
        final adapter = _Adapter('codex')
          ..listError = StateError('list unavailable');
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        expect(host.protocolErrors['codex'], same(adapter.listError));
        expect(await host.watchSessions().first, isEmpty);
        expect(adapter.resumed, isEmpty);
        expect(adapter.created, 0);
      },
    );

    test(
      'recent page keeps its own cursor after older history and live events',
      () async {
        final adapter = _Adapter('codex');
        adapter.runtime.historyEvents.addAll(
          List<ProtocolEvent>.generate(
            160,
            (index) => _historyEvent(index + 1),
            growable: false,
          ),
        );
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final id = (await host.watchSessions().first).single.id;
        final rawHandle = await host.openView(id);
        final handle = rawHandle as HarnessPagedTranscriptHandle;

        final firstRecent = await handle.readTranscriptPage();
        expect(firstRecent.events.map((event) => event.id).first, 'event-81');
        expect(firstRecent.events.map((event) => event.id).last, 'event-160');
        expect(firstRecent.beforeCursor, '80');
        expect(firstRecent.hasEarlier, isTrue);

        final older = await handle.loadEarlier();
        expect(older.events.map((event) => event.id).first, 'event-1');
        expect(older.events.map((event) => event.id).last, 'event-80');
        expect(handle.hasEarlier, isFalse);

        final live = List<ProtocolEvent>.generate(
          80,
          (index) => _historyEvent(index + 161),
          growable: false,
        );
        adapter.runtime.historyEvents.addAll(live);
        for (final event in live) {
          adapter.runtime.emit(event);
        }

        final latest = await handle.readTranscriptPage();
        expect(latest.events.map((event) => event.id).first, 'event-161');
        expect(latest.events.map((event) => event.id).last, 'event-240');
        expect(latest.beforeCursor, '160');
        expect(latest.hasEarlier, isTrue);
        expect(
          handle.beforeCursor,
          isNull,
          reason:
              'a fresh-tail read must not replace the loaded oldest-page cursor',
        );
        expect(
          handle.hasEarlier,
          isFalse,
          reason:
              'fresh-tail metadata must not redefine older-page availability',
        );
        expect(adapter.runtime.historyCursors, <String?>[
          null,
          null,
          '80',
          null,
        ]);
        await rawHandle.detach();
      },
    );

    test(
      'unsupported history outside Claude fails without replacing the session',
      () async {
        final adapter = _Adapter('codex');
        adapter.runtime.historyError = UnsupportedError('no history');
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final id = (await host.watchSessions().first).single.id;
        await expectLater(host.openView(id), throwsUnsupportedError);
        expect(adapter.created, 0);
        expect(adapter.resumed, hasLength(1));
      },
    );

    test('protocol entry replacement invalidates an in-flight open', () async {
      final adapter = _Adapter('codex')
        ..resumeStarted = Completer<void>()
        ..resumeGate = Completer<void>();
      final host = _injectedHost(adapter);
      addTearDown(host.dispose);
      await host.refreshLogSessions();
      final id = (await host.watchSessions().first).single.id;
      final opening = host.open(id);
      await adapter.resumeStarted!.future;
      adapter.reference = ProtocolSessionRef(
        providerId: adapter.reference.providerId,
        sessionId: adapter.reference.sessionId,
        cwd: '${Directory.current.path}/replacement',
        title: adapter.reference.title,
        identity: adapter.reference.identity,
      );
      await host.refreshLogSessions();
      adapter.resumeGate!.complete();
      await expectLater(opening, throwsStateError);
      expect(adapter.resumed, hasLength(1));
      expect(adapter.created, 0);
      expect(adapter.runtime.releases, 0);
    });

    test(
      'a runtime with another identity is released, never substituted',
      () async {
        final adapter = _Adapter('codex');
        adapter.runtime.identity = AgentSessionIdentity(
          hostId: 'local',
          providerId: 'codex',
          sessionId: 'another',
          sourceKind: 'test-protocol',
        );
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        await expectLater(
          host.open((await host.watchSessions().first).single.id),
          throwsStateError,
        );
        expect(adapter.runtime.releases, 1);
        expect(adapter.created, 0);
      },
    );

    test(
      'host shutdown waits for a creating runtime before releasing owned children',
      () async {
        final adapter = _Adapter('codex')
          ..createStarted = Completer<void>()
          ..createGate = Completer<void>();
        final host = _injectedHost(adapter);
        final launch = host.launch(
          HarnessLaunchRequest(
            providerId: 'codex',
            cwd: Directory.current.path,
          ),
        );
        await adapter.createStarted!.future;

        var disposed = false;
        final shutdown = host.dispose().then((_) => disposed = true);
        await Future<void>.delayed(Duration.zero);
        expect(disposed, isFalse);

        adapter.createGate!.complete();
        await expectLater(launch, throwsStateError);
        await shutdown;
        expect(adapter.runtime.releases, 1);
        expect(
          adapter.disposals,
          0,
          reason: 'injected adapters remain caller-owned',
        );
      },
    );

    test(
      'injected pool and adapter remain caller-owned after host disposal',
      () async {
        final pool = SharedProtocolSessionPool();
        addTearDown(pool.dispose);
        final adapter = _Adapter('codex');
        final host = _injectedHost(adapter, pool: pool);
        addTearDown(host.dispose);
        await host.refreshLogSessions();
        final id = (await host.watchSessions().first).single.id;
        final first = await host.openView(id);
        final second = await host.openView(id);
        expect(pool.activeLeaseCount, 2);
        await first.detach();
        expect(pool.activeLeaseCount, 1);
        expect(adapter.runtime.releases, 0);
        await second.sendPrompt('still attached');
        await host.dispose();
        expect(pool.activeLeaseCount, 0);
        expect(adapter.runtime.releases, 0);
        expect(adapter.disposals, 0);
        await pool.dispose();
        expect(adapter.runtime.releases, 1);
      },
    );
  });
}

ProtocolSessionRef _reference(String sessionId, String cwd) {
  final identity = AgentSessionIdentity(
    hostId: 'local',
    providerId: 'codex',
    sessionId: sessionId,
    sourceKind: 'test-protocol',
  );
  return ProtocolSessionRef(
    providerId: 'codex',
    sessionId: sessionId,
    cwd: cwd,
    title: sessionId,
    identity: identity,
  );
}

ProtocolEvent _historyEvent(int number) => ProtocolEvent(
  conversationEvent: AgentConversationEvent(
    id: 'event-$number',
    kind: AgentEventKind.assistant,
    text: 'history $number',
  ),
);

/// The exact identity the ACP adapter derives from a listed session ID.
AgentSessionIdentity _acpIdentity(String sessionId) => AgentSessionIdentity(
  hostId: 'local',
  providerId: 'opencode',
  sessionId: sessionId,
  sourceKind: 'acp-v1',
);

/// An ACP peer that negotiated neither `loadSession` nor a history method.
/// It still lists and resumes the exact session ID.
AdapterFakeTransport _resumeOnlyAcpTransport() => _acpTransport(canLoad: false);

/// Test ACP prompts through the production long-lived request capability.
class _AcpTurnTransport extends AdapterFakeTransport
    implements ProtocolTurnRequestTransport {
  @override
  Future<Object?> requestTurn(String method, {Object? params}) =>
      request(method, params: params);
}

AdapterFakeTransport _acpTransport({required bool canLoad}) {
  final transport = _AcpTurnTransport();
  transport.onRequest = (method, params) => switch (method) {
    'initialize' => <String, Object?>{
      'protocolVersion': 1,
      'agentCapabilities': <String, Object?>{
        'loadSession': canLoad,
        'sessionCapabilities': <String, Object?>{
          'list': <String, Object?>{},
          'resume': <String, Object?>{
            'mcp': <String, Object?>{'http': false, 'sse': false},
          },
        },
      },
      'authMethods': <Object?>[],
    },
    'session/list' => <String, Object?>{
      'sessions': <Object?>[
        <String, Object?>{
          'sessionId': _acpSessionId,
          'cwd': Directory.current.path,
          'title': 'listed ACP session',
        },
      ],
    },
    'session/resume' =>
      (params is Map && params['sessionId'] == _acpSessionId)
          ? <String, Object?>{}
          : throw StateError('ACP resumed an unlisted session ID'),
    'session/load' when canLoad => <String, Object?>{},
    'session/prompt' => <String, Object?>{'stopReason': 'end_turn'},
    _ => throw StateError('Unexpected ACP method $method'),
  };
  return transport;
}

ProviderRegistry _providers(
  String providerId, {
  String? logRoot,
}) => ProviderRegistry(
  configPathResolver: () async => '/fake/providers.json',
  configReader: (_) async => jsonEncode(<String, Object?>{
    'providers': <Object?>[
      for (final spec in kBuiltInHarnessProviders)
        <String, Object?>{
          'id': spec.id,
          'executable': spec.id,
          'enabled': spec.id == providerId,
          if (spec.id == providerId && logRoot != null) 'logDirectory': logRoot,
          if (spec.id == providerId && logRoot != null) 'logFormat': providerId,
        },
    ],
  }),
);

class _RecordingFactory extends AdapterFakeFactory {
  _RecordingFactory(super.create);
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];
  @override
  Future<ProtocolTransport> start({required CliToolInvocation invocation}) {
    invocations.add(invocation);
    return super.start(invocation: invocation);
  }
}

class _SequencedCliEnvironment implements CliEnvironmentSource {
  _SequencedCliEnvironment(this.environments);
  final List<CliRuntimeEnvironment> environments;
  int _index = 0;
  @override
  Future<CliRuntimeEnvironment> read() async {
    final index = _index;
    if (_index < environments.length - 1) _index++;
    return environments[index];
  }
}

class _FixedCliVersionProbe implements CliVersionProbe {
  _FixedCliVersionProbe([this.output = 'codex 0.173.0']);

  final String output;

  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async => CliProbeOutput(exitCode: 0, output: output);
}

class _NoLegacyCliProviders implements CliLegacyProviderSource {
  @override
  Future<CliLegacyLaunch?> forTool(CliToolId id) async => null;
}

class _Resolver implements CliToolResolver {
  _Resolver(this.providerId);
  final String providerId;
  String version = 'codex 0.173.0';
  CliDiscoveryStatus status = CliDiscoveryStatus.available;
  final List<String?> overrides = <String?>[];
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    overrides.add(overridePath);
    return CliToolResult(
      id: tool.id,
      status: tool.id.id == providerId ? status : CliDiscoveryStatus.notFound,
      resolvedPath: tool.id.id == providerId
          ? overridePath ?? '/tools/$providerId'
          : null,
      version: version,
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    final invocation = CliToolInvocation(
      id: tool.id,
      executable: overridePath ?? '/tools/$providerId',
      arguments: List<String>.of(arguments),
      workingDirectory: workingDirectory,
      environment: <String, String>{'PATH': '/fresh/${invocations.length}'},
      runInShell: false,
      support: CliInvocationSupport.supported,
    );
    invocations.add(invocation);
    return invocation;
  }
}

/// Claude's pinned stream-json control envelope. An `initialize`
/// control_request gets the verified fixture reply only when [verifiedControls]
/// is true. Startup permissions arrive synchronously before that reply.
AdapterFakeFactory _claudeFactory({
  bool verifiedControls = true,
  List<Map<String, Object?>> startupPermissions =
      const <Map<String, Object?>>[],
}) => AdapterFakeFactory((_) {
  final transport = AdapterFakeTransport();
  transport.onSend = (frame) {
    final value = frame as Map;
    if (value['type'] != 'control_request') return;
    final request = value['request'];
    if (request is! Map || request['subtype'] != 'initialize') {
      throw StateError('Unexpected Claude control request $request');
    }
    for (final permission in startupPermissions) {
      transport.emit(permission);
    }
    transport.emit(<String, Object?>{
      'type': 'control_response',
      'session_id': value['session_id'] ?? _claudeId,
      'response': <String, Object?>{
        'subtype': 'success',
        'request_id': value['request_id'],
        'response': <String, Object?>{
          'commands': <Object?>[],
          if (verifiedControls) 'output_style': 'default',
        },
      },
    });
  };
  return transport;
});

/// The production registry route binds the same Claude adapter shape, with a
/// fixed launch probe so the host never starts a version child.
VerifiedAgentProtocolRegistry _claudeRegistry(
  CliToolResolver resolver,
  ProtocolTransportFactory transports,
) => VerifiedAgentProtocolRegistry(
  definitions: <AgentProtocolLaunchDefinition>[
    AgentProtocolLaunchDefinition(
      providerId: 'claude',
      executable: '/tools/claude',
      adapter: ClaudeCodeProtocolAdapter(
        resolver: resolver,
        transportFactory: transports,
        launchVersionProbe: _FixedCliVersionProbe('2.1.332'),
      ),
    ),
  ],
  isWindows: false,
);

AdapterFakeFactory _codexFactory() => AdapterFakeFactory((_) {
  final transport = AdapterFakeTransport();
  transport.onRequest = (method, params) {
    final thread = <String, Object?>{
      'id': 'opaque:thread/1',
      'cwd': Directory.current.path,
    };
    return switch (method) {
      'initialize' => <String, Object?>{'protocolVersion': '2'},
      'thread/list' => <String, Object?>{
        'data': <Object?>[thread],
      },
      'thread/resume' ||
      'thread/start' ||
      'thread/read' => <String, Object?>{'thread': thread},
      'thread/items/list' => <String, Object?>{
        'data': <Object?>[
          <String, Object?>{
            'turnId': 'turn-1',
            'item': <String, Object?>{
              'id': 'answer-1',
              'type': 'agentMessage',
              'text': 'provider answer',
            },
          },
        ],
      },
      'turn/start' => <String, Object?>{
        'turn': <String, Object?>{'id': 'turn-live', 'status': 'inProgress'},
      },
      'turn/interrupt' => <String, Object?>{},
      _ => throw StateError('Unexpected Codex method $method'),
    };
  };
  return transport;
});

LocalHarnessHost _injectedHost(
  _Adapter adapter, {
  ProtocolSessionPool? pool,
  int maxLogSessions = 80,
  String? workingDirectory,
}) => LocalHarnessHost(
  registry: _providers(adapter.providerId),
  launcher: FakePtyLauncher(),
  supported: true,
  maxLogSessions: maxLogSessions,
  protocolWorkingDirectory: workingDirectory ?? Directory.current.path,
  protocolResolver: _Resolver(adapter.providerId),
  protocolSessionPool: pool,
  protocolRegistry: VerifiedAgentProtocolRegistry(
    definitions: <AgentProtocolLaunchDefinition>[
      AgentProtocolLaunchDefinition(
        providerId: adapter.providerId,
        executable: '/tools/${adapter.providerId}',
        adapter: adapter,
      ),
    ],
    isWindows: false,
  ),
);

class _Adapter
    implements AgentProtocolAdapter, GlobalProtocolSessionListingAdapter {
  _Adapter(this.providerId) {
    final identity = AgentSessionIdentity(
      hostId: 'local',
      providerId: providerId,
      sessionId: 'exact/id',
      sourceKind: 'test-protocol',
    );
    reference = ProtocolSessionRef(
      providerId: providerId,
      sessionId: identity.sessionId,
      cwd: Directory.current.path,
      title: 'same title is not identity',
      identity: identity,
    );
    runtime = _Session(identity);
  }
  @override
  final String providerId;
  late ProtocolSessionRef reference;
  late final _Session runtime;
  Completer<void>? resumeStarted;
  Completer<void>? resumeGate;
  Object? resumeError;
  Object? listError;
  Completer<void>? createStarted;
  Completer<void>? createGate;
  List<ProtocolSessionRef> globalReferences = <ProtocolSessionRef>[];
  int globalPageSize = 200;
  final List<String> globalListingWorkingDirectories = <String>[];
  final List<String?> globalListingCwds = <String?>[];
  final List<String?> globalListingCursors = <String?>[];
  int created = 0;
  int disposals = 0;
  int initializationCalls = 0;
  final List<ProtocolSessionRef> resumed = <ProtocolSessionRef>[];
  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.listSessions,
      ProtocolCapability.createSession,
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
    },
  );
  @override
  Future<ProtocolCapabilities> initialize() async {
    initializationCalls++;
    return capabilities;
  }

  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) => listGlobalSessions(
    workingDirectory: cwd,
    cwd: cwd,
    cursor: cursor,
    limit: limit,
  );
  @override
  Future<ProtocolSessionPage> listGlobalSessions({
    required String workingDirectory,
    String? cwd,
    String? cursor,
    int limit = 80,
  }) async {
    if (workingDirectory.trim().isEmpty) {
      throw ArgumentError.value(workingDirectory, 'workingDirectory');
    }
    if (cwd != null && cwd.trim().isEmpty) {
      throw ArgumentError.value(cwd, 'cwd');
    }
    if (listError != null) throw listError!;
    globalListingWorkingDirectories.add(workingDirectory);
    globalListingCwds.add(cwd);
    globalListingCursors.add(cursor);
    final available = globalReferences.isEmpty
        ? <ProtocolSessionRef>[reference]
        : globalReferences;
    final matching = cwd == null
        ? available
        : available.where((item) => item.cwd == cwd).toList(growable: false);
    final offset = cursor == null ? 0 : int.parse(cursor);
    final end = (offset + limit).clamp(0, matching.length).toInt();
    final pageEnd = (offset + globalPageSize).clamp(offset, end).toInt();
    return ProtocolSessionPage(
      sessions: List<ProtocolSessionRef>.unmodifiable(
        matching.sublist(offset, pageEnd),
      ),
      nextCursor: pageEnd < matching.length ? '$pageEnd' : null,
      hasMore: pageEnd < matching.length,
    );
  }

  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) =>
      resumeSession(session);
  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) async {
    resumed.add(session);
    final started = resumeStarted;
    if (started != null && !started.isCompleted) started.complete();
    await resumeGate?.future;
    if (resumeError != null) throw resumeError!;
    return runtime;
  }

  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) async {
    created++;
    final started = createStarted;
    if (started != null && !started.isCompleted) started.complete();
    await createGate?.future;
    return runtime;
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _Session implements ProtocolSession {
  _Session(this.identity);
  @override
  AgentSessionIdentity identity;
  Object? historyError;
  int releases = 0;
  final List<ProtocolEvent> historyEvents = <ProtocolEvent>[];
  final List<String?> historyCursors = <String?>[];
  final StreamController<ProtocolEvent> _events =
      StreamController<ProtocolEvent>.broadcast(sync: true);
  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: <ProtocolCapability>{ProtocolCapability.sendPrompt},
  );
  @override
  Stream<ProtocolEvent> get events => _events.stream;
  void emit(ProtocolEvent event) => _events.add(event);
  @override
  Future<ProtocolHistoryPage> readRecentHistory({
    int limit = 80,
    String? beforeCursor,
  }) async {
    if (historyError != null) throw historyError!;
    historyCursors.add(beforeCursor);
    final source = historyEvents.isEmpty
        ? <ProtocolEvent>[
            ProtocolEvent(
              conversationEvent: const AgentConversationEvent(
                id: 'answer',
                kind: AgentEventKind.assistant,
                text: 'protocol answer',
              ),
            ),
          ]
        : historyEvents;
    final end = beforeCursor == null ? source.length : int.parse(beforeCursor);
    if (end < 0 || end > source.length) {
      throw const FormatException(
        'Fake protocol cursor is outside the history.',
      );
    }
    final start = (end - limit).clamp(0, end).toInt();
    final pageEvents = List<ProtocolEvent>.unmodifiable(
      source.sublist(start, end),
    );
    return ProtocolHistoryPage(
      events: pageEvents,
      beforeCursor: start > 0 ? '$start' : null,
      hasEarlier: start > 0,
    );
  }

  @override
  Future<void> sendPrompt(String text) async {}
  @override
  Future<void> interrupt() async {}
  @override
  Future<void> respond(ProtocolPermissionDecision decision) async {}
  @override
  Future<void> release() async {
    releases++;
    if (!_events.isClosed) await _events.close();
  }
}

class _Store implements CliToolStore {
  final Map<CliToolId, String> overrides = <CliToolId, String>{};
  int resultsWrites = 0;
  @override
  Future<CliToolSettingsSnapshot> load() async => CliToolSettingsSnapshot(
    overrides: Map<CliToolId, String>.of(overrides),
    results: const <CliToolId, CliToolResult>{},
  );
  @override
  Future<void> saveOverride(CliToolId id, String? path) async {
    if (path == null) {
      overrides.remove(id);
    } else {
      overrides[id] = path;
    }
  }

  @override
  Future<void> saveResult(CliToolResult result) async {
    resultsWrites++;
  }

  @override
  Future<void> settled() async {}
}
