// Synthetic provider records only. Run these regressions on hosted CI.
// No filesystem, process, paging, or shared-I/O behavior is exercised here.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/claude_code_log_reader.dart';
import 'package:qfli_studio_core/harness/local/codex_log_reader.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';

const _base = 'synthetic-provider-session';
const _timestamp = '2026-12-01T12:34:56.000Z';

void main() {
  final codex = CodexLogReader(providerId: 'codex', rootPath: 'unused/codex');
  final claude = ClaudeCodeLogReader(
    providerId: 'claude',
    rootPath: 'unused/claude',
  );
  final pi = PiLogReader(providerId: 'pi', rootPath: 'unused/pi');

  group('direct provider parser compatibility', () {
    for (final reader in <TranscriptLogReader>[codex, claude, pi]) {
      test(
        '${reader.providerId} opts in and ignores malformed/nonobject JSON',
        () {
          expect(reader.supportsRecordParsing, isTrue);
          for (final invalid in ['', '{', '[1,2]', 'null', '42', '"text"']) {
            expect(reader.parseRecord(invalid, _base, 51), isEmpty);
          }
        },
      );

      test(
        '${reader.providerId} preserves unknown records without enum collisions',
        () {
          final source = <String, Object?>{
            // This is a future provider type, not a neutral approval event.
            'type': 'approval',
            'opaque': {
              'futureField': ['retained', 17, null],
            },
          };
          final event = _parse(reader, source, offset: 59).single;
          final rich = event.conversationEvent!;
          expect(rich.kind, AgentEventKind.unknown);
          expect(jsonDecode(rich.text), source);
          expect(rich.extra['sourceRecord'], source);
          expect(
            AgentConversationEvent.fromJson(rich.toJson()).kind,
            AgentEventKind.unknown,
          );
          expect(event.requestId, isNull);
          expect(rich.at, isNull);
          expect(rich.durationMs, isNull);
        },
      );
    }
  });

  group('exact readers cannot discover neighboring sessions', () {
    for (final provider in ['codex', 'claude', 'pi']) {
      test(
        '$provider rejects discovery before using an invalid root',
        () async {
          final source = HarnessSessionSource(
            agent: provider,
            kind: 'file',
            source: 'local',
            value: 'unused-exact-source.jsonl',
          );
          final TranscriptLogReader reader = switch (provider) {
            'codex' => CodexLogReader(
              providerId: provider,
              rootPath: '\u0000',
              source: source,
            ),
            'claude' => ClaudeCodeLogReader(
              providerId: provider,
              rootPath: '\u0000',
              source: source,
            ),
            _ => PiLogReader(
              providerId: provider,
              rootPath: '\u0000',
              source: source,
            ),
          };
          expect(reader.sourceBinding, same(source));
          await expectLater(reader.listSessions(), throwsUnsupportedError);
        },
      );
    }
  });

  group('Codex direct records', () {
    test(
      'ordinary message retains complete multiline text and stable offset ID',
      () {
        final body = 'first line\n\n${'recorded message ' * 80}\nlast line';
        final source = _codex('response_item', {
          'type': 'message',
          'role': 'user',
          'content': [
            {'type': 'input_text', 'text': body},
          ],
        });
        final event = _parse(codex, source, offset: 101).single;
        final replay = _parse(codex, source, offset: 101).single;
        expect(event.id, '$_base#101');
        expect(replay.id, event.id);
        expect(event.role, TranscriptRole.user);
        expect(event.text.length, lessThan(body.length));
        expect(event.conversationEvent!.id, event.id);
        expect(event.conversationEvent!.kind, AgentEventKind.user);
        expect(event.conversationEvent!.text, body);
        expect(event.conversationEvent!.at, DateTime.parse(_timestamp));
        expect(event.conversationEvent!.durationMs, isNull);
      },
    );

    test(
      'reasoning includes supplied summary and full recorded detail only',
      () {
        const summary = 'Recorded summary';
        final detail = 'Recorded reasoning\n${'step ' * 140}';
        final source = _codex('response_item', {
          'type': 'reasoning',
          'summary': [
            {'type': 'summary_text', 'text': summary},
          ],
          'content': [
            {'type': 'reasoning_text', 'text': detail},
          ],
          'encrypted_content': 'opaque-not-readable-reasoning',
        });
        final rich = _parse(codex, source).single.conversationEvent!;
        expect(rich.kind, AgentEventKind.reasoning);
        expect(rich.text, '$summary\n\n$detail');
        expect(rich.text, isNot(contains('opaque-not-readable-reasoning')));
        expect(rich.extra['sourceRecord'], source);
        expect(rich.status, AgentEventStatus.unknown);
        expect(rich.durationMs, isNull);
      },
    );

    test(
      'encrypted-only reasoning remains unknown rather than invented detail',
      () {
        final source = _codex('response_item', {
          'type': 'reasoning',
          'summary': <Object?>[],
          'encrypted_content': 'opaque-payload',
        });
        final rich = _parse(codex, source).single.conversationEvent!;
        expect(rich.kind, AgentEventKind.unknown);
        expect(rich.extra['sourceRecord'], source);
        expect(jsonDecode(rich.text), source['payload']);
      },
    );

    test(
      'analysis channel and recorded event reasoning are distinct from answer',
      () {
        final analysis = _parse(
          codex,
          _codex('response_item', {
            'type': 'message',
            'role': 'assistant',
            'channel': 'analysis',
            'content': [
              {'type': 'output_text', 'text': 'Recorded analysis'},
            ],
          }),
        ).single.conversationEvent!;
        final recorded = _parse(
          codex,
          _codex('event_msg', {
            'type': 'agent_reasoning',
            'text': 'Recorded event reasoning',
          }),
        ).single.conversationEvent!;
        final answer = _parse(
          codex,
          _codex('event_msg', {
            'type': 'agent_message',
            'message': 'Visible final answer',
          }),
        ).single.conversationEvent!;
        expect(analysis.kind, AgentEventKind.reasoning);
        expect(recorded.kind, AgentEventKind.reasoning);
        expect(recorded.text, 'Recorded event reasoning');
        expect(answer.kind, AgentEventKind.assistant);
        expect(answer.text, 'Visible final answer');
      },
    );

    test(
      'function call/result pair preserves arguments, IDs and supplied metadata',
      () {
        final arguments = jsonEncode({
          'command': 'printf "a\\nb"',
          'padding': 'argument ' * 100,
        });
        final call = _parse(
          codex,
          _codex('response_item', {
            'type': 'function_call',
            'name': 'shell',
            'call_id': 'call-17',
            'arguments': arguments,
            'turn_id': 'turn-3',
            'parent_id': 'parent-2',
            'duration_ms': 37,
            'status': 'in_progress',
          }),
          offset: 201,
        ).single;
        final output = 'stdout\n${'complete output ' * 100}\nstderr';
        final result = _parse(
          codex,
          _codex('response_item', {
            'type': 'function_call_output',
            'call_id': 'call-17',
            'output': output,
          }),
          offset: 401,
        ).single;
        final rich = call.conversationEvent!;
        expect(rich.kind, AgentEventKind.toolCall);
        expect(rich.text, arguments);
        expect(rich.toolName, 'shell');
        expect(rich.toolCallId, 'call-17');
        expect(rich.turnId, 'turn-3');
        expect(rich.parentId, 'parent-2');
        expect(rich.durationMs, 37);
        expect(rich.status, AgentEventStatus.running);
        expect(call.role, TranscriptRole.tool);
        expect(result.id, isNot(call.id));
        expect(result.conversationEvent!.kind, AgentEventKind.toolResult);
        expect(result.conversationEvent!.toolCallId, rich.toolCallId);
        expect(result.conversationEvent!.text, output);
        expect(result.conversationEvent!.durationMs, isNull);
        expect(result.conversationEvent!.status, AgentEventStatus.unknown);
      },
    );

    test('custom tool argument objects do not lose fields beside text', () {
      final input = <String, Object?>{
        'text': 'patch body',
        'path': 'lib/sample.dart',
        'future': {'retained': true},
      };
      final event = _parse(
        codex,
        _codex('response_item', {
          'type': 'custom_tool_call',
          'name': 'apply_patch',
          'call_id': 'patch-3',
          'input': input,
        }),
      ).single.conversationEvent!;
      expect(event.kind, AgentEventKind.toolCall);
      expect(jsonDecode(event.text), input);
      expect(event.toolCallId, 'patch-3');
      expect(
        event.files,
        isEmpty,
        reason: 'A requested path is not an observed change.',
      );
    });

    test('plan status and unknown plan extensions remain source facts', () {
      final rich = _parse(
        codex,
        _codex('event_msg', {
          'type': 'plan_update',
          'plan': [
            {'step': 'Inspect', 'status': 'completed'},
            {'step': 'Implement', 'status': 'in_progress'},
            {
              'step': 'Future step',
              'status': 'waiting-for-signal',
              'future': 8,
            },
          ],
        }),
      ).single.conversationEvent!;
      expect(rich.kind, AgentEventKind.plan);
      expect(rich.plan.map((step) => step.text), [
        'Inspect',
        'Implement',
        'Future step',
      ]);
      expect(rich.plan.map((step) => step.status), [
        AgentEventStatus.completed,
        AgentEventStatus.running,
        AgentEventStatus.unknown,
      ]);
      expect(rich.plan.last.rawStatus, 'waiting-for-signal');
      expect((rich.plan.last.extra['sourceStep'] as Map)['future'], 8);
    });

    test(
      'file changes preserve supplied counts/diff without estimating missing counts',
      () {
        const diff =
            '--- a/lib/sample.dart\n+++ b/lib/sample.dart\n@@ -1 +1 @@\n-old\n+new';
        final rich = _parse(
          codex,
          _codex('event_msg', {
            'type': 'patch_apply_end',
            'success': true,
            'changes': {
              'lib/sample.dart': {
                'additions': 2,
                'deletions': 1,
                'unified_diff': diff,
              },
              'lib/unknown_counts.dart': {
                'diff': '+one line is not an additions count',
              },
            },
          }),
        ).single.conversationEvent!;
        expect(rich.kind, AgentEventKind.fileChange);
        expect(rich.status, AgentEventStatus.completed);
        expect(rich.files.map((file) => file.path), [
          'lib/sample.dart',
          'lib/unknown_counts.dart',
        ]);
        expect(rich.files.first.additions, 2);
        expect(rich.files.first.deletions, 1);
        expect(rich.files.first.diff, diff);
        expect(rich.files.last.additions, isNull);
        expect(rich.files.last.deletions, isNull);
      },
    );

    test(
      'exec completion uses recorded exit and duration, not parser wall time',
      () {
        final rich = _parse(
          codex,
          _codex('event_msg', {
            'type': 'exec_command_end',
            'call_id': 'exec-2',
            'exit_code': 9,
            'stdout': 'recorded stdout',
            'stderr': 'recorded stderr',
            'duration': {'secs': 2, 'nanos': 500000000},
          }),
        ).single.conversationEvent!;
        expect(rich.kind, AgentEventKind.toolResult);
        expect(rich.toolCallId, 'exec-2');
        expect(rich.status, AgentEventStatus.error);
        expect(rich.durationMs, 2500);
        expect(rich.text, 'recorded stdout\nrecorded stderr');
      },
    );

    test(
      'raw approval identity/options survive and absent identity stays absent',
      () {
        final payload = <String, Object?>{
          'type': 'exec_approval_request',
          'request_id': ' request exact ',
          'command': ['echo', 'approval'],
          'options': [' allow-once ', 'deny'],
          'reason': {'raw': 'must remain available'},
        };
        final event = _parse(codex, _codex('event_msg', payload)).single;
        expect(event.requestId, ' request exact ');
        expect(event.options, [' allow-once ', 'deny']);
        expect(event.conversationEvent!.kind, AgentEventKind.approval);
        expect(jsonDecode(event.conversationEvent!.text), payload);
        final absent = _parse(
          codex,
          _codex('event_msg', {
            'type': 'apply_patch_approval_request',
            'options': <String>[],
          }),
        ).single;
        expect(absent.requestId, isNull);
        expect(absent.options, isEmpty);
      },
    );
  });

  group('Claude Code direct records', () {
    test(
      'mixed blocks retain source order, full thinking/input/output and tool pairing',
      () {
        final thinking = 'Recorded thinking\n${'analysis ' * 90}';
        final input = <String, Object?>{
          'text': 'a complete input field',
          'path': 'lib/example.dart',
          'fourthField': 'retained beyond legacy summary',
        };
        final source = _claude('assistant', [
          {'type': 'text', 'text': 'Before tool'},
          {
            'type': 'thinking',
            'thinking': thinking,
            'signature': 'opaque-signature',
          },
          {'type': 'tool_use', 'id': 'tool-21', 'name': 'Edit', 'input': input},
        ]);
        final events = _parse(claude, source, offset: 811);
        expect(events.map((event) => event.id), [
          '$_base#811',
          '$_base#811/1',
          '$_base#811/2',
        ]);
        expect(events.map((event) => event.conversationEvent!.kind), [
          AgentEventKind.assistant,
          AgentEventKind.reasoning,
          AgentEventKind.toolCall,
        ]);
        expect(events[1].conversationEvent!.text, thinking);
        expect(jsonDecode(events[2].conversationEvent!.text), input);
        expect(events[2].conversationEvent!.toolCallId, 'tool-21');
        expect(events[2].conversationEvent!.toolName, 'Edit');
        expect(events[2].conversationEvent!.parentId, 'claude-parent');
        final output = 'Full tool result\n${'detail ' * 100}';
        final result = _parse(
          claude,
          _claude('user', [
            {
              'type': 'tool_result',
              'tool_use_id': 'tool-21',
              'content': output,
              'is_error': true,
            },
          ]),
          offset: 901,
        ).single;
        expect(result.role, TranscriptRole.tool);
        expect(result.conversationEvent!.kind, AgentEventKind.toolResult);
        expect(result.conversationEvent!.text, output);
        expect(result.conversationEvent!.toolCallId, 'tool-21');
        expect(result.conversationEvent!.status, AgentEventStatus.error);
        expect(result.requestId, isNull);
        expect(result.options, isEmpty);
        expect(
          _parse(claude, source, offset: 811).map((event) => event.id),
          events.map((event) => event.id),
        );
      },
    );

    test(
      'redacted thinking and unknown blocks remain explicit unknown content',
      () {
        final redacted = <String, Object?>{
          'type': 'redacted_thinking',
          'data': 'opaque-redaction',
        };
        final image = <String, Object?>{
          'type': 'image',
          'source': {'type': 'base64', 'data': 'synthetic-image'},
        };
        final events = _parse(claude, _claude('assistant', [redacted, image]));
        expect(events, hasLength(2));
        expect(
          events.every(
            (event) => event.conversationEvent!.kind == AgentEventKind.unknown,
          ),
          isTrue,
        );
        expect(jsonDecode(events.first.conversationEvent!.text), redacted);
        expect(jsonDecode(events.last.conversationEvent!.text), image);
        expect(events.first.conversationEvent!.extra['sourceBlock'], redacted);
      },
    );

    test(
      'TodoWrite supplies plan while arbitrary record metadata is not tool timing',
      () {
        final source = _claude('assistant', [
          {
            'type': 'tool_use',
            'id': 'todo-1',
            'name': 'TodoWrite',
            'input': {
              'todos': [
                {'content': 'First step', 'status': 'completed'},
                {'content': 'Next step', 'status': 'pending'},
              ],
            },
          },
        ]);
        source['durationMs'] = 900;
        source['status'] = 'completed';
        final rich = _parse(claude, source).single.conversationEvent!;
        expect(rich.plan.map((step) => step.text), ['First step', 'Next step']);
        expect(rich.plan.map((step) => step.status), [
          AgentEventStatus.completed,
          AgentEventStatus.queued,
        ]);
        expect(rich.durationMs, isNull);
        expect(rich.status, AgentEventStatus.unknown);
        expect((rich.extra['sourceRecord'] as Map)['durationMs'], 900);
      },
    );

    test(
      'supplied file result retains counts and patch with its result only',
      () {
        final source = _claude('user', [
          {'type': 'text', 'text': 'Tool completed'},
          {
            'type': 'tool_result',
            'tool_use_id': 'edit-8',
            'content': 'saved',
            'durationMs': 12,
          },
        ]);
        source['toolUseResult'] = {
          'filePath': 'lib/example.dart',
          'additions': 4,
          'deletions': 0,
          'patch': '+supplied patch',
          'future': 'retained',
        };
        final events = _parse(claude, source);
        expect(events.first.conversationEvent!.files, isEmpty);
        final rich = events.last.conversationEvent!;
        expect(rich.durationMs, 12);
        expect(rich.files.single.path, 'lib/example.dart');
        expect(rich.files.single.additions, 4);
        expect(rich.files.single.deletions, 0);
        expect(rich.files.single.diff, '+supplied patch');
        expect(
          (rich.files.single.extra['sourceChange'] as Map)['future'],
          'retained',
        );
      },
    );

    test('system timing is supplied and permissions are not manufactured', () {
      final rich = _parse(claude, {
        'type': 'system',
        'timestamp': _timestamp,
        'content': 'Recorded status',
        'durationMs': 45,
        'status': 'running',
      }).single.conversationEvent!;
      expect(rich.kind, AgentEventKind.system);
      expect(rich.durationMs, 45);
      expect(rich.status, AgentEventStatus.running);
      final message = _parse(
        claude,
        _claude('assistant', [
          {'type': 'text', 'text': 'Please approve in the terminal'},
        ]),
      ).single;
      expect(message.requestId, isNull);
      expect(message.options, isEmpty);
      expect(message.conversationEvent!.durationMs, isNull);
    });
  });

  group('Pi direct records', () {
    test(
      'native thinking/toolCall/toolResult retain full content and pairing',
      () {
        final thinking = 'Recorded Pi thinking\n${'detail ' * 100}';
        final arguments = <String, Object?>{
          'text': 'first field',
          'path': 'lib/pi.dart',
          'other': ['must', 'survive'],
        };
        final source = _pi(
          'assistant',
          [
            {'type': 'thinking', 'thinking': thinking},
            {
              'type': 'toolCall',
              'id': 'pi-call-8',
              'name': 'edit',
              'arguments': arguments,
            },
            {'type': 'text', 'text': 'Continuing'},
          ],
          id: 'pi-leaf',
          parentId: 'pi-root',
        );
        (source['message'] as Map)['stopReason'] = 'stop';
        (source['message'] as Map)['durationMs'] = 500;
        final events = _parse(pi, source, offset: 1201);
        expect(events.map((event) => event.id), [
          '$_base#1201',
          '$_base#1201/1',
          '$_base#1201/2',
        ]);
        expect(events.map((event) => event.conversationEvent!.kind), [
          AgentEventKind.reasoning,
          AgentEventKind.toolCall,
          AgentEventKind.assistant,
        ]);
        expect(events.first.conversationEvent!.text, thinking);
        final call = events[1].conversationEvent!;
        expect(jsonDecode(call.text), arguments);
        expect(call.toolCallId, 'pi-call-8');
        expect(call.toolName, 'edit');
        expect(call.parentId, 'pi-root');
        expect(
          call.status,
          AgentEventStatus.unknown,
          reason: 'Assistant stop is not tool completion.',
        );
        expect(
          call.durationMs,
          isNull,
          reason: 'Message duration is not per-tool duration.',
        );
        expect((call.extra['sourceRecord'] as Map)['id'], 'pi-leaf');
        final output = 'recorded output\n${'long output ' * 100}';
        final result = _parse(
          pi,
          _pi(
            'toolResult',
            [
              {'type': 'text', 'text': output},
            ],
            id: 'pi-result',
            parentId: 'pi-leaf',
            messageFields: {
              'toolCallId': 'pi-call-8',
              'toolName': 'edit',
              'isError': true,
              'details': {'durationMs': 23},
            },
          ),
          offset: 1401,
        ).single.conversationEvent!;
        expect(result.kind, AgentEventKind.toolResult);
        expect(result.text, output);
        expect(result.toolCallId, call.toolCallId);
        expect(result.toolName, 'edit');
        expect(result.status, AgentEventStatus.error);
        expect(result.durationMs, 23);
      },
    );

    test(
      'nested legacy envelope remains parseable without guessed branch identity',
      () {
        final source = <String, Object?>{
          'type': 'message',
          'id': 'entry-2',
          'parentId': 'entry-1',
          'message': {
            'message': {
              'role': 'user',
              'content': 'Nested message\nwith complete text',
              'timestamp': 1796126400000,
            },
          },
        };
        final event = _parse(pi, source).single;
        expect(event.role, TranscriptRole.user);
        expect(event.conversationEvent!.kind, AgentEventKind.user);
        expect(
          event.conversationEvent!.text,
          'Nested message\nwith complete text',
        );
        expect(
          event.conversationEvent!.at,
          DateTime.fromMillisecondsSinceEpoch(1796126400000, isUtc: true),
        );
        expect(event.conversationEvent!.parentId, 'entry-1');
        expect(event.conversationEvent!.turnId, isNull);
        expect(event.conversationEvent!.extra['sourceRecord'], source);
      },
    );

    test('plan and file records retain unknown status and nullable counts', () {
      final plan = _parse(pi, {
        'type': 'plan_update',
        'plan': [
          {'text': 'Inspect source', 'status': 'running'},
          {'text': 'Wait for hosted CI', 'status': 'hosted-pending'},
        ],
      }).single.conversationEvent!;
      expect(plan.kind, AgentEventKind.plan);
      expect(plan.plan.first.status, AgentEventStatus.running);
      expect(plan.plan.last.status, AgentEventStatus.unknown);
      expect(plan.plan.last.rawStatus, 'hosted-pending');
      final file = _parse(pi, {
        'type': 'file_change',
        'path': 'lib/pi.dart',
        'additions': 3,
        'diff': '+recorded change',
        'duration_ms': 14,
      }).single.conversationEvent!;
      expect(file.kind, AgentEventKind.fileChange);
      expect(file.durationMs, 14);
      expect(file.files.single.path, 'lib/pi.dart');
      expect(file.files.single.additions, 3);
      expect(file.files.single.deletions, isNull);
      expect(file.files.single.diff, '+recorded change');
    });

    test(
      'request fields/options are raw and missing request IDs are never generated',
      () {
        final source = <String, Object?>{
          'type': 'question',
          'id': 'entry-not-preferred-over-request-id',
          'requestId': ' request-exact ',
          'prompt': 'Which action?',
          'options': [' keep-spaces ', 'deny'],
          'futureOptions': [
            {'key': 'raw-option', 'label': 'kept in source'},
          ],
        };
        final event = _parse(pi, source).single;
        expect(event.requestId, ' request-exact ');
        expect(event.options, [' keep-spaces ', 'deny']);
        expect(event.conversationEvent!.kind, AgentEventKind.approval);
        expect(jsonDecode(event.conversationEvent!.text), source);
        final callId = _parse(pi, {
          'type': 'request',
          'id': 'log-entry',
          'call_id': 'actual-call',
          'prompt': 'Confirm',
          'choices': <String>[],
        }).single;
        expect(callId.requestId, 'actual-call');
        expect(callId.options, isEmpty);
        final absent = _parse(pi, {
          'type': 'permission_request',
          'prompt': 'Confirm',
        }).single;
        expect(absent.requestId, isNull);
        expect(absent.conversationEvent!.durationMs, isNull);
      },
    );

    test('unknown blocks remain explicit and unknown status stays unknown', () {
      final block = <String, Object?>{
        'type': 'future_tool_extension',
        'payload': {
          'raw': [1, 2, 3],
        },
        'status': 'provider-future-status',
      };
      final event = _parse(
        pi,
        _pi('assistant', [block]),
      ).single.conversationEvent!;
      expect(event.kind, AgentEventKind.unknown);
      expect(event.status, AgentEventStatus.unknown);
      expect(event.rawStatus, 'provider-future-status');
      expect(jsonDecode(event.text), block);
      expect(event.extra['sourceBlock'], block);
      expect(event.durationMs, isNull);
    });
  });
}

List<TranscriptEvent> _parse(
  TranscriptLogReader reader,
  Map<String, Object?> record, {
  int offset = 71,
}) => reader.parseRecord(jsonEncode(record), _base, offset);

Map<String, Object?> _codex(String type, Map<String, Object?> payload) => {
  'type': type,
  'timestamp': _timestamp,
  'payload': payload,
};

Map<String, Object?> _claude(String role, Object? content) => {
  'type': role,
  'timestamp': _timestamp,
  'uuid': 'claude-entry',
  'parentUuid': 'claude-parent',
  'message': {'role': role, 'content': content},
};

Map<String, Object?> _pi(
  String role,
  Object? content, {
  String id = 'pi-entry',
  String? parentId,
  Map<String, Object?> messageFields = const {},
}) => {
  'type': 'message',
  'id': id,
  'parentId': parentId,
  'timestamp': _timestamp,
  'message': {'role': role, 'content': content, ...messageFields},
};
