import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/harness/protocol/pi.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_session_pool.dart';
import 'package:qfli_studio_core/harness/protocol/protocol_types.dart';

// These fixtures follow official earendil-works/pi commit
// 5162b010565ffc48f6dcefd06629907b36346645: docs/rpc-commands.md,
// docs/json.md, docs/message-types.md and src/modes/rpc/rpc-types.ts.
// They exercise the adapter with in-memory transports, never a real Pi CLI.
void main() {
  group('Pi RPC inventory and exact binding', () {
    test('nonpositive command timeouts fail before starting a child', () {
      final transport = _Transport(const <Object?>[]);
      addTearDown(transport.close);
      final factory = _Factory(transport);
      for (final timeout in <Duration>[
        Duration.zero,
        const Duration(milliseconds: -1),
      ]) {
        expect(
          () => PiRpcAdapter(
            hostId: 'local-host',
            inventory: PiLogReader(providerId: 'pi', rootPath: _fixtureRoot),
            resolveInvocation:
                ({
                  required List<String> arguments,
                  required String workingDirectory,
                }) async => throw StateError(
                  'Invalid configuration cannot resolve Pi.',
                ),
            transports: factory,
            commandTimeout: timeout,
          ),
          throwsArgumentError,
        );
      }
      expect(factory.starts, 0);
    });

    test(
      'initialize and file inventory start no child and keep the header ID',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final capabilities = await harness.adapter.initialize();
        final page = await harness.adapter.listSessions(cwd: '/home/dev/pi');
        expect(harness.invocations, isEmpty);
        expect(harness.factory.starts, 0);
        expect(page.sessions, hasLength(1));
        final ref = page.sessions.single;
        expect(ref.sessionId, 'pi-1');
        expect(ref.sourceRef, _fixturePath);
        expect(ref.identity.sourceRef, _fixturePath);
        expect(ref.identity.sessionId, ref.sessionId);
        expect(capabilities.supports(ProtocolCapability.listSessions), isFalse);
        expect(capabilities.supports(ProtocolCapability.resumeSession), isTrue);
        expect(
          capabilities.supports(ProtocolCapability.respondToPermission),
          isFalse,
        );
      },
    );

    test(
      'open and resume load the recorded path over stdin, never a picker',
      () async {
        for (final resume in <bool>[false, true]) {
          final harness = _Harness();
          final ref = await harness.ref();
          final session = resume
              ? await harness.adapter.resumeSession(ref)
              : await harness.adapter.openSession(ref);
          expect(session.identity, ref.identity);
          expect(harness.invocations.single.arguments, <String>[
            '--mode',
            'rpc',
          ]);
          expect(
            harness.transport.commands.map((command) => command['type']),
            <String>['switch_session', 'get_state'],
          );
          expect(
            harness.transport.commands.first['sessionPath'],
            ref.sourceRef,
          );
          expect(harness.transport.jsonRpcRequests, 0);
          expect(
            harness.invocations.single.arguments,
            isNot(contains(ref.sourceRef)),
          );
          await session.release();
          await session.release();
          expect(harness.transport.closeCalls, 1);
          await harness.adapter.dispose();
        }
      },
    );

    test(
      'adapter dispose closes an active session and suppresses a late event',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        addTearDown(session.release);
        final events = <ProtocolEvent>[];
        final errors = <Object>[];
        final done = Completer<void>();
        final subscription = session.events.listen(
          events.add,
          onError: errors.add,
          onDone: done.complete,
        );
        addTearDown(subscription.cancel);
        harness.transport.emit(<String, Object?>{
          'type': 'message_end',
          'message': _message('assistant', 'before dispose', 76),
        });
        expect(events.single.conversationEvent.text, 'before dispose');
        expect(harness.transport.closeCalls, 0);
        harness.transport.emitOnClose = <String, Object?>{
          'type': 'message_end',
          'message': _message('assistant', 'late event', 77),
        };

        await harness.adapter.dispose();
        await done.future;
        expect(harness.transport.closeCalls, 1);
        expect(events, hasLength(1));
        expect(errors, isEmpty);

        await session.release();
        await session.release();
        await harness.adapter.dispose();
        expect(harness.transport.closeCalls, 1);
        expect(events.single.conversationEvent.text, 'before dispose');
        expect(errors, isEmpty);
      },
    );

    test(
      'missing source and substituted header IDs fail before starting Pi',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final ref = await harness.ref();
        final wrong = ProtocolSessionRef(
          providerId: ref.providerId,
          sessionId: 'wrong-provider-id',
          cwd: ref.cwd,
          title: ref.title,
          identity: ref.identity,
          sourceRef: ref.sourceRef,
        );
        await expectLater(
          harness.adapter.openSession(wrong),
          throwsArgumentError,
        );
        final missing = ProtocolSessionRef(
          providerId: ref.providerId,
          sessionId: ref.sessionId,
          cwd: ref.cwd,
          title: ref.title,
          identity: ref.identity,
          sourceRef: '$_fixturePath.missing',
        );
        await expectLater(
          harness.adapter.openSession(missing),
          throwsArgumentError,
        );
        expect(harness.factory.starts, 0);
      },
    );

    test('a changed recorded cwd fails before starting Pi', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final ref = await harness.ref();
      final changedCwd = ProtocolSessionRef(
        providerId: ref.providerId,
        sessionId: ref.sessionId,
        cwd: '/home/dev/other',
        title: ref.title,
        identity: ref.identity,
        sourceRef: ref.sourceRef,
      );
      await expectLater(
        harness.adapter.openSession(changedCwd),
        throwsStateError,
      );
      expect(harness.factory.starts, 0);
    });

    test('a canceled switch never creates a replacement session', () async {
      final harness = _Harness()..transport.cancelSwitch = true;
      addTearDown(harness.adapter.dispose);
      final ref = await harness.ref();
      await expectLater(harness.adapter.resumeSession(ref), throwsStateError);
      expect(
        harness.transport.commands.map((command) => command['type']),
        <String>['switch_session'],
      );
      expect(harness.transport.closeCalls, 1);
    });

    test(
      'wrong get_state identity is a retryable exact-session failure',
      () async {
        final harness = _Harness()..transport.switchId = 'different-session';
        addTearDown(harness.adapter.dispose);
        await expectLater(
          harness.adapter.openSession(await harness.ref()),
          throwsStateError,
        );
        expect(
          harness.transport.commands.any(
            (command) => command['type'] == 'new_session',
          ),
          isFalse,
        );
        expect(harness.transport.closeCalls, 1);
      },
    );

    test(
      'fresh resolver shim output is used without rewriting its quoting',
      () async {
        final harness = _Harness(shim: true);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        expect(harness.requestedArguments.single, <String>['--mode', 'rpc']);
        expect(
          harness.factory.invocation!.executable,
          r'C:\Windows\System32\cmd.exe',
        );
        expect(harness.factory.invocation!.arguments, <String>[
          '/d',
          '/s',
          '/c',
          r'""C:\Program Files\Pi\pi.cmd" --mode rpc"',
        ]);
        await session.release();
      },
    );

    test('unsafe shim and arbitrary launch text start no child', () async {
      final harness = _Harness(unsafeShim: true);
      addTearDown(harness.adapter.dispose);
      await expectLater(
        harness.adapter.openSession(await harness.ref()),
        throwsStateError,
      );
      expect(harness.factory.starts, 0);
      await expectLater(
        harness.adapter.createSession(
          cwd: '/work',
          arguments: <String>['a prompt'],
        ),
        throwsArgumentError,
      );
      expect(harness.factory.starts, 0);
    });
  });

  group('Pi RPC prompt, cancellation and command correlation', () {
    test('new_session/name/state use official record envelopes', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(
        cwd: '/work',
        title: 'My session',
      );
      expect(session.identity.sessionId, 'created-session');
      expect(
        harness.transport.commands.map((command) => command['type']),
        <String>['new_session', 'set_session_name', 'get_state'],
      );
      expect(
        harness.transport.commands.every((command) => command['id'] is String),
        isTrue,
      );
      expect(
        harness.transport.commands.any(
          (command) => command.containsKey('jsonrpc'),
        ),
        isFalse,
      );
      await session.release();
    });

    test(
      'prompt acceptance is not completion and active streams use followUp',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session =
            await harness.adapter.createSession(cwd: '/work') as PiRpcSession;
        harness.transport.streaming = true;
        const prompt =
            'Do not expand \$(touch x) & echo "user text"\nsecond line';
        await session.sendPrompt(prompt);
        final command = harness.transport.commands.last;
        expect(command['type'], 'prompt');
        expect(command['message'], prompt);
        expect(command['streamingBehavior'], 'followUp');
        expect(session.state.isStreaming, isTrue);
        expect(session.state.sessionId, session.identity.sessionId);
        expect(harness.invocations.single.arguments, <String>['--mode', 'rpc']);
        await session.interrupt();
        expect(harness.transport.commands.last['type'], 'abort');
        await session.release();
      },
    );

    test(
      'out-of-order replies correlate by string ID, not response order',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session =
            await harness.adapter.createSession(cwd: '/work') as PiRpcSession;
        harness.transport.hold.add('get_state');
        final first = session.readState();
        final second = session.readState();
        final commands = harness.transport.held;
        expect(commands.map((command) => command['type']), <String>[
          'get_state',
          'get_state',
        ]);
        expect(commands[0]['id'], isNot(commands[1]['id']));
        harness.transport.reply(commands[1], data: harness.transport.state);
        harness.transport.reply(commands[0], data: harness.transport.state);
        expect((await second).sessionId, session.identity.sessionId);
        expect((await first).sessionId, session.identity.sessionId);
        await session.release();
      },
    );

    test(
      'wrong echoed command fails and raw provider errors are not exposed',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        harness.transport.hold.add('get_state');
        final abort = session.interrupt();
        final error = expectLater(abort, throwsFormatException);
        harness.transport.emit(<String, Object?>{
          'type': 'response',
          'id': harness.transport.held.single['id'],
          'command': 'prompt',
          'success': true,
        });
        await error;
        harness.transport.hold.clear();
        harness.transport.reject.add('abort');
        await expectLater(
          session.interrupt(),
          throwsA(
            isA<PiRpcCommandException>().having(
              (error) => error.toString(),
              'safe diagnostic',
              isNot(contains('opaque-secret')),
            ),
          ),
        );
        await session.release();
      },
    );

    test('no fabricated approval or extension-ui answer is sent', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(cwd: '/work');
      final before = harness.transport.commands.length;
      await expectLater(
        session.respond(
          const ProtocolPermissionDecision(
            requestId: 'stale-id',
            decision: 'allow',
          ),
        ),
        throwsA(isA<ProtocolCapabilityException>()),
      );
      expect(harness.transport.commands.length, before);
      expect(session.capabilities.permissionKinds, isEmpty);
      await session.release();
    });

    test(
      'nonzero Pi process exit propagates bounded stderrTail on ProtocolProcessExitException',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final errors = <Object>[];
        final done = Completer<void>();
        final subscription = session.events.listen(
          (_) {},
          onError: errors.add,
          onDone: done.complete,
        );
        addTearDown(subscription.cancel);

        for (var i = 1; i <= 25; i++) {
          harness.transport.emitStderr('\x1B[31mpi-err-$i\x1B[0m ${'z' * 200}');
        }
        harness.transport.completeExit(1);
        await done.future;

        expect(errors, hasLength(1));
        final error = errors.single as ProtocolProcessExitException;
        expect(error.exitCode, 1);
        expect(error.stderrTail, isNotNull);
        final lines = const LineSplitter().convert(error.stderrTail!);
        expect(
          lines.length,
          lessThanOrEqualTo(ProtocolStderrRingBuffer.defaultMaxLines),
        );
        expect(
          utf8.encode(error.stderrTail!).length,
          lessThanOrEqualTo(ProtocolStderrRingBuffer.defaultMaxBytes),
        );
        expect(error.stderrTail, isNot(contains('pi-err-1 ')));
        expect(error.stderrTail, contains('pi-err-25 '));
        expect(error.toString(), contains('pi-err-25 '));
        expect(error.toString(), isNot(contains('\x1B')));
      },
    );

    test(
      'unsupported extension dialogs expose an error without an approval',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final events = <ProtocolEvent>[];
        final errors = <Object>[];
        final subscription = session.events.listen(
          events.add,
          onError: errors.add,
        );
        harness.transport.emit(<String, Object?>{
          'type': 'extension_ui_request',
          'id': 'extension-id',
          'method': 'confirm',
          'title': 'Confirm',
          'message': 'Proceed?',
        });
        expect(events, isEmpty);
        expect(errors, contains(isA<PiUnsupportedExtensionUiException>()));
        expect(
          harness.transport.commands.any(
            (command) => command['type'] == 'extension_ui_response',
          ),
          isFalse,
        );
        await subscription.cancel();
        await session.release();
      },
    );
  });

  group('Pi RPC protocol history and live typed timeline', () {
    test(
      'get_messages pages are bounded, exclusive, stable and source ordered',
      () async {
        final messages = <Object?>[
          _message('user', 'first', 30),
          _message('assistant', 'second', 10),
          _message('user', 'third', 20),
          _message('assistant', 'fourth', 40),
        ];
        final harness = _Harness(messages: messages);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        final recent = await session.readRecentHistory(limit: 2);
        expect(_texts(recent), <String>['third', 'fourth']);
        expect(recent.hasEarlier, isTrue);
        final earlier = await session.readRecentHistory(
          limit: 2,
          beforeCursor: recent.beforeCursor,
        );
        expect(_texts(earlier), <String>['first', 'second']);
        expect(earlier.hasEarlier, isFalse);
        final again = await session.readRecentHistory(limit: 2);
        expect(
          again.events.map((event) => event.conversationEvent.id),
          recent.events.map((event) => event.conversationEvent.id),
        );
        expect(
          harness.transport.commands.where(
            (command) => command['type'] == 'get_messages',
          ),
          hasLength(3),
        );
        // The file fixture contains Chinese legacy messages, not these RPC rows.
        expect(_texts(recent).join(), isNot(contains('帮我加一个单元测试')));
        await session.release();
      },
    );

    test(
      'bad limits/cursors fail before wire I/O and foreign cursors fail',
      () async {
        final harness = _Harness(
          messages: <Object?>[_message('user', 'one', 1)],
        );
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        final count = harness.transport.commands.length;
        await expectLater(
          session.readRecentHistory(limit: 0),
          throwsRangeError,
        );
        await expectLater(
          session.readRecentHistory(limit: 201),
          throwsRangeError,
        );
        await expectLater(
          session.readRecentHistory(beforeCursor: 'not-json'),
          throwsFormatException,
        );
        await expectLater(
          session.readRecentHistory(
            beforeCursor: jsonEncode(<String>[
              'pi-history',
              'another-session',
              'anchor',
            ]),
          ),
          throwsFormatException,
        );
        expect(harness.transport.commands.length, count);
        await session.release();
      },
    );

    test(
      'oversized snapshots and duplicate message identities fail explicitly',
      () async {
        final large = _Harness(
          messages: <Object?>[
            _message('user', 'one', 1),
            _message('user', 'two', 2),
          ],
          maxHistoryEvents: 1,
        );
        final session = await large.adapter.openSession(await large.ref());
        await expectLater(
          session.readRecentHistory(),
          throwsA(isA<PiHistorySnapshotLimitException>()),
        );
        await session.release();
        await large.adapter.dispose();
        final duplicate = _Harness(
          messages: <Object?>[
            _message('user', 'one', 1),
            _message('user', 'two', 1),
          ],
        );
        final sameTime = await duplicate.adapter.openSession(
          await duplicate.ref(),
        );
        await expectLater(
          sameTime.readRecentHistory(),
          throwsA(isA<PiMessageIdentityException>()),
        );
        await sameTime.release();
        await duplicate.adapter.dispose();
      },
    );

    test(
      'an unavailable get_messages never reads the file transcript',
      () async {
        final harness = _Harness()..transport.reject.add('get_messages');
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        await expectLater(
          session.readRecentHistory(),
          throwsA(isA<PiRpcCommandException>()),
        );
        expect(
          harness.transport.commands.any(
            (command) => command['type'] == 'get_messages',
          ),
          isTrue,
        );
        await session.release();
      },
    );

    test('history ignores system context and unknown nested blocks', () async {
      final harness = _Harness(
        messages: <Object?>[
          <String, Object?>{
            'role': 'system',
            'timestamp': 1,
            'content': 'private system context',
          },
          <String, Object?>{
            'role': 'assistant',
            'timestamp': 2,
            'stopReason': 'stop',
            'content': <Object?>[
              <String, Object?>{'type': 'text', 'text': 'visible'},
              <String, Object?>{
                'type': 'custom_block',
                'content': <Object?>[
                  <String, Object?>{'type': 'text', 'text': 'nested private'},
                ],
              },
            ],
          },
        ],
      );
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.openSession(await harness.ref());
      final page = await session.readRecentHistory();
      expect(_texts(page), <String>['visible']);
      await session.release();
    });

    test('user message start and end produce one stable event', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(cwd: '/work');
      final events = <ProtocolEvent>[];
      final subscription = session.events.listen(events.add);
      final message = _message('user', 'prompt', 77);
      harness.transport.emit(_start(message));
      harness.transport.emit(<String, Object?>{
        'type': 'message_end',
        'message': message,
      });
      expect(events, hasLength(1));
      expect(events.single.conversationEvent.text, 'prompt');
      await subscription.cancel();
      await session.release();
    });

    test('end-only live messages cannot exceed the identity bound', () async {
      final harness = _Harness(maxHistoryEvents: 1);
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(cwd: '/work');
      final events = <ProtocolEvent>[];
      final errors = <Object>[];
      final subscription = session.events.listen(
        events.add,
        onError: errors.add,
      );
      try {
        harness.transport.emit(<String, Object?>{
          'type': 'message_end',
          'message': _message('user', 'first', 1),
        });
        harness.transport.emit(<String, Object?>{
          'type': 'message_end',
          'message': _message('user', 'second', 2),
        });
        expect(events.map((event) => event.conversationEvent.text), <String>[
          'first',
        ]);
        expect(errors, contains(isA<PiHistorySnapshotLimitException>()));
      } finally {
        await subscription.cancel();
        await session.release();
      }
    });

    test('assistant chunks accumulate under one stable event ID', () async {
      final harness = _Harness();
      addTearDown(harness.adapter.dispose);
      final session = await harness.adapter.createSession(cwd: '/work');
      final events = <ProtocolEvent>[];
      final subscription = session.events.listen(events.add);
      harness.transport.emit(_start(_message('assistant', '', 77)));
      harness.transport.emit(_delta('text_delta', 0, 'Hello '));
      harness.transport.emit(_delta('text_delta', 0, 'Pi'));
      harness.transport.emit(<String, Object?>{
        'type': 'message_end',
        'message': _message('assistant', 'Hello Pi!', 77),
      });
      final visible = events
          .where((event) => event.conversationEvent.text.isNotEmpty)
          .toList();
      expect(visible.map((event) => event.conversationEvent.text), <String>[
        'Hello ',
        'Hello Pi',
        'Hello Pi!',
      ]);
      expect(
        visible.map((event) => event.conversationEvent.id).toSet(),
        hasLength(1),
      );
      expect(visible.last.conversationEvent.status, AgentEventStatus.completed);
      for (final event in visible) {
        expect(event.transcriptEvent!.at, event.conversationEvent.at);
        expect(
          identical(
            event.transcriptEvent!.conversationEvent,
            event.conversationEvent,
          ),
          isTrue,
        );
        expect(event.hasMatchingTranscriptProjection, isTrue);
      }
      await subscription.cancel();
      await session.release();
    });

    test(
      'supplied thinking text is visible, signatures and encrypted blocks are absent',
      () async {
        final message = <String, Object?>{
          'role': 'assistant',
          'timestamp': 30,
          'stopReason': 'stop',
          'encrypted_content': 'opaque-envelope-secret',
          'content': <Object?>[
            <String, Object?>{
              'type': 'thinking',
              'thinking': 'supplied summary',
              'thinkingSignature': 'opaque-signature',
            },
            <String, Object?>{'type': 'text', 'text': 'answer'},
            <String, Object?>{
              'type': 'reasoning',
              'encrypted_content': 'opaque-secret',
            },
            <String, Object?>{
              'type': 'text',
              'text': 'private block',
              'encryptedContent': 'opaque-camel',
            },
            <String, Object?>{
              'type': 'thinking',
              'redacted': true,
              'thinking': 'redacted text',
            },
            <String, Object?>{'type': 'image', 'data': 'base64-private'},
          ],
        };
        final harness = _Harness(messages: <Object?>[message]);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        final page = await session.readRecentHistory();
        expect(_texts(page), <String>['supplied summary', 'answer']);
        final serialized = jsonEncode(<Object?>[
          for (final event in page.events) event.conversationEvent.toJson(),
        ]);
        for (final secret in <String>[
          'encrypted_content',
          'encryptedContent',
          'opaque-',
          'private block',
          'redacted text',
          'base64-private',
          'sourceRecord',
          'sourceBlock',
        ]) {
          expect(serialized, isNot(contains(secret)));
        }
        expect(
          page.events.every((event) => event.conversationEvent.extra.isEmpty),
          isTrue,
        );
        await session.release();
      },
    );

    test(
      'recorded command, file counts/diff, plan status and duration survive',
      () async {
        final harness = _Harness();
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.createSession(cwd: '/work');
        final events = <ProtocolEvent>[];
        final subscription = session.events.listen(events.add);
        harness.transport.emit(<String, Object?>{
          'type': 'tool_execution_start',
          'toolCallId': 'call-1',
          'toolName': 'bash',
          'args': <String, Object?>{
            'command': 'git status',
            'private': 'opaque-secret',
          },
        });
        harness.transport.emit(<String, Object?>{
          'type': 'tool_execution_end',
          'toolCallId': 'call-1',
          'toolName': 'bash',
          'isError': false,
          'durationMs': 123,
          'result': <String, Object?>{
            'content': <Object?>[
              <String, Object?>{'type': 'text', 'text': 'clean'},
            ],
            'details': <String, Object?>{
              'files': <Object?>[
                <String, Object?>{
                  'path': 'lib/a.dart',
                  'additions': 2,
                  'deletions': 1,
                  'diff': '+a\n-b',
                  'private': 'opaque-secret',
                },
              ],
              'plan': <Object?>[
                <String, Object?>{'text': 'Inspect', 'status': 'completed'},
              ],
            },
          },
        });
        final result = events.last;
        expect(result.command, 'git status');
        expect(result.conversationEvent.toolCallId, 'call-1');
        expect(result.conversationEvent.durationMs, 123);
        expect(result.conversationEvent.files.single.path, 'lib/a.dart');
        expect(result.conversationEvent.files.single.additions, 2);
        expect(result.conversationEvent.files.single.deletions, 1);
        expect(result.conversationEvent.files.single.diff, '+a\n-b');
        expect(
          result.conversationEvent.plan.single.status,
          AgentEventStatus.completed,
        );
        expect(
          jsonEncode(result.conversationEvent.toJson()),
          isNot(contains('opaque-secret')),
        );
        await subscription.cancel();
        await session.release();
      },
    );

    test(
      'history/live replay overlap replaces a stable ID and buffers no raw map',
      () async {
        final message = _message('assistant', 'from history', 77);
        final harness = _Harness(messages: <Object?>[message]);
        addTearDown(harness.adapter.dispose);
        final session = await harness.adapter.openSession(await harness.ref());
        harness.transport.hold.add('get_messages');
        final replay = ProtocolHistoryReplay(
          session: session,
          onLiveEvent: (_) {},
          onError: (error, stack) => fail('Unexpected replay error: $error'),
        );
        final loading = replay.load(limit: 10);
        await pumpEventQueue();
        harness.transport.emit(<String, Object?>{
          'type': 'message_end',
          'message': message,
        });
        harness.transport.reply(
          harness.transport.held.single,
          data: <String, Object?>{
            'messages': <Object?>[message],
          },
        );
        final page = await loading;
        expect(page.events, hasLength(1));
        expect(page.events.single.conversationEvent.text, 'from history');
        replay.activate();
        await replay.dispose();
        await session.release();
      },
    );

    test(
      'pool releases one view without closing another runtime lease',
      () async {
        final harness = _Harness();
        final pool = SharedProtocolSessionPool();
        final ref = await harness.ref();
        final key = ProtocolSessionKey(
          providerId: 'pi',
          executable: '/tools/pi',
          arguments: PiRpcAdapter.rpcArguments,
          cwd: ref.cwd,
          sessionId: ref.sessionId,
        );
        final first = await pool.acquire(
          key: key,
          adapter: harness.adapter,
          session: ref,
          mode: ProtocolOpenMode.resume,
        );
        final second = await pool.acquire(
          key: key,
          adapter: harness.adapter,
          session: ref,
          mode: ProtocolOpenMode.resume,
        );
        await first.release();
        expect(harness.transport.closeCalls, 0);
        await second.interrupt();
        expect(harness.factory.starts, 1);
        await second.release();
        expect(harness.transport.closeCalls, 0);
        await pool.dispose();
        expect(harness.transport.closeCalls, 1);
        await harness.adapter.dispose();
      },
    );
  });
}

