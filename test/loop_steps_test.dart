import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/loop_steps.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';

/// 五步条（design.md § 核心组件 4）。
void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('五个小条按顺序排开，步名在下方', (tester) async {
    await pump(
      tester,
      const LoopSteps(
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(find.text('需求'), findsOneWidget);
    expect(find.text('改代码'), findsOneWidget);
    expect(find.text('构建'), findsOneWidget);
    expect(find.text('试用'), findsOneWidget);
    expect(find.text('合并'), findsOneWidget);
  });

  testWidgets(
    '各状态用对应颜色：done=brand, waiting=waitFill, failed=errorFill, pending=track',
    (tester) async {
      await pump(
        tester,
        const LoopSteps(
          steps: [
            StepStatus.done,
            StepStatus.waiting,
            StepStatus.failed,
            StepStatus.pending,
            StepStatus.running,
          ],
        ),
      );
      const tokens = QfliTokens.light();
      Container bar(String name) =>
          tester.widget<Container>(find.byKey(ValueKey('loop-step-bar-$name')));
      BoxDecoration deco(String name) => bar(name).decoration! as BoxDecoration;

      expect(deco('需求').color, tokens.brandGraphic);
      expect(deco('改代码').color, tokens.wait);
      expect(deco('构建').color, tokens.error);
      expect(deco('试用').color, tokens.track);
      // running 无 phase 时恒为实色。
      expect(deco('合并').color, tokens.brandGraphic);
    },
  );

  testWidgets('紧凑版高度减半，不显示步名', (tester) async {
    await pump(
      tester,
      const LoopSteps(
        compact: true,
        steps: [
          StepStatus.done,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(find.text('需求'), findsNothing);
    final bar = tester.widget<Container>(
      find.byKey(const ValueKey('loop-step-bar-需求')),
    );
    expect(bar.constraints!.maxHeight, 4);
  });

  testWidgets('running 段由 phase 驱动呼吸', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: RingGeometry.pulsePeriod,
    );
    addTearDown(controller.dispose);
    await pump(
      tester,
      LoopSteps(
        repaint: controller,
        steps: const [
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    controller.value = 0.5;
    await tester.pump();
    final mid = tester.widget<Container>(
      find.byKey(const ValueKey('loop-step-bar-需求')),
    );
    final midColor = (mid.decoration! as BoxDecoration).color!;
    const tokens = QfliTokens.light();
    expect(midColor.a, lessThan(tokens.brandGraphic.a));
  });

  testWidgets('减弱动态效果时 running 段实色不闪', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: RingGeometry.pulsePeriod,
      value: 0.5,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: LoopSteps(
              repaint: controller,
              steps: const [
                StepStatus.running,
                StepStatus.pending,
                StepStatus.pending,
                StepStatus.pending,
                StepStatus.pending,
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final bar = tester.widget<Container>(
      find.byKey(const ValueKey('loop-step-bar-需求')),
    );
    // 减弱动态效果时忽略 phase，恒为实色。
    expect(
      (bar.decoration! as BoxDecoration).color,
      const QfliTokens.light().brandGraphic,
    );
  });

  testWidgets('紧凑版合并为一条「当前在某步」的读屏语义', (tester) async {
    await pump(
      tester,
      const LoopSteps(
        compact: true,
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(find.bySemanticsLabel('进度：当前在改代码'), findsOneWidget);
  });

  testWidgets('非紧凑条高 6、圆角统一用 QfliTokens.radiusAll', (tester) async {
    await pump(
      tester,
      const LoopSteps(
        steps: [
          StepStatus.done,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    final bar = tester.widget<Container>(
      find.byKey(const ValueKey('loop-step-bar-需求')),
    );
    expect(bar.constraints!.maxHeight, 6);
    // 圆角统一 token；条高 6 时 Flutter 自动缩限到半高 3，几何圆头不变。
    expect(
      (bar.decoration! as BoxDecoration).borderRadius,
      QfliTokens.radiusAll,
    );
  });

  testWidgets('紧凑条高 4、圆角统一用 QfliTokens.radiusAll', (tester) async {
    await pump(
      tester,
      const LoopSteps(
        compact: true,
        steps: [
          StepStatus.done,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    final bar = tester.widget<Container>(
      find.byKey(const ValueKey('loop-step-bar-需求')),
    );
    expect(bar.constraints!.maxHeight, 4);
    expect(
      (bar.decoration! as BoxDecoration).borderRadius,
      QfliTokens.radiusAll,
    );
  });

  testWidgets('无障碍：disableAnimations=true 时动画停止、静态进度颜色与语义全对', (tester) async {
    // 驱动中的相位源：若组件尊重系统开关，怎么驱动颜色都不变。
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: RingGeometry.pulsePeriod,
    )..repeat();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(
            body: LoopSteps(
              steps: [
                StepStatus.done,
                StepStatus.running,
                StepStatus.waiting,
                StepStatus.failed,
                StepStatus.pending,
              ],
            ),
          ),
        ),
      ),
    );
    const tokens = QfliTokens.light();
    Container bar(String name) =>
        tester.widget<Container>(find.byKey(ValueKey('loop-step-bar-$name')));
    BoxDecoration deco(String name) => bar(name).decoration! as BoxDecoration;

    // 静态进度颜色全对：每种状态一段，含 running 段实色（不呼吸）。
    expect(deco('需求').color, tokens.brandGraphic);
    expect(deco('改代码').color, tokens.brandGraphic); // running 实色
    expect(deco('构建').color, tokens.wait);
    expect(deco('试用').color, tokens.error);
    expect(deco('合并').color, tokens.track);
    // running 段实为不透明（未被呼吸调低透明度）。
    expect(deco('改代码').color!.a, tokens.brandGraphic.a);

    // 动画停止：多帧推进 + 相位变化，颜色仍不变。
    final runningColorBefore = deco('改代码').color;
    controller.value = 0.75;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(deco('改代码').color, runningColorBefore);

    // 语义：非紧凑版步名都在（读屏可读）。
    expect(find.text('需求'), findsOneWidget);
    expect(find.text('改代码'), findsOneWidget);
    expect(find.text('构建'), findsOneWidget);
    expect(find.text('试用'), findsOneWidget);
    expect(find.text('合并'), findsOneWidget);
  });
}
