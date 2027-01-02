/// Codex 会话日志读取。
///
/// 目录：`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`。每行是
/// `{"timestamp": ..., "type": ..., "payload": ...}`。消息在
/// `response_item` 的 `message` 里，命令执行与审批在 `event_msg` 里。
///
/// 审批请求带 `call_id`，读取器把它映射成 [TranscriptEvent.requestId]，
/// 界面因此可以显示审批按钮。批准或拒绝由用户在终端里完成，这里只读。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../agent_ui/models/agent_conversation_event.dart';
import '../harness_host.dart';
import 'harness_provider.dart';
import 'transcript_log_reader.dart';

class CodexLogReader extends TranscriptLogReader {
  @override
  bool get parseRecordsOffIsolate => true;

  CodexLogReader({
    required super.providerId,
    required super.rootPath,
    super.source,
  }) : super(format: HarnessLogFormat.codex);

  @override
  Future<List<LogSessionRef>> listSessions({int maxSessions = 40}) async {
    if (sourceBinding != null) {
      throw UnsupportedError(
        'An exact transcript reader cannot discover sessions.',
      );
    }
    return _discover(providerId, rootPath, maxSessions);
  }

  /// 找文件、读头尾、解析 JSON 都在后台 isolate。会话列表每 20 秒刷新
  /// 一次，几十个会话的头尾不能在界面线程上解析。
  static Future<List<LogSessionRef>> _discover(
    String providerId,
    String rootPath,
    int maxSessions,
  ) => Isolate.run(() async {
    final reader = CodexLogReader(providerId: providerId, rootPath: rootPath);
    final files = recentJsonlFiles(
      Directory(rootPath),
      maxSessions: maxSessions,
      maxDepth: 4,
    );
    final result = <LogSessionRef>[];
    for (final file in files) {
      final ref = await reader._describe(file);
      if (ref != null) result.add(ref);
    }
    return result;
  });

  Future<LogSessionRef?> _describe(File file) async {
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException {
      return null;
    }
    final head = await readJsonlHead(file.path);
    final tail = await readJsonlTail(file.path, maxBytes: kLogStatusBytes);
    var cwd = cwdFromLines(head) ?? cwdFromLines(tail);
    final lastRole = _lastRole(tail);
    final pending = _pendingRequestId(tail);
    var title = _firstUserTitle(head);
    if (title == null && stat.size > kLogHeadBytes) {
      final expandedHead = await readJsonlHead(
        file.path,
        maxBytes: kLogExpandedHeadBytes,
      );
      cwd ??= cwdFromLines(expandedHead);
      title = _firstUserTitle(expandedHead);
    }
    return LogSessionRef(
      providerId: providerId,
      id: logSessionId(providerId, file.path, rootPath: rootPath),
      title: title ?? titleFromCwd(cwd) ?? basenameWithoutExtension(file.path),
      filePath: file.path,
      updatedAt: stat.modified,
      workingDirectory: cwd,
      lastRole: lastRole,
      pendingRequestId: pending,
    );
  }

