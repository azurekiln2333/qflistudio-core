// 右栏 SideStack 展开/收起平滑动画（1280+ 常驻档）。
//
// 收起：槽位保持挂载到动画播完，期间主区右缩进随宽度同步减小；播完槽位
// 卸载、缩进归 0。展开：标题栏按钮叫回，动画期间槽位已挂载。槽位
// Positioned 的 width 始终等于右栏拖宽，动画只作用在槽位内部。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('side_stack_anim_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    await AppPaths.storageDirectory();
  });
  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    if (root.existsSync()) await root.delete(recursive: true);
  });
  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'java',
      appTitle: 'Side stack animation test',
      templates: [ProjectTemplate.java],
      isOffline: true,
    );
  });
  tearDown(() => StudioProfile.current = previousProfile);

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthStore();
    final settings = SettingsStore(
      storageFile: File(p.join(root.path, 'settings_anim.json')),
    );
    final store = ProjectStore(
      storageFile: File(p.join(root.path, 'projects_anim.json')),
    );
    final editors = _Editors();
    await tester.runAsync(() async {
      await settings.load();
      await store.load();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      editors.dispose();
      auth.dispose();
      settings.dispose();
      store.dispose();
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: LargeScreenWorkbench(
          editors: editors,
          store: store,
          auth: auth,
          settings: settings,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  double centerRightInset(WidgetTester tester) => tester
      .widget<Positioned>(find.byKey(const ValueKey('workbench-center')))
      .right!;

  double slotWidth(WidgetTester tester) => tester
      .widget<Positioned>(
        find.byKey(const ValueKey('workbench-side-stack-slot')),
      )
      .width!;

  testWidgets('收起动画播完才卸载槽位，展开动画期间槽位已挂载', (tester) async {
    await mount(tester);
    // 初始：1280+ 常驻展开，槽位宽即右栏默认宽，主区右缩进等于右栏宽。
    expect(find.byKey(SideStack.stackKey), findsOneWidget);
    expect(slotWidth(tester), 292);
    expect(centerRightInset(tester), 292);

    // 点收起按钮，动画进行中：槽位仍在，主区缩进介于 0 与满宽之间。
    await tester.tap(
      find.descendant(
        of: find.byKey(SideStack.stackKey),
        matching: find.byType(SymbolIcon),
      ),
    );
    // Ticker 首帧只记开始时间（elapsed=0），要再推进一帧 rawT 才离开 1。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(SideStack.stackKey), findsOneWidget);
    expect(slotWidth(tester), 292);
    final midInset = centerRightInset(tester);
    expect(midInset, greaterThan(0));
    expect(midInset, lessThan(292));

    // 播完 200ms 收起动画：槽位卸载、缩进归 0，不抛溢出。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(SideStack.stackKey), findsNothing);
    expect(
      find.byKey(const ValueKey('workbench-side-stack-slot')),
      findsNothing,
    );
    expect(centerRightInset(tester), 0);
    expect(tester.takeException(), isNull);

    // 标题栏按钮叫回：展开动画期间槽位已挂载，宽度仍是右栏拖宽。
    await tester.tap(find.byKey(SideStackOverlay.buttonKey));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byKey(SideStack.stackKey), findsOneWidget);
    expect(slotWidth(tester), 292);

    // 播完展开动画：回到常驻展开态。
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(SideStack.stackKey), findsOneWidget);
    expect(centerRightInset(tester), 292);
    expect(tester.takeException(), isNull);
  });
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

/// Avoids starting real runtimes: these tests only exercise the shell chrome.
class _Editors extends RetainedEditorController {
  @override
  bool get isVisible => false;
  @override
  String? get activeSessionKey => null;
}
