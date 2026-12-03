import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/protocol/claude.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_transport.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

import 'protocol_adapter_fakes.dart';

const _sessionId = '12345678-1234-4234-8234-123456789012';

// Wire fixtures follow official anthropics/claude-agent-sdk-python v0.2.189
// commit 6c1b03f920981a5e93efae884a31fadbfabb9418: _cli_version.py (2.1.332),
// _internal/query.py, types.py, tests/test_query.py and test_streaming_client.py.
Map<String, Object?> _permission(Object id) => <String, Object?>{
  'type': 'control_request',
  'request_id': id,
  'request': <String, Object?>{
    'subtype': 'can_use_tool',
    'tool_name': 'Write',
    'tool_use_id': 'toolu_1',
    'input': <String, Object?>{'file_path': '/tmp/x', 'content': 'hi'},
  },
};

void main() {
  group('Claude pinned stream-json', () {
    test(
      'exact resume ID, fresh launch, stdin prompt, no protocol history',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        await harness.adapter.initialize();
        final session = await harness.adapter.resumeSession(_ref());
        expect(session.identity, _ref().identity);
        final invocation = harness.resolver.invocations.single;
        expect(invocation.arguments, contains('--resume=$_sessionId'));
        expect(
          invocation.arguments,
          contains('--permission-prompt-tool=stdio'),
        );
        expect(invocation.environment['PATH'], '/runtime/1');
        expect(invocation.runInShell, isFalse);
        expect(harness.transport.sent.first, <String, Object?>{
          'type': 'control_request',
          'request_id': 'qfli-init-1',
          'request': <String, Object?>{'subtype': 'initialize', 'hooks': null},
        });
        const prompt = 'literal prompt & \$(never a command)\nsecond line';
        await session.sendPrompt(prompt);
        expect(invocation.arguments.join(' '), isNot(contains(prompt)));
        expect(harness.transport.sent.last, <String, Object?>{
          'type': 'user',
          'session_id': _sessionId,
          'message': <String, Object?>{'role': 'user', 'content': prompt},
        });
        await expectLater(session.readRecentHistory(), throwsUnsupportedError);
        expect(harness.transport.calls, isEmpty);
        await session.interrupt();
        expect(
          (harness.transport.sent.last as Map)['request'],
          <String, Object?>{'subtype': 'interrupt'},
        );
        await session.release();
        await session.release();
        expect(harness.transport.closeCount, 1);
      },
    );

    test(
      'concurrent initialize cannot verify controls for the captured launch version',
      () async {
        final resolver = _ConcurrentVersionResolver(<String>[
          '2.1.332',
          '2.1.333',
          '2.1.332',
        ]);
        final factory = _DelayedFactory();
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
          initializeTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(adapter.dispose);
        await adapter.initialize();

        final opening = adapter.createSession(cwd: '/work');
        await factory.startEntered.future;
        await adapter.initialize();
        factory.finishStart.complete();

        final session = await opening;
        expect(
          factory.invocations.single.arguments,
          isNot(contains('--permission-prompt-tool=stdio')),
        );
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isFalse,
        );
        expect(
          session.capabilities.supports(ProtocolCapability.interrupt),
          isFalse,
        );
        expect(adapter.permissionControlsVerified, isFalse);
        expect(factory.transports.single.sent, isEmpty);
        await session.release();
      },
    );

    for (final stage in <String>['initialize', 'launchVersion', 'invocation']) {
      test('dispose during $stage resolution prevents startup', () async {
        final resolver = _DelayedResolver();
        final factory = AdapterFakeFactory((_) => AdapterFakeTransport());
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
        );
        addTearDown(adapter.dispose);
        if (stage != 'initialize') await adapter.initialize();
        resolver.delayVersion = stage != 'invocation';
        resolver.delayInvocation = stage == 'invocation';

        final pending = stage == 'initialize'
            ? adapter.initialize()
            : adapter.createSession(cwd: '/work');
        final failed = expectLater(pending, throwsA(isA<StateError>()));
        await resolver.entered.future;
        await adapter.dispose();
        expect(adapter.capabilities.values, isEmpty);
        resolver.finish.complete();
        await failed;

        expect(
          resolver.invocations,
          stage == 'invocation' ? hasLength(1) : isEmpty,
        );
        expect(factory.transports, isEmpty);
        expect(adapter.capabilities.values, isEmpty);
      });
    }

    for (final version in <String>['2.1.332', '2.1.333']) {
      test(
        'dispose during factory await closes $version child without initialization',
        () async {
          final resolver = _ClaudeResolver()..version = version;
          final factory = _DelayedFactory();
          final adapter = ClaudeCodeProtocolAdapter(
            resolver: resolver,
            transportFactory: factory,
            launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
          );
          addTearDown(adapter.dispose);
          final opening = adapter.resumeSession(_ref());
          final failed = expectLater(opening, throwsA(isA<StateError>()));
          await factory.startEntered.future;
          await adapter.dispose();
          factory.finishStart.complete();
          await failed;

          expect(factory.transports.single.closeCount, 1);
          expect(factory.transports.single.sent, isEmpty);
          expect(
            factory.invocations.single.arguments,
            contains('--resume=$_sessionId'),
          );
          expect(adapter.capabilities.values, isEmpty);
          expect(adapter.permissionControlsVerified, isFalse);
        },
      );
    }

    for (final mutation in <String>[
      'path',
      'override',
      'arguments',
      'environment',
    ]) {
      test(
        '$mutation mutation between version and invocation cannot enable controls',
        () async {
          final resolver = _MutationResolver(mutation);
          final probe = _LaunchVersionProbe(() => resolver.actualVersion);
          final factory = AdapterFakeFactory((_) => AdapterFakeTransport());
          var override = '/verified/claude';
          var overrideReads = 0;
          final adapter = ClaudeCodeProtocolAdapter(
            resolver: resolver,
            transportFactory: factory,
            launchVersionProbe: probe,
            overridePath: () {
              overrideReads++;
              return override;
            },
          );
          addTearDown(adapter.dispose);
          await adapter.initialize();
          resolver.mutate = true;
          final opening = adapter.createSession(cwd: '/work');
          final failed = expectLater(opening, throwsA(isA<StateError>()));
          await resolver.entered.future;
          override = '/unverified/claude';
          resolver.finish.complete();
          await failed;

          expect(overrideReads, 2);
          expect(resolver.overrides.last, '/verified/claude');
          expect(factory.transports, isEmpty);
          expect(adapter.permissionControlsVerified, isFalse);
          if (mutation == 'environment') {
            expect(
              probe.invocations.single.environment['NODE_OPTIONS'],
              'unverified-runtime',
            );
          } else {
            expect(probe.invocations, isEmpty);
          }
        },
      );
    }

    test(
      'actual launch uses the exact probed frozen executable arguments and environment',
      () async {
        final resolver = _ClaudeResolver();
        final probe = _LaunchVersionProbe(() => resolver.version)
          ..entered = Completer<void>()
          ..finish = Completer<void>();
        final factory = _DelayedFactory();
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: probe,
        );
        addTearDown(adapter.dispose);
        final opening = adapter.resumeSession(_ref());
        await probe.entered!.future;
        final original = resolver.invocations.single;
        original.environment['PATH'] = '/unverified/runtime';
        original.arguments.clear();
        resolver.executable = '/unverified/claude';
        resolver.version = '2.1.333';
        probe.finish!.complete();
        await factory.startEntered.future;
        factory.finishStart.complete();
        final session = await opening;
        final invocation = factory.invocations.single;
        final versionInvocation = probe.invocations.single;

        expect(invocation.executable, versionInvocation.executable);
        expect(invocation.executable, '/fresh/claude');
        expect(invocation.environment, versionInvocation.environment);
        expect(invocation.environment['PATH'], '/runtime/1');
        expect(invocation.workingDirectory, versionInvocation.workingDirectory);
        expect(invocation.runInShell, versionInvocation.runInShell);
        expect(versionInvocation.arguments, <String>['--version']);
        expect(invocation.arguments, contains('--resume=$_sessionId'));
        expect(
          invocation.arguments,
          contains('--permission-prompt-tool=stdio'),
        );
        expect(
          () => invocation.environment['PATH'] = '/different',
          throwsUnsupportedError,
        );
        expect(() => invocation.arguments.clear(), throwsUnsupportedError);
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isTrue,
        );
        await session.release();
      },
    );

    test(
      'Windows shim probe and launch retain the same script and command processor',
      () async {
        final resolver = _ShimResolver();
        final probe = _LaunchVersionProbe(() => resolver.version);
        final factory = _DelayedFactory();
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: probe,
        );
        addTearDown(adapter.dispose);
        final opening = adapter.resumeSession(_ref());
        await factory.startEntered.future;
        factory.finishStart.complete();
        final session = await opening;
        final invocation = factory.invocations.single;
        final versionInvocation = probe.invocations.single;

        expect(invocation.executable, r'C:\Windows\System32\cmd.exe');
        expect(versionInvocation.executable, invocation.executable);
        expect(
          versionInvocation.arguments,
          windowsShellShimInvocation(
            scriptPath: resolver.executable,
            arguments: <String>['--version'],
          ),
        );
        expect(invocation.arguments.last, contains(resolver.executable));
        expect(
          invocation.arguments.last,
          contains('--permission-prompt-tool=stdio'),
        );
        expect(versionInvocation.environment, invocation.environment);
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isTrue,
        );
        await session.release();
      },
    );

    test(
      'dispose during actual launch version probe prevents child startup',
      () async {
        final resolver = _ClaudeResolver();
        final probe = _LaunchVersionProbe(() => resolver.version)
          ..entered = Completer<void>()
          ..finish = Completer<void>();
        final factory = AdapterFakeFactory((_) => AdapterFakeTransport());
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: probe,
        );
        addTearDown(adapter.dispose);
        final opening = adapter.createSession(cwd: '/work');
        final failed = expectLater(opening, throwsA(isA<StateError>()));
        await probe.entered!.future;
        await adapter.dispose();
        probe.finish!.complete();
        await failed;
        expect(factory.transports, isEmpty);
        expect(adapter.capabilities.values, isEmpty);
      },
    );

    test(
      'dispose attempts every child and caches completion including the first close error',
      () async {
        final closeFailure = StateError('first close failed');
        final firstTransport = _FailingCloseTransport(closeFailure);
        final secondTransport = _DelayedCloseTransport();
        var created = 0;
        final harness = _Harness(
          createTransport: () =>
              created++ == 0 ? firstTransport : secondTransport,
        );
        addTearDown(() async {
          if (!secondTransport.finishClose.isCompleted)
            secondTransport.finishClose.complete();
          await expectLater(
            harness.adapter.dispose(),
            throwsA(same(closeFailure)),
          );
        });
        final first = await harness.adapter.createSession(cwd: '/work/first');
        final second = await harness.adapter.createSession(cwd: '/work/second');
        final disposing = harness.adapter.dispose();
        var completed = false;
        final failed = expectLater(
          disposing.whenComplete(() {
            completed = true;
          }),
          throwsA(same(closeFailure)),
        );
        final repeated = harness.adapter.dispose();
        expect(identical(disposing, repeated), isTrue);
        expect(first.capabilities.values, isEmpty);
        expect(second.capabilities.values, isEmpty);
        expect(harness.adapter.permissionControlsVerified, isFalse);
        final sentBefore = secondTransport.sent.length;
        await expectLater(
          second.sendPrompt('must not send'),
          throwsA(isA<StateError>()),
        );
        await expectLater(second.interrupt(), throwsA(isA<StateError>()));
        await expectLater(
          second.respond(
            const ProtocolPermissionDecision(
              requestId: 'stale',
              decision: 'allow',
            ),
          ),
          throwsA(isA<StateError>()),
        );
        expect(secondTransport.sent, hasLength(sentBefore));
        await firstTransport.failed.future;
        expect(firstTransport.closeCount, 1);
        expect(secondTransport.closeEntered.isCompleted, isTrue);
        expect(completed, isFalse);
        secondTransport.finishClose.complete();
        await failed;

        expect(firstTransport.closeCount, 1);
        expect(secondTransport.closeCount, 1);
        expect(identical(harness.adapter.dispose(), disposing), isTrue);
        await expectLater(repeated, throwsA(same(closeFailure)));
        await expectLater(
          harness.adapter.dispose(),
          throwsA(same(closeFailure)),
        );
        expect(firstTransport.closeCount, 1);
        expect(secondTransport.closeCount, 1);
        expect(harness.adapter.capabilities.values, isEmpty);
      },
    );

    test('successful dispose repeats the same cleanup future', () async {
      final harness = _Harness();
      final session = await harness.adapter.createSession(cwd: '/work');
      final first = harness.adapter.dispose();
      expect(identical(first, harness.adapter.dispose()), isTrue);
      await first;
      expect(identical(first, harness.adapter.dispose()), isTrue);
      await harness.adapter.dispose();
      expect(harness.transport.closeCount, 1);
      expect(session.capabilities.values, isEmpty);
    });

    test(
      'dispose during initialize reply rejects the opening session',
      () async {
        final harness = _Harness(reply: false);
        addTearDown(harness.adapter.dispose);
        final opening = harness.adapter.resumeSession(_ref());
        final failed = expectLater(opening, throwsA(isA<StateError>()));
        await harness.initializeSent.future;
        await harness.adapter.dispose();
        await failed;

        expect(harness.transport.closeCount, 1);
        expect(harness.transport.sent, hasLength(1));
        expect(harness.adapter.capabilities.values, isEmpty);
        expect(harness.adapter.permissionControlsVerified, isFalse);
      },
    );

    test(
      'verified launch keeps controls when concurrent initialize changes version',
      () async {
        final resolver = _ConcurrentVersionResolver(<String>[
          '2.1.332',
          '2.1.332',
          '2.1.333',
        ]);
        final factory = _DelayedFactory();
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
        );
        addTearDown(adapter.dispose);
        await adapter.initialize();
        final opening = adapter.createSession(cwd: '/work');
        await factory.startEntered.future;
        await adapter.initialize();
        factory.finishStart.complete();
        final session = await opening;

        expect(adapter.version, '2.1.333');
        expect(
          factory.invocations.single.arguments,
          contains('--permission-prompt-tool=stdio'),
        );
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isTrue,
        );
        expect(
          session.capabilities.supports(ProtocolCapability.interrupt),
          isTrue,
        );
        expect(factory.transports.single.sent, hasLength(1));
        await session.release();
      },
    );

    test(
      'concurrent starts keep permission gates bound to captured launch versions',
      () async {
        final resolver = _ConcurrentVersionResolver(<String>[
          '2.1.332',
          '2.1.333',
          '2.1.332',
        ]);
        final factory = _DelayedFactory();
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
          initializeTimeout: const Duration(milliseconds: 50),
        );
        addTearDown(adapter.dispose);
        await adapter.initialize();

        final unverifiedOpening = adapter.createSession(
          cwd: '/work/unverified',
        );
        await factory.startEntered.future;
        final verifiedOpening = adapter.createSession(cwd: '/work/verified');
        final verifiedSession = await verifiedOpening;
        expect(
          verifiedSession.capabilities.supports(
            ProtocolCapability.respondToPermission,
          ),
          isTrue,
        );
        expect(
          factory.invocations[1].arguments,
          contains('--permission-prompt-tool=stdio'),
        );

        factory.finishStart.complete();
        final unverifiedSession = await unverifiedOpening;
        expect(
          factory.invocations[0].arguments,
          isNot(contains('--permission-prompt-tool=stdio')),
        );
        expect(
          unverifiedSession.capabilities.supports(
            ProtocolCapability.respondToPermission,
          ),
          isFalse,
        );
        expect(
          unverifiedSession.capabilities.supports(ProtocolCapability.interrupt),
          isFalse,
        );
        expect(adapter.permissionControlsVerified, isTrue);
        await verifiedSession.release();
        await unverifiedSession.release();
      },
    );

    test(
      'buffers assistant and permission frames through initialize and first listener',
      () async {
        final harness = _Harness(emitStartupFrames: true);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'before-listener',
            'content': 'live before listener',
          },
        });
        harness.transport.emit(_permission('before-listener-permission'));
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        expect(events, isEmpty);
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'during-listen',
            'content': 'live during listener attach',
          },
        });
        await Future<void>.microtask(() {});

        expect(
          events.map((event) => event.conversationEvent.kind),
          <AgentEventKind>[
            AgentEventKind.assistant,
            AgentEventKind.approval,
            AgentEventKind.assistant,
            AgentEventKind.approval,
            AgentEventKind.assistant,
          ],
        );
        expect(events.first.conversationEvent.text, 'startup assistant');
        expect(events[2].conversationEvent.text, 'live before listener');
        expect(events[3].permissionRequest?.decisions, <String>[
          'allow',
          'deny',
        ]);
        expect(
          events.last.conversationEvent.text,
          'live during listener attach',
        );
        expect(
          events.every((event) => event.hasMatchingTranscriptProjection),
          isTrue,
        );
        await session.respond(
          ProtocolPermissionDecision(
            requestId: events[1].permissionRequest!.requestId,
            decision: 'allow',
          ),
        );
        expect(
          (harness.transport.sent.last as Map)['response'],
          containsPair('request_id', 'startup-permission'),
        );
        await sub.cancel();
        await session.release();
      },
    );

    test('startup frame overflow fails closed', () async {
      final harness = _Harness(reply: false);
      addTearDown(harness.adapter.dispose);
      final opening = harness.adapter.resumeSession(_ref());
      final failedOpen = expectLater(opening, throwsA(isA<StateError>()));
      final transport = await harness.transportCreated.future;
      await harness.initializeSent.future;
      for (var index = 0; index < 257; index++) {
        transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'overflow-$index',
            'content': <Object?>[
              <String, Object?>{'type': 'text', 'text': 'x'},
            ],
          },
        });
        if (index == 255) {
          await Future<void>.microtask(() {});
          expect(transport.closeCount, 0);
        }
      }

      await failedOpen;
      expect(transport.closeCount, 1);
      expect(transport.sent, hasLength(1));
    });

    test(
      'startup frame byte limit fails closed below the frame count limit',
      () async {
        final harness = _Harness(reply: false);
        addTearDown(harness.adapter.dispose);
        final opening = harness.adapter.resumeSession(_ref());
        final failed = expectLater(opening, throwsA(isA<StateError>()));
        await harness.initializeSent.future;
        final payload = List<String>.filled(550000, 'é').join();
        for (var index = 0; index < 2; index++) {
          harness.transport.emit(<String, Object?>{
            'type': 'system',
            'payload': payload,
          });
          if (index == 0) expect(harness.transport.closeCount, 0);
        }
        await failed;

        expect(harness.transport.closeCount, 1);
        expect(harness.transport.sent, hasLength(1));
        expect(harness.adapter.permissionControlsVerified, isFalse);
      },
    );

    test('startup event byte limit invalidates queued permissions', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(cwd: '/work');
      harness.transport.emit(_permission('queued-before-byte-overflow'));
      final payload = List<String>.filled(400000, 'é').join();
      for (var index = 0; index < 2; index++) {
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'large-$index',
            'content': payload,
          },
        });
        if (index == 0) {
          expect(
            session.capabilities.supports(ProtocolCapability.sendPrompt),
            isTrue,
          );
        }
      }

      expect(session.capabilities.values, isEmpty);
      expect(
        (harness.transport.requestIds as InMemoryRpcRequestIdMap).length,
        0,
      );
      final events = <ProtocolEvent>[];
      final sub = session.events.listen(events.add);
      expect(events, isEmpty);
      await sub.cancel();
      await session.release();
      expect(harness.transport.closeCount, 1);
    });

    test(
      'startup event overflow fails closed before the first listener',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        for (var index = 0; index < 257; index++) {
          harness.transport.emit(<String, Object?>{
            'type': 'assistant',
            'message': <String, Object?>{
              'id': 'event-overflow-$index',
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': 'buffered'},
              ],
            },
          });
          if (index == 255) {
            expect(
              session.capabilities.supports(ProtocolCapability.sendPrompt),
              isTrue,
            );
          }
        }

        expect(session.capabilities.values, isEmpty);
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        expect(events, isEmpty);
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'fatal transport end clears queued permissions and drops buffered events',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        harness.transport.emit(_permission('queued-permission'));
        for (var index = 0; index < 255; index++) {
          harness.transport.emit(<String, Object?>{
            'type': 'assistant',
            'message': <String, Object?>{
              'id': 'buffered-$index',
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': 'buffered'},
              ],
            },
          });
        }

        final messagesBeforeEnd = harness.transport.sent.length;
        await harness.transport.end();
        expect(session.capabilities.values, isEmpty);
        expect(harness.adapter.permissionControlsVerified, isFalse);
        expect(
          (harness.transport.requestIds as InMemoryRpcRequestIdMap).length,
          0,
        );
        await expectLater(
          session.respond(
            const ProtocolPermissionDecision(
              requestId: 'queued-permission',
              decision: 'allow',
            ),
          ),
          throwsA(isA<StateError>()),
        );
        expect(harness.transport.sent, hasLength(messagesBeforeEnd));
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        expect(events, isEmpty);
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'fatal transport error clears permissions and rejects later frames',
      () async {
        final transport = _DelayedCloseTransport();
        final harness = _Harness(createTransport: () => transport);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(
          events.add,
          onError: (Object _, StackTrace __) {},
        );
        harness.transport.emit(_permission('before-error'));
        expect(events, hasLength(1));

        final sentBeforeError = harness.transport.sent.length;
        harness.transport.fail(StateError('simulated transport failure'));
        harness.transport.emit(_permission('after-error'));
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'after-error',
            'content': 'must be ignored',
          },
        });
        expect(
          (harness.transport.requestIds as InMemoryRpcRequestIdMap).length,
          0,
        );
        expect(session.capabilities.values, isEmpty);
        expect(harness.adapter.permissionControlsVerified, isFalse);
        await expectLater(
          session.respond(
            ProtocolPermissionDecision(
              requestId: events.single.permissionRequest!.requestId,
              decision: 'allow',
            ),
          ),
          throwsA(isA<StateError>()),
        );
        expect(events, hasLength(1));
        expect(harness.transport.sent, hasLength(sentBeforeError));
        transport.finishClose.complete();
        await sub.cancel();
        await session.release();
        expect(transport.closeCount, 1);
      },
    );

    test('unverified versions never enable or send controls', () async {
      for (final version in <String>[
        '2.1.331',
        '2.1.333',
        '3.0.0',
        '2.1.332-beta',
        'unknown',
      ]) {
        final harness = _Harness()..resolver.version = version;
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isFalse,
        );
        expect(
          session.capabilities.supports(ProtocolCapability.interrupt),
          isFalse,
        );
        expect(
          session.capabilities.supports(ProtocolCapability.sendPrompt),
          isTrue,
        );
        expect(
          harness.resolver.invocations.single.arguments,
          isNot(contains('--permission-prompt-tool=stdio')),
        );
        harness.transport.emit(_permission('perm_1'));
        await expectLater(
          session.interrupt(),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        await expectLater(
          session.respond(
            const ProtocolPermissionDecision(
              requestId: 'unknown',
              decision: 'allow',
            ),
          ),
          throwsA(isA<ProtocolCapabilityException>()),
        );
        expect(events, isEmpty);
        expect(harness.transport.sent, isEmpty);
        await session.sendPrompt('still available');
        expect((harness.transport.sent.single as Map)['type'], 'user');
        await sub.cancel();
        await session.release();
      }
    });

    test(
      'mismatched initialize fixture hides permission and interrupt controls',
      () async {
        final harness = _Harness(validInitialize: false);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        expect(
          session.capabilities.supports(ProtocolCapability.respondToPermission),
          isFalse,
        );
        expect(harness.adapter.permissionControlsVerified, isFalse);
        await session.release();
      },
    );

    test(
      'exact typed request IDs, advertised decisions, cancellation and stale IDs',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.resumeSession(_ref());
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        harness.transport.emit(_permission(1));
        harness.transport.emit(_permission('1'));
        final numeric = events[0].permissionRequest!;
        final string = events[1].permissionRequest!;
        expect(numeric.requestId, isNot(string.requestId));
        expect(numeric.decisions, <String>['allow', 'deny']);
        for (final event in events) {
          expect(event.hasMatchingTranscriptProjection, isTrue);
          expect(
            event.transcriptEvent!.requestId,
            event.permissionRequest!.requestId,
          );
          expect(
            event.transcriptEvent!.options,
            event.permissionRequest!.decisions,
          );
        }
        final sentBefore = harness.transport.sent.length;
        await session.respond(
          ProtocolPermissionDecision(
            requestId: numeric.requestId,
            decision: 'approve',
          ),
        );
        expect(harness.transport.sent, hasLength(sentBefore));
        await session.respond(
          ProtocolPermissionDecision(
            requestId: numeric.requestId,
            decision: 'allow',
          ),
        );
        expect(harness.transport.sent.last, <String, Object?>{
          'type': 'control_response',
          'response': <String, Object?>{
            'subtype': 'success',
            'request_id': 1,
            'response': <String, Object?>{
              'behavior': 'allow',
              'updatedInput': <String, Object?>{
                'file_path': '/tmp/x',
                'content': 'hi',
              },
            },
          },
        });
        await session.respond(
          ProtocolPermissionDecision(
            requestId: numeric.requestId,
            decision: 'deny',
          ),
        );
        expect(harness.transport.sent, hasLength(sentBefore + 1));
        harness.transport.emit(<String, Object?>{
          'type': 'control_cancel_request',
          'request_id': '1',
        });
        await session.respond(
          ProtocolPermissionDecision(
            requestId: string.requestId,
            decision: 'deny',
          ),
        );
        expect(harness.transport.sent, hasLength(sentBefore + 1));
        harness.transport.emit(_permission('perm_deny'));
        final denied = events.last.permissionRequest!;
        await session.respond(
          ProtocolPermissionDecision(
            requestId: denied.requestId,
            decision: 'deny',
            text: 'Do not write',
          ),
        );
        expect(
          (harness.transport.sent.last as Map)['response'],
          <String, Object?>{
            'subtype': 'success',
            'request_id': 'perm_deny',
            'response': <String, Object?>{
              'behavior': 'deny',
              'message': 'Do not write',
            },
          },
        );
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'cancel only invalidates its own request and foreign session IDs send nothing',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final first = await harness.adapter.resumeSession(_ref());
        final firstTransport = harness.factory.transports.first;
        final second = await harness.adapter.createSession(cwd: '/work');
        final events = <ProtocolEvent>[];
        final sub = first.events.listen(events.add);
        firstTransport.emit(_permission('one'));
        firstTransport.emit(_permission('two'));
        firstTransport.emit(<String, Object?>{
          'type': 'control_cancel_request',
          'request_id': 'one',
        });
        final before = harness.transport.sent.length;
        await second.respond(
          ProtocolPermissionDecision(
            requestId: events[1].permissionRequest!.requestId,
            decision: 'allow',
          ),
        );
        expect(harness.transport.sent, hasLength(before));
        await first.respond(
          ProtocolPermissionDecision(
            requestId: events[1].permissionRequest!.requestId,
            decision: 'allow',
          ),
        );
        expect(
          (firstTransport.sent.last as Map)['response'],
          containsPair('request_id', 'two'),
        );
        await sub.cancel();
        await first.release();
        await second.release();
      },
    );

    test(
      'text deltas accumulate, final block reuses ID, private blocks stay absent',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.resumeSession(_ref());
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        void stream(Map<String, Object?> event) =>
            harness.transport.emit(<String, Object?>{
              'type': 'stream_event',
              'session_id': _sessionId,
              'event': event,
            });
        stream(<String, Object?>{
          'type': 'message_start',
          'message': <String, Object?>{'id': 'msg_1'},
        });
        stream(<String, Object?>{
          'type': 'content_block_start',
          'index': 0,
          'content_block': <String, Object?>{'type': 'text', 'text': ''},
        });
        stream(<String, Object?>{
          'type': 'content_block_delta',
          'index': 0,
          'delta': <String, Object?>{'type': 'text_delta', 'text': 'Hello '},
        });
        stream(<String, Object?>{
          'type': 'content_block_delta',
          'index': 0,
          'delta': <String, Object?>{'type': 'text_delta', 'text': 'world'},
        });
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'session_id': _sessionId,
          'timestamp': '2026-12-02T12:00:00Z',
          'encrypted_content': 'secret-envelope',
          'message': <String, Object?>{
            'id': 'msg_1',
            'content': <Object?>[
              <String, Object?>{'type': 'text', 'text': 'Hello world'},
              <String, Object?>{
                'type': 'thinking',
                'thinking': 'private-reasoning',
                'signature': 'secret-signature',
              },
              <String, Object?>{
                'type': 'redacted_thinking',
                'data': 'secret-redacted',
              },
            ],
          },
        });
        harness.transport.emit(<String, Object?>{
          'type': 'result',
          'result': 'Hello world',
          'is_error': false,
        });
        expect(events.map((event) => event.conversationEvent.text), <String>[
          'Hello ',
          'Hello world',
          'Hello world',
        ]);
        expect(
          events.map((event) => event.conversationEvent.id).toSet(),
          hasLength(1),
        );
        final serialized = jsonEncode(
          events.map((event) => event.conversationEvent.toJson()).toList(),
        );
        expect(serialized, isNot(contains('secret')));
        expect(serialized, isNot(contains('private-reasoning')));
        expect(
          events.every((event) => event.hasMatchingTranscriptProjection),
          isTrue,
        );
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'tool facts are projected without raw input maps or invented counts',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.resumeSession(_ref());
        final events = <ProtocolEvent>[];
        final sub = session.events.listen(events.add);
        harness.transport.emit(<String, Object?>{
          'type': 'assistant',
          'message': <String, Object?>{
            'id': 'msg_tool',
            'content': <Object?>[
              <String, Object?>{
                'type': 'tool_use',
                'id': 'tool_bash',
                'name': 'Bash',
                'input': <String, Object?>{
                  'command': 'git status',
                  'private': 'secret',
                },
              },
              <String, Object?>{
                'type': 'tool_use',
                'id': 'tool_edit',
                'name': 'Edit',
                'input': <String, Object?>{
                  'file_path': '/work/a.dart',
                  'old_string': 'a',
                  'new_string': 'b',
                },
              },
            ],
          },
        });
        expect(events.first.command, 'git status');
        expect(events.last.conversationEvent.files.single.path, '/work/a.dart');
        expect(events.last.conversationEvent.files.single.additions, isNull);
        expect(
          events.every((event) => event.conversationEvent.extra.isEmpty),
          isTrue,
        );
        expect(
          jsonEncode(
            events.map((event) => event.conversationEvent.toJson()).toList(),
          ),
          isNot(contains('secret')),
        );
        await sub.cancel();
        await session.release();
      },
    );

    test(
      'inventory lists references without starting children or supplying history',
      () async {
        var inventoryCalls = 0;
        final resolver = _ClaudeResolver();
        final factory = AdapterFakeFactory((_) => AdapterFakeTransport());
        final adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: factory,
          launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
          inventory: ({required cwd, required limit}) async {
            inventoryCalls++;
            return <LogSessionRef>[
              LogSessionRef(
                providerId: 'claude',
                id: 'log:claude:$_sessionId',
                title: 'Saved',
                filePath: '/inventory/$_sessionId.jsonl',
                updatedAt: DateTime.utc(2026),
                workingDirectory: '/work',
              ),
            ];
          },
        );
        addTearDown(adapter.dispose);
        await adapter.initialize();
        final page = await adapter.listSessions(cwd: '/work');
        expect(page.sessions.single.sessionId, _sessionId);
        expect(page.sessions.single.sourceRef, '/inventory/$_sessionId.jsonl');
        expect(inventoryCalls, 1);
        expect(factory.transports, isEmpty);
      },
    );

    test(
      'initialize timeout closes only the failed child and retry keeps exact ID',
      () async {
        final harness = _Harness(reply: false);
        addTearDown(harness.adapter.dispose);
        await expectLater(
          harness.adapter.resumeSession(_ref()),
          throwsA(isA<TimeoutException>()),
        );
        expect(harness.transport.closeCount, 1);
        harness.reply = true;
        final session = await harness.adapter.resumeSession(_ref());
        expect(session.identity.sessionId, _sessionId);
        expect(harness.factory.transports, hasLength(2));
        await session.release();
      },
    );
  });
}

