// 工作台壳层回归：右栏浮层与侧边栏切换不能让主区「点不动」。
//
// 两个冻结面的页面侧修复：
//  1) 右栏浮层（1100–1280，或 1280+ 收起后）开着时切左侧边栏，浮层必须随之
//     关闭：否则它的 Positioned.fill 遮罩留在新主区上吞掉每一次点击，左栏
//     还能点、主区像死了一样（t10/t14 根因二）。
//  2) 连续来回切几个页签后壳层仍然响应：_retain 保活的页面在后台不得让输入
//     路由卡死（教程/工具/设置/会话反复切）。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/side_project_cards.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/window_title_bar.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('side_stack_dismiss_');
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
      appTitle: 'Side stack dismiss test',
      templates: [ProjectTemplate.java],
      isOffline: true,
    );
  });
  tearDown(() => StudioProfile.current = previousProfile);

  Future<_Editors> mount(
    WidgetTester tester, {
    Size size = const Size(1200, 800),
    Project? activeProject,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final auth = AuthStore();
    final settings = SettingsStore(
      storageFile: File(p.join(root.path, 'settings_dismiss.json')),
    );
    final store = ProjectStore(
      storageFile: File(p.join(root.path, 'projects_dismiss.json')),
    );
    final editors = _Editors(activeProject: activeProject);
    await tester.runAsync(() async {
      await settings.load();
      await store.load();
    });
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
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
    return editors;
  }

  Future<void> sendToggleSidebarShortcut(WidgetTester tester) async {
    final modifier = Platform.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyUpEvent(modifier);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> openOverlay(WidgetTester tester) async {
    await tester.tap(find.byKey(SideStackOverlay.buttonKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('浮层开着切左侧边栏：浮层关闭，新主区不被旧遮罩盖住', (tester) async {
    // 1200 宽：1100–1280 档，右栏收成右上角浮层按钮。
    await mount(tester);
    expect(find.byKey(SideStackOverlay.buttonKey), findsOneWidget);

    await openOverlay(tester);
    expect(find.byKey(SideStackOverlay.panelKey), findsOneWidget);

    // 切到「工具」：浮层必须随之关闭，不能留在新主区上吞点击。
    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.tools)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(SideStackOverlay.panelKey),
      findsNothing,
      reason: '切页后浮层遮罩必须卸载，否则新主区点不动',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('来回切会话/工具/教程/设置后，侧边栏仍然响应可点', (tester) async {
    await mount(tester);
    final settings = find.byKey(
      WorkbenchSidebar.itemKey(WorkbenchActivity.settings),
    );
    final tools = find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.tools));
    final tutorial = find.byKey(
      WorkbenchSidebar.itemKey(WorkbenchActivity.tutorial),
    );
    final agents = find.byKey(
      WorkbenchSidebar.itemKey(WorkbenchActivity.agents),
    );
    final explorer = find.byKey(
      WorkbenchSidebar.itemKey(WorkbenchActivity.explorer),
    );

    // 连点几遍各个页签：每次都应在下一帧落在对应活动上（点击真被路由）。
    for (var round = 0; round < 3; round++) {
      for (final target in [tools, tutorial, settings, agents, explorer]) {
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
    expect(tester.takeException(), isNull);

    // 收尾：回到设置页，壳层仍能切过去（输入未被卡死）。
    await tester.tap(settings);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.takeException(), isNull);
  });

  testWidgets('900px 首页无活跃项目时不显示右栏浮层按钮', (tester) async {
    await mount(tester, size: const Size(Breakpoints.windowMinWidth, 800));
    expect(find.byKey(SideStackOverlay.buttonKey), findsNothing);
    expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('900px 打开项目时显示右栏浮层按钮，可访问文件树且选文件后自动关闭', (tester) async {
    final projectDir = Directory(p.join(root.path, 'proj_900_files'));
    final mainFile = File(p.join(projectDir.path, 'Main.java'));
    await tester.runAsync(() async {
      await projectDir.create(recursive: true);
      await mainFile.writeAsString('class Main {}\n');
    });
    final project = Project(
      id: 'proj-900',
      name: 'Demo900',
      path: projectDir.path,
      createdAt: DateTime(2026, 12, 1),
      lastOpenedAt: DateTime(2026, 12, 20),
    );

    final editors = await mount(
      tester,
      size: const Size(Breakpoints.windowMinWidth, 800),
      activeProject: project,
    );

    expect(
      find.descendant(
        of: find.byType(WindowTitleBar),
        matching: find.byKey(SideStackOverlay.buttonKey),
      ),
      findsOneWidget,
    );

    await openOverlay(tester);
    final fileRow = find.byKey(ValueKey('side-file-row-${mainFile.path}'));
    for (var i = 0; i < 25 && fileRow.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }

    expect(find.byKey(SideStackOverlay.panelKey), findsOneWidget);
    expect(find.byType(SideProjectFileTree), findsOneWidget);

    expect(fileRow, findsOneWidget);
    await tester.ensureVisible(fileRow);
    await tester.tap(fileRow);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(editors.openedPaths, [mainFile.path]);
    expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('900px 浮层开着时切换侧边栏活动：浮层自动关闭且主区可交互', (tester) async {
    final projectDir = Directory(p.join(root.path, 'proj_900_switch'));
    await tester.runAsync(() => projectDir.create(recursive: true));
    final project = Project(
      id: 'proj-900-switch',
      name: 'DemoSwitch',
      path: projectDir.path,
      createdAt: DateTime(2026, 12, 1),
      lastOpenedAt: DateTime(2026, 12, 20),
    );

    await mount(
      tester,
      size: const Size(Breakpoints.windowMinWidth, 800),
      activeProject: project,
    );

    await openOverlay(tester);
    expect(find.byKey(SideStackOverlay.panelKey), findsOneWidget);

    await tester.tap(
      find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.tools)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(SideStackOverlay.panelKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+B 在 900px / 1200px / 1360px 隐藏并恢复左侧边栏与标题栏前导宽', (
    tester,
  ) async {
    for (final width in [Breakpoints.windowMinWidth, 1200.0, 1360.0]) {
      await mount(tester, size: Size(width, 800));
      final expectedRailWidth = railWidthOf(width);
      final expectsDivider = width >= Breakpoints.threePane;

      expect(find.byType(WorkbenchSidebar), findsOneWidget);
      expect(
        tester.getSize(find.byType(WorkbenchSidebar)).width,
        closeTo(expectedRailWidth, 0.5),
      );
      expect(
        tester.widget<WindowTitleBar>(find.byType(WindowTitleBar)).leadingWidth,
        closeTo(expectedRailWidth, 0.5),
      );
      expect(
        find.byKey(const ValueKey('workbench-rail-divider')),
        expectsDivider ? findsOneWidget : findsNothing,
      );

      // 按 Ctrl+B / Cmd+B 隐藏侧边栏。
      await sendToggleSidebarShortcut(tester);
      expect(find.byType(WorkbenchSidebar), findsNothing);
      expect(
        find.byKey(const ValueKey('workbench-rail-divider')),
        findsNothing,
      );
      expect(
        tester.widget<WindowTitleBar>(find.byType(WindowTitleBar)).leadingWidth,
        0,
      );
      expect(
        tester
            .getRect(find.byKey(const ValueKey('workbench-center-scaffold')))
            .left,
        closeTo(0, 1),
      );

      // 再按一次恢复当前断点对应的导航栏宽度。
      await sendToggleSidebarShortcut(tester);
      expect(find.byType(WorkbenchSidebar), findsOneWidget);
      expect(
        tester.getSize(find.byType(WorkbenchSidebar)).width,
        closeTo(expectedRailWidth, 0.5),
      );
      expect(
        tester.widget<WindowTitleBar>(find.byType(WindowTitleBar)).leadingWidth,
        closeTo(expectedRailWidth, 0.5),
      );
      expect(
        find.byKey(const ValueKey('workbench-rail-divider')),
        expectsDivider ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('720px 以下紧凑宽度按 Ctrl+B 打开与关闭 Scaffold 抽屉', (tester) async {
    await mount(tester, size: const Size(600, 800));
    ScaffoldState outerScaffold() => tester.state<ScaffoldState>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('workbench-center')),
            matching: find.byType(Scaffold),
          )
          .first,
    );

    expect(outerScaffold().isDrawerOpen, isFalse);

    await sendToggleSidebarShortcut(tester);
    expect(outerScaffold().isDrawerOpen, isTrue);

    await sendToggleSidebarShortcut(tester);
    expect(outerScaffold().isDrawerOpen, isFalse);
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

/// 不起真实运行时：这些用例只跑壳层。
class _Editors extends RetainedEditorController {
  _Editors({Project? activeProject}) : _activeProject = activeProject;

  final Project? _activeProject;
  final List<String> openedPaths = <String>[];

  @override
  bool get isVisible => false;

  @override
  String? get activeSessionKey => null;

  @override
  Project? get activeProject => _activeProject;

  @override
  void open({
    required Project project,
    required AuthStore auth,
    required ProjectStore store,
    required SettingsStore settings,
    String? initialOpenPath,
    SavedWorkspace? workspace,
    List<Project>? workspaceProjects,
    WorkspaceStore? workspaceStore,
    bool revealAgentPane = false,
    HarnessSessionTarget? harnessSession,
    HarnessHub? harnessHub,
    ComposerDraft? composerPrefill,
  }) {
    if (initialOpenPath != null) {
      openedPaths.add(initialOpenPath);
    }
  }
}