  static String? _firstUserTitle(List<String> lines) {
    for (final line in lines) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      final message = _userMessage(decoded);
      if (message != null) return message;
    }
    return null;
  }

  @override
  Future<List<TranscriptEvent>> read(
    String filePath, {
    int maxEvents = 400,
    int maxBytes = kLogTailBytes,
  }) async {
    final lines = await readJsonlTailLines(filePath, maxBytes: maxBytes);
    final base = logSessionId(providerId, filePath, rootPath: rootPath);
    final events = <TranscriptEvent>[];
    for (final line in lines) {
      events.addAll(parseRecord(line.text, base, line.offset));
    }
    if (events.length <= maxEvents) return events;
    return events.sublist(events.length - maxEvents);
  }

  @override
  bool get supportsRecordParsing => true;

  @override
  List<TranscriptEvent> parseRecord(String text, String base, int offset) {
    final decoded = decodeJsonLine(text);
    if (decoded is! Map) return const <TranscriptEvent>[];
    final rawPayload = decoded['payload'];
    final payload = rawPayload is Map ? rawPayload : decoded;
    final at =
        parseLogTimestamp(decoded['timestamp']) ??
        parseLogTimestamp(payload['timestamp']);
    final id = logEventId(base, offset);

    TranscriptEvent event(
      AgentEventKind kind,
      TranscriptRole role,
      String detail, {
      String? legacyText,
      String? toolName,
      String? requestId,
      List<String> options = const [],
      AgentEventStatus fallbackStatus = AgentEventStatus.unknown,
      Object? arguments,
    }) {
      final rawStatus = _string(payload, const ['status']);
      final status = _status(payload, fallback: fallbackStatus);
      final input = _argumentMap(arguments);
      return TranscriptEvent(
        id: id,
        role: role,
        text: legacyText ?? summarizeText(detail),
        at: at,
        requestId: requestId,
        options: options,
        conversationEvent: AgentConversationEvent(
          id: id,
          kind: kind,
          text: detail,
          summary: legacyText,
          status: status,
          rawStatus: status == AgentEventStatus.unknown ? rawStatus : null,
          at: at,
          durationMs: _durationMs(payload) ?? _durationMs(decoded),
          turnId:
              _string(payload, const ['turn_id', 'turnId']) ??
              _string(decoded, const ['turn_id', 'turnId']),
          parentId:
              _string(payload, const ['parent_id', 'parentId']) ??
              _string(decoded, const ['parent_id', 'parentId']),
          toolCallId: _string(payload, const [
            'call_id',
            'tool_call_id',
            'callId',
            'toolCallId',
          ]),
          toolName: toolName ?? _string(payload, const ['name', 'tool_name']),
          plan: _plan(payload['plan'] ?? payload['steps'] ?? input?['plan']),
          files: _files(
            payload['changes'] ??
                payload['files'] ??
                input?['changes'] ??
                input?['files'] ??
                (kind == AgentEventKind.fileChange &&
                        _string(payload, const ['path', 'file_path']) != null
                    ? payload
                    : null),
          ),
          detailsAvailable:
              kind != AgentEventKind.user && kind != AgentEventKind.assistant,
          extra: <String, Object?>{'sourceRecord': decoded},
        ),
      );
    }

    if (decoded['type'] == 'response_item') {
      switch (payload['type']) {
        case 'message':
          final role = payload['role'];
          final kind = role == 'assistant'
              ? (payload['channel'] == 'analysis'
                    ? AgentEventKind.reasoning
                    : AgentEventKind.assistant)
              : role == 'user'
              ? AgentEventKind.user
              : role == 'system' || role == 'developer'
              ? AgentEventKind.system
              : AgentEventKind.unknown;
          return <TranscriptEvent>[
            event(
              kind,
              role == 'assistant'
                  ? TranscriptRole.assistant
                  : role == 'user'
                  ? TranscriptRole.user
                  : TranscriptRole.system,
              _content(payload['content']),
            ),
          ];
        case 'reasoning':
          // Encrypted reasoning is retained as source data, never decoded or
          // presented as though it were supplied readable reasoning.
          final detail = <String>[
            if (payload['summary'] != null) _content(payload['summary']),
            if (payload['content'] != null) _content(payload['content']),
          ].where((part) => part.isNotEmpty).join('\n\n');
          return <TranscriptEvent>[
            event(
              detail.isEmpty
                  ? AgentEventKind.unknown
                  : AgentEventKind.reasoning,
              TranscriptRole.assistant,
              detail.isEmpty ? jsonEncode(payload) : detail,
            ),
          ];
        case 'function_call':
        case 'custom_tool_call':
          final name = _string(payload, const ['name']);
          final arguments = payload['arguments'] ?? payload['input'];
          final detail = _inputText(arguments);
          final brief = summarizeText(detail, maxChars: 240);
          return <TranscriptEvent>[
            event(
              AgentEventKind.toolCall,
              TranscriptRole.tool,
              detail,
              legacyText: brief.isEmpty
                  ? name ?? 'tool'
                  : '${name ?? 'tool'} · $brief',
              toolName: name,
              arguments: arguments,
            ),
          ];
        case 'function_call_output':
        case 'custom_tool_call_output':
          return <TranscriptEvent>[
            event(
              AgentEventKind.toolResult,
              TranscriptRole.tool,
              _content(payload['output']),
            ),
          ];
      }
    }
    if (decoded['type'] == 'event_msg') {
      switch (payload['type']) {
        case 'user_message':
          return <TranscriptEvent>[
            event(
              AgentEventKind.user,
              TranscriptRole.user,
              _content(payload['message']),
            ),
          ];
        case 'agent_message':
          return <TranscriptEvent>[
            event(
              AgentEventKind.assistant,
              TranscriptRole.assistant,
              _content(payload['message']),
            ),
          ];
        case 'agent_reasoning':
        case 'agent_reasoning_raw_content':
          return <TranscriptEvent>[
            event(
              AgentEventKind.reasoning,
              TranscriptRole.assistant,
              _content(
                payload['text'] ?? payload['message'] ?? payload['content'],
              ),
            ),
          ];
        case 'exec_command_begin':
          final command = payload['command'];
          final detail = command is List
              ? command.join(' ')
              : _content(command);
          final brief = summarizeText(detail, maxChars: 240);
          return <TranscriptEvent>[
            event(
              AgentEventKind.toolCall,
              TranscriptRole.tool,
              detail,
              legacyText: brief.isEmpty ? 'exec_command' : brief,
              toolName: 'exec_command',
              fallbackStatus: AgentEventStatus.running,
            ),
          ];
        case 'exec_command_end':
          final output = payload['aggregated_output'] ?? payload['output'];
          final detail = output == null
              ? <String>[
                  if (payload['stdout'] != null) _content(payload['stdout']),
                  if (payload['stderr'] != null) _content(payload['stderr']),
                ].join('\n')
              : _content(output);
          return <TranscriptEvent>[
            event(
              AgentEventKind.toolResult,
              TranscriptRole.tool,
              detail,
              toolName: 'exec_command',
              fallbackStatus: AgentEventStatus.completed,
            ),
          ];
        case 'exec_approval_request':
        case 'apply_patch_approval_request':
        case 'request_permissions':
          final command = payload['command'];
          final detail = summarizeText(
            command is List ? command.join(' ') : _content(command),
            maxChars: 240,
          );
          final rawOptions = payload['options'] ?? payload['choices'];
          return <TranscriptEvent>[
            event(
              AgentEventKind.approval,
              TranscriptRole.system,
              jsonEncode(payload),
              legacyText: detail.isEmpty ? '需要确认' : '需要确认：$detail',
              requestId: _requestId(payload),
              options: rawOptions is List
                  ? <String>[
                      for (final option in rawOptions)
                        if (option is String) option,
                    ]
                  : const <String>['approve', 'deny'],
            ),
          ];
        case 'plan':
        case 'plan_update':
        case 'update_plan':
          return <TranscriptEvent>[
            event(
              AgentEventKind.plan,
              TranscriptRole.tool,
              jsonEncode(payload),
            ),
          ];
        case 'patch_apply_begin':
        case 'patch_apply_end':
        case 'file_change':
          return <TranscriptEvent>[
            event(
              AgentEventKind.fileChange,
              TranscriptRole.tool,
              jsonEncode(payload),
              toolName: 'apply_patch',
              fallbackStatus: payload['type'] == 'patch_apply_begin'
                  ? AgentEventStatus.running
                  : AgentEventStatus.unknown,
            ),
          ];
        case 'error':
          return <TranscriptEvent>[
            event(
              AgentEventKind.system,
              TranscriptRole.system,
              _content(payload['message'] ?? payload),
              fallbackStatus: AgentEventStatus.error,
            ),
          ];
        case 'task_started':
        case 'turn_started':
        case 'task_complete':
        case 'turn_complete':
        case 'turn_aborted':
          return <TranscriptEvent>[
            event(
              AgentEventKind.system,
              TranscriptRole.system,
              jsonEncode(payload),
              fallbackStatus: switch (payload['type']) {
                'task_started' || 'turn_started' => AgentEventStatus.running,
                'task_complete' ||
                'turn_complete' => AgentEventStatus.completed,
                _ => AgentEventStatus.cancelled,
              },
            ),
          ];
      }
    }
    if (decoded['type'] == 'session_meta') {
      final cwd = _string(payload, const ['cwd']);
      return <TranscriptEvent>[
        event(
          AgentEventKind.system,
          TranscriptRole.system,
          jsonEncode(payload),
          legacyText: cwd == null ? null : '会话目录：${cwd.trim()}',
        ),
      ];
    }
    return <TranscriptEvent>[
      event(AgentEventKind.unknown, TranscriptRole.system, jsonEncode(decoded)),
    ];
  }

  String? _requestId(Map<dynamic, dynamic> payload) =>
      _string(payload, const ['call_id', 'id', 'request_id']);

  String? _string(Map<dynamic, dynamic> value, List<String> keys) {
    for (final key in keys) {
      final candidate = value[key];
      if (candidate is String && candidate.trim().isNotEmpty) return candidate;
    }
    return null;
  }

  String _content(Object? value) {
    if (value == null) return '';
    if (value is String) return value;
    if (value is List) return value.map(_content).join('\n');
    if (value is Map) {
      if (value['text'] is String) return value['text'] as String;
      if (value['content'] != null) return _content(value['content']);
    }
    return jsonEncode(value);
  }

  String _inputText(Object? value) => value == null
      ? ''
      : value is String
      ? value
      : jsonEncode(value);

  Map<dynamic, dynamic>? _argumentMap(Object? value) {
    if (value is Map) return value;
    if (value is String) {
      final decoded = decodeJsonLine(value);
      if (decoded is Map) return decoded;
    }
    return null;
  }

  AgentEventStatus _status(
    Map<dynamic, dynamic> value, {
    AgentEventStatus fallback = AgentEventStatus.unknown,
  }) {
    if (value['is_error'] == true || value['success'] == false) {
      return AgentEventStatus.error;
    }
    if (value['success'] == true) return AgentEventStatus.completed;
    final exitCode = value['exit_code'];
    if (exitCode is int) {
      return exitCode == 0
          ? AgentEventStatus.completed
          : AgentEventStatus.error;
    }
    final raw = _string(value, const ['status']);
    return switch (raw) {
      'pending' || 'queued' => AgentEventStatus.queued,
      'in_progress' || 'running' => AgentEventStatus.running,
      'completed' ||
      'complete' ||
      'done' ||
      'success' => AgentEventStatus.completed,
      'error' || 'failed' => AgentEventStatus.error,
      'cancelled' || 'canceled' || 'aborted' => AgentEventStatus.cancelled,
      _ => raw == null ? fallback : AgentEventStatus.unknown,
    };
  }

  int? _durationMs(Map<dynamic, dynamic> value) {
    final milliseconds =
        value['duration_ms'] ?? value['durationMs'] ?? value['wall_time_ms'];
    if (milliseconds is num && milliseconds.isFinite && milliseconds >= 0) {
      return milliseconds.round();
    }
    final duration = value['duration'];
    if (duration is Map) {
      final seconds = duration['secs'];
      final nanos = duration['nanos'];
      if (seconds is num &&
          seconds.isFinite &&
          seconds >= 0 &&
          (nanos == null || (nanos is num && nanos.isFinite && nanos >= 0))) {
        return (seconds * 1000 + (nanos is num ? nanos / 1000000 : 0)).round();
      }
    }
    return null;
  }

  List<AgentPlanStep> _plan(Object? value) {
    if (value is! List) return const <AgentPlanStep>[];
    return <AgentPlanStep>[
      for (final step in value)
        if (step is String)
          AgentPlanStep(text: step)
        else if (step is Map)
          AgentPlanStep(
            text: _content(step['step'] ?? step['text'] ?? step),
            status: _status(step),
            rawStatus: _status(step) == AgentEventStatus.unknown
                ? _string(step, const ['status'])
                : null,
            extra: <String, Object?>{'sourceStep': step},
          ),
    ];
  }

  List<AgentFileChange> _files(Object? value) {
    final result = <AgentFileChange>[];
    void add(String path, Object? raw) {
      final change = raw is Map ? raw : const <String, Object?>{};
      final additions = change['additions'];
      final deletions = change['deletions'];
      result.add(
        AgentFileChange(
          path: path,
          additions: additions is int && additions >= 0 ? additions : null,
          deletions: deletions is int && deletions >= 0 ? deletions : null,
          diff: _string(change, const ['diff', 'unified_diff']),
          extra: <String, Object?>{'sourceChange': raw},
        ),
      );
    }

    if (value is Map) {
      final path = _string(value, const ['path', 'file_path']);
      if (path != null) {
        add(path, value);
      } else {
        for (final entry in value.entries) {
          if (entry.key is String) add(entry.key as String, entry.value);
        }
      }
    } else if (value is List) {
      for (final change in value) {
        if (change is String) {
          add(change, null);
        } else if (change is Map) {
          final path = _string(change, const ['path', 'file_path']);
          if (path != null) add(path, change);
        }
      }
    }
    return result;
  }

  static String? _userMessage(Map<dynamic, dynamic> decoded) {
    final payload = decoded['payload'];
    if (payload is! Map) return null;
    if (payload['type'] == 'user_message') {
      return extractUserTitle(
        textFromContent(payload['message']),
        maxChars: 120,
      );
    }
    if (payload['type'] != 'message' || payload['role'] != 'user') return null;
    return extractUserTitle(textFromContent(payload['content']), maxChars: 120);
  }

  static TranscriptRole? _lastRole(List<String> tail) {
    for (final line in tail.reversed) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      final payload = decoded['payload'];
      if (payload is! Map) continue;
      switch (payload['type']) {
        case 'user_message':
          return TranscriptRole.user;
        case 'agent_message':
          return TranscriptRole.assistant;
        case 'exec_command_begin':
        case 'exec_command_end':
          return TranscriptRole.tool;
        case 'exec_approval_request':
        case 'apply_patch_approval_request':
        case 'request_permissions':
          return TranscriptRole.system;
        case 'message':
          return payload['role'] == 'assistant'
              ? TranscriptRole.assistant
              : TranscriptRole.user;
        default:
          break;
      }
    }
    return null;
  }

  static String? _pendingRequestId(List<String> tail) {
    for (final line in tail.reversed) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      final payload = decoded['payload'];
      if (payload is! Map) continue;
      final type = payload['type'];
      if (type == 'exec_approval_request' ||
          type == 'apply_patch_approval_request' ||
          type == 'request_permissions') {
        for (final key in const ['call_id', 'id', 'request_id']) {
          final value = payload[key];
          if (value is String && value.trim().isNotEmpty) return value;
        }
        return null;
      }
      // 其他事件说明流程已经继续，不再有待确认项。
      return null;
    }
    return null;
  }
}
