import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/project_row.dart';

/// 项目行（components.md「ProjectRow」、formal-components 任务）。
void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  group('三个内容态', () {
    testWidgets('subtitle 非 null 时替换 statusLabel 的 Text', (tester) async {
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p-sub',
          name: 'n',
          statusLabel: '这句不该显示',
          subtitle: Text('缓存 · main', key: ValueKey('custom-sub')),
        ),
      );
      expect(find.byKey(const ValueKey('custom-sub')), findsOneWidget);
      // statusLabel 的默认 Text 被替换，不再渲染。
      expect(
        find.byKey(const ValueKey('project-row-status-p-sub')),
        findsNothing,
      );
    });

    testWidgets('subtitle 为 null 时仍用 statusLabel 的 Text', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p-sub2', name: 'n', statusLabel: '在跑'),
      );
      expect(
        find.byKey(const ValueKey('project-row-status-p-sub2')),
        findsOneWidget,
      );
    });

    testWidgets('leading 非 null 时替换头像', (tester) async {
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p-lead',
          name: 'n',
          statusLabel: 's',
          leading: Icon(Icons.check_circle, key: ValueKey('multi-check')),
        ),
      );
      expect(find.byKey(const ValueKey('multi-check')), findsOneWidget);
      expect(find.byType(ProjectAvatar), findsNothing);
    });

    testWidgets('leading 为 null 时仍渲染 ProjectAvatar', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p-lead2', name: 'n', statusLabel: 's'),
      );
      expect(find.byType(ProjectAvatar), findsOneWidget);
    });

    testWidgets('nameKey 覆写名称 Text 的键', (tester) async {
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p-nk',
          name: '我的名字',
          statusLabel: 's',
          nameKey: ValueKey('real-card-name'),
        ),
      );
      final name = tester.widget<Text>(
        find.byKey(const ValueKey('real-card-name')),
      );
      expect(name.data, '我的名字');
      // 默认键不再用。
      expect(find.byKey(const ValueKey('project-row-name-p-nk')), findsNothing);
    });

    testWidgets('名称与状态字一行截断', (tester) async {
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p1',
          name: '一个非常非常长的项目名字需要被省略掉',
          statusLabel: '在跑 · 构建',
        ),
      );
      final name = tester.widget<Text>(
        find.byKey(const ValueKey('project-row-name-p1')),
      );
      expect(name.maxLines, 1);
      expect(name.overflow, TextOverflow.ellipsis);
      final status = tester.widget<Text>(
        find.byKey(const ValueKey('project-row-status-p1')),
      );
      expect(status.maxLines, 1);
      expect(status.overflow, TextOverflow.ellipsis);
    });

    testWidgets('空态：无 steps 时头像静态无环', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p2', name: '静态项目', statusLabel: ''),
      );
      final avatar = tester.widget<ProjectAvatar>(find.byType(ProjectAvatar));
      expect(avatar.steps, isNull);
      expect(avatar.downloadProgress, isNull);
    });

    testWidgets('运行态：steps 传给头像出现环', (tester) async {
      const steps = [
        StepStatus.done,
        StepStatus.running,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
      ];
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p3',
          name: '在跑',
          statusLabel: '在跑 · 改代码',
          steps: steps,
        ),
      );
      final avatar = tester.widget<ProjectAvatar>(find.byType(ProjectAvatar));
      expect(avatar.steps, steps);
    });
  });

  group('尾部与兼容操作', () {
    testWidgets('单个 trailing 原样放在行尾', (tester) async {
      await pump(
        tester,
        ProjectRow(
          projectId: 'p4',
          name: 'n',
          statusLabel: 's',
          trailing: IconButton(
            icon: const Icon(Icons.more_vert),
            onPressed: () {},
          ),
        ),
      );
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
    });

    testWidgets('八个兼容操作全保留，各自可点', (tester) async {
      final fired = <String>[];
      ProjectRowAction action(String label, IconData icon) => ProjectRowAction(
        label: label,
        icon: icon,
        onTap: () => fired.add(label),
      );
      // 与旧 ProjectCardAction 八个动作一一对应：open/reveal/remove/
      // favorite/export/share/cache/clearCache。
      final actions = [
        action('打开项目', Icons.open_in_new),
        action('在资源管理器中显示', Icons.launch_outlined),
        action('收藏', Icons.star_outline_rounded),
        action('压缩导出项目', Icons.archive_outlined),
        action('分享', Icons.share_outlined),
        action('更新缓存', Icons.download_outlined),
        action('清除缓存', Icons.cleaning_services_outlined),
        action('删除', Icons.delete_outline),
      ];
      await pump(
        tester,
        ProjectRow(
          projectId: 'p8',
          name: 'n',
          statusLabel: 's',
          actions: actions,
        ),
      );
      for (final a in actions) {
        final key = find.byKey(ValueKey('project-row-action-p8-${a.label}'));
        expect(key, findsOneWidget, reason: '缺少操作 ${a.label}');
        await tester.tap(key);
      }
      expect(fired, hasLength(8));
    });

    testWidgets('操作选中统一回调 onActionSelected', (tester) async {
      ProjectRowAction? chosen;
      await pump(
        tester,
        ProjectRow(
          projectId: 'p9',
          name: 'n',
          statusLabel: 's',
          onActionSelected: (a) => chosen = a,
          actions: [
            ProjectRowAction(
              label: '删除',
              icon: Icons.delete_outline,
              onTap: () {},
            ),
          ],
        ),
      );
      await tester.tap(find.byKey(const ValueKey('project-row-action-p9-删除')));
      expect(chosen?.label, '删除');
    });

    testWidgets('onTap 为 null 的操作项禁用', (tester) async {
      await pump(
        tester,
        ProjectRow(
          projectId: 'p10',
          name: 'n',
          statusLabel: 's',
          actions: const [
            ProjectRowAction(label: '禁用项', icon: Icons.block, onTap: null),
          ],
        ),
      );
      final button = tester.widget<IconButton>(
        find.byKey(const ValueKey('project-row-action-p10-禁用项')),
      );
      expect(button.onPressed, isNull);
    });
  });

  group('长按多选', () {
    testWidgets('长按行触发 onLongPress', (tester) async {
      var longPressed = false;
      await pump(
        tester,
        ProjectRow(
          projectId: 'p11',
          name: 'n',
          statusLabel: 's',
          onTap: () {},
          onLongPress: () => longPressed = true,
        ),
      );
      await tester.longPress(find.byType(ProjectRow));
      expect(longPressed, isTrue);
    });

    testWidgets('行不可点时忽略长按', (tester) async {
      var longPressed = false;
      await pump(
        tester,
        ProjectRow(
          projectId: 'p12',
          name: 'n',
          statusLabel: 's',
          onLongPress: () => longPressed = true,
        ),
      );
      final ink = tester.widget<InkWell>(find.byType(InkWell));
      expect(ink.onLongPress, isNull);
      await tester.longPress(find.byType(ProjectRow));
      expect(longPressed, isFalse);
    });

    testWidgets('selected=true 行底用 secondaryContainer', (tester) async {
      await pump(
        tester,
        const ProjectRow(
          projectId: 'p13',
          name: 'n',
          statusLabel: 's',
          selected: true,
        ),
      );
      final ink = tester.widget<Ink>(find.byType(Ink));
      final decoration = ink.decoration! as BoxDecoration;
      final scheme = Theme.of(
        tester.element(find.byType(ProjectRow)),
      ).colorScheme;
      expect(decoration.color, scheme.secondaryContainer);
    });

    testWidgets('selected=false 行底透明', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p14', name: 'n', statusLabel: 's'),
      );
      final ink = tester.widget<Ink>(find.byType(Ink));
      final decoration = ink.decoration! as BoxDecoration;
      expect(decoration.color, Colors.transparent);
    });
  });

  group('无障碍与语义', () {
    testWidgets('名称作为行标签、选中态如实上报', (tester) async {
      await pump(
        tester,
        ProjectRow(
          projectId: 'p15',
          name: '我的项目',
          statusLabel: 's',
          selected: true,
          onTap: () {},
        ),
      );
      final semantics = tester.getSemantics(find.byType(ProjectRow));
      expect(semantics.label, contains('我的项目'));
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(
                    of: find.byType(ProjectRow),
                    matching: find.byType(Semantics),
                  )
                  .first,
            )
            .properties
            .selected,
        isTrue,
      );
    });

    testWidgets('未选中行不报选中标志', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p16', name: '静态', statusLabel: 's'),
      );
      expect(
        tester
            .widget<Semantics>(
              find
                  .descendant(
                    of: find.byType(ProjectRow),
                    matching: find.byType(Semantics),
                  )
                  .first,
            )
            .properties
            .selected,
        isFalse,
      );
    });

    testWidgets('按下底色来自唯一 QfliTokens.ink', (tester) async {
      await pump(
        tester,
        ProjectRow(projectId: 'p17', name: 'n', statusLabel: 's', onTap: () {}),
      );
      final ink = tester.widget<InkWell>(find.byType(InkWell));
      const tokens = QfliTokens.light();
      expect(
        ink.overlayColor?.resolve(<WidgetState>{WidgetState.pressed}),
        tokens.ink.withValues(alpha: 0.10),
      );
      expect(
        ink.overlayColor?.resolve(<WidgetState>{WidgetState.hovered}),
        tokens.ink.withValues(alpha: 0.06),
      );
    });
  });

  group('行高与窄宽', () {
    testWidgets('最小行高 72，dense 不破底线', (tester) async {
      await pump(
        tester,
        const ProjectRow(projectId: 'p18', name: 'n', statusLabel: 's'),
      );
      expect(
        tester.getSize(find.byType(ProjectRow)).height,
        greaterThanOrEqualTo(ProjectRow.minRowHeight),
      );

      await pump(
        tester,
        const ProjectRow(
          projectId: 'p18',
          name: 'n',
          statusLabel: 's',
          dense: true,
        ),
      );
      expect(
        tester.getSize(find.byType(ProjectRow)).height,
        greaterThanOrEqualTo(ProjectRow.minRowHeight),
      );
    });

    testWidgets('320 宽 200% 文本缩放下长名不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: const ProjectRow(
                projectId: 'p19',
                name: '一个非常非常长的项目名字需要被省略掉',
                statusLabel: '在跑 · 构建',
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('多操作按钮 320 窄宽换行不溢出', (tester) async {
      tester.view.physicalSize = const Size(320, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      ProjectRowAction action(String label) =>
          ProjectRowAction(label: label, icon: Icons.more_horiz, onTap: () {});
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: ProjectRow(
                projectId: 'p20',
                name: '一个很长很长的项目名字',
                statusLabel: '在跑 · 构建',
                actions: [
                  action('打开'),
                  action('收藏'),
                  action('导出'),
                  action('分享'),
                ],
              ),
            ),
          ),
        ),
      );
      expect(
        find.byKey(const ValueKey('project-row-action-p20-打开')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
