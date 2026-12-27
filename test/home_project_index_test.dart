// 手机项目清单右侧首字母快速条（screens.md §1「放不下时」：
// 50 个以上出字母快速条；非拉丁归 #；点字母跳该字母首项）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/home_project_index.dart';

void main() {
  Project project(String name) => Project(
    id: 'id-$name',
    name: name,
    path: '/tmp/$name',
    createdAt: DateTime(2026, 1, 1),
    lastOpenedAt: DateTime(2026, 1, 1),
  );

  List<Project> many(int count) => [
    for (var i = 0; i < count; i++) project('P$i'),
  ];

  Future<void> pump(
    WidgetTester tester,
    HomeProjectIndex widget, {
    double textScale = 1,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(
          extensions: const [QfliTokens.light()],
        ),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Align(alignment: Alignment.centerRight, child: widget),
          ),
        ),
      ),
    );
  }

  testWidgets('50 个或更少项目时不渲染，不挡列表', (tester) async {
    await pump(
      tester,
      HomeProjectIndex(projects: many(50), onJump: (_) {}),
    );
    expect(
      find.byKey(const ValueKey('home-project-index-bar')),
      findsNothing,
    );
    expect(HomeProjectIndex.isNeeded(50), isFalse);
    expect(HomeProjectIndex.isNeeded(51), isTrue);
  });

  testWidgets('超过 50 个：只列真实出现的字母，按 A 到 Z 排，# 在最后', (
    tester,
  ) async {
    final projects = [
      ...many(51),
      project('Banana'),
      project('apple'),
      project('字典'),
      project('1st'),
    ];
    expect(
      HomeProjectIndex.sectionsOf(projects).map((e) => e.key),
      ['A', 'B', 'P', '#'],
    );
  });

  testWidgets('点字母回调该字母在原清单里第一项的 index', (tester) async {
    // 保持最近使用排序：B 在 A 前面。点 A 必须回到 A 第一次出现的位置。
    final projects = [
      ...many(51),
      project('Beta'), // index 51
      project('Beta2'), // index 52
      project('Alpha'), // index 53
      project('中文'), // index 54
    ];
    int? jumped;
    await pump(
      tester,
      HomeProjectIndex(projects: projects, onJump: (index) => jumped = index),
    );
    await tester.tap(find.byKey(const ValueKey('home-project-index-A')));
    expect(jumped, 53);
    await tester.tap(find.byKey(const ValueKey('home-project-index-B')));
    expect(jumped, 51);
    await tester.tap(find.byKey(const ValueKey('home-project-index-#')));
    expect(jumped, 54);
  });

  testWidgets('空名、非拉丁名都归 #', (tester) async {
    expect(HomeProjectIndex.sectionOf('  '), '#');
    expect(HomeProjectIndex.sectionOf('项目'), '#');
    expect(HomeProjectIndex.sectionOf('9lives'), '#');
    expect(HomeProjectIndex.sectionOf('alpha'), 'A');
    expect(HomeProjectIndex.sectionOf('Zulu'), 'Z');
  });

  testWidgets('条目点击区至少 44，200% 大字下不溢出', (tester) async {
    final projects = [...many(51), project('Beta')];
    await pump(
      tester,
      HomeProjectIndex(projects: projects, onJump: (_) {}),
      textScale: 2,
    );
    final size = tester.getSize(
      find.byKey(const ValueKey('home-project-index-B')),
    );
    expect(size.height, greaterThanOrEqualTo(HomeProjectIndex.itemExtent));
    expect(tester.takeException(), isNull);
  });

  testWidgets('每个字母是可点的语义按钮', (tester) async {
    final projects = [...many(51), project('Beta')];
    await pump(
      tester,
      HomeProjectIndex(projects: projects, onJump: (_) {}),
    );
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('home-project-index-B')),
    );
    expect(semantics.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(semantics.label, contains('B'));
  });
}
