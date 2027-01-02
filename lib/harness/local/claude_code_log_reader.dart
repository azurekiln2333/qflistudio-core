/// Claude Code 会话日志读取。
///
/// 目录：`~/.claude/projects/<编码路径>/*.jsonl`，一行一个 JSON 对象。
/// 用户与助手的消息在 `message.content` 里，工具调用是 `tool_use` 块，工具
/// 结果是 user 角色里的 `tool_result` 块。
///
/// Claude Code 把权限确认留在 TUI 内，不写日志，因此这里没有 requestId。
/// 界面只显示对话记录，不伪造审批入口。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../agent_ui/models/agent_conversation_event.dart';
import '../harness_host.dart';
import 'harness_provider.dart';
import 'transcript_log_reader.dart';

class ClaudeCodeLogReader extends TranscriptLogReader {
  @override
  bool get parseRecordsOffIsolate => true;

  ClaudeCodeLogReader({
    required super.providerId,
    required super.rootPath,
    super.source,
  }) : super(format: HarnessLogFormat.claude);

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
    final reader = ClaudeCodeLogReader(
      providerId: providerId,
      rootPath: rootPath,
    );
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
    String? cwd;
    String? summary;
    String? firstUserTitle;
    void scanPrefix(List<String> lines) {
      for (final line in lines) {
        final decoded = decodeJsonLine(line);
        if (decoded is! Map) continue;
        final candidate = decoded['cwd'];
        if (candidate is String && candidate.trim().isNotEmpty) {
          cwd = candidate.trim();
        }
        if (decoded['type'] == 'summary') {
          final value = decoded['summary'];
          if (value is String && value.trim().isNotEmpty) {
            summary = summarizeText(value, maxChars: 120);
          }
        } else {
          firstUserTitle ??= _userTitle(decoded);
        }
      }
    }