ProtocolSessionRef _ref() => const ProtocolSessionRef(
  providerId: 'claude',
  sessionId: _sessionId,
  cwd: '/work',
  title: 'Saved',
  identity: AgentSessionIdentity(
    hostId: 'local',
    providerId: 'claude',
    sessionId: _sessionId,
    sourceKind: 'claude-stream-json',
  ),
);

class _ClaudeResolver extends AdapterFakeResolver {
  String executable = '/fresh/claude';
  final Map<String, String> environment = <String, String>{};

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => CliToolResult(
    id: tool.id,
    status: CliDiscoveryStatus.available,
    resolvedPath: executable,
    version: version,
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    final invocation = CliToolInvocation(
      id: tool.id,
      executable: executable,
      arguments: List<String>.of(arguments),
      workingDirectory: workingDirectory,
      environment: <String, String>{
        'PATH': '/runtime/${++resolutions}',
        ...environment,
      },
      runInShell: false,
      support: launchSupported
          ? CliInvocationSupport.supported
          : CliInvocationSupport.unsupportedShellShim,
    );
    invocations.add(invocation);
    return invocation;
  }
}

class _ShimResolver extends _ClaudeResolver {
  _ShimResolver() {
    executable = r'C:\tools\claude.cmd';
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => CliToolInvocation(
    id: tool.id,
    executable: r'C:\Windows\System32\cmd.exe',
    arguments: windowsShellShimInvocation(
      scriptPath: executable,
      arguments: arguments,
    )!,
    workingDirectory: workingDirectory,
    environment: <String, String>{
      'PATH': r'C:\tools',
      'ComSpec': r'C:\Windows\System32\cmd.exe',
    },
    runInShell: false,
    support: CliInvocationSupport.supported,
  );
}

class _LaunchVersionProbe implements CliVersionProbe {
  _LaunchVersionProbe(this.version);

