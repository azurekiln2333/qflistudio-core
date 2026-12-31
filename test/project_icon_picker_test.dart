import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_detail_sheet.dart';
import 'package:qfli_studio_core/widgets/project_icon_picker.dart';

Project _project({String id = 'p1', String name = '示例项目', String? iconPath}) =>
    Project(
      id: id,
      name: name,
      path: '/tmp/$id',
      language: 'dart',
      iconPath: iconPath,
      createdAt: DateTime(2026, 12, 1),
      lastOpenedAt: DateTime(2026, 12, 20),
    );

Widget _app(Widget home) => MaterialApp(
  locale: const Locale('zh', 'CN'),
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: AppTheme.light,
  home: Scaffold(body: home),
);

void main() {
  tearDown(() {
    debugPickProjectIconOverride = null;
  });

  test('ProjectStore.setIconPath 更新并支持清空自定义图标路径', () async {
    final store = ProjectStore();
    final project = _project(id: 'icon-store-test');
    store.projects.add(project);

    var notified = 0;
    store.addListener(() => notified++);

    await store.setIconPath(project, '  /tmp/custom-icon.png  ');
    expect(project.iconPath, '/tmp/custom-icon.png');
    expect(notified, 1);

    await store.setIconPath(project, null);
    expect(project.iconPath, isNull);
    expect(notified, 2);

    await store.setIconPath(project, '   ');
    expect(project.iconPath, isNull);
    expect(notified, 3);
  });

  test('pickProjectIconPath 支持测试钩子覆盖', () async {
    final project = _project();
    debugPickProjectIconOverride = (_) async => '/tmp/picked.png';
    expect(await pickProjectIconPath(project), '/tmp/picked.png');

    debugPickProjectIconOverride = (_) async => null;
    expect(await pickProjectIconPath(project), isNull);
  });

  testWidgets('ProjectCard 菜单包含「设置图标」与「恢复默认图标」并回调', (tester) async {
    var changed = 0;
    var reset = 0;
    final tmp = Directory.systemTemp.createTempSync('qfli-icon-card-');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final project = Project(
      id: 'p-card',
      name: '带图标项目',
      path: tmp.path,
      language: 'rust',
      iconPath: '${tmp.path}/icon.png',
      createdAt: DateTime(2026, 12, 1),
      lastOpenedAt: DateTime(2026, 12, 20),
    );

    await tester.pumpWidget(
      _app(
        ProjectCard(
          project: project,
          onOpen: () {},
          onRemove: () {},
          onChangeIcon: () => changed++,
          onResetIcon: () => reset++,
        ),
      ),
    );
    await tester.pump();

    // 点开行尾三个点，进入详情或菜单。
    final moreBtn = find.byKey(const ValueKey('project-card-more'));
    expect(moreBtn, findsOneWidget);
    await tester.tap(moreBtn);
    await tester.pumpAndSettle();

    // ProjectCard 菜单模式或详情弹层里「更多」均包含设置/恢复图标。
    final sheetMore = find.text('更多');
    if (sheetMore.evaluate().isNotEmpty) {
      await tester.tap(sheetMore);
      await tester.pumpAndSettle();
    }

    expect(find.text('设置图标'), findsOneWidget);
    expect(find.text('恢复默认图标'), findsOneWidget);

    await tester.tap(find.text('设置图标'));
    await tester.pumpAndSettle();
    expect(changed, 1);

    // 再次打开并点「恢复默认图标」。
    await tester.tap(moreBtn);
    await tester.pumpAndSettle();
    if (find.text('更多').evaluate().isNotEmpty) {
      await tester.tap(find.text('更多'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('恢复默认图标'));
    await tester.pumpAndSettle();
    expect(reset, 1);
  });

  testWidgets('ProjectDetailSheet 启用 changeIcon 时点击头部头像返回 changeIcon', (
    tester,
  ) async {
    ProjectCardAction? result;
    final project = _project();

    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showProjectDetailSheet(
                context,
                project: project,
                actions: const [
                  PopupMenuItem(
                    value: ProjectCardAction.changeIcon,
                    child: Text('设置图标'),
                  ),
                  PopupMenuItem(
                    value: ProjectCardAction.open,
                    child: Text('打开项目'),
                  ),
                ],
              );
            },
            child: const Text('打开详情'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();

    final avatarPicker = find.byKey(
      const ValueKey('project-detail-avatar-picker'),
    );
    expect(avatarPicker, findsOneWidget);

    await tester.tap(avatarPicker);
    await tester.pumpAndSettle();
    expect(result, ProjectCardAction.changeIcon);
  });
}
