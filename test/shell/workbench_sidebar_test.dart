// 左侧栏 Step 2 行为测试：
//   - 主页态显示收藏列表，不显示「切换项目」；左栏不放 Agents 列表。
//   - 项目态显示精简「切换项目」列表（当前项目高亮），不显示主页收藏列表。
//   - 「会话」菜单项挂计数徽标（等你醒目、工作中普通，0 不显示）。
//   - 选中胶囊动效用统一的 200ms easeOutCubic。

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';

Project _project(String id, String name, {bool favorite = false}) => Project(
  id: id,
  name: name,
  path: '/tmp/$id',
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
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 208, child: child),
    ),
  ),
);

void main() {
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