  final String Function() version;
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];
  Completer<void>? entered;
  Completer<void>? finish;

  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async {
    invocations.add(
      CliToolInvocation(
        id: CliToolId.claude,
        executable: executable,
        arguments: arguments,
        workingDirectory: workingDirectory,
        environment: environment,
        runInShell: runInShell,
        support: CliInvocationSupport.supported,
      ),
    );
    final output = version();
    entered?.complete();
    if (finish case final completion?) await completion.future;
    return CliProbeOutput(exitCode: 0, output: output);
  }
}

class _MutationResolver extends _ClaudeResolver {
  _MutationResolver(this.mutation) {
    executable = '/verified/claude';
  }

  final String mutation;
  bool mutate = false;
  String actualVersion = '2.1.332 (Claude Code)';
  final List<String?> overrides = <String?>[];
  final Completer<void> entered = Completer<void>();
  final Completer<void> finish = Completer<void>();

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    overrides.add(overridePath);
    if (mutate) {
      entered.complete();
      await finish.future;
      if (mutation == 'path' || mutation == 'override')
        executable = '/unverified/claude';
      if (mutation == 'environment') {
        environment['NODE_OPTIONS'] = 'unverified-runtime';
        actualVersion = '2.1.333 (Claude Code)';
      }
    }
    final invocation = await super.resolveInvocation(
      tool,
      arguments: arguments,
      workingDirectory: workingDirectory,
      overridePath: overridePath,
    );
    if (mutate && mutation == 'arguments')
      invocation.arguments.add('--unverified-wrapper');
    return invocation;
  }
}

