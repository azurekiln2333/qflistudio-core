@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/project_import_controller.dart';
import 'package:qfli_studio_core/services/project_scanner.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/widgets/scan_projects_dialog.dart';

void main() {
  late Directory temp;
  late ProjectStore store;
  late ProjectImportController controller;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('scan-dialog-');
    store = ProjectStore(storageFile: File('${temp.path}/projects.json'));
    controller = ProjectImportController();
  });

  tearDown(() {
    controller.dispose();
    store.dispose();
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  Directory makeScannable(String name) {
    final dir = Directory('${temp.path}/$name')..createSync();
    File('${dir.path}/pubspec.yaml').writeAsStringSync('name: $name\n');
    return dir;
  }

  /// 挂一个主页：一个按钮负责打开弹窗，返回按钮的 BuildContext。
  Future<BuildContext> pumpHome(WidgetTester tester) async {
    late BuildContext buttonContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              buttonContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    return buttonContext;
  }

  /// 等批量导入完成。startBatch 的完成回调是 FakeAsync 区的微任务，
  /// 只在离开 runAsync 时推进：必须 runAsync 与 pump 交替，光等真实
  /// 时间 isRunning 永远不变。
  Future<void> waitForImport(WidgetTester tester) async {
    final watch = Stopwatch()..start();
    while ((controller.isRunning || !controller.isCompleted) &&
        watch.elapsed < const Duration(seconds: 15)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
  }

  testWidgets('扫描 → 导入：弹窗进进度态，完成后「完成」返回数量', (tester) async {
    makeScannable('proj_a');
    makeScannable('proj_b');

    int? result;
    await tester.runAsync(() async {
      final homeContext = await pumpHome(tester);
      unawaited(
        showScanProjectsDialog(
          homeContext,
          store,
          importController: controller,
          initialPath: temp.path,
        ).then((value) => result = value),
      );
      await tester.pump();
      // 等首帧自动扫描跑完（真实目录 IO）。
      final watch = Stopwatch()..start();
      while (find.text('proj_a').evaluate().isEmpty &&
          watch.elapsed < const Duration(seconds: 10)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
      }
    });
    await tester.pump();

    // 扫描结果两项都在（名称与相对路径两行都会显示项目名），默认全选。
    expect(find.text('proj_a'), findsWidgets);
    expect(find.text('proj_b'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('scan-projects-import-button')));
    await tester.pump();

    // 进入「导入进度与日志」态：进度条、日志块、隐藏到后台。
    expect(
      find.byKey(const ValueKey('scan-projects-import-progress')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('scan-projects-import-logs')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('scan-projects-hide-background')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('scan-projects-import-button')),
      findsNothing,
    );

    // 后台跑完：按钮换成「完成」，摘要给出统计。
    await waitForImport(tester);
    await tester.pump();
    expect(
      controller.summaryLine,
      '已完成：成功 2 · 跳过 0 · 失败 0',
      reason: '导入日志：${controller.logs.join(' | ')}',
    );
    expect(
      find.text('已完成：成功 2 · 跳过 0 · 失败 0'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('scan-projects-progress-done')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('scan-projects-progress-done')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('scan-projects-dialog')), findsNothing);
    expect(store.projects.length, 2);
    expect(result, 2);
  });

  testWidgets('进度态「隐藏到后台」：弹窗收起，导入继续，卡片可再展开', (tester) async {
    makeScannable('proj_a');
    controller.startBatch(store, [
      ScannedProject(
        path: '${temp.path}/proj_a',
        name: 'proj_a',
        language: 'Dart',
        marker: 'Flutter / Dart',
        alreadyAdded: false,
      ),
    ]);
    // 右栏卡片点击时再展开：绑好回调，和扫描弹窗启动时一致。
    late BuildContext home;
    await tester.runAsync(() async {
      home = await pumpHome(tester);
      controller.onReopenDialog = () {
        unawaited(showProjectImportProgress(home, controller: controller));
      };
      controller.onReopenDialog!();
      await tester.pump();
    });
    await tester.pump();

    expect(
      find.byKey(const ValueKey('scan-projects-import-logs')),
      findsOneWidget,
    );

    if (controller.isRunning) {
      await tester.tap(
        find.byKey(const ValueKey('scan-projects-hide-background')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('scan-projects-dialog')), findsNothing);
      // 后台任务仍在跑，完成后卡片仍在。
      expect(controller.hasCard, isTrue);
      await waitForImport(tester);
      expect(controller.isCompleted, isTrue);
      expect(controller.hasCard, isTrue);
    } else {
      // 小批次可能已跑完：直接验证完成态可关闭。
      await tester.tap(
        find.byKey(const ValueKey('scan-projects-progress-done')),
      );
      await tester.pumpAndSettle();
      expect(controller.isCompleted, isTrue);
    }
    expect(store.projects.length, 1);
  });
}
