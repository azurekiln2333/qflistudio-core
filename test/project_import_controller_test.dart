@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/project_import_controller.dart';
import 'package:qfli_studio_core/services/project_scanner.dart';
import 'package:qfli_studio_core/store/project_store.dart';

void main() {
  late Directory temp;
  late ProjectStore store;
  late ProjectImportController controller;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('import-controller-');
    store = ProjectStore(storageFile: File('${temp.path}/projects.json'));
    controller = ProjectImportController();
  });

  tearDown(() {
    controller.dispose();
    store.dispose();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  ScannedProject scanned(String name, {String language = 'Dart'}) =>
      ScannedProject(
        path: '${temp.path}/$name',
        name: name,
        language: language,
        marker: 'Flutter / Dart',
        alreadyAdded: false,
      );

  Directory makeProject(String name) =>
      Directory('${temp.path}/$name')..createSync();

  Future<void> pump() async {
    // 等 addExistingBatch 的 isolate 与回调跑完。
    final watch = Stopwatch()..start();
    while (controller.isRunning && watch.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('后台导入：进度、日志、摘要、卡片生命周期', () async {
    makeProject('alpha');
    makeProject('beta');
    final events = <String>[];
    controller.addListener(() => events.add('n'));

    expect(controller.hasCard, isFalse);
    controller.startBatch(store, [scanned('alpha'), scanned('beta')]);
    expect(controller.isRunning, isTrue);
    expect(controller.hasCard, isTrue);
    expect(controller.total, 2);
    expect(controller.summaryLine, contains('正在导入'));

    await pump();

    expect(controller.isCompleted, isTrue);
    expect(controller.isRunning, isFalse);
    expect(controller.progress, 1.0);
    expect(controller.imported, 2);
    expect(controller.skipped, 0);
    expect(controller.failed, 0);
    expect(store.projects.length, 2);
    expect(
      controller.summaryLine,
      '已完成：成功 2 · 跳过 0 · 失败 0',
    );
    // 日志带时间戳与逐项落点，收尾一行是统计与用时。
    expect(controller.logs.first, startsWith('['));
    expect(
      controller.logs.any((line) => line.contains('✓ alpha（Dart）')),
      isTrue,
    );
    expect(controller.logs.last, contains('完成：成功 2 · 跳过 0 · 失败 0'));
    expect(events, isNotEmpty);

    // 完成后才能 dismiss；dismiss 后卡片消失。
    controller.dismissCard();
    expect(controller.hasCard, isFalse);
  });

  test('逐项落点：成功、跳过已存在、失败原因都进日志', () async {
    makeProject('dup');
    await store.addExisting('${temp.path}/dup');
    makeProject('ok');

    controller.startBatch(store, [
      scanned('ok'),
      scanned('dup'),
      scanned('ghost'),
    ]);
    await pump();

    expect(controller.imported, 1);
    expect(controller.skipped, 1);
    expect(controller.failed, 1);
    expect(
      controller.logs.any((line) => line.contains('· 跳过已存在：dup')),
      isTrue,
    );
    expect(controller.logs.any((line) => line.contains('✗ ghost')), isTrue);
    expect(controller.summaryLine, '已完成：成功 1 · 跳过 1 · 失败 1');
  });

  test('正在跑时忽略第二次启动', () async {
    makeProject('one');
    controller.startBatch(store, [scanned('one')]);
    expect(controller.total, 1);
    controller.startBatch(store, [scanned('two'), scanned('three')]);
    expect(controller.total, 1);
    await pump();
    expect(controller.imported, 1);
  });
}
