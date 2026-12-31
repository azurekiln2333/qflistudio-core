/// 量界面线程被占住多久：每一项都打印「最长一次停顿」和「总共用时」。
///
/// 停顿靠一个 1ms 的计时器量：界面线程被同步活占住时，计时器就走不动。
/// 数字只打印，不当门槛，云端机器忙的时候会抖。
@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/content/content_repository.dart';
import 'package:qfli_studio_core/harness/local/claude_code_log_reader.dart';
import 'package:qfli_studio_core/harness/local/codex_log_reader.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_coding_controller.dart';

import 'support/content_catalog_fixture.dart';

void main() {
  late Directory root;
  StudioProfile? previousProfile;

  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = null;
    root = Directory.systemTemp.createTempSync('ui-pause-');
  });

  tearDown(() {
    StudioProfile.current = previousProfile;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('adding a project folder with 20000 source files', () async {
    final folder = Directory(p.join(root.path, 'big'));
    _writeFiles(Directory(p.join(folder.path, 'src')), 20000, '.dart');
    final store = ProjectStore(
      storageFile: File(p.join(root.path, 'projects.json')),
    );
    addTearDown(store.dispose);
    await store.load();

    final pause = await _watch(
      () => store.registerDiscoveredProject(folder.path),
    );

    expect(store.projects.single.language, 'Dart');
    _report('add-project', pause);
  });

  test('sending a message in a project with 20000 dependency files', () async {
    File(p.join(root.path, 'src', 'main.py'))
      ..parent.createSync()
      ..writeAsStringSync('print(1)\n');
    for (var package = 0; package < 100; package++) {
      _writeFiles(
        Directory(p.join(root.path, 'node_modules', 'pkg$package')),
        200,
        '.js',
      );
    }
    final asked = Completer<void>();
    final controller = VibeCodingController(
      api: ApiClient(
        transport: MockClient.streaming((request, body) async {
          await body.drain<void>();
          if (!asked.isCompleted) asked.complete();
          return http.StreamedResponse(
            Stream.value(utf8.encode('{"error":"stop here"}')),
            400,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
      tokenProvider: () => 'local-token',
      projectRoot: root.path,
      projectName: 'demo',
      language: 'python',
    );
    addTearDown(controller.dispose);

    final pause = await _watch(() async {
      controller.send('看看这个项目');
      await asked.future;
    });

    _report('send-message', pause);
  });

  test('refreshing 40 sessions of each of the three agents', () async {
    final readers = [
      ClaudeCodeLogReader(
        providerId: 'claude',
        rootPath: p.join(root.path, 'claude'),
      ),
      CodexLogReader(providerId: 'codex', rootPath: p.join(root.path, 'codex')),
      PiLogReader(providerId: 'pi', rootPath: p.join(root.path, 'pi')),
    ];
    for (final reader in readers) {
      _writeSessions(Directory(p.join(reader.rootPath, 'project')));
    }

    var found = 0;
    final pause = await _watch(() async {
      for (final reader in readers) {
        found += (await reader.listSessions()).length;
      }
    });

    expect(found, 120);
    _report('session-refresh', pause);
  });

  testWidgets('opening and scrolling a 2180-chapter tutorial page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final shell = LargeScreenController();
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: StudioLocalizations.supportedLocales,
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: AppTheme.light,
        home: LargeScreenScope(
          controller: shell,
          formFactor: AppFormFactor.desktop,
          child: TutorialCenterPage(
            language: 'java',
            repository: FixtureContentRepository(_hugeCatalog()),
          ),
        ),
      ),
    );
    final clock = Stopwatch();
    var open = 0;
    for (var i = 0; i < 80 && find.text('Chapter 0').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      clock
        ..reset()
        ..start();
      await tester.pump();
      if (clock.elapsedMilliseconds > open) open = clock.elapsedMilliseconds;
    }
    expect(find.text('Chapter 0'), findsOneWidget);
    await tester.pumpAndSettle();

    // 筛选栏里也有能滚的东西，要的是最外面的整页滚动。
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    var slowest = 0;
    for (var step = 1; step <= 30; step++) {
      position.jumpTo(step * 40);
      clock
        ..reset()
        ..start();
      await tester.pump();
      if (clock.elapsedMilliseconds > slowest) {
        slowest = clock.elapsedMilliseconds;
      }
    }
    // ignore: avoid_print
    print('UI-PAUSE tutorial open=${open}ms scroll-slowest=${slowest}ms');
    expect(tester.takeException(), isNull);
  });
}

typedef _Pause = ({int longest, int total});

/// 跑 [work]，同时量界面线程最长一次停顿。
Future<_Pause> _watch(Future<void> Function() work) async {
  final clock = Stopwatch()..start();
  var last = 0;
  var longest = 0;
  void mark() {
    final now = clock.elapsedMicroseconds;
    if (now - last > longest) longest = now - last;
    last = now;
  }

  final ticker = Timer.periodic(const Duration(milliseconds: 1), (_) => mark());
  try {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    last = clock.elapsedMicroseconds;
    longest = 0;
    final begin = last;
    await work();
    mark();
    return (longest: longest, total: last - begin);
  } finally {
    ticker.cancel();
  }
}

void _report(String name, _Pause pause) {
  String ms(int micros) => (micros / 1000).toStringAsFixed(1);
  // ignore: avoid_print
  print(
    'UI-PAUSE $name longest=${ms(pause.longest)}ms total=${ms(pause.total)}ms',
  );
}

void _writeFiles(Directory directory, int count, String extension) {
  directory.createSync(recursive: true);
  for (var i = 0; i < count; i++) {
    File(p.join(directory.path, 'f$i$extension')).createSync();
  }
}

/// 40 个会话，每个约 40KB：头尾两段都能读满。
void _writeSessions(Directory directory) {
  directory.createSync(recursive: true);
  final text = 'word ' * 200;
  for (var session = 0; session < 40; session++) {
    final sink = StringBuffer()
      ..writeln(
        jsonEncode({'type': 'session', 'id': 's$session', 'cwd': '/w/demo'}),
      );
    for (var line = 0; line < 40; line++) {
      final role = line.isEven ? 'user' : 'assistant';
      sink.writeln(
        jsonEncode({
          'type': role,
          'cwd': '/w/demo',
          'timestamp': '2026-12-31T00:00:00Z',
          'message': {
            'role': role,
            'content': [
              {'type': 'text', 'text': text},
            ],
          },
        }),
      );
    }
    File(
      p.join(directory.path, 'session-$session.jsonl'),
    ).writeAsStringSync('$sink');
  }
}

/// 2180 章、2415 课，跟线上教程一样大。
ContentCatalog _hugeCatalog() {
  Map<String, Object> meta(String id) => {
    'id': id,
    'language': 'java',
    'type': 'java',
    'locale': 'en',
    'level': 'beginner',
    'title': id,
    'summary': 'Learn output',
    'concepts': ['output'],
    'source': 'test-fixture',
    'license': 'CC BY 4.0',
    'updatedAt': '2026-10-15',
  };
  var lesson = 0;
  return ContentCatalog.fromJson(
    tutorialsSource: jsonEncode({
      'schemaVersion': 1,
      'entries': [
        for (var chapter = 0; chapter < 2180; chapter++)
          {
            ...meta('java-chapter-$chapter'),
            'title': 'Chapter $chapter',
            'lessons': [
              for (var extra = 0; extra < (chapter < 235 ? 2 : 1); extra++)
                {
                  'id': 'java-lesson-$lesson',
                  'title': 'Lesson ${lesson++}',
                  'summary': 'Summary',
                  'concepts': ['output'],
                  'explain': 'Explanation',
                  'code': 'print(1);',
                  'output': '1',
                  'objective': 'Print a value',
                },
            ],
          },
      ],
    }),
    examplesSource: jsonEncode({
      'schemaVersion': 1,
      'entries': [
        {
          ...meta('java-example-0'),
          'code': 'print(1);',
          'expectedOutput': '1',
          'templateType': 'java',
        },
      ],
    }),
  );
}
