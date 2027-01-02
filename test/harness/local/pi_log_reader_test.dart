/// 每个用例都限时：读盘卡住时要尽快报错。
@Timeout(Duration(seconds: 20))
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';

String get _root =>
    '${Directory.current.path}/test/harness/local/fixtures/home/.pi/agent/sessions';

String get _session => '$_root/-home-dev-pi/2026-11-20_abc.jsonl';

PiLogReader get _reader => PiLogReader(providerId: 'pi', rootPath: _root);

void main() {
  group('PiLogReader', () {
    test('列出会话并取工作目录与标题', () async {
      final sessions = await _reader.listSessions();

      expect(sessions, hasLength(1));
      final session = sessions.single;
      expect(session.providerId, 'pi');
      expect(session.workingDirectory, '/home/dev/pi');
      expect(session.title, '帮我加一个单元测试');
    });

    test('列表阶段在后台 isolate 提取 Pi 会话头部的 protocolSessionId', () async {
      final temp = Directory.systemTemp.createTempSync('pi_header_id_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final projectDir = Directory('${temp.path}/-home-dev-demo')..createSync();
      File('${projectDir.path}/2026-12-01_session.jsonl').writeAsStringSync(
        '{"type":"session","id":"pi-exact-header-id","cwd":"/home/dev/demo"}\n'
        '{"role":"user","content":"检查头部解析"}\n',
      );
      final reader = PiLogReader(providerId: 'pi', rootPath: temp.path);

      final sessions = await reader.listSessions();

      expect(sessions, hasLength(1));
      expect(sessions.single.protocolSessionId, 'pi-exact-header-id');
      expect(sessions.single.workingDirectory, '/home/dev/demo');
    });

    test('末尾是权限请求时会话状态为 blocked', () async {
      final sessions = await _reader.listSessions();

      expect(sessions.single.status, HarnessSessionStatus.blocked);
      expect(sessions.single.pendingRequestId, 'req-7');
    });

    test('解析文本与工具调用', () async {
      final events = await _reader.read(_session);

      expect(events.map((TranscriptEvent e) => e.role), <TranscriptRole>[
        TranscriptRole.user,
        TranscriptRole.assistant,
        TranscriptRole.tool,
        TranscriptRole.system,
      ]);
      expect(events.first.text, '帮我加一个单元测试');
      expect(events[1].text, '好的，先看现有测试。');
      expect(events[2].text, 'read');
      expect(events[3].requestId, 'req-7');
      expect(events[3].options, <String>['allow', 'deny']);
    });

    test('权限请求保留原始提问文本', () async {
      final events = await _reader.read(_session);

      expect(events.last.text, contains('允许写入'));
      expect(events.last.at, DateTime.utc(2026, 11, 20, 10, 0, 3));
    });

    test('没有 requestId 的普通对话不会伪造审批', () async {
      final events = await _reader.read(_session);

      expect(events.take(3).every((e) => e.requestId == null), isTrue);
    });

    test('目录不存在时返回空列表', () async {
      final reader = PiLogReader(
        providerId: 'pi',
        rootPath:
            '${Directory.current.path}/test/harness/local/fixtures/missing',
      );

      expect(await reader.listSessions(), isEmpty);
    });

    test('多轮对话按时间顺序提取首条有效用户提问并跳过系统上下文', () async {
      final temp = Directory.systemTemp.createTempSync('pi_title_order_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final projDir = Directory('${temp.path}/-home-dev-pi')..createSync();
      final file = File('${projDir.path}/2026-11-20_multi.jsonl');
      file.writeAsStringSync(
        '${<Map<String, Object?>>[
          <String, Object?>{'type': 'session', 'id': 'pi-multi', 'cwd': '/home/dev/pi'},
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'user', 'content': '<environment_context>cwd=/home/dev/pi</environment_context>'},
          },
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'user', 'content': '   '},
          },
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'user', 'content': '实现环形 stderr 缓冲'},
          },
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'assistant', 'content': '好的，我来实现。'},
          },
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'user', 'content': '继续补充文档'},
          },
        ].map(jsonEncode).join('\n')}\n',
      );
      final reader = PiLogReader(providerId: 'pi', rootPath: temp.path);

      final sessions = await reader.listSessions();

      expect(sessions, hasLength(1));
      expect(sessions.single.title, '实现环形 stderr 缓冲');
    });

    test('头部超过 16 KiB 后出现用户消息时扩大有界窗口提取标题', () async {
      final temp = Directory.systemTemp.createTempSync('pi_title_expand_');
      addTearDown(() => temp.deleteSync(recursive: true));
      final projDir = Directory('${temp.path}/-home-dev-pi')..createSync();
      final file = File('${projDir.path}/2026-11-20_large.jsonl');
      final padding = 'p' * 20000;
      file.writeAsStringSync(
        '${<Map<String, Object?>>[
          <String, Object?>{'type': 'session', 'id': 'pi-large', 'cwd': '/home/dev/pi-large'},
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'system', 'content': padding},
          },
          <String, Object?>{
            'type': 'message',
            'message': <String, Object?>{'role': 'user', 'content': '大头部后的 Pi 首条提问'},
          },
        ].map(jsonEncode).join('\n')}\n',
      );
      final reader = PiLogReader(providerId: 'pi', rootPath: temp.path);

      final sessions = await reader.listSessions();

      expect(sessions, hasLength(1));
      expect(sessions.single.title, '大头部后的 Pi 首条提问');
    });
  });
}
