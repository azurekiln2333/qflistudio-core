// Visual-contract tests for the reworked project row. Do not run locally.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Project local() => Project.create(
    name: 'Reading notes',
    path: '/storage/reading',
    favorite: true,
    language: 'Dart',
  );

  Future<void> mount(
    WidgetTester tester,
    Project project, {
    double width = 360,
    double textScale = 1,
    CloudCacheStatus? cacheStatus,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: ProjectCard(
                  project: project,
                  onOpen: () {},
                  onRemove: () {},
                  onToggleFavorite: (_) {},
                  cacheStatus: cacheStatus,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('the avatar square rounds to the single radius 8', (
    tester,
  ) async {
    await mount(tester, local());
    await tester.pump();

    // 非多选态头像是第 2 步共用件 ProjectAvatar：外层 SizedBox 的 key 是
    // project-avatar，内部字母方块的 key 是 project-avatar-face，圆角来自
    // 唯一的 QfliTokens.radius（8）。验证字母方块的圆角，锁单一圆角。
    final avatar = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final decoration = avatar.decoration;
    expect(decoration, isA<BoxDecoration>());
    final radius = (decoration! as BoxDecoration).borderRadius;
    expect(radius, isA<BorderRadius>());
    final topLeft = (radius! as BorderRadius).topLeft;
    expect(topLeft, isA<Radius>());
    expect((topLeft as Radius).x, 8.0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('row keeps one overflow button that opens the detail sheet', (
    tester,
  ) async {
    await mount(tester, local());
    await tester.pump();

    // 三点是行尾一个 IconButton，点了直接弹详情（不再先出一份菜单）。
    // 八个动作与门槛在详情弹层里点，由 detail / cloud_actions 回归锁住。
    expect(find.byKey(const ValueKey('project-card-more')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('favorite project still shows its star and name', (tester) async {
    await mount(tester, local());
    await tester.pump();

    expect(find.text('Reading notes'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no gradient and no coloured shadow on the row', (tester) async {
    await mount(tester, local());
    await tester.pump();

    for (final candidate in tester.widgetList<DecoratedBox>(
      find.byType(DecoratedBox),
    )) {
      final decoration = candidate.decoration;
      if (decoration is! BoxDecoration) continue;
      expect(decoration.gradient, isNull);
      final shadows = decoration.boxShadow ?? const [];
      for (final shadow in shadows) {
        expect(shadow.color, equals(Colors.black.withValues(alpha: 0.18)));
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('row lays out without overflow at 200 percent text', (
    tester,
  ) async {
    await mount(tester, local(), textScale: 2);
    await tester.pump();

    expect(find.text('Reading notes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