class _FailingCloseTransport extends AdapterFakeTransport {
  _FailingCloseTransport(this.failure);
  final Object failure;
  final Completer<void> failed = Completer<void>();

  @override
  Future<void> close() async {
    await super.close();
    failed.complete();
    throw failure;
  }
}

class _DelayedFactory extends AdapterFakeFactory {
  _DelayedFactory() : super((_) => _transport());

  static AdapterFakeTransport _transport() {
    final transport = AdapterFakeTransport();
    transport.onSend = (frame) {
      final value = frame as Map;
      if (value['type'] != 'control_request') return;
      final request = value['request'] as Map;
      transport.emit(<String, Object?>{
        'type': 'control_response',
        'response': <String, Object?>{
          'subtype': 'success',
          'request_id': value['request_id'],
          'response': request['subtype'] == 'initialize'
              ? <String, Object?>{
                  'commands': <Object?>[],
                  'output_style': 'default',
                }
              : <String, Object?>{},
        },
      });
    };
    return transport;
  }

  final Completer<void> startEntered = Completer<void>();
  final Completer<void> finishStart = Completer<void>();
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];

  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    final index = invocations.length;
    invocations.add(invocation);
    final transport = await super.start(invocation: invocation);
    if (index == 0) {
      startEntered.complete();
      await finishStart.future;
    }
    return transport;
  }
}

