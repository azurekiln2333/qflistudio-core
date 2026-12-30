import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/plan_card.dart';
import 'package:qfli_studio_core/widgets/pressable_scale.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';

/// 进度卡（design.md § 核心组件 5）。
void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('显示需求目标、当前步名与相对时间', (tester) async {
    await pump(
      tester,
      const PlanCard(
        goal: '把登录页改成薄荷色',
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
        currentStepLabel: '在跑 · 构建',
        elapsedLabel: '2 分钟',
      ),
    );
    expect(find.text('把登录页改成薄荷色'), findsOneWidget);
    expect(find.text('在跑 · 构建 · 2 分钟'), findsOneWidget);
  });

  testWidgets('在跑时显示「停」，点击回调', (tester) async {
    var stopped = false;
    await pump(
      tester,
      PlanCard(
        goal: 'g',
        steps: const [
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
        currentStepLabel: '在跑 · 改代码',
        elapsedLabel: '1 分钟',
        onStop: () => stopped = true,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('plan-card-stop')));
    expect(stopped, isTrue);
  });

  testWidgets('完成后显示「看结果」，点击回调', (tester) async {
    var viewed = false;
    await pump(
      tester,
      PlanCard(
        goal: 'g',
        running: false,
        steps: const [
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
        ],
        currentStepLabel: '已完成',
        elapsedLabel: '5 分钟',
        onViewResult: () => viewed = true,
      ),
    );
    expect(find.text('看结果'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-card-view-result')));
    expect(viewed, isTrue);
  });

  testWidgets('五步条在卡内以紧凑形式出现', (tester) async {
    await pump(
      tester,
      const PlanCard(
        goal: 'g',
        steps: [
          StepStatus.done,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
        currentStepLabel: '在跑',
        elapsedLabel: '1 分钟',
      ),
    );
    // 紧凑版不显示步名。
    expect(find.text('需求'), findsNothing);
    expect(find.byKey(const ValueKey('loop-steps')), findsOneWidget);
  });

  testWidgets('手机按下卡片缩 QfliMotion.pressScale、松开回 1，取消也回 1', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.android),
        home: const Scaffold(
          body: PlanCard(
            goal: 'g',
            steps: [
              StepStatus.running,
              StepStatus.pending,
              StepStatus.pending,
              StepStatus.pending,
              StepStatus.pending,
            ],
            currentStepLabel: '在跑',
            elapsedLabel: '1 分钟',
          ),
        ),
      ),
    );
    double scaleOf() => tester
        .widget<ScaleTransition>(
          find.descendant(
            of: find.byType(PressableScale),
            matching: find.byType(ScaleTransition),
          ),
        )
        .scale
        .value;
    final card = find.byKey(const ValueKey('plan-card'));

    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    await tester.pump(PressableScale.duration);
    expect(scaleOf(), closeTo(PressableScale.pressedScale, 0.001));
    await gesture.up();
    await tester.pump();
    await tester.pump(PressableScale.duration);
    expect(scaleOf(), closeTo(1, 0.001));

    final cancel = await tester.startGesture(tester.getCenter(card));
    await tester.pump();
    await tester.pump(PressableScale.duration);
    expect(scaleOf(), closeTo(PressableScale.pressedScale, 0.001));
    await cancel.cancel();
    await tester.pump();
    await tester.pump(PressableScale.duration);
    expect(scaleOf(), closeTo(1, 0.001));
  });

  testWidgets('200% 文本缩放下目标与按钮上下排不溢出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: PlanCard(
              goal: '一个非常非常长的需求目标需要被省略',
              steps: const [
                StepStatus.running,
                StepStatus.pending,
                StepStatus.pending,
                StepStatus.pending,
                StepStatus.pending,
              ],
              currentStepLabel: '在跑 · 改代码',
              elapsedLabel: '1 分钟',
              onStop: () {},
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
