import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/pressable_scale.dart';
import 'package:qfli_studio_core/widgets/waiting_card.dart';

/// 等你卡（design.md § 核心组件 3）。
void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  testWidgets('等试卡：标题、截图、主按钮亮色、撤销窗口 6 秒', (tester) async {
    var primaryTapped = false;
    await pump(
      tester,
      WaitingCard(
        title: '等你试试',
        kind: WaitingCardContentKind.screenshot,
        screenshot: const SizedBox(width: 100, height: 60),
        onPrimary: () => primaryTapped = true,
        onSecondary: () {},
        secondaryLabel: '先看构建',
      ),
    );
    expect(find.text('等你试试'), findsOneWidget);
    expect(find.byKey(const ValueKey('waiting-card')), findsOneWidget);
    await tester.tap(find.text('点对了'));
    expect(primaryTapped, isTrue);
    expect(WaitingCard.undoWindowSeconds, 6);
  });

  testWidgets('处理中：按钮置灰，主按钮变「处理中…」', (tester) async {
    var tapped = false;
    await pump(
      tester,
      WaitingCard(
        title: '等你试试',
        kind: WaitingCardContentKind.screenshot,
        state: WaitingCardState.processing,
        onPrimary: () => tapped = true,
      ),
    );
    expect(find.text('处理中…'), findsOneWidget);
    await tester.tap(find.text('处理中…'), warnIfMissed: false);
    expect(tapped, isFalse);
  });

  testWidgets('撤销倒计时：显示「撤销（N）」，可点撤销', (tester) async {
    var undoTapped = false;
    await pump(
      tester,
      WaitingCard(
        title: '合并完成',
        kind: WaitingCardContentKind.screenshot,
        state: WaitingCardState.undoing,
        undoSeconds: 4,
        onUndo: () => undoTapped = true,
      ),
    );
    expect(find.text('撤销（4）'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('waiting-card-undo')));
    expect(undoTapped, isTrue);
  });

  testWidgets('没过卡：显示失败日志与「重新构建」', (tester) async {
    var expandTapped = false;
    var retries = 0;
    await pump(
      tester,
      WaitingCard(
        title: '构建没过',
        kind: WaitingCardContentKind.failureLog,
        failureLines: const ['error: undefined symbol', 'note: see log'],
        onExpandFailure: () => expandTapped = true,
        onPrimary: () => retries++,
      ),
    );
    expect(find.text('构建没过'), findsOneWidget);
    expect(find.text('error: undefined symbol'), findsOneWidget);
    expect(find.text('重新构建'), findsOneWidget);
    await tester.tap(find.text('展开全文'));
    expect(expandTapped, isTrue);
    await tester.tap(find.text('重新构建'));
    expect(retries, 1);
  });

  testWidgets('等选卡：选项横排，每个可点', (tester) async {
    var picked = -1;
    await pump(
      tester,
      WaitingCard(
        title: '选个方向',
        kind: WaitingCardContentKind.options,
        options: [
          WaitingCardOption(label: '方案 A', onTap: () => picked = 0),
          WaitingCardOption(label: '方案 B', onTap: () => picked = 1),
        ],
      ),
    );
    await tester.tap(find.text('方案 B'));
    expect(picked, 1);
  });

  testWidgets('卡片宽度不超过 560', (tester) async {
    await pump(
      tester,
      const WaitingCard(title: '等你', kind: WaitingCardContentKind.screenshot),
    );
    final size = tester.getSize(find.byKey(const ValueKey('waiting-card')));
    expect(size.width, lessThanOrEqualTo(560));
  });

  testWidgets('卡片圆角与描边用统一 8px 与 line 色', (tester) async {
    await pump(
      tester,
      const WaitingCard(title: '等你', kind: WaitingCardContentKind.screenshot),
    );
    final card = tester.widget<Card>(
      find.byKey(const ValueKey('waiting-card')),
    );
    final shape = card.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, QfliTokens.radiusAll);
    expect(shape.side.color, const QfliTokens.light().line);
  });

  testWidgets('200% 文本缩放下标题与按钮不溢出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: WaitingCard(
              title: '等你试试这个非常非常长的标题',
              kind: WaitingCardContentKind.screenshot,
              onPrimary: () {},
              onSecondary: () {},
              secondaryLabel: '先看构建',
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机按下卡片缩 QfliMotion.pressScale、松开回 1，取消也回 1', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light.copyWith(platform: TargetPlatform.android),
        home: const Scaffold(
          body: WaitingCard(
            title: '等你试试',
            kind: WaitingCardContentKind.screenshot,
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
    final card = find.byKey(const ValueKey('waiting-card'));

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

  testWidgets('options 内容 200% 下多个选项按钮换行不溢出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: WaitingCard(
              title: '选个方向',
              kind: WaitingCardContentKind.options,
              options: [
                WaitingCardOption(label: '先优化首页加载速度', onTap: () {}),
                WaitingCardOption(label: '先修崩溃问题', onTap: () {}),
                WaitingCardOption(label: '两个都要做', onTap: () {}),
              ],
              onPrimary: () {},
            ),
          ),
        ),
      ),
    );
    expect(find.text('先优化首页加载速度'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
