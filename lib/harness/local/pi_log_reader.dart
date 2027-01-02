/// Pi 会话日志读取。
///
/// 目录：`~/.pi/agent/sessions/<编码路径>/*.jsonl`。Pi 的日志行比 Claude
/// 与 Codex 更宽松，因此这里按兼容顺序识别：`message.message`、
/// `message.content`、`{role, content}` 和裸 `{type, text}`。
///
/// 权限请求与提问带 `requestId`，读取器把它映射到
/// [TranscriptEvent.requestId]；没有该字段的行只当普通对话。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../agent_ui/models/agent_conversation_event.dart';
import '../harness_host.dart';
import 'harness_provider.dart';
import 'transcript_log_reader.dart';

class PiLogReader extends TranscriptLogReader {
  @override
  bool get parseRecordsOffIsolate => true;

  PiLogReader({
    required super.providerId,
    required super.rootPath,
    super.source,
  }) : super(format: HarnessLogFormat.pi);

  @override
  bool get selectsRecordBranch => true;

  /// Source linkage only. The shared reader owns leaf selection and ancestry.
  @override
  LogRecordLink? branchRecord(String text, int offset) {
    final record = decodeJsonLine(text);
    if (record is! Map || record['type'] == 'session') return null;
    final id = record['id'];
    if (id is! String || id.trim().isEmpty) return null;
    final parent = record.containsKey('parentId')
        ? record['parentId']
        : record['parent_id'];
    if (parent != null && (parent is! String || parent.trim().isEmpty)) {
      return null;
    }
    return LogRecordLink(offset: offset, id: id, parentId: parent as String?);
  }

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
    final reader = PiLogReader(providerId: providerId, rootPath: rootPath);
    final files = recentJsonlFiles(
      Directory(rootPath),
      maxSessions: maxSessions,
      maxDepth: 2,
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
    String? protocolSessionId;
    if (head.isNotEmpty) {
      final header = decodeJsonLine(head.first);
      if (header is Map &&
          header['type'] == 'session' &&
          header['id'] is String &&
          (header['id'] as String).isNotEmpty) {
        protocolSessionId = header['id'] as String;
      }
    }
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
      protocolSessionId: protocolSessionId,
    );
  }

  String? _firstUserTitle(List<String> lines) {
    for (final line in lines) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      if (_roleOf(decoded) != TranscriptRole.user) continue;
      final rawText = _extractUserText(decoded);
      if (rawText.isEmpty) continue;
      final title = extractUserTitle(rawText, maxChars: 120);
      if (title != null) return title;
    }
    return null;
  }

  String _extractUserText(Map<dynamic, dynamic> decoded) {
    final message = _messageOf(decoded);
    final raw =
        message['content'] ??
        message['text'] ??
        message['summary'] ??
        message['prompt'] ??
        message['title'];
    return _userTextContent(raw);
  }

  static String _userTextContent(Object? content) {
    if (content == null) return '';
    if (content is String) return content;
    if (content is List) {
      final parts = <String>[];
      for (final block in content) {
        if (block is String) {
          if (block.trim().isNotEmpty) parts.add(block);
          continue;
        }
        if (block is! Map) continue;
        final type = block['type'];
        if (type == 'toolResult' ||
            type == 'tool_result' ||
            type == 'toolCall' ||
            type == 'tool_use' ||
            type == 'tool_call') {
          continue;
        }
        final text = block['text'];
        if (text is String && text.trim().isNotEmpty) {
          parts.add(text);
        }
      }
      return parts.join('\n');
    }
    if (content is Map) {
      final text = content['text'];
      if (text is String) return text;
    }
    return '';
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
    // Session identity is discovery metadata, not a conversation message.
    if (decoded['type'] == 'session') return const <TranscriptEvent>[];
    final envelope = _messageOf(decoded);
    final at = _timestamp(decoded) ?? _timestamp(envelope);
    final rawRole = envelope['role'] ?? decoded['role'] ?? decoded['type'];
    final role = _roleOf(decoded) ?? TranscriptRole.system;
    final events = <TranscriptEvent>[];
    var part = 0;

    void add(
      AgentEventKind kind,
      String detail, {
      TranscriptRole? as,
      Map<dynamic, dynamic>? source,
      String? legacyText,
      String? toolCallId,
      String? toolName,
      String? requestId,
      List<String> options = const [],
    }) {
      final data = source ?? envelope;
      final id = logEventId(base, offset, part++);
      final rawStatus =
          _string(data, const ['status', 'stopReason']) ??
          (source == null
              ? _string(envelope, const ['status', 'stopReason']) ??
                    _string(decoded, const ['status'])
              : kind == AgentEventKind.assistant ||
                    kind == AgentEventKind.reasoning
              ? _string(envelope, const ['stopReason'])
              : null);
      final status = _status(
        data,
        rawStatus,
        envelope: source == null ? envelope : null,
      );
      final arguments = data['arguments'] ?? data['input'];
      final input = _argumentMap(arguments);
      final details = data['details'];
      final detailMap = details is Map ? details : const <String, Object?>{};
      events.add(
        TranscriptEvent(
          id: id,
          role: as ?? role,
          text: legacyText ?? summarizeText(detail),
          at: at,
          requestId: requestId,
          options: options,
          conversationEvent: AgentConversationEvent(
            id: id,
            kind: kind,
            text: detail,
            summary: legacyText,
            at: at,
            status: status,
            rawStatus: status == AgentEventStatus.unknown ? rawStatus : null,
            durationMs:
                _durationMs(data) ??
                _durationMs(detailMap) ??
                (source == null
                    ? _durationMs(envelope) ?? _durationMs(decoded)
                    : null),
            turnId:
                _string(data, const ['turnId', 'turn_id']) ??
                _string(envelope, const ['turnId', 'turn_id']) ??
                _string(decoded, const ['turnId', 'turn_id']),
            // Preserve the recorded parent entry, not a guessed active branch.
            parentId:
                _string(decoded, const ['parentId', 'parent_id']) ??
                _string(envelope, const ['parentId', 'parent_id']),
            toolCallId:
                toolCallId ??
                _string(data, const [
                  'toolCallId',
                  'tool_call_id',
                  'tool_use_id',
                  'callId',
                  'call_id',
                ]) ??
                _string(envelope, const [
                  'toolCallId',
                  'tool_call_id',
                  'tool_use_id',
                  'callId',
                  'call_id',
                ]),
            toolName:
                toolName ??
                _string(data, const ['toolName', 'tool_name', 'name']) ??
                _string(envelope, const ['toolName', 'tool_name']),
            plan: _plan(
              data['plan'] ??
                  data['steps'] ??
                  detailMap['plan'] ??
                  input?['plan'],
            ),
            files: _files(
              data['files'] ??
                  data['changes'] ??
                  detailMap['files'] ??
                  detailMap['changes'] ??
                  input?['files'] ??
                  input?['changes'] ??
                  (kind == AgentEventKind.fileChange &&
                          _string(data, const ['path', 'file_path']) != null
                      ? data
                      : null),
            ),
            detailsAvailable:
                kind != AgentEventKind.user && kind != AgentEventKind.assistant,
            extra: <String, Object?>{
              'sourceRecord': decoded,
              if (source != null) 'sourceBlock': source,
            },
          ),
        ),
      );
    }

    final type = envelope['type'] ?? decoded['type'];
    if (_isRequest(type) || _isRequest(decoded['type'])) {
      final request = _isRequest(envelope['type']) ? envelope : decoded;
      final detail = _textOf(request);
      add(
        AgentEventKind.approval,
        jsonEncode(request),
        as: TranscriptRole.system,
        source: request,
        legacyText: summarizeText(detail.isEmpty ? '需要确认' : detail),
        requestId: _requestId(request),
        options: _optionsOf(request),
      );
      return events;
    }
    if (rawRole == 'toolResult' ||
        rawRole == 'tool_result' ||
        rawRole == 'tool') {
      add(
        AgentEventKind.toolResult,
        _content(
          envelope['content'] ??
              envelope['text'] ??
              envelope['output'] ??
              envelope,
        ),
        as: TranscriptRole.tool,
      );
      return events;
    }
    if (type == 'toolCall' || type == 'tool_call' || type == 'tool_use') {
      add(
        AgentEventKind.toolCall,
        _inputText(envelope['arguments'] ?? envelope['input']),
        as: TranscriptRole.tool,
        toolCallId: _string(envelope, const [
          'toolCallId',
          'tool_call_id',
          'call_id',
          'id',
        ]),
        toolName: _string(envelope, const ['name', 'toolName']),
      );
      return events;
    }
    if (type == 'plan' || type == 'plan_update' || type == 'update_plan') {
      add(AgentEventKind.plan, _content(envelope), as: TranscriptRole.tool);
      return events;
    }
    if (type == 'file_change' || type == 'fileChange') {
      add(
        AgentEventKind.fileChange,
        _content(envelope),
        as: TranscriptRole.tool,
      );
      return events;
    }
    if (type == 'thinking' || type == 'reasoning') {
      add(
        AgentEventKind.reasoning,
        _content(
          envelope['thinking'] ?? envelope['text'] ?? envelope['content'],
        ),
        as: TranscriptRole.assistant,
      );
      return events;
    }
    final kind = switch (rawRole) {
      'user' => AgentEventKind.user,
      'assistant' => AgentEventKind.assistant,
      'system' || 'info' => AgentEventKind.system,
      _ => AgentEventKind.unknown,
    };
    final content =
        envelope['content'] ??
        envelope['text'] ??
        (decoded['message'] is String ? decoded['message'] : null);
    if (content is String) {
      add(kind, content);
      return events;
    }
    if (content is! List || content.isEmpty) {
      add(
        AgentEventKind.unknown,
        jsonEncode(decoded),
        as: TranscriptRole.system,
      );
      return events;
    }
    for (final block in content) {
      if (block is String) {
        add(kind, block);
        continue;
      }
      if (block is! Map) {
        add(
          AgentEventKind.unknown,
          jsonEncode(block),
          as: TranscriptRole.system,
        );
        continue;
      }
      switch (block['type']) {
        case 'text':
          add(kind, _content(block), source: block);
        case 'thinking':
        case 'reasoning':
          add(
            AgentEventKind.reasoning,
            _content(block['thinking'] ?? block['text'] ?? block['content']),
            as: TranscriptRole.assistant,
            source: block,
          );
        case 'toolCall':
        case 'tool_use':
        case 'tool_call':
          final name = _string(block, const ['name', 'toolName']);
          add(
            AgentEventKind.toolCall,
            _inputText(block['arguments'] ?? block['input']),
            as: TranscriptRole.tool,
            source: block,
            legacyText: name ?? 'tool',
            toolName: name,
            toolCallId: _string(block, const [
              'id',
              'toolCallId',
              'tool_call_id',
              'call_id',
            ]),
          );
        case 'toolResult':
        case 'tool_result':
          add(
            AgentEventKind.toolResult,
            _content(block['content'] ?? block['output']),
            as: TranscriptRole.tool,
            source: block,
          );
        case 'plan':
          add(
            AgentEventKind.plan,
            _content(block),
            as: TranscriptRole.tool,
            source: block,
          );
        case 'fileChange':
        case 'file_change':
          add(
            AgentEventKind.fileChange,
            _content(block),
            as: TranscriptRole.tool,
            source: block,
          );
        default:
          add(
            AgentEventKind.unknown,
            jsonEncode(block),
            as: TranscriptRole.system,
            source: block,
          );
      }
    }
    return events;
  }

  Map<dynamic, dynamic> _messageOf(Map<dynamic, dynamic> decoded) {
    var message = decoded;
    while (message['message'] is Map) {
      message = message['message'] as Map;
    }
    return message;
  }

  DateTime? _timestamp(Map<dynamic, dynamic> value) {
    final raw = value['timestamp'] ?? value['createdAt'] ?? value['created_at'];
    if (raw is num && raw.isFinite) {
      final milliseconds = raw.round();
      if (milliseconds.abs() <= 8640000000000000) {
        return DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true);
      }
      return null;
    }
    return parseLogTimestamp(raw);
  }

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
    Map<dynamic, dynamic> value,
    String? raw, {
    Map<dynamic, dynamic>? envelope,
  }) {
    if (value['isError'] == true ||
        value['is_error'] == true ||
        envelope?['isError'] == true)
      return AgentEventStatus.error;
    return switch (raw) {
      'pending' || 'queued' => AgentEventStatus.queued,
      'running' || 'in_progress' => AgentEventStatus.running,
      'completed' ||
      'complete' ||
      'done' ||
      'success' ||
      'stop' => AgentEventStatus.completed,
      'error' || 'failed' => AgentEventStatus.error,
      'cancelled' || 'canceled' || 'aborted' => AgentEventStatus.cancelled,
      _ => AgentEventStatus.unknown,
    };
  }

  int? _durationMs(Map<dynamic, dynamic> value) {
    final duration =
        value['durationMs'] ?? value['duration_ms'] ?? value['elapsedMs'];
    return duration is num && duration.isFinite && duration >= 0
        ? duration.round()
        : null;
  }

  List<AgentPlanStep> _plan(Object? value) {
    if (value is! List) return const <AgentPlanStep>[];
    return <AgentPlanStep>[
      for (final step in value)
        if (step is String)
          AgentPlanStep(text: step)
        else if (step is Map)
          AgentPlanStep(
            text: _content(
              step['text'] ?? step['step'] ?? step['content'] ?? step,
            ),
            status: _status(step, _string(step, const ['status'])),
            rawStatus:
                _status(step, _string(step, const ['status'])) ==
                    AgentEventStatus.unknown
                ? _string(step, const ['status'])
                : null,
            extra: <String, Object?>{'sourceStep': step},
          ),
    ];
  }

  List<AgentFileChange> _files(Object? value) {
    final result = <AgentFileChange>[];
    void add(String path, Object? raw) {
      final file = raw is Map ? raw : const <String, Object?>{};
      final additions = file['additions'];
      final deletions = file['deletions'];
      result.add(
        AgentFileChange(
          path: path,
          additions: additions is int && additions >= 0 ? additions : null,
          deletions: deletions is int && deletions >= 0 ? deletions : null,
          diff: _string(file, const ['diff', 'unified_diff']),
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
      for (final file in value) {
        if (file is String) {
          add(file, null);
        } else if (file is Map) {
          final path = _string(file, const ['path', 'file_path']);
          if (path != null) add(path, file);
        }
      }
    }
    return result;
  }

  bool _isRequest(Object? type) =>
      type == 'permission_request' ||
      type == 'approval_request' ||
      type == 'question' ||
      type == 'request';

  /// 事件角色；非消息行返回 null。
  TranscriptRole? _roleOf(Map<dynamic, dynamic> decoded) {
    final message = _messageOf(decoded);
    final rawRole = message['role'] ?? decoded['role'] ?? decoded['type'];
    return switch (rawRole) {
      'user' => TranscriptRole.user,
      'assistant' => TranscriptRole.assistant,
      'tool' ||
      'toolResult' ||
      'tool_result' ||
      'tool_use' ||
      'toolCall' => TranscriptRole.tool,
      'system' || 'info' => TranscriptRole.system,
      _ => null,
    };
  }

  String _textOf(Map<dynamic, dynamic> decoded) {
    final message = _messageOf(decoded);
    return _content(
      message['content'] ??
          message['text'] ??
          message['summary'] ??
          message['prompt'] ??
          message['title'],
    );
  }

  String? _requestId(Map<dynamic, dynamic> decoded) {
    for (final key in const <String>[
      'requestId',
      'request_id',
      'callId',
      'call_id',
      'id',
    ]) {
      final value = decoded[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }
    return null;
  }

  List<String> _optionsOf(Map<dynamic, dynamic> decoded) {
    final raw = decoded['options'] ?? decoded['choices'];
    if (raw is! List) return const <String>['allow', 'deny'];
    final options = <String>[
      for (final item in raw)
        if (item is String) item,
    ];
    return options;
  }

  static TranscriptRole? _lastRole(List<String> tail) {
    for (final line in tail.reversed) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      final type = decoded['type'];
      if (type == 'permission_request' ||
          type == 'approval_request' ||
          type == 'question' ||
          type == 'request') {
        return TranscriptRole.system;
      }
      var message = decoded;
      while (message['message'] is Map) {
        message = message['message'] as Map;
      }
      final rawRole = message['role'] ?? decoded['role'] ?? type;
      final role = switch (rawRole) {
        'user' => TranscriptRole.user,
        'assistant' => TranscriptRole.assistant,
        'tool' ||
        'toolResult' ||
        'tool_result' ||
        'tool_use' ||
        'toolCall' => TranscriptRole.tool,
        'system' || 'info' => TranscriptRole.system,
        _ => null,
      };
      if (role != null) return role;
    }
    return null;
  }

  static String? _pendingRequestId(List<String> tail) {
    for (final line in tail.reversed) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      final type = decoded['type'];
      if (type != 'permission_request' &&
          type != 'approval_request' &&
          type != 'question' &&
          type != 'request') {
        // 其他事件说明流程已经继续。
        return null;
      }
      for (final key in const <String>[
        'requestId',
        'request_id',
        'callId',
        'call_id',
        'id',
      ]) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) return value;
      }
      return null;
    }
    return null;
  }
}
