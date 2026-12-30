@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/store/project_store.dart';

void main() {
  late Directory temp;
  late ProjectStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('batch-import-');
    store = ProjectStore(storageFile: File('${temp.path}/projects.json'));
  });

  tearDown(() {
    store.dispose();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Directory makeProject(String name, {String? configName, String? fileExt}) {
    final dir = Directory('${temp.path}/$name')..createSync();
    if (configName != null) {
      Directory('${dir.path}/.qfli').createSync();
      File('${dir.path}/.qfli/project.json').writeAsStringSync(
        jsonEncode({'version': 1, 'name': configName, 'language': 'Python'}),
      );
    }
    if (fileExt != null) {
      File('${dir.path}/main.$fileExt').writeAsStringSync('-- marker');
    }
    return dir;
  }

  test('批量导入 N 个项目：一次登记、一次通知、注册表一次写全', () async {
    for (var i = 0; i < 5; i++) {
      makeProject('p$i', fileExt: 'dart');
    }
    var notified = 0;
    store.addListener(() => notified++);

    final result = await store.addExistingBatch([
      for (var i = 0; i < 5; i++)
        (path: '${temp.path}/p$i', name: null, language: null),
    ]);

    expect(result.imported, 5);
    expect(result.skipped, 0);
    expect(result.firstError, isNull);
    expect(store.projects.length, 5);
    expect(notified, 1, reason: '整个批次只 notifyListeners 一次');

    // 注册表已写盘且包含全部项目。
    final registry =
        jsonDecode(File('${temp.path}/projects.json').readAsStringSync())
            as Map<String, dynamic>;
    expect((registry['projects'] as List).length, 5);
  });

  test('已传语言直接复用，不重扫磁盘', () async {
    final dir = makeProject('pyproj', fileExt: 'py');
    final result = await store.addExistingBatch([
      (path: dir.path, name: null, language: 'Go'),
    ]);
    expect(result.imported, 1);
    expect(store.projects.single.language, 'Go');
  });

  test('未传语言时保留 .qfli 名称与语言，无 .qfli 按文件夹命名', () async {
    final withConfig = makeProject('cfg', configName: '配置文件里的名字');
    final plain = makeProject('plainfolder', fileExt: 'rs');
    final result = await store.addExistingBatch([
      (path: withConfig.path, name: '扫描给的名字', language: null),
      (path: plain.path, name: null, language: null),
    ]);
    expect(result.imported, 2);
    final byPath = {for (final p in store.projects) p.path: p};
    expect(byPath[withConfig.path]!.name, '配置文件里的名字');
    expect(byPath[withConfig.path]!.language, 'Python');
    expect(byPath[plain.path]!.name, 'plainfolder');
    expect(byPath[plain.path]!.language, 'Rust');
  });

  test('幂等去重：已存在的与批次内重复的跳过', () async {
    final existing = makeProject('dup');
    await store.addExisting(existing.path);
    expect(store.projects.length, 1);

    var notified = 0;
    store.addListener(() => notified++);
    final result = await store.addExistingBatch([
      (path: existing.path, name: null, language: null),
      (path: existing.path, name: null, language: null),
      (path: '${temp.path}/fresh', name: null, language: null),
    ]);
    Directory('${temp.path}/fresh').createSync();
    // fresh 目录在调用后才建：上面那次会报目录不存在，这里重新导一次。
    expect(result.imported, 0);
    expect(result.skipped, 2);
    expect(result.firstError, isNotNull);

    final retry = await store.addExistingBatch([
      (path: '${temp.path}/fresh', name: null, language: null),
    ]);
    expect(retry.imported, 1);
    expect(store.projects.length, 2);
  });

  test('onItem 逐项汇报落点：导入、跳过、失败', () async {
    makeProject('ok1');
    makeProject('ok2');
    final outcomes = <String>[];
    await store.addExistingBatch(
      [
        (path: '${temp.path}/ok1', name: null, language: null),
        (path: '${temp.path}/ok2', name: null, language: null),
        (path: '${temp.path}/ok1', name: null, language: null),
        (path: '${temp.path}/missing', name: null, language: null),
      ],
      onItem: (done, total, outcome) {
        expect(total, 4);
        outcomes.add(
          '$done:${outcome.name.isEmpty ? outcome.path : outcome.name}'
          ':${outcome.imported
              ? 'ok'
              : outcome.skipped
              ? 'skip'
              : 'err'}',
        );
      },
    );
    expect(outcomes, ['1:ok1:ok', '2:ok2:ok', '3:ok1:skip', contains('4:')]);
    expect(outcomes.last, endsWith(':err'));
  });

  test('空批次直接返回', () async {
    final result = await store.addExistingBatch(const []);
    expect(result.imported, 0);
    expect(result.skipped, 0);
    expect(result.firstError, isNull);
  });
}
