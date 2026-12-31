// 统一按压反馈（design.md「按下」（数值统一走 QfliMotion.pressScale）：手机缩到 QfliMotion.pressScale，松开 / 取消回 1；
// 桌面只保留 pressed overlay 不缩）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/pressable_scale.dart';

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    TargetPlatform platform = TargetPlatform.android,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: platform),
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  /// 读 ScaleTransition 当前缩放。
  double scaleOf(WidgetTester tester) {
    final transition = tester.widget<ScaleTransition>(
      find.descendant(
        of: find.byType(PressableScale),
        matching: find.byType(ScaleTransition),
      ),
    );
    return transition.scale.value;
  }

  testWidgets('手机：按下缩到 QfliMotion.pressScale，松开回 1', (tester) async {
    await pump(
      tester,
      const PressableScale(child: SizedBox(width: 100, height: 100)),
    );
    expect(scaleOf(tester), 1);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    await tester.pump();
    await tester.pump(PressableScale.duration);
    // 按下动画完成后缩到 QfliMotion.pressScale。
    expect(scaleOf(tester), closeTo(PressableScale.pressedScale, 0.001));

    await gesture.up();
    await tester.pump();
    await tester.pump(PressableScale.duration);
    // 松开回 1。
    expect(scaleOf(tester), closeTo(1, 0.001));
  });

  testWidgets('手机：长按替换项目行后松手或取消都不再驱动动画', (tester) async {
    for (final cancel in [false, true]) {
      await pump(
        tester,
        const PressableScale(child: SizedBox(width: 100, height: 100)),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(PressableScale)),
      );
      await tester.pump(PressableScale.duration);
      await pump(tester, const SizedBox.shrink());
      expect(find.byType(PressableScale), findsNothing);
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('手机：取消手势回 1', (tester) async {
    await pump(
      tester,
      const PressableScale(child: SizedBox(width: 100, height: 100)),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    await tester.pump();
    await tester.pump(PressableScale.duration);
    expect(scaleOf(tester), closeTo(PressableScale.pressedScale, 0.001));

    await gesture.cancel();
    await tester.pump();
    await tester.pump(PressableScale.duration);
    // 取消也回 1。
    expect(scaleOf(tester), closeTo(1, 0.001));
  });

  testWidgets('手机：减弱动态效果时按下不缩放', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(
              child: PressableScale(child: SizedBox(width: 100, height: 100)),
            ),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    await tester.pump();
    final target = find.byType(PressableScale);
    expect(
      find.descendant(of: target, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    await gesture.up();
    await tester.pump();
    expect(tester.getSize(target), const Size.square(100));
  });

  testWidgets('桌面：不包 ScaleTransition，按下不缩放', (tester) async {
    await pump(
      tester,
      const PressableScale(child: SizedBox(width: 100, height: 100)),
      platform: TargetPlatform.windows,
    );
    // 桌面直接返回 child，不包指针监听与缩放。
    expect(
      find.descendant(
        of: find.byType(PressableScale),
        matching: find.byType(ScaleTransition),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(PressableScale),
        matching: find.byType(Listener),
      ),
      findsNothing,
    );
  });
}
