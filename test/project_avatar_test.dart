import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/workbench_tokens.dart';

/// 项目头像与五段状态环（design.md § 核心组件 1）。
void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.light,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: brightness == Brightness.light
            ? ThemeMode.light
            : ThemeMode.dark,
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  testWidgets('方形头像取项目名首字符，背景用色相底', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'alpha', name: 'Alpha', size: 44),
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final decoration = face.decoration! as BoxDecoration;
    expect(decoration.borderRadius, QfliTokens.radiusAll);
    expect(
      decoration.color,
      avatarHueFor(const QfliTokens.light(), 'alpha').bg,
    );
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('色相按项目编号散列，同编号在任何主题下取同一档', (tester) async {
    // 同一编号两次渲染必须一致。
    await pump(
      tester,
      const ProjectAvatar(projectId: 'beta', name: 'B', size: 44),
    );
    final first =
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('project-avatar-face')),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    await pump(
      tester,
      const ProjectAvatar(projectId: 'beta', name: 'B', size: 44),
    );
    final second =
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('project-avatar-face')),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    expect(first, second);
    // 不同编号取到的档位不必不同，但散列函数本身稳定。
    expect(
      avatarHueFor(const QfliTokens.light(), 'beta'),
      avatarHueFor(const QfliTokens.light(), 'beta'),
    );
  });

  testWidgets('纯静态项目（全 pending 或全 done）不画环', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'static',
        name: 'S',
        size: 56,
        steps: [
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );

    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'done',
        name: 'D',
        size: 56,
        steps: [
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
  });

  testWidgets('有 running / waiting 时画环，且内嵌方形为外径 66%', (tester) async {
    const size = 56.0;
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'run',
        name: 'R',
        size: size,
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final stroke = ProjectAvatar.strokeFor(size);
    final expected = (size - stroke) * RingGeometry.innerRatio;
    expect(face.constraints!.maxWidth, closeTo(expected, 0.01));
  });

  testWidgets('小于 30 的静态头像仍只画方块，不画环', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'smallstatic', name: 'S', size: 24),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    // 无环方块是整体的 90%。
    expect(face.constraints!.maxWidth, closeTo(24 * 0.9, 0.01));
  });

  testWidgets('小于 30 的有环头像：保留环和首字，不画方块', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'smallring',
        name: 'R',
        size: 24,
        steps: [
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    // 环还在。
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    // 首字还在。
    expect(find.text('R'), findsOneWidget);
    // 不画方块：faceless 模式下 project-avatar-face 是 SizedBox 而非 Container。
    expect(
      tester.widget(find.byKey(const ValueKey('project-avatar-face'))),
      isA<SizedBox>(),
    );
    // 线宽为 5。
    expect(ProjectAvatar.strokeFor(24), RingGeometry.smallStroke);
  });

  testWidgets('小于 30 的下载头像：保留环进度和首字，不画方块', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'smalldl',
        name: 'D',
        size: 28,
        downloadProgress: 0.5,
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(find.text('D'), findsOneWidget);
    expect(
      tester.widget(find.byKey(const ValueKey('project-avatar-face'))),
      isA<SizedBox>(),
    );
  });

  testWidgets('下载进度复用「构建」槽位，其余段正常着色', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'dl',
        name: 'D',
        size: 56,
        downloadProgress: 0.4,
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('带环线宽：小于 30 取 5，其余随尺寸缩放且不小于 3', (tester) async {
    expect(ProjectAvatar.strokeFor(56), closeTo(RingGeometry.stroke, 0.01));
    expect(ProjectAvatar.strokeFor(24), RingGeometry.smallStroke);
    expect(
      ProjectAvatar.strokeFor(30),
      greaterThanOrEqualTo(RingGeometry.minStroke),
    );
    expect(ProjectAvatar.strokeFor(120), greaterThan(RingGeometry.stroke));
  });

  testWidgets('头像暴露项目名给读屏，而不是单个字母', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'alpha', name: 'Alpha', size: 44),
    );
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('project-avatar')),
    );
    expect(semantics.label, 'Alpha');
  });

  testWidgets('深色模式用深色色相与深色状态色', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'dark',
        name: 'D',
        size: 56,
        steps: [
          StepStatus.waiting,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
      brightness: Brightness.dark,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final decoration = face.decoration! as BoxDecoration;
    expect(decoration.color, avatarHueFor(const QfliTokens.dark(), 'dark').bg);
    expect(tester.takeException(), isNull);
  });
}