    scanPrefix(head);
    TranscriptRole? role;
    String? tailSummary;
    for (final line in tail.reversed) {
      final decoded = decodeJsonLine(line);
      if (decoded is! Map) continue;
      if (cwd == null) {
        final candidate = decoded['cwd'];
        if (candidate is String && candidate.trim().isNotEmpty) {
          cwd = candidate.trim();
        }
      }
      if (summary == null &&
          tailSummary == null &&
          decoded['type'] == 'summary') {
        final value = decoded['summary'];
        if (value is String && value.trim().isNotEmpty) {
          tailSummary = summarizeText(value, maxChars: 120);
        }
      }
      role ??= _roleFor(decoded);
      if (role != null &&
          (summary != null || tailSummary != null) &&
          cwd != null) {
        break;
      }
    }
    summary ??= tailSummary;
    if (summary == null &&
        firstUserTitle == null &&
        stat.size > kLogHeadBytes) {
      final expandedHead = await readJsonlHead(
        file.path,
        maxBytes: kLogExpandedHeadBytes,
      );
      scanPrefix(expandedHead);
    }
    return LogSessionRef(
      providerId: providerId,
      id: logSessionId(providerId, file.path, rootPath: rootPath),
      title:
          summary ??
          firstUserTitle ??
          titleFromCwd(cwd) ??
          basenameWithoutExtension(file.path),
      filePath: file.path,
      updatedAt: stat.modified,
      workingDirectory: cwd,
      lastRole: role,
    );
  }

  static String? _userTitle(Map<dynamic, dynamic> decoded) {
    if (decoded['isMeta'] == true) return null;
    final message = decoded['message'];
    final envelope = message is Map ? message : decoded;
    final rawRole = envelope['role'] ?? decoded['type'];
    if (decoded['type'] != 'user' && rawRole != 'user') return null;
    final content = envelope['content'] ?? decoded['content'];
    final rawText = _extractUserText(content);
    if (rawText.isEmpty) return null;
    return extractUserTitle(rawText, maxChars: 120);
  }

  static String _extractUserText(Object? content) {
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
        if (type == 'tool_result' || type == 'tool_use') continue;
        if (type == 'text' || type == null) {
          final text = block['text'];
          if (text is String && text.trim().isNotEmpty) {
            parts.add(text);
          }
        }
      }
      return parts.join('\n');
    }
    if (content is Map) {
      final type = content['type'];
      if (type == 'tool_result' || type == 'tool_use') return '';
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

  /// One source record may contain text, recorded thinking and tool blocks.
  @override
  List<TranscriptEvent> parseRecord(String text, String base, int offset) {
    final decoded = decodeJsonLine(text);
    if (decoded is! Map) return const <TranscriptEvent>[];
    final message = decoded['message'];
    final envelope = message is Map ? message : decoded;
    final at =
        parseLogTimestamp(decoded['timestamp']) ??
        parseLogTimestamp(envelope['timestamp']);
    final rawRole = envelope['role'] ?? decoded['type'];
    final role = rawRole == 'user'
        ? TranscriptRole.user
        : rawRole == 'assistant'
        ? TranscriptRole.assistant
        : TranscriptRole.system;
    final kind = rawRole == 'user'
        ? AgentEventKind.user
        : rawRole == 'assistant'
        ? AgentEventKind.assistant
        : AgentEventKind.system;
    final events = <TranscriptEvent>[];
    var part = 0;

    void add(
      AgentEventKind eventKind,
      String detail, {
      TranscriptRole? as,
      Map<dynamic, dynamic>? source,
      String? legacyText,
      String? toolName,
      String? toolCallId,
    }) {
      final data = source ?? envelope;
      final id = logEventId(base, offset, part++);
      final rawStatus =
          _string(data, const ['status']) ??
          (source == null
              ? _string(envelope, const ['status']) ??
                    _string(decoded, const ['status'])
              : null);
      final status = _status(
        data,
        rawStatus,
        envelope: source == null ? envelope : null,
        record: source == null || eventKind == AgentEventKind.assistant
            ? decoded
            : null,
      );
      final input = data['input'];
      final inputMap = input is Map ? input : const <String, Object?>{};
      events.add(
        TranscriptEvent(
          id: id,
          role: as ?? role,
          text: legacyText ?? summarizeText(detail),
          at: at,
          conversationEvent: AgentConversationEvent(
            id: id,
            kind: eventKind,
            text: detail,
            summary: legacyText,
            at: at,
            status: status,
            rawStatus: status == AgentEventStatus.unknown ? rawStatus : null,
            durationMs:
                _durationMs(data) ??
                (source == null
                    ? _durationMs(envelope) ?? _durationMs(decoded)
                    : null),
            turnId:
                _string(data, const ['turnId', 'turn_id']) ??
                _string(envelope, const ['turnId', 'turn_id']) ??
                _string(decoded, const ['turnId', 'turn_id']),
            parentId: _string(decoded, const [
              'parentUuid',
              'parentId',
              'parent_id',
            ]),
            toolCallId:
                toolCallId ??
                _string(data, const ['tool_use_id', 'tool_call_id']),
            toolName: toolName ?? _string(data, const ['name', 'tool_name']),
            plan: _plan(
              data['plan'] ??
                  data['steps'] ??
                  inputMap['plan'] ??
                  inputMap['todos'],
            ),
            files: _files(
              data['files'] ??
                  data['changes'] ??
                  (source == null
                      ? decoded['files'] ?? decoded['changes']
                      : null) ??
                  (eventKind == AgentEventKind.toolResult
                      ? _fileResult(decoded['toolUseResult'])
                      : null) ??
                  (eventKind == AgentEventKind.fileChange &&
                          _string(data, const [
                                'path',
                                'file_path',
                                'filePath',
                              ]) !=
                              null
                      ? data
                      : null),
            ),
            detailsAvailable:
                eventKind != AgentEventKind.user &&
                eventKind != AgentEventKind.assistant,
            extra: <String, Object?>{
              'sourceRecord': decoded,
              if (source != null) 'sourceBlock': source,
            },
          ),
        ),
      );
    }

    if (decoded['type'] == 'summary') {
      // Discovery uses this title metadata; it is not a transcript message.
      return const <TranscriptEvent>[];
    }
    if (decoded['type'] == 'system') {
      add(
        AgentEventKind.system,
        _content(decoded['content'] ?? decoded['message'] ?? decoded),
        as: TranscriptRole.system,
      );
      return events;
    }
    if (decoded['type'] != 'user' && decoded['type'] != 'assistant') {
      add(
        AgentEventKind.unknown,
        jsonEncode(decoded),
        as: TranscriptRole.system,
      );
      return events;
    }
    final content = envelope['content'] ?? decoded['content'];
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
          add(
            AgentEventKind.reasoning,
            _content(block['thinking'] ?? block['text']),
            as: TranscriptRole.assistant,
            source: block,
          );
        case 'tool_use':
        case 'server_tool_use':
          final name = _string(block, const ['name']);
          final brief = _describeInput(block['input']);
          final input = block['input'];
          add(
            AgentEventKind.toolCall,
            input == null
                ? ''
                : input is String
                ? input
                : jsonEncode(input),
            as: TranscriptRole.tool,
            source: block,
            legacyText: brief.isEmpty
                ? name ?? 'tool'
                : '${name ?? 'tool'} · $brief',
            toolName: name,
            toolCallId: _string(block, const ['id']),
          );
        case 'tool_result':
          add(
            AgentEventKind.toolResult,
            _content(block['content']),
            as: TranscriptRole.tool,
            source: block,
            toolCallId: _string(block, const ['tool_use_id', 'tool_call_id']),
          );
        case 'plan':
          add(
            AgentEventKind.plan,
            _content(block),
            as: TranscriptRole.tool,
            source: block,
          );
        case 'file_change':
          add(
            AgentEventKind.fileChange,
            _content(block),
            as: TranscriptRole.tool,
            source: block,
          );
        default:
          // Includes redacted_thinking: retain the opaque source, never turn
          // encrypted/redacted data into purported readable reasoning.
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

  AgentEventStatus _status(
    Map<dynamic, dynamic> value,
    String? raw, {
    Map<dynamic, dynamic>? envelope,
    Map<dynamic, dynamic>? record,
  }) {
    if (value['is_error'] == true ||
        value['isError'] == true ||
        value['isApiErrorMessage'] == true ||
        envelope?['is_error'] == true ||
        record?['isApiErrorMessage'] == true)
      return AgentEventStatus.error;
    return switch (raw) {
      'pending' || 'queued' => AgentEventStatus.queued,
      'in_progress' || 'running' => AgentEventStatus.running,
      'completed' ||
      'complete' ||
      'done' ||
      'success' => AgentEventStatus.completed,
      'error' || 'failed' => AgentEventStatus.error,
      'cancelled' || 'canceled' || 'aborted' => AgentEventStatus.cancelled,
      _ => AgentEventStatus.unknown,
    };
  }

  int? _durationMs(Map<dynamic, dynamic> value) {
    final duration = value['durationMs'] ?? value['duration_ms'];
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

  Object? _fileResult(Object? value) =>
      value is Map &&
          _string(value, const ['path', 'file_path', 'filePath']) != null
      ? value
      : null;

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
          diff: _string(file, const ['diff', 'unified_diff', 'patch']),
          extra: <String, Object?>{'sourceChange': raw},
        ),
      );
    }

    if (value is Map) {
      final path = _string(value, const ['path', 'file_path', 'filePath']);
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
          final path = _string(file, const ['path', 'file_path', 'filePath']);
          if (path != null) add(path, file);
        }
      }
    }
    return result;
  }

  /// 工具入参的紧凑描述：只保留前几个字段。
  String _describeInput(Object? input) {
    if (input is! Map) return '';
    final parts = <String>[];
    for (final entry in input.entries) {
      final value = entry.value;
      final text = value is String ? value : '$value';
      parts.add('${entry.key}=${summarizeText(text, maxChars: 120)}');
      if (parts.length >= 3) break;
    }
    return summarizeText(parts.join(' '), maxChars: 240);
  }

  /// 这一行代表的事件角色；辅助行返回 null。
  TranscriptRole? _roleFor(Map<dynamic, dynamic> decoded) {
    return switch (decoded['type']) {
      'user' => TranscriptRole.user,
      'assistant' => TranscriptRole.assistant,
      'system' => TranscriptRole.system,
      _ => null,
    };
  }
}
