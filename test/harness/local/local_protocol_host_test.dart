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
      'default ACP route binds AGY to the same reviewed acp launch',
      () async {
        // AGY exposes the same ACP stdio server as OpenCode via `agy acp`, so
        // the default registry must resolve it to an AcpProtocolAdapter whose
        // launch arguments are exactly ['acp'] (no PTY, no file inventory).
        final resolver = _Resolver('agy');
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
          registry: _providers('agy'),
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
      'default ACP route binds Kimi CLI to the same reviewed acp launch',
      () async {
        // Kimi CLI serves ACP natively via `kimi acp`, so the declarative
        // registry must resolve it to an AcpProtocolAdapter whose launch
        // arguments are exactly ['acp'] (no PTY, no file inventory).
        final resolver = _Resolver('kimi');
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
          registry: _providers('kimi'),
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
      'protocol discovery failure includes concise stderr summary in logWarnings',
      () async {
        final adapter = _Adapter('codex')
          ..listError = const ProtocolProcessExitException(
            1,
            stderrTail:
                '\x1B[31mError: missing credentials\x1B[0m\nRun codex login',
          );
        final host = _injectedHost(adapter);
        addTearDown(host.dispose);

        await host.refreshLogSessions();

        expect(host.protocolErrors['codex'], same(adapter.listError));
        expect(host.logWarnings, hasLength(1));
        expect(
          host.logWarnings.single,
          contains('codex: protocol session discovery failed'),
        );
        expect(host.logWarnings.single, contains('code 1'));
        expect(host.logWarnings.single, contains('Error: missing credentials'));
        expect(host.logWarnings.single, isNot(contains('\x1B')));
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

    test(
      'concurrent provider refresh emits fast providers while a slow provider times out',
      () async {
        final slowStarted = Completer<void>();
        final fastStarted = Completer<void>();
        final neverCompletes = Completer<ProtocolSessionPage>();

        final slowAdapter = _Adapter('codex')
          ..onList = () {
            if (!slowStarted.isCompleted) slowStarted.complete();
            return neverCompletes.future;
          };
        final fastAdapter = _Adapter('opencode')
          ..onList = () async {
            if (!fastStarted.isCompleted) fastStarted.complete();
            return ProtocolSessionPage(
              sessions: <ProtocolSessionRef>[
                ProtocolSessionRef(
                  providerId: 'opencode',
                  sessionId: 'fast-1',
                  cwd: Directory.current.path,
                  title: 'Fast provider session',
                  identity: AgentSessionIdentity(
                    hostId: 'local',
                    providerId: 'opencode',
                    sessionId: 'fast-1',
                    sourceKind: 'test-protocol',
                  ),
                ),
              ],
            );
          };

        final registry = ProviderRegistry(
          configPathResolver: () async => '/fake/providers.json',
          configReader: (_) async => jsonEncode(<String, Object?>{
            'providers': <Object?>[
              for (final spec in kBuiltInHarnessProviders)
                <String, Object?>{
                  'id': spec.id,
                  'executable': spec.id,
                  'enabled': spec.id == 'codex' || spec.id == 'opencode',
                },
            ],
          }),
        );
        final host = LocalHarnessHost(
          registry: registry,
          launcher: FakePtyLauncher(),
          supported: true,
          providerRefreshTimeout: const Duration(milliseconds: 120),
          maxConcurrentProviderScans: 4,
          protocolWorkingDirectory: Directory.current.path,
          protocolResolver: _MultiResolver(const <String>{'codex', 'opencode'}),
          protocolRegistry: VerifiedAgentProtocolRegistry(
            definitions: <AgentProtocolLaunchDefinition>[
              AgentProtocolLaunchDefinition(
                providerId: 'codex',
                executable: '/tools/codex',
                adapter: slowAdapter,
              ),
              AgentProtocolLaunchDefinition(
                providerId: 'opencode',
                executable: '/tools/opencode',
                adapter: fastAdapter,
              ),
            ],
            isWindows: false,
          ),
        );
        addTearDown(host.dispose);

        final fastEmitted = Completer<List<HarnessSessionInfo>>();
        final sub = host.watchSessions().listen((sessions) {
          if (sessions.any((s) => s.providerId == 'opencode') &&
              !fastEmitted.isCompleted) {
            fastEmitted.complete(sessions);
          }
        });
        addTearDown(sub.cancel);

        // 两个提供方应并发启动，fast 不必等待 slow 超时即可上屏。
        await Future.wait<void>(<Future<void>>[
          slowStarted.future,
          fastStarted.future,
        ]);
        final emitted = await fastEmitted.future.timeout(
          const Duration(milliseconds: 80),
        );
        expect(
          emitted.any((s) => s.providerId == 'opencode'),
          isTrue,
          reason: '快提供方应在慢提供方超时前及时上屏',
        );

        // 等待整轮刷新结束，慢提供方记录 TimeoutException 错误，不崩溃。
        await host.refreshLogSessions();
        expect(host.protocolErrors['codex'], isA<TimeoutException>());
        expect(host.protocolErrors.containsKey('opencode'), isFalse);
      },
    );

    test(
      'pi protocol inventory uses protocolSessionId parsed by PiLogReader',
      () async {
        final temp = Directory.systemTemp.createTempSync('pi_inventory_');
        addTearDown(() => temp.deleteSync(recursive: true));
        final projectDir = Directory('${temp.path}/-proj')..createSync();
        File('${projectDir.path}/2026-12-01_a.jsonl').writeAsStringSync(
          '{"type":"session","id":"pi-header-99","cwd":"${Directory.current.path}"}\n'
          '{"role":"user","content":"验证 pi inventory"}\n',
        );
        final adapter = _InventoryOnlyAdapter('pi');
        final host = LocalHarnessHost(
          registry: _providers('pi', logRoot: temp.path),
          launcher: FakePtyLauncher(),
          supported: true,
          protocolWorkingDirectory: Directory.current.path,
          protocolResolver: _Resolver('pi'),
          protocolRegistry: VerifiedAgentProtocolRegistry(
            definitions: <AgentProtocolLaunchDefinition>[
              AgentProtocolLaunchDefinition(
                providerId: 'pi',
                executable: '/tools/pi',
                adapter: adapter,
              ),
            ],
            isWindows: false,
          ),
        );
        addTearDown(host.dispose);

        await host.refreshLogSessions();
        final sessions = await host.watchSessions().first;
        expect(sessions, hasLength(1));
        expect(sessions.single.providerId, 'pi');
        expect(sessions.single.source?.value, 'pi-header-99');
        expect(sessions.single.source?.kind, 'pi-session-path');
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

class _MultiResolver implements CliToolResolver {
  _MultiResolver(this.providerIds);
  final Set<String> providerIds;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => CliToolResult(
    id: tool.id,
    status: providerIds.contains(tool.id.id)
        ? CliDiscoveryStatus.available
        : CliDiscoveryStatus.notFound,
    resolvedPath: providerIds.contains(tool.id.id)
        ? overridePath ?? '/tools/${tool.id.id}'
        : null,
    version: '1.0.0',
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => CliToolInvocation(
    id: tool.id,
    executable: overridePath ?? '/tools/${tool.id.id}',
    arguments: List<String>.of(arguments),
    workingDirectory: workingDirectory,
    environment: const <String, String>{},
    runInShell: false,
    support: CliInvocationSupport.supported,
  );
}

class _InventoryOnlyAdapter extends _Adapter {
  _InventoryOnlyAdapter(super.providerId);

  @override
  ProtocolCapabilities get capabilities => const ProtocolCapabilities(
    values: <ProtocolCapability>{
      ProtocolCapability.resumeSession,
      ProtocolCapability.sendPrompt,
    },
  );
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
/// is true. Every emitted frame carries the negotiated session ID.
AdapterFakeFactory _claudeFactory({bool verifiedControls = true}) =>
    AdapterFakeFactory((_) {
      final transport = AdapterFakeTransport();
      transport.onSend = (frame) {
        final value = frame as Map;
        if (value['type'] != 'control_request') return;
        final request = value['request'];
        if (request is! Map || request['subtype'] != 'initialize') {
          throw StateError('Unexpected Claude control request $request');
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
        'turn': <String, Object?>{'id': 'turn-live'},
      },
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
  Future<ProtocolSessionPage> Function()? onList;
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
    if (onList != null) return onList!();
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