String get _fixtureRoot =>
    '${Directory.current.path}/test/harness/local/fixtures/home/.pi/agent/sessions';
String get _fixturePath => '$_fixtureRoot/-home-dev-pi/2026-11-20_abc.jsonl';

List<String> _texts(ProtocolHistoryPage page) =>
    page.events.map((event) => event.conversationEvent.text).toList();

Map<String, Object?> _message(String role, String text, int timestamp) =>
    <String, Object?>{
      'role': role,
      'timestamp': timestamp,
      if (role == 'assistant') 'stopReason': 'stop',
      'content': <Object?>[
        <String, Object?>{'type': 'text', 'text': text},
      ],
    };
Map<String, Object?> _start(Map<String, Object?> message) => <String, Object?>{
  'type': 'message_start',
  'message': message,
};
Map<String, Object?> _delta(String type, int index, String text) =>
    <String, Object?>{
      'type': 'message_update',
      'assistantMessageEvent': <String, Object?>{
        'type': type,
        'contentIndex': index,
        'delta': text,
      },
    };

class _Harness {
  _Harness({
    List<Object?> messages = const <Object?>[],
    int maxHistoryEvents = 10000,
    bool shim = false,
    bool unsafeShim = false,
  }) {
    transport = _Transport(messages);
    factory = _Factory(transport);
    adapter = PiRpcAdapter(
      hostId: 'local-host',
      inventory: PiLogReader(providerId: 'pi', rootPath: _fixtureRoot),
      resolveInvocation:
          ({
            required List<String> arguments,
            required String workingDirectory,
          }) async {
            requestedArguments.add(List<String>.of(arguments));
            final invocation = CliToolInvocation(
              id: CliToolId.pi,
              executable: shim ? r'C:\Windows\System32\cmd.exe' : '/tools/pi',
              arguments: shim
                  ? <String>[
                      '/d',
                      '/s',
                      '/c',
                      r'""C:\Program Files\Pi\pi.cmd" --mode rpc"',
                    ]
                  : List<String>.of(arguments),
              workingDirectory: workingDirectory,
              environment: const <String, String>{'PATH': '/tools'},
              runInShell: false,
              support: unsafeShim
                  ? CliInvocationSupport.unsupportedShellShim
                  : CliInvocationSupport.supported,
            );
            invocations.add(invocation);
            return invocation;
          },
      transports: factory,
      maxHistoryEvents: maxHistoryEvents,
    );
  }
  final List<CliToolInvocation> invocations = <CliToolInvocation>[];
  final List<List<String>> requestedArguments = <List<String>>[];
  late final _Transport transport;
  late final _Factory factory;
  late final PiRpcAdapter adapter;
  Future<ProtocolSessionRef> ref() async =>
      (await adapter.listSessions(cwd: '/home/dev/pi')).sessions.single;
}

