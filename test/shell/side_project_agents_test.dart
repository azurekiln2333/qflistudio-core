// 项目态右栏「本项目 Agent」卡 + 对话态（t1h，用户原话：右边侧栏点哪个
// agent 就把它的会话展示在右边）。
//
// - 卡只列当前项目（cwd 落在项目目录内）的会话，排序用
//   orderSessionsByStatus（工作中 > 等你 > 空闲 > 已结束，组内按最近活动）；
// - 点一行右栏原地切对话态：LargeScreenController.selectProjectSession；
// - 「← 项目」返回把选中置 null；切项目后各自记住右栏状态；
// - 空项目显示「这个项目还没有 Agent」，没有现成入口就不渲染新建按钮。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

import '../support/fake_harness_host.dart';

Widget _host(Widget child) => MaterialApp(
  // 断言都是中文文案：锁 zh，不跟 flutter_tester 的默认 en 走。
  locale: const Locale('zh'),
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: const MediaQueryData(size: Size(1400, 800)),
      child: SizedBox(
        width: 292,
        height: 800,
        child: Align(alignment: Alignment.topRight, child: child),
      ),
    ),
  ),
);

void main() {
  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('side_agents_'));
  tearDown(() => root.deleteSync(recursive: true));

  Project projectDir(String name) {
    final dir = Directory(p.join(root.path, name))..createSync();
    return Project.create(name: name, path: dir.path);
  }

  HarnessHub hubWith(List<HarnessSessionInfo> sessions) {
    final host = FakeHarnessHost(
      id: 'local',
      label: 'This PC',
      kind: HarnessHostKind.local,
      initialSessions: sessions,
    );
    final hub = HarnessHub(hosts: [host], desktop: true);
    hub.listenAll();
    addTearDown(hub.dispose);
    return hub;
  }

  /// 项目态右栏宿主：controller 驱动 selectedProjectSession，与真接线一致。
  Future<LargeScreenController> pumpStack(
    WidgetTester tester, {
    required Project project,
    required HarnessHub hub,
    LargeScreenController? controller,
    ValueChanged<HarnessSessionInfo>? onOpenSession,
  }) async {
    final layout = controller ?? LargeScreenController();
    addTearDown(layout.dispose);
    layout.setActiveProject(project);
    await tester.pumpWidget(
      _host(
        ListenableBuilder(
          listenable: layout,
          builder: (context, _) => SideStack(
            visible: true,
            onToggle: () {},
            hub: hub,
            project: project,
            onSelectProjectSession: layout.selectProjectSession,
            onOpenSession: onOpenSession,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    return layout;
  }

  testWidgets('卡只列当前项目的会话并按状态排序', (tester) async {
    final project = projectDir('app');
    final hub = hubWith([
      fakeSession(
        hostId: 'local',
        id: 'done',
        title: 'Done task',
        status: HarnessSessionStatus.done,
        cwd: project.path,
        updatedAt: DateTime(2026, 12, 30, 9),
      ),
      fakeSession(
        hostId: 'local',
        id: 'working',
        title: 'Working task',
        status: HarnessSessionStatus.working,
        cwd: p.join(project.path, 'sub'),
        updatedAt: DateTime(2026, 12, 30, 10),
      ),
      fakeSession(
        hostId: 'local',
        id: 'other',
        title: 'Other project task',
        status: HarnessSessionStatus.working,
        cwd: p.join(root.path, 'elsewhere'),
        updatedAt: DateTime(2026, 12, 30, 11),
      ),
      fakeSession(
        hostId: 'local',
        id: 'nocwd',
        title: 'No cwd task',
        status: HarnessSessionStatus.working,
        updatedAt: DateTime(2026, 12, 30, 12),
      ),
    ]);
    await pumpStack(tester, project: project, hub: hub);
    expect(find.text('本项目 Agent'), findsOneWidget);
    expect(find.text('Working task'), findsOneWidget);
    expect(find.text('Done task'), findsOneWidget);
    // 别的项目与没有 cwd 的会话不进卡。
    expect(find.text('Other project task'), findsNothing);
    expect(find.text('No cwd task'), findsNothing);
    // 工作中排在已结束之前。
    expect(
      tester.getTopLeft(find.text('Working task')).dy,
      lessThan(tester.getTopLeft(find.text('Done task')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('空项目显示提示且没有现成入口时不渲染新建按钮', (tester) async {
    final project = projectDir('app');
    final hub = hubWith(const []);
    await pumpStack(tester, project: project, hub: hub);
    expect(find.text('这个项目还没有 Agent'), findsOneWidget);
    expect(find.byKey(const ValueKey('side-project-agents-new')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点行进对话态，返回回卡片态，切项目各自记住状态', (tester) async {
    final projectA = projectDir('app-a');
    final projectB = projectDir('app-b');
    final hub = hubWith([
      fakeSession(
        hostId: 'local',
        id: 'a1',
        title: 'A session',
        status: HarnessSessionStatus.working,
        cwd: projectA.path,
        updatedAt: DateTime(2026, 12, 30, 10),
      ),
      fakeSession(
        hostId: 'local',
        id: 'b1',
        title: 'B session',
        status: HarnessSessionStatus.idle,
        cwd: projectB.path,
        updatedAt: DateTime(2026, 12, 30, 9),
      ),
    ]);
    final layout = LargeScreenController();
    addTearDown(layout.dispose);
    var expanded = 0;
    Future<void> pump(Project project) => tester.pumpWidget(
      _host(
        ListenableBuilder(
          listenable: layout,
          builder: (context, _) => SideStack(
            visible: true,
            onToggle: () {},
            hub: hub,
            project: project,
            // 与真接线一致：controller 的选中态回传给右栏。
            selectedProjectSession: layout.selectedProjectSession,
            onSelectProjectSession: layout.selectProjectSession,
            onOpenSession: (_) => expanded++,
          ),
        ),
      ),
    );

    layout.setActiveProject(projectA);
    await pump(projectA);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 点行：controller 记下选中，右栏切对话态。
    await tester.tap(find.text('A session'));
    await tester.pump();
    expect(layout.selectedProjectSession?.id, 'a1');
    expect(find.byKey(const ValueKey('side-session-back')), findsOneWidget);
    expect(find.text('本项目 Agent'), findsNothing);
    // ⤢ 放大接到主区入口。
    await tester.tap(find.byKey(const ValueKey('side-session-expand')));
    await tester.pump();
    expect(expanded, 1);
    // 「← 项目」返回：选中置 null，卡片态回来。
    await tester.tap(find.byKey(const ValueKey('side-session-back')));
    await tester.pump();
    expect(layout.selectedProjectSession, isNull);
    expect(find.text('本项目 Agent'), findsOneWidget);

    // 再进一次对话态，然后切到 B：A 的对话态被记住，B 是卡片态。
    await tester.tap(find.text('A session'));
    await tester.pump();
    expect(layout.selectedProjectSession?.id, 'a1');
    layout.setActiveProject(projectB);
    await pump(projectB);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(layout.selectedProjectSession, isNull);
    expect(find.text('本项目 Agent'), findsOneWidget);
    expect(find.byKey(const ValueKey('side-session-back')), findsNothing);
    // 切回 A：恢复它的对话态。
    layout.setActiveProject(projectA);
    await pump(projectA);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(layout.selectedProjectSession?.id, 'a1');
    expect(find.byKey(const ValueKey('side-session-back')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
