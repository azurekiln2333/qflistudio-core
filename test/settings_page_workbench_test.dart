import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/shortcut_label.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('workbench-settings-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    await AppPaths.storageDirectory();
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    await root.delete(recursive: true);
  });

  testWidgets('phone settings keep existing controls without workbench items', (
    tester,
  ) async {
    final settings = SettingsStore();
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(settings: settings, showAi: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('外观与体验'), findsOneWidget);
    expect(find.text('界面缩放'), findsNothing);
    expect(
      find.byKey(const ValueKey('settings-large-screen-symbols')),
      findsNothing,
    );
    expect(find.text('快捷键'), findsNothing);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-large-screen-symbols')),
      findsNothing,
    );
    expect(find.text('快捷键'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    settings.dispose();
  });

  testWidgets('workbench zoom buttons, bounds, reset and tooltips', (
    tester,
  ) async {
    final settings = SettingsStore();
    final shell = LargeScreenController();
    await tester.pumpWidget(_app(settings, shell));
    await tester.pumpAndSettle();
    final zoomIn = find.byKey(const ValueKey('settings-ui-zoom-in'));
    final zoomOut = find.byKey(const ValueKey('settings-ui-zoom-out'));
    final reset = find.byKey(const ValueKey('settings-ui-zoom-reset'));
    expect(find.text('100%'), findsOneWidget);
    expect(tester.widget<TextButton>(reset).onPressed, isNull);
    expect(
      tester.widget<IconButton>(zoomIn).tooltip,
      '放大界面 (${shortcutLabel('Ctrl+= / Ctrl++')})',
    );
    expect(
      tester.widget<IconButton>(zoomOut).tooltip,
      '缩小界面 (${shortcutLabel('Ctrl+-')})',
    );
    for (var i = 0; i < 3; i++) {
      await tester.tap(zoomIn);
      await tester.pump();
    }
    expect(settings.uiScale, 1.3);
    expect(find.text('130%'), findsOneWidget);
    await tester.tap(zoomOut);
    await tester.pump();
    expect(settings.uiScale, 1.2);
    await tester.tap(reset);
    await tester.pump();
    expect(settings.uiScale, 1);
    await settings.setUiScale(2);
    await tester.pump();
    expect(tester.widget<IconButton>(zoomIn).onPressed, isNull);
    await settings.setUiScale(0.5);
    await tester.pump();
    expect(tester.widget<IconButton>(zoomOut).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
    shell.dispose();
    settings.dispose();
  });

  testWidgets('symbols default off and update through the real switch', (
    tester,
  ) async {
    final settings = SettingsStore();
    final shell = LargeScreenController();
    await tester.pumpWidget(_app(settings, shell));
    await tester.pumpAndSettle();
    // The redesigned category rail switches sections in place; tap the
    // 编辑器 category rather than scrolling the full settings list.
    await tester.tap(find.byKey(const ValueKey('settings-category-1')));
    await tester.pumpAndSettle();
    final toggle = find.byKey(const ValueKey('settings-large-screen-symbols'));
    await tester.ensureVisible(toggle);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pump();
    expect(settings.largeScreenSymbolBar, isTrue);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pump();
    expect(settings.largeScreenSymbolBar, isFalse);
    await tester.pump();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.pumpWidget(const SizedBox());
    shell.dispose();
    settings.dispose();
  });

  testWidgets('read-only shortcut reference covers every PRD binding', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 3400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final settings = SettingsStore();
    final shell = LargeScreenController();
    await tester.pumpWidget(_app(settings, shell));
    await tester.pumpAndSettle();
    // The redesigned category rail switches sections in place; select the
    // 快捷键 category rather than scrolling the rail.
    await tester.tap(find.byKey(const ValueKey('settings-category-2')));
    await tester.pumpAndSettle();
    final expected = [
      'Ctrl+= / Ctrl++ / Ctrl+NumpadAdd',
      'Ctrl+- / Ctrl+NumpadSubtract',
      'Ctrl+0 / Ctrl+Numpad0',
      'Ctrl+B',
      'Ctrl+Shift+E',
      'Ctrl+Shift+A',
      'Ctrl+,',
      'Ctrl+`',
      'Ctrl+J',
      'Ctrl+L',
      'Ctrl+W',
      'Ctrl+Tab / Ctrl+Shift+Tab',
      'Ctrl+N',
      'F5',
      'Ctrl+S',
      'Ctrl+F',
      'Ctrl+G',
      'Ctrl+I',
    ];
    for (final key in expected) {
      final text = find.textContaining('${shortcutLabel(key)} ·');
      await tester.ensureVisible(text);
      final tile = tester.widget<ListTile>(
        find.ancestor(of: text, matching: find.byType(ListTile)),
      );
      expect(tile.onTap, isNull, reason: '$key must be read-only');
    }
    expect(find.text('终端获得焦点时，关闭标签、底部面板和 Agent 栏的快捷键交给终端。'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    shell.dispose();
    settings.dispose();
  });

  testWidgets('desktop shows the storage and directory card', (tester) async {
    tester.view.physicalSize = const Size(1100, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppPaths.debugResetStorageCaches();
    addTearDown(AppPaths.debugResetStorageCaches);
    final settings = SettingsStore();
    final shell = LargeScreenController();
    await tester.pumpWidget(_app(settings, shell));
    await tester.pumpAndSettle();

    // The redesigned rail switches sections in place; open 存储与目录.
    await tester.tap(find.byKey(const ValueKey('settings-category-7')));
    await tester.pumpAndSettle();

    expect(find.text('存储与目录'), findsWidgets);
    expect(
      find.byKey(const ValueKey('settings-data-directory')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('settings-recycle-bin-directory')),
      findsOneWidget,
    );
    expect(find.text('数据目录'), findsOneWidget);
    expect(find.text('回收站目录'), findsOneWidget);
    // Both entries offer a change action; default state has no reset button.
    expect(find.text('更改目录'), findsNWidgets(2));
    expect(find.text('恢复默认'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    shell.dispose();
    settings.dispose();
  });

  testWidgets(
    'Windows desktop storage card shows Documents\\QFLI Studio default directory',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final docs = Directory(p.join(root.path, 'Documents'))
        ..createSync(recursive: true);
      final appData = Directory(p.join(root.path, 'AppData'))
        ..createSync(recursive: true);
      final previousTestPaths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _SplitSettingsPaths(
        support: appData.path,
        documents: docs.path,
      );
      AppPaths.debugIsWindowsOverride = true;
      AppPaths.debugResetStorageCaches();
      addTearDown(() {
        AppPaths.debugIsWindowsOverride = null;
        AppPaths.debugResetStorageCaches();
        PathProviderPlatform.instance = previousTestPaths;
      });

      final settings = SettingsStore();
      final shell = LargeScreenController();
      final expectedDir = p.normalize(
        p.absolute(
          p.join(docs.path, AppPaths.windowsDocumentsSubdirectoryName),
        ),
      );

      await tester.pumpWidget(_app(settings, shell));
      await tester.tap(find.byKey(const ValueKey('settings-category-7')));
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
        if (find.text(expectedDir).evaluate().isNotEmpty) break;
      }

      final dataTile = tester.widget<ListTile>(
        find.byKey(const ValueKey('settings-data-directory')),
      );
      expect((dataTile.subtitle as Text).data, expectedDir);
      final recycleTile = tester.widget<ListTile>(
        find.byKey(const ValueKey('settings-recycle-bin-directory')),
      );
      expect(
        (recycleTile.subtitle as Text).data,
        p.join(expectedDir, 'recyclebin'),
      );
      expect(find.text('恢复默认'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      shell.dispose();
      settings.dispose();
    },
  );
}

Widget _app(SettingsStore settings, LargeScreenController shell) => MaterialApp(
  home: LargeScreenScope(
    controller: shell,
    child: SettingsPage(settings: settings, showAi: false),
  ),
);

class _Paths extends PathProviderPlatform {
  _Paths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}

class _SplitSettingsPaths extends PathProviderPlatform {
  _SplitSettingsPaths({required this.support, required this.documents});

  final String support;
  final String documents;

  @override
  Future<String?> getApplicationSupportPath() async => support;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;
}
