/// 每个用例都限时：轮询与读盘卡住时要尽快报错。
@Timeout(Duration(seconds: 20))
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/live_log_follower.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/harness/local/harness_provider.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';

String get _fixtureSession =>
    '${Directory.current.path}/test/harness/local/fixtures/home/.pi/agent/sessions/-home-dev-pi/2026-11-20_abc.jsonl';

/// 把夹具复制到临时目录，测试因此可以追加内容。
Directory copyFixture() {
  final root = Directory.systemTemp.createTempSync('harness_follower_');
  final target = Directory('${root.path}/-home-dev-pi')
    ..createSync(recursive: true);
  File(_fixtureSession).copySync('${target.path}/2026-11-20_abc.jsonl');
  return root;
}

Future<void> settleStream(bool Function() condition) async {
  for (var turn = 0; turn < 20 && !condition(); turn++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _CountingPiReader extends PiLogReader {
  _CountingPiReader(String rootPath)
    : super(providerId: 'pi', rootPath: rootPath);

  int readPageCalls = 0;
  int readDeltaCalls = 0;

  @override
  Future<LogTranscriptPage> readPage(
    String filePath, {
    int limit = 80,
    String? beforeCursor,
    int maxBytes = kLogTailBytes,
  }) {
    readPageCalls++;
    return super.readPage(
      filePath,
      limit: limit,
      beforeCursor: beforeCursor,
      maxBytes: maxBytes,
    );
  }

  @override
  Future<LogTranscriptDelta> readDelta(
    String filePath,
    LogReadCursor cursor, {
    int maxBytes = 128 * 1024,
    int maxRecords = 200,
  }) {
    readDeltaCalls++;
    return super.readDelta(
      filePath,
      cursor,
      maxBytes: maxBytes,
      maxRecords: maxRecords,
    );
  }
}

class _GatedPiReader extends PiLogReader {
  _GatedPiReader(String rootPath) : super(providerId: 'pi', rootPath: rootPath);

  final Completer<void> firstReadPageStarted = Completer<void>();
  final Completer<void> _release = Completer<void>();
  final Completer<void> secondReadPageFinished = Completer<void>();
  int readPageCalls = 0;

  void releaseFirstReadPage() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<LogTranscriptPage> readPage(
    String filePath, {
    int limit = 80,
    String? beforeCursor,
    int maxBytes = kLogTailBytes,
  }) async {
    readPageCalls++;
    if (readPageCalls == 1) {
      firstReadPageStarted.complete();
      await _release.future;
    }
    final page = await super.readPage(
      filePath,
      limit: limit,
      beforeCursor: beforeCursor,
      maxBytes: maxBytes,
    );
    if (readPageCalls == 2 && !secondReadPageFinished.isCompleted) {
      secondReadPageFinished.complete();
    }
    return page;
  }
}

class _LegacyTestReader extends TranscriptLogReader {
  _LegacyTestReader(this.filePath)
    : super(
        providerId: 'legacy',
        format: HarnessLogFormat.pi,
        rootPath: Directory(filePath).parent.path,
      );

  final String filePath;
  bool failNextRead = false;
  bool gateFirstRead = false;
  int readCalls = 0;
  final Completer<void> firstReadStarted = Completer<void>();
  final Completer<void> _release = Completer<void>();

  void releaseFirstRead() {
    if (!_release.isCompleted) _release.complete();
  }

  @override
  Future<List<LogSessionRef>> listSessions({int maxSessions = 40}) async => [
    LogSessionRef(
      providerId: providerId,
      id: 'legacy-session',
      title: 'Legacy',
      filePath: filePath,
      updatedAt: DateTime.now(),
      workingDirectory: '/home/dev/pi',
    ),
  ];

  @override
  Future<List<TranscriptEvent>> read(
    String path, {
    int maxEvents = 400,
    int maxBytes = kLogTailBytes,
  }) async {
    readCalls++;
    if (failNextRead) {
      failNextRead = false;
      throw StateError('temporary reader failure');
    }
    if (gateFirstRead) {
      gateFirstRead = false;
      firstReadStarted.complete();
      await _release.future;
    }
    return const [
      TranscriptEvent(
        id: 'legacy-event',
        role: TranscriptRole.assistant,
        text: 'legacy event',
      ),
    ];
  }
}

void main() {
  group('LiveLogFollower', () {
    test('按工作目录找到日志并推送已有事件', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);

      await follower.poll();
      await Future<void>.delayed(Duration.zero);

      expect(follower.logPath, endsWith('2026-11-20_abc.jsonl'));
      expect(events.map((TranscriptEvent e) => e.role), <TranscriptRole>[
        TranscriptRole.user,
        TranscriptRole.assistant,
        TranscriptRole.tool,
        TranscriptRole.system,
      ]);
      expect(follower.delivered, 4);
    });

    test('再次轮询只推送新增事件', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);
      await follower.poll();
      await Future<void>.delayed(Duration.zero);

      final file = File(follower.logPath!);
      file.writeAsStringSync(
        '{"type":"message","timestamp":"2026-11-20T10:00:09.000Z",'
        '"message":{"role":"assistant","content":[{"type":"text",'
        '"text":"已经加好了。"}]}}\n',
        mode: FileMode.append,
      );
      await follower.poll();
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(5));
      expect(events.last.text, '已经加好了。');
    });

    test('窗口封顶后仍能推送新事件', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
        // 夹具里共 4 条事件；上限 3 意味着返回窗口恒为最后 3 条。
        maxEvents: 3,
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);

      await follower.poll();
      await Future<void>.delayed(Duration.zero);
      expect(events, hasLength(3));

      File(follower.logPath!).writeAsStringSync(
        '{"type":"message","timestamp":"2026-11-20T10:00:10.000Z",'
        '"message":{"role":"assistant","content":[{"type":"text",'
        '"text":"窗口封顶后的新事件。"}]}}\n',
        mode: FileMode.append,
      );
      await follower.poll();
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(4), reason: '条数游标在窗口封顶后会永久停更');
      expect(events.last.text, '窗口封顶后的新事件。');
    });

    test('结构化读取器使用页游标和增量游标，未改文件不重复解码', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final reader = _CountingPiReader(root.path);
      final follower = LiveLogFollower(
        reader: reader,
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);

      await follower.poll();
      await settleStream(() => events.length == 4);
      expect(events, hasLength(4));
      expect(reader.readPageCalls, 1);
      expect(reader.readDeltaCalls, 0);
      final initialCount = events.length;

      await follower.poll();
      await settleStream(() => events.length == initialCount);
      expect(reader.readDeltaCalls, 1);
      expect(events, hasLength(initialCount));

      File(follower.logPath!).writeAsStringSync(
        '{"type":"message","timestamp":"2026-11-20T10:00:11.000Z",'
        '"message":{"role":"assistant","content":[{"type":"text",'
        '"text":"增量游标事件。"}]} }\n',
        mode: FileMode.append,
      );
      await follower.poll();
      await settleStream(() => events.length == initialCount + 1);

      expect(reader.readPageCalls, 1);
      expect(reader.readDeltaCalls, 2);
      expect(events.last.text, '增量游标事件。');
    });

    test('大批追加在连续增量轮询中不丢事件', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);
      await follower.poll();

      final file = File(follower.logPath!);
      final padding = List.filled(700, 'x').join();
      file.writeAsStringSync(
        List.generate(
          400,
          (index) =>
              '{"type":"message","timestamp":"2026-11-20T10:01:'
              '${(index % 60).toString().padLeft(2, '0')}.000Z",'
              '"message":{"role":"assistant","content":[{"type":"text",'
              '"text":"burst-$index $padding"}]}}\n',
        ).join(),
        mode: FileMode.append,
      );

      for (var attempt = 0; attempt < 8; attempt++) {
        await follower.poll();
      }
      await Future<void>.delayed(Duration.zero);

      expect(events, hasLength(404));
      expect(events.last.text, startsWith('burst-399'));
    });

    test('轮询中的隐藏完成后重新激活仍会继续读取', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final reader = _GatedPiReader(root.path);
      final follower = LiveLogFollower(
        reader: reader,
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);

      follower.start();
      await reader.firstReadPageStarted.future;
      follower.setViewActive(false);
      follower.setViewActive(true);
      reader.releaseFirstReadPage();
      await reader.secondReadPageFinished.future;
      await settleStream(() => events.length == 4);

      expect(reader.readPageCalls, greaterThanOrEqualTo(2));
      expect(events, hasLength(4));
    });

    test(
      'legacy reader unchanged file skips decode and real errors remain retryable',
      () async {
        final root = copyFixture();
        addTearDown(() => root.deleteSync(recursive: true));
        final path = '${root.path}/-home-dev-pi/legacy.log';
        File(path).writeAsStringSync('legacy');
        final reader = _LegacyTestReader(path);
        final follower = LiveLogFollower(
          reader: reader,
          workingDirectory: '/home/dev/pi',
          since: DateTime.now(),
        );
        addTearDown(follower.stop);
        var errors = 0;
        final events = <TranscriptEvent>[];
        final subscription = follower.events.listen(
          events.add,
          onError: (Object _, StackTrace __) => errors++,
        );
        addTearDown(subscription.cancel);

        reader.failNextRead = true;
        await follower.poll();
        await settleStream(() => errors == 1);
        expect(errors, 1);
        expect(reader.readCalls, 1);

        await follower.poll();
        await settleStream(() => events.length == 1);
        expect(reader.readCalls, 2);
        expect(events, hasLength(1));

        await follower.poll();
        expect(reader.readCalls, 2, reason: '未改文件不应再次解码');
      },
    );

    test('legacy reader 在隐藏期间完成读取后不会提前提交文件标记', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final path = '${root.path}/-home-dev-pi/legacy.log';
      File(path).writeAsStringSync('legacy');
      final reader = _LegacyTestReader(path)..gateFirstRead = true;
      final follower = LiveLogFollower(
        reader: reader,
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);
      final events = <TranscriptEvent>[];
      final subscription = follower.events.listen(events.add);
      addTearDown(subscription.cancel);

      final pending = follower.poll();
      await reader.firstReadStarted.future;
      follower.setViewActive(false);
      reader.releaseFirstRead();
      await pending;
      expect(events, isEmpty);

      follower.setViewActive(true);
      await follower.poll();
      await settleStream(() => events.length == 1);
      expect(reader.readCalls, 2);
      expect(events, hasLength(1));
    });

    test(
      'legacy reader missing file still uses its virtual-path fallback',
      () async {
        final root = copyFixture();
        addTearDown(() => root.deleteSync(recursive: true));
        final path = '${root.path}/virtual-session.log';
        final reader = _LegacyTestReader(path);
        final follower = LiveLogFollower(
          reader: reader,
          workingDirectory: '/home/dev/pi',
          since: DateTime.now(),
        );
        addTearDown(follower.stop);
        final events = <TranscriptEvent>[];
        final subscription = follower.events.listen(events.add);
        addTearDown(subscription.cancel);

        await follower.poll();
        await settleStream(() => events.length == 1);

        expect(reader.readCalls, 1);
        expect(events, hasLength(1));
        expect(follower.logPath, path);
      },
    );

    test('no matching working directory emits no events', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/other',
        since: DateTime.now(),
      );
      addTearDown(follower.stop);

      await follower.poll();

      expect(follower.logPath, isNull);
      expect(follower.delivered, 0);
    });

    test('早于会话启动的日志不被采用', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now().add(const Duration(minutes: 5)),
        matchWindow: Duration.zero,
      );
      addTearDown(follower.stop);

      await follower.poll();

      expect(follower.logPath, isNull);
    });

    test('stop 关闭事件流', () async {
      final root = copyFixture();
      addTearDown(() => root.deleteSync(recursive: true));
      final follower = LiveLogFollower(
        reader: PiLogReader(providerId: 'pi', rootPath: root.path),
        workingDirectory: '/home/dev/pi',
        since: DateTime.now(),
      );

      await follower.stop();

      expect(await follower.events.isEmpty, isTrue);
    });
  });
}
