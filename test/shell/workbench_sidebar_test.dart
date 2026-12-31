// 左侧栏行为测试：
//   - 收藏与「切换项目」都用无文字、无吉祥物、不套外环的 ProjectAvatar。
//   - 运行/等待在项目名右侧画小圆环；安静与已结束会话（exited）不画圆环；未推送数字留在圆环左面。
//   - 主页态显示收藏列表，不显示「切换项目」；项目态显示「切换项目」列表并高亮当前。
//   - 「会话」菜单项挂计数徽标（等你醒目、工作中普通，0 不显示）。
//   - 选中胶囊动效用统一的 200ms easeOutCubic。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';

Project _project(
  String id,
  String name, {
  String language = '',
  bool favorite = false,
}) => Project(
  id: id,
  name: name,
  path: '/tmp/$id',
  language: language,
  createdAt: DateTime(2026, 12, 1),
  lastOpenedAt: DateTime(2026, 12, 20, 10, 30),
  favorite: favorite,
);

Widget _host(Widget child) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(AppTheme.light, formFactor: AppFormFactor.desktop),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 208, child: child),
    ),
  ),
);

void main() {
  testWidgets('侧栏收藏项目：图标无文字、无语言吉祥物、不套外环', (tester) async {
    final rustProject = _project(
      'p-rust',
      'Rust 服务',
      language: 'rust',
      favorite: true,
    );
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: [rustProject],
          onOpenFavorite: (_) {},
          projectSessions: const {'p-rust': HarnessSessionStatus.working},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final favRow = find.byKey(WorkbenchSidebar.favoriteKey('p-rust'));
    expect(favRow, findsOneWidget);

    final avatar = find.descendant(
      of: favRow,
      matching: find.byType(ProjectAvatar),
    );
    expect(avatar, findsOneWidget);
    // 图标里没有首字、没有语言吉祥物贴纸、不套外环。
    expect(
      find.descendant(of: avatar, matching: find.byType(Text)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: avatar,
        matching: find.byKey(const ValueKey('project-avatar-mascot')),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: avatar,
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );
  });

  testWidgets('侧栏切换项目：图标同样无文字、无语言吉祥物、不套外环，且已结束会话不画圆环', (tester) async {
    final current = _project('cur', '天气墙', language: 'dart');
    final other = _project('other', '记账小本', language: 'python');
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          projectList: [current, other],
          currentProjectId: current.id,
          onOpenProject: (_) {},
          projectSessions: const {
            'cur': HarnessSessionStatus.working,
            'other': HarnessSessionStatus.exited,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final id in ['cur', 'other']) {
      final row = find.byKey(WorkbenchSidebar.favoriteKey(id));
      expect(row, findsOneWidget);
      final avatar = find.descendant(
        of: row,
        matching: find.byType(ProjectAvatar),
      );
      expect(avatar, findsOneWidget);
      expect(
        find.descendant(of: avatar, matching: find.byType(Text)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: avatar,
          matching: find.byKey(const ValueKey('project-avatar-mascot')),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: avatar,
          matching: find.byKey(const ValueKey('project-avatar-ring')),
        ),
        findsNothing,
      );
    }
    expect(
      find.byKey(const ValueKey('workbench-sidebar-ring-cur')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('workbench-sidebar-ring-other')),
      findsNothing,
    );
  });

  testWidgets('侧栏收藏项目：运行/等待在项目名右侧画小圆环，安静与已结束项目不画，未推送数字留在圆环左面', (tester) async {
    final running = _project('run', '在跑项目', language: 'dart', favorite: true);
    final waiting = _project(
      'wait',
      '等你项目',
      language: 'python',
      favorite: true,
    );
    final quiet = _project('idle', '安静项目', language: 'go', favorite: true);
    final ended = _project('exit', '已停项目', language: 'rust', favorite: true);

    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: [running, waiting, quiet, ended],
          onOpenFavorite: (_) {},
          projectSessions: const {
            'run': HarnessSessionStatus.working,
            'wait': HarnessSessionStatus.blocked,
            'idle': HarnessSessionStatus.idle,
            'exit': HarnessSessionStatus.exited,
          },
          unpushedCounts: const {'run': 3, 'idle': 1},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final runRing = find.byKey(const ValueKey('workbench-sidebar-ring-run'));
    final runUnpushed = find.byKey(
      const ValueKey('workbench-sidebar-unpushed-run'),
    );
    final waitRing = find.byKey(const ValueKey('workbench-sidebar-ring-wait'));
    final idleRing = find.byKey(const ValueKey('workbench-sidebar-ring-idle'));
    final exitRing = find.byKey(const ValueKey('workbench-sidebar-ring-exit'));
    final idleUnpushed = find.byKey(
      const ValueKey('workbench-sidebar-unpushed-idle'),
    );

    expect(runRing, findsOneWidget);
    expect(runUnpushed, findsOneWidget);
    expect(waitRing, findsOneWidget);
    expect(idleRing, findsNothing);
    expect(exitRing, findsNothing);
    expect(idleUnpushed, findsOneWidget);

    // 未推送数字在项目名右侧，小圆环在最右。
    final runNameRight = tester.getTopRight(find.text('在跑项目')).dx;
    final unpushedLeft = tester.getTopLeft(runUnpushed).dx;
    final ringLeft = tester.getTopLeft(runRing).dx;
    expect(unpushedLeft, greaterThanOrEqualTo(runNameRight));
    expect(ringLeft, greaterThan(unpushedLeft));
  });

  testWidgets('主页态：主菜单下面是收藏，点一下打开，没推送的数在行尾', (tester) async {
    final favorites = [_project('a', '记账小本', favorite: true)];
    String? opened;
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: favorites,
          onOpenFavorite: (project) => opened = project.id,
          unpushedCounts: const {'a': 2},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Favorites'), findsOneWidget);
    expect(find.text('记账小本'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Switch project'), findsNothing);
    await tester.tap(find.text('记账小本'));
    expect(opened, 'a');
    // 主菜单仍在。
    expect(find.text('Projects'), findsOneWidget);
    expect(find.text('Sessions'), findsOneWidget);
  });

  testWidgets('主页态没有收藏时整段不显示', (tester) async {
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Favorites'), findsNothing);
    expect(find.byKey(WorkbenchSidebar.favoriteSectionKey), findsNothing);
  });

  testWidgets('项目态：显示切换项目列表并高亮当前，不显示主页收藏列表', (tester) async {
    final current = _project('cur', '天气墙');
    final fav = _project('fav', '记账小本', favorite: true);
    String? opened;
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          favorites: [_project('home-fav', '主页收藏', favorite: true)],
          projectList: [current, fav],
          currentProjectId: current.id,
          onOpenProject: (project) => opened = project.id,
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 切换列表在，主页收藏列表不在。
    expect(find.text('Switch project'), findsOneWidget);
    expect(find.text('天气墙'), findsOneWidget);
    expect(find.text('记账小本'), findsOneWidget);
    expect(find.text('Favorites'), findsNothing);
    expect(find.text('主页收藏'), findsNothing);
    // 点一个项目触发 onOpenProject（不回主页就能切）。
    await tester.tap(find.text('记账小本'));
    expect(opened, 'fav');
  });

  testWidgets('会话徽标：等你醒目、工作中普通、0 不显示', (tester) async {
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          sessionsBadge: const SidebarSessionsBadge(working: 2, waiting: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 等你 1（醒目）、工作中 2（普通）都渲染。
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sidebar-sessions-badge')),
      findsOneWidget,
    );
  });

  testWidgets('会话徽标全 0 不显示', (tester) async {
    await tester.pumpWidget(
      _host(
        WorkbenchSidebar(
          selected: WorkbenchActivity.explorer,
          onSelected: (_) {},
          sessionsBadge: const SidebarSessionsBadge(working: 0, waiting: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar-sessions-badge')), findsNothing);
  });

  test('选中胶囊动效统一为 200ms easeOutCubic', () {
    // 锁死动效参数，后续换 t17 token 时这里要一起改。
    expect(
      WorkbenchSidebar.pillSlideDuration,
      const Duration(milliseconds: 200),
    );
    expect(WorkbenchSidebar.pillSlideCurve, Curves.easeOutCubic);
  });
}
