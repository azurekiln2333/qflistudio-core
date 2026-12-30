import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/services/project_scanner.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/scan_projects_dialog.dart';

void main() {
  group('ProjectScanner', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('qfli_scanner_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    test('discovers projects, skips ignored dirs and stops at root', () async {
      final flutterDir = Directory(p.join(tempRoot.path, 'app_flutter'))
        ..createSync();
      File(p.join(flutterDir.path, 'pubspec.yaml')).writeAsStringSync('name:');
      // Nested package inside a project should not be reported separately.
      final nested = Directory(p.join(flutterDir.path, 'packages', 'sub'))
        ..createSync(recursive: true);
      File(p.join(nested.path, 'pubspec.yaml')).writeAsStringSync('name: sub');

      final nodeDir = Directory(p.join(tempRoot.path, 'group', 'web_ts'))
        ..createSync(recursive: true);
      File(p.join(nodeDir.path, 'package.json')).writeAsStringSync('{}');
      File(p.join(nodeDir.path, 'tsconfig.json')).writeAsStringSync('{}');

      final gitOnlyDir = Directory(p.join(tempRoot.path, 'py_tool'))
        ..createSync();
      Directory(p.join(gitOnlyDir.path, '.git')).createSync();
      File(p.join(gitOnlyDir.path, 'main.py')).writeAsStringSync('print(1)');

      // Ignored directory must be skipped.
      final ignored = Directory(p.join(tempRoot.path, 'node_modules', 'pkg'))
        ..createSync(recursive: true);
      File(p.join(ignored.path, 'package.json')).writeAsStringSync('{}');

      final result = await ProjectScanner.scan(
        tempRoot.path,
        existingPaths: [flutterDir.path],
      );

      expect(result.projects.map((e) => e.name).toList(), [
        'py_tool',
        'web_ts',
        'app_flutter',
      ]);

      final byName = {for (final item in result.projects) item.name: item};
      expect(byName['app_flutter']!.alreadyAdded, isTrue);
      expect(byName['app_flutter']!.language, 'Dart');
      expect(byName['web_ts']!.alreadyAdded, isFalse);
      expect(byName['web_ts']!.language, 'TypeScript');
      expect(byName['py_tool']!.alreadyAdded, isFalse);
      expect(byName['py_tool']!.language, 'Python');
      expect(byName['py_tool']!.marker, 'Git');
    });

    test('skips Git worktree checkouts by default', () async {
      final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
        ..createSync();
      Directory(p.join(mainRepo.path, '.git')).createSync();
      File(p.join(mainRepo.path, 'go.mod')).writeAsStringSync('module main');

      final worktree = Directory(p.join(tempRoot.path, 'repo-hotfix'))
        ..createSync();
      // A linked worktree has a `.git` file pointing at the main repository,
      // not a `.git` directory.
      File(
        p.join(worktree.path, '.git'),
      ).writeAsStringSync('gitdir: ${p.join(mainRepo.path, '.git')}');
      File(p.join(worktree.path, 'go.mod')).writeAsStringSync('module hotfix');

      final skipped = await ProjectScanner.scan(tempRoot.path);
      expect(skipped.projects.map((e) => e.name), ['main_repo']);

      // Turning the switch off keeps the old behavior: the worktree is an
      // importable Git project again.
      final included = await ProjectScanner.scan(
        tempRoot.path,
        skipGitWorktrees: false,
      );
      expect(
        included.projects.map((e) => e.name),
        containsAll(['main_repo', 'repo-hotfix']),
      );
    });

    test('ignores Temp dirs case-insensitively by default', () async {
      final tempDir = Directory(p.join(tempRoot.path, 'Temp', 'wt_go'))
        ..createSync(recursive: true);
      File(p.join(tempDir.path, 'go.mod')).writeAsStringSync('module wt');
      final tempDirUpper = Directory(p.join(tempRoot.path, 'TEMP', 'wt_py'))
        ..createSync(recursive: true);
      File(p.join(tempDirUpper.path, 'pyproject.toml')).writeAsStringSync('');

      final visible = Directory(p.join(tempRoot.path, 'real_go'))..createSync();
      File(p.join(visible.path, 'go.mod')).writeAsStringSync('module real');

      final result = await ProjectScanner.scan(tempRoot.path);
      expect(result.projects.map((e) => e.name), ['real_go']);
    });

    test('custom ignored dir names replace the defaults', () async {
      final keepTemp = Directory(p.join(tempRoot.path, 'Temp', 'wt_go'))
        ..createSync(recursive: true);
      File(p.join(keepTemp.path, 'go.mod')).writeAsStringSync('module wt');

      final skipped = Directory(p.join(tempRoot.path, 'scratch', 'tool'))
        ..createSync(recursive: true);
      File(p.join(skipped.path, 'package.json')).writeAsStringSync('{}');

      // A custom set replaces the defaults entirely: Temp is no longer
      // ignored, the custom entry is.
      final result = await ProjectScanner.scan(
        tempRoot.path,
        ignoredDirNames: {'scratch'},
      );
      expect(result.projects.map((e) => e.name), ['wt_go']);
    });

    test('default ignored dir names include Temp', () {
      expect(ProjectScanner.defaultIgnoredDirNames, contains('temp'));
      expect(ProjectScanner.defaultIgnoredDirNames, contains('node_modules'));
    });

    test('respects maxDepth limit', () async {
      final deep = Directory(p.join(tempRoot.path, 'a', 'b', 'c', 'rust_app'))
        ..createSync(recursive: true);
      File(p.join(deep.path, 'Cargo.toml')).writeAsStringSync('[package]');

      final shallow = await ProjectScanner.scan(tempRoot.path, maxDepth: 2);
      expect(shallow.projects, isEmpty);

      final deeper = await ProjectScanner.scan(tempRoot.path, maxDepth: 4);
      expect(deeper.projects.map((e) => e.name), ['rust_app']);
      expect(deeper.projects.single.language, 'Rust');
    });
  });

  group('showScanProjectsDialog', () {
    late Directory tempRoot;
    late Directory storageDir;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('qfli_scan_dlg_');
      storageDir = await Directory.systemTemp.createTemp('qfli_scan_store_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
      if (storageDir.existsSync()) storageDir.deleteSync(recursive: true);
    });

    testWidgets('scans directory and imports selected projects into store', (
      tester,
    ) async {
      final projA = Directory(p.join(tempRoot.path, 'alpha_go'))..createSync();
      File(p.join(projA.path, 'go.mod')).writeAsStringSync('module alpha');
      final projB = Directory(p.join(tempRoot.path, 'beta_py'))..createSync();
      File(p.join(projB.path, 'pyproject.toml')).writeAsStringSync('');

      final store = ProjectStore(
        storageFile: File(p.join(storageDir.path, 'projects.json')),
      );
      await tester.runAsync(() async {
        await store.load();
        await store.addExisting(projA.path);
      });

      int? imported;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  imported = await showScanProjectsDialog(
                    context,
                    store,
                    pickDirectory: () async => tempRoot.path,
                  );
                },
                child: const Text('打开扫描'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开扫描'));
      await tester.pumpAndSettle();

      // Options: the worktree switch is on by default and the ignore-dir field
      // is prefilled with the default set (Temp included).
      final skipSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('scan-projects-skip-worktrees')),
      );
      expect(skipSwitch.value, isTrue);
      final ignoredField = tester.widget<TextField>(
        find.byKey(const ValueKey('scan-projects-ignored-dirs')),
      );
      expect(ignoredField.controller!.text, contains('temp'));

      await tester.tap(find.byKey(const ValueKey('scan-projects-pick-button')));
      for (var i = 0; i < 40 && find.text('beta_py').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('alpha_go'), findsWidgets);
      expect(find.text('beta_py'), findsWidgets);
      expect(find.text('已添加'), findsOneWidget);
      expect(find.text('导入已选 (1)'), findsOneWidget);

      final importBtn = find.byKey(
        const ValueKey('scan-projects-import-button'),
      );
      await tester.tap(importBtn);
      // 新版弹窗导入完成后停在进度/日志页，点「完成」才返回导入数。
      final doneKey = const ValueKey('scan-projects-progress-done');
      for (var i = 0; i < 40 && find.byKey(doneKey).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.byKey(doneKey), findsOneWidget);
      await tester.tap(find.byKey(doneKey));
      for (var i = 0; i < 40 && imported == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(imported, 1);
      expect(
        store.projects.map((item) => item.name),
        containsAll(['alpha_go', 'beta_py']),
      );
    });

    testWidgets('dialog skips Git worktrees and Temp dirs in the listing', (
      tester,
    ) async {
      final mainRepo = Directory(p.join(tempRoot.path, 'main_go'))
        ..createSync();
      Directory(p.join(mainRepo.path, '.git')).createSync();
      File(p.join(mainRepo.path, 'go.mod')).writeAsStringSync('module main');

      final worktree = Directory(p.join(tempRoot.path, 'main_go-hotfix'))
        ..createSync();
      File(
        p.join(worktree.path, '.git'),
      ).writeAsStringSync('gitdir: ${p.join(mainRepo.path, '.git')}');
      File(p.join(worktree.path, 'go.mod')).writeAsStringSync('module hotfix');

      final tempProject = Directory(p.join(tempRoot.path, 'Temp', 'wt_go'))
        ..createSync(recursive: true);
      File(p.join(tempProject.path, 'go.mod')).writeAsStringSync('module wt');

      final store = ProjectStore(
        storageFile: File(p.join(storageDir.path, 'projects.json')),
      );
      await tester.runAsync(() => store.load());

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showScanProjectsDialog(
                  context,
                  store,
                  pickDirectory: () async => tempRoot.path,
                ),
                child: const Text('打开扫描'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开扫描'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('scan-projects-pick-button')));
      for (var i = 0; i < 40 && find.text('main_go').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      // Only the real repository is offered: the worktree and the Temp
      // checkout never make it into the import list.
      expect(find.text('main_go'), findsWidgets);
      expect(find.text('main_go-hotfix'), findsNothing);
      expect(find.text('wt_go'), findsNothing);
    });
  });
}