class _Factory implements ProtocolTransportFactory {
  _Factory(this.transport);
  final _Transport transport;
  int starts = 0;
  CliToolInvocation? invocation;
  @override
  Future<ProtocolTransport> start({
    required CliToolInvocation invocation,
  }) async {
    starts++;
    this.invocation = invocation;
    return transport;
  }
}

class _Transport implements ProtocolTransport {
  _Transport(this.messageValues);
  final List<Object?> messageValues;
  final StreamController<Object?> _messages =
      StreamController<Object?>.broadcast(sync: true);
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<int> _exit = Completer<int>();
  final List<Map<String, Object?>> commands = <Map<String, Object?>>[];
  final List<Map<String, Object?>> held = <Map<String, Object?>>[];
  final Set<String> hold = <String>{};
  final Set<String> reject = <String>{};
  bool cancelSwitch = false;
  bool streaming = false;
  Map<String, Object?>? emitOnClose;
  String switchId = 'pi-1';
  String id = 'initial-session';
  String file = '/sessions/initial.jsonl';
  int closeCalls = 0;
  int jsonRpcRequests = 0;

  Map<String, Object?> get state => <String, Object?>{
    'sessionId': id,
    'sessionFile': file,
    'isStreaming': streaming,
    'isCompacting': false,
    'messageCount': messageValues.length,
    'pendingMessageCount': 0,
  };

