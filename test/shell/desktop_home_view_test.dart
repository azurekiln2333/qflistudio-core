// 电脑首页交互与左右栏拖宽（dispatch-20261228 第 12、15、16 条）。
//
// 三块：
// - DesktopHomeView「项目 / 工作区」切换渲染 DesktopProjectTable 与
//   DesktopWorkspaceTable（第 12 条）；
// - 主区 <760 项目表切四列、>=760 七列，不溢出（第 14 条，与第 15 条同组）；
// - LargeScreenWorkbench 下真实拖动左右 PaneDivider 到最小、最大、拖过头、
//   双击复原，以及拖宽后缩窄窗口再放宽恢复用户拖的宽度（第 16 条）。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/desktop_home_view.dart';
import 'package:qfli_studio_core/shell/desktop_pane_layout.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';

// HarnessHub 只在 DesktopHomeView 的「等你」区用到；空清单也要一个真实 hub。
HarnessHub _emptyHub() =>
    HarnessHub(hosts: const <HarnessHost>[], desktop: true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopHomeView「项目 / 工作区」切换（第 12 条）', () {
    DesktopHomeView view({
      required bool projectsMode,
      required ValueChanged<bool> onModeChanged,
      List<Project> projects = const [],
      List<SavedWorkspace> workspaces = const [],
    }) {
      return DesktopHomeView(
        projectsMode: projectsMode,
        onModeChanged: onModeChanged,
        projects: projects,
        statuses: const <String, LocalCopyStatus>{},
        hub: _emptyHub(),
        currentId: null,
        openedIds: const {},
        onOpenProject: (_) {},
        projectMenuBuilder: (_) => const [],
        workspaces: workspaces,
        onOpenWorkspace: (_) {},
        workspaceMenuBuilder: (_) => const [],
        onSay: () {},
        onCreateProject: () {},
        onOpenFolder: () {},
        onCloneRepository: null,
        onCreateWorkspace: () {},
        onOpenSession: (_) {},
        onOpenSessionDetails: (_) {},
        onDownloadProject: (_) {},
        onPushProject: (_) {},
      );
    }

    Widget host(Widget child, {double width = 1200}) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SizedBox(width: width, height: 700, child: child),
      ),
    );

    testWidgets('项目态渲染项目表，工作区态渲染工作区表', (tester) async {
      final project = Project.create(name: '旅行清单', path: '/tmp/list');
      final workspace = SavedWorkspace(
        id: 'w1',
        name: '周末两件套',
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 20),
        members: [
          WorkspaceMember(
            projectId: project.id,
            path: '/tmp/list',
            name: '旅行清单',
            primary: true,
          ),
        ],
      );
      var mode = true;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, setState) => view(
              projectsMode: mode,
              onModeChanged: (value) => setState(() => mode = value),
              projects: [project],
              workspaces: [workspace],
            ),
          ),
        ),
      );
      await tester.pump();
      // 项目态：项目表在，工作区表不在。
      expect(find.byType(DesktopProjectTable), findsOneWidget);
      expect(find.byType(DesktopWorkspaceTable), findsNothing);
      expect(find.text('旅行清单'), findsWidgets);

      // 点「工作区」切换。AnimatedSwitcher 有 120ms 换档动画，单次 pump
      // 不会卸掉旧表，补一个 300ms 让换档播完。
      await tester.tap(find.byKey(DesktopHomeView.workspacesTabKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(mode, isFalse);
      expect(find.byType(DesktopWorkspaceTable), findsOneWidget);
      expect(find.byType(DesktopProjectTable), findsNothing);
      expect(find.text('周末两件套'), findsWidgets);

      // 点「项目」切回。
      await tester.tap(find.byKey(DesktopHomeView.projectsTabKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(mode, isTrue);
      expect(find.byType(DesktopProjectTable), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('工作区态标题行显示新建工作区，项目态显示新建/打开', (tester) async {
      var mode = true;
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, setState) => view(
              projectsMode: mode,
              onModeChanged: (value) => setState(() => mode = value),
            ),
          ),
        ),
      );
      await tester.pump();
      // 项目态的新建/打开收进 + 号菜单：先点开再断言。
      await tester.tap(find.byKey(const ValueKey('desktop-home-add-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('新建项目'), findsOneWidget);
      expect(find.text('打开文件夹'), findsOneWidget);
      expect(find.text('新建工作区'), findsNothing);
      // 关掉菜单再切「工作区」。
      await tester.tap(find.byKey(const ValueKey('desktop-home-add-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(DesktopHomeView.workspacesTabKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('新建工作区'), findsOneWidget);
      expect(find.text('新建项目'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('桌面菜单精致化：13px 字、34px 行高、16px 图标、1px 细边框', (tester) async {
      // 桌面菜单的 13px 字、34px 行高、1px 细边框来自 WorkbenchTheme 的
      // 桌面菜单主题（生产由 LargeScreenWorkbench 套同一主题），不在单个
      // MenuItemButton 上写内联样式；这里套同一个桌面主题再验证。
      await tester.pumpWidget(
        MaterialApp(
          theme: WorkbenchTheme.from(
            AppTheme.light,
            formFactor: AppFormFactor.desktop,
          ),
          home: Scaffold(
            body: SizedBox(
              width: 1200,
              height: 700,
              child: view(projectsMode: true, onModeChanged: (_) {}),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('desktop-home-add-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('新建项目'), findsOneWidget);

      final menuTheme = Theme.of(tester.element(find.text('新建项目')));
      // 字号 13：桌面菜单主题的菜单按钮文字样式。
      expect(
        menuTheme.menuButtonTheme.style?.textStyle?.resolve({})?.fontSize,
        13,
      );
      // 图标 16：leadingIcon 收到 16px（Material Symbols 自绘 SymbolIcon）。
      final icon = tester.widget<SymbolIcon>(
        find.descendant(
          of: find.ancestor(
            of: find.text('新建项目'),
            matching: find.byType(MenuItemButton),
          ),
          matching: find.byType(SymbolIcon),
        ),
      );
      expect(icon.size, 16);
      // 行高 34：桌面菜单主题的菜单按钮最小高度。
      expect(
        menuTheme.menuButtonTheme.style?.minimumSize?.resolve({})?.height,
        34,
      );
      // 1px 细边框：桌面菜单面板描 1px。
      expect(menuTheme.menuTheme.style?.side?.resolve({})?.width, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('主区宽档（第 14 条）', () {
    Widget host(Widget child, {required double width}) => MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: SizedBox(width: width, height: 700, child: child),
      ),
    );

    testWidgets('主区 >=760 项目表渲染七列', (tester) async {
      await tester.pumpWidget(
        host(
          DesktopProjectTable(
            projects: [Project.create(name: 'A', path: '/a')],
            currentId: null,
            openedIds: const {},
            onOpen: (_) {},
            menuBuilder: (_) => const [],
          ),
          width: 900,
        ),
      );
      await tester.pump();
      final header = find.byKey(DesktopProjectTable.headerKey);
      for (final label in ['项目', '在做的事', '这台电脑', '分支', '大小', '备份或来源', '最近']) {
        expect(
          find.descendant(of: header, matching: find.text(label)),
          findsOneWidget,
          reason: '缺 $label',
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('主区 <760 项目表只留四列，不溢出', (tester) async {
      await tester.pumpWidget(
        host(
          DesktopProjectTable(
            projects: [Project.create(name: 'A', path: '/a')],
            currentId: null,
            openedIds: const {},
            onOpen: (_) {},
            menuBuilder: (_) => const [],
            compact: true,
          ),
          width: 720,
        ),
      );
      await tester.pump();
      final header = find.byKey(DesktopProjectTable.headerKey);
      for (final label in ['项目', '在做的事', '这台电脑', '最近']) {
        expect(
          find.descendant(of: header, matching: find.text(label)),
          findsOneWidget,
          reason: '缺 $label',
        );
      }
      for (final label in ['分支', '大小', '备份或来源']) {
        expect(
          find.descendant(of: header, matching: find.text(label)),
          findsNothing,
          reason: '多了 $label',
        );
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('LargeScreenWorkbench 左右栏拖宽（第 16 条）', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late Directory root;
    late PathProviderPlatform previousPaths;
    StudioProfile? previousProfile;

    setUpAll(() async {
      root = await Directory.systemTemp.createTemp('pane_drag_');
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
        appTitle: 'Pane test',
        templates: [ProjectTemplate.java],
        isOffline: true,
      );
    });
    tearDown(() => StudioProfile.current = previousProfile);

    Future<SettingsStore> mount(
      WidgetTester tester, {
      Size size = const Size(1600, 900),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = AuthStore();
      final settings = SettingsStore(
        storageFile: File(
          p.join(root.path, 'settings_${size.width.toInt()}.json'),
        ),
      );
      final store = ProjectStore(
        storageFile: File(p.join(root.path, 'projects.json')),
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
      return settings;
    }

    /// 左栏分隔线：带 workbench-rail-divider key 的 Positioned 里。
    Finder leftDivider() => find.descendant(
      of: find.byKey(const ValueKey('workbench-rail-divider')),
      matching: find.byKey(PaneDivider.hitKey),
    );

    /// 右栏分隔线：带 workbench-side-divider key 的 Positioned 里。
    Finder rightDivider() => find.descendant(
      of: find.byKey(const ValueKey('workbench-side-divider')),
      matching: find.byKey(PaneDivider.hitKey),
    );

    /// 左栏当前显示宽度：WorkbenchSidebar 组件拿到的 width。
    /// sidebarKey 挂在内部 Container 上，组件本身按类型取。
    double leftRailWidth(WidgetTester tester) =>
        tester.widget<WorkbenchSidebar>(find.byType(WorkbenchSidebar)).width;

    /// 右栏当前显示宽度：右栏槽位 Positioned 的宽度。
    double rightPaneWidth(WidgetTester tester) {
      final positioned = tester.widget<Positioned>(
        find.byKey(const ValueKey('workbench-side-stack-slot')),
      );
      return positioned.width!;
    }

    testWidgets('1600 宽渲染左右栏分隔线', (tester) async {
      await mount(tester);
      expect(leftDivider(), findsOneWidget);
      expect(rightDivider(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('左栏拖到最小停住，再拖不动', (tester) async {
      final settings = await mount(tester);
      final divider = leftDivider();
      // 向左拖出远超最小值的距离。
      await tester.drag(divider, const Offset(-500, 0));
      await tester.pump();
      expect(leftRailWidth(tester), Breakpoints.railMin);
      expect(settings.paneSidebarWidth, Breakpoints.railMin);
      // 再拖一次：已到最小，不再变。
      await tester.drag(divider, const Offset(-500, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(leftRailWidth(tester), Breakpoints.railMin);
      expect(tester.takeException(), isNull);
    });

    testWidgets('左栏拖到最大停住，再拖不动', (tester) async {
      await mount(tester);
      final divider = leftDivider();
      await tester.drag(divider, const Offset(500, 0));
      await tester.pump();
      expect(leftRailWidth(tester), Breakpoints.railMax);
      await tester.drag(divider, const Offset(500, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(leftRailWidth(tester), Breakpoints.railMax);
      expect(tester.takeException(), isNull);
    });

    testWidgets('右栏拖到最大停住', (tester) async {
      await mount(tester);
      final divider = rightDivider();
      // 右栏分隔线向左拖变宽：接线方把方向调好了，负 dx 变宽。
      await tester.drag(divider, const Offset(-500, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(rightPaneWidth(tester), Breakpoints.sideMax);
      expect(tester.takeException(), isNull);
    });

    testWidgets('双击左栏恢复默认宽度', (tester) async {
      final settings = await mount(tester);
      final divider = leftDivider();
      await tester.drag(divider, const Offset(80, 0));
      await tester.pump();
      expect(leftRailWidth(tester), greaterThan(Breakpoints.railDefault));
      // 双击复原。
      await tester.tap(divider);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(divider);
      await tester.pump(const Duration(milliseconds: 350));
      expect(leftRailWidth(tester), Breakpoints.railDefault);
      expect(settings.paneSidebarWidth, Breakpoints.railDefault);
      expect(tester.takeException(), isNull);
    });

    testWidgets('拖宽后缩窄窗口再放宽，恢复用户拖的宽度', (tester) async {
      await mount(tester, size: const Size(1600, 900));
      final divider = leftDivider();
      await tester.drag(divider, const Offset(200, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(leftRailWidth(tester), Breakpoints.railMax);
      // 缩窄窗口：左栏被压小。
      tester.view.physicalSize = const Size(1100, 900);
      await tester.pump();
      expect(leftRailWidth(tester), lessThan(Breakpoints.railMax));
      // 放宽窗口：恢复用户拖的 320。
      tester.view.physicalSize = const Size(1600, 900);
      await tester.pump();
      expect(leftRailWidth(tester), Breakpoints.railMax);
      expect(tester.takeException(), isNull);
    });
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