class _DelayedCloseTransport extends AdapterFakeTransport {
  final Completer<void> finishClose = Completer<void>();
  final Completer<void> closeEntered = Completer<void>();

  @override
  Future<void> close() async {
    closeEntered.complete();
    await finishClose.future;
    await super.close();
  }
}

class _DelayedResolver extends _ClaudeResolver {
  bool delayVersion = false;
  bool delayInvocation = false;
  final Completer<void> entered = Completer<void>();
  final Completer<void> finish = Completer<void>();

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    if (delayVersion) {
      entered.complete();
      await finish.future;
    }
    return super.resolve(tool, overridePath: overridePath);
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    if (delayInvocation) {
      entered.complete();
      await finish.future;
    }
    return super.resolveInvocation(
      tool,
      arguments: arguments,
      workingDirectory: workingDirectory,
      overridePath: overridePath,
    );
  }
}

class _ConcurrentVersionResolver extends _ClaudeResolver {
  _ConcurrentVersionResolver(this.versions);

  final List<String> versions;
  int _nextVersion = 0;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    version = versions[_nextVersion++];
    return super.resolve(tool, overridePath: overridePath);
  }
}

class _Harness {
  _Harness({
    this.validInitialize = true,
    this.reply = true,
    this.emitStartupFrames = false,
    AdapterFakeTransport Function()? createTransport,
  }) {
    factory = AdapterFakeFactory((_) {
      final transport = createTransport?.call() ?? AdapterFakeTransport();
      if (!transportCreated.isCompleted) transportCreated.complete(transport);
      transport.onSend = (frame) {
        final value = frame as Map;
        if (value['type'] == 'control_request' && !initializeSent.isCompleted) {
          initializeSent.complete();
        }
        if (value['type'] != 'control_request' || !reply) return;
        final request = value['request'] as Map;
        if (emitStartupFrames && request['subtype'] == 'initialize') {
          transport.emit(<String, Object?>{
            'type': 'assistant',
            'message': <String, Object?>{
              'id': 'startup-assistant',
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': 'startup assistant'},
              ],
            },
          });
          transport.emit(_permission('startup-permission'));
        }
        transport.emit(<String, Object?>{
          'type': 'control_response',
          'response': <String, Object?>{
            'subtype': 'success',
            'request_id': value['request_id'],
            'response': request['subtype'] == 'initialize'
                ? (validInitialize
                      ? <String, Object?>{
                          'commands': <Object?>[],
                          'output_style': 'default',
                        }
                      : <String, Object?>{})
                : <String, Object?>{},
          },
        });
      };
      return transport;
    });
    adapter = ClaudeCodeProtocolAdapter(
      resolver: resolver,
      transportFactory: factory,
      launchVersionProbe: _LaunchVersionProbe(() => resolver.version),
      initializeTimeout: const Duration(milliseconds: 50),
    );
  }
  final Completer<AdapterFakeTransport> transportCreated =
      Completer<AdapterFakeTransport>();
  final Completer<void> initializeSent = Completer<void>();
  final _ClaudeResolver resolver = _ClaudeResolver();
  final bool validInitialize;
  final bool emitStartupFrames;
  bool reply;
  late final AdapterFakeFactory factory;
  late final ClaudeCodeProtocolAdapter adapter;
  AdapterFakeTransport get transport => factory.transports.last;
}