  @override
  Stream<Object?> get messages => _messages.stream;
  @override
  Stream<String> get stderr => _stderr.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  Future<void> send(Object value) async {
    final command = Map<String, Object?>.from(value as Map);
    commands.add(command);
    final type = command['type'] as String;
    if (hold.contains(type)) {
      held.add(command);
      return;
    }
    if (reject.contains(type)) {
      emit(<String, Object?>{
        'type': 'response',
        'id': command['id'],
        'command': type,
        'success': false,
        'error': 'opaque-secret provider diagnostic',
      });
      return;
    }
    switch (type) {
      case 'switch_session':
        if (!cancelSwitch) {
          id = switchId;
          file = command['sessionPath'] as String;
        }
        reply(command, data: <String, Object?>{'cancelled': cancelSwitch});
        return;
      case 'new_session':
        id = 'created-session';
        file = '/sessions/created.jsonl';
        reply(command, data: <String, Object?>{'cancelled': false});
        return;
      case 'get_state':
        reply(command, data: state);
        return;
      case 'get_messages':
        reply(command, data: <String, Object?>{'messages': messageValues});
        return;
      default:
        reply(command);
    }
  }

  void reply(Map<String, Object?> command, {Map<String, Object?>? data}) =>
      emit(<String, Object?>{
        'type': 'response',
        'id': command['id'],
        'command': command['type'],
        'success': true,
        if (data != null) 'data': data,
      });
  void emit(Map<String, Object?> record) => _messages.add(record);
  void emitStderr(String line) => _stderr.add(line);
  void completeExit(int code) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  Future<Object?> request(String method, {Object? params}) async {
    jsonRpcRequests++;
    throw StateError('Pi is not a JSON-RPC method protocol.');
  }

  @override
  Future<void> close() async {
    closeCalls++;
    if (closeCalls > 1) return;
    final lateEvent = emitOnClose;
    if (lateEvent != null) emit(lateEvent);
    if (!_exit.isCompleted) _exit.complete(0);
    await _messages.close();
    await _stderr.close();
  }
}
