/// 读盘的活不在界面线程上做，结果和以前一样。
///
/// [IOOverrides] 只对当前 isolate 生效：记到的路径就是界面线程自己开的。
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/local/claude_code_log_reader.dart';
import 'package:qfli_studio_core/harness/local/codex_log_reader.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_tools.dart';

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('ui-thread-io-'));
  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  void write(String path, [String content = '']) {
    File(p.joinAll([root.path, ...path.split('/')]))
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);
  }

  group('adding an existing folder', () {
    late ProjectStore store;

    setUp(() async {
      store = ProjectStore(
        storageFile: File(p.join(root.path, 'projects.json')),
      );
      await store.load();
    });
    tearDown(() => store.dispose());

    test('reads the folder in the background', () async {
      write('demo/src/main.py');
      write('demo/src/util.py');
      write('demo/tool.js');
      final folder = p.join(root.path, 'demo');
      final seen = _Recorder();

      final project = await IOOverrides.runWithIOOverrides(
        () => store.registerDiscoveredProject(folder),
        seen,
      );

      expect(project!.name, 'demo');
      expect(project.language, 'Python');
      expect(seen.files.where((path) => p.isWithin(folder, path)), isEmpty);
    });

    test('keeps the name and language from the project file', () async {
      write('demo/main.py');
      write(
        'demo/.qfli/project.json',
        jsonEncode({'version': 1, 'name': '我的项目', 'language': 'Go'}),
      );

      final result = await store.addExisting(p.join(root.path, 'demo'));

      expect(result.error, isNull);
      expect(result.project!.name, '我的项目');
      expect(result.project!.language, 'Go');
    });

    test('adds a folder once when it is asked for twice at once', () async {
      write('demo/main.py');
      final folder = p.join(root.path, 'demo');

      final found = await Future.wait([
        store.registerDiscoveredProject(folder),
        store.registerDiscoveredProject(folder),
      ]);

      expect(store.projects, hasLength(1));
      expect(found.first!.id, found.last!.id);
    });
  });

  group('project snapshot before a message', () {
    test('lists the same files without entering build folders', () async {
      write('main.py', 'print(1)');
      write('src/util.py', 'ab');
      write('src/.env', 'abc');
      write('.hidden/skip.txt', 'x');
      write('.env', 'x');
      write('node_modules/pkg/index.js', 'x');
      write('packages/app/build/out.js', 'x');
      write('packages/app/lib/a.dart', 'abcd');
      final seen = _Recorder();

      final sizes = await IOOverrides.runWithIOOverrides(
        () => VibeProjectSnapshot.sizes(root.path),
        seen,
      );

      expect(sizes, {
        'main.py': 8,
        'src/util.py': 2,
        'src/.env': 3,
        'packages/app/lib/a.dart': 4,
      });
      // 界面线程只看一眼项目还在不在。
      expect(seen.directories, [root.path]);
    });

    test('is empty when the folder is gone', () async {
      expect(
        await VibeProjectSnapshot.sizes(p.join(root.path, 'missing')),
        isEmpty,
      );
    });
  });

  test('session lists are read and parsed in the background', () async {
    String line(String role, String text) => jsonEncode({
      'type': role,
      'cwd': '/work/demo',
      'message': {'role': role, 'content': text},
    });
    for (final agent in ['claude', 'codex', 'pi']) {
      write(
        '$agent/project/one.jsonl',
        '${line('user', 'hello')}\n${line('assistant', 'done')}\n',
      );
    }
    final seen = _Recorder();

    final lists = await IOOverrides.runWithIOOverrides(
      () => Future.wait([
        ClaudeCodeLogReader(
          providerId: 'claude',
          rootPath: p.join(root.path, 'claude'),
        ).listSessions(),
        CodexLogReader(
          providerId: 'codex',
          rootPath: p.join(root.path, 'codex'),
        ).listSessions(),
        PiLogReader(
          providerId: 'pi',
          rootPath: p.join(root.path, 'pi'),
        ).listSessions(),
      ]),
      seen,
    );

    for (final sessions in lists) {
      expect(sessions.single.workingDirectory, '/work/demo');
      expect(sessions.single.filePath, endsWith('one.jsonl'));
    }
    expect(seen.files, isEmpty);
  });
}

/// 记下当前 isolate 开过的文件和目录。
final class _Recorder extends IOOverrides {
  final files = <String>[];
  final directories = <String>[];

  @override
  File createFile(String path) {
    files.add(path);
    return super.createFile(path);
  }

  @override
  Directory createDirectory(String path) {
    directories.add(path);
    return super.createDirectory(path);
  }
}
