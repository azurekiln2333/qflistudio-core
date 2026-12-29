import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/ui/hub_status.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/pressable_scale.dart';
import 'package:qfli_studio_core/widgets/running_row.dart';

/// 在跑行（components.md「在跑行 RunningRow」、design.md § 用词表）。
void main() {
  Future<void> pump(WidgetTester tester, Widget child) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: child),
      ),
    );
  }

  group('五种状态', () {
    testWidgets('在改：working，detail 给「正在改 文件名」', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r1',
          title: '改登录页',
          status: HarnessSessionStatus.working,
          detail: '正在改 login_page.dart',
          hostLabel: '这台电脑',
        ),
      );
      expect(find.text('改登录页'), findsOneWidget);
      expect(find.text('正在改 login_page.dart'), findsOneWidget);
      expect(find.text('这台电脑'), findsOneWidget);
    });

    testWidgets('构建：working，detail 给「GitHub 正在构建」', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r2',
          title: '改登录页',
          status: HarnessSessionStatus.working,
          detail: 'GitHub 正在构建',
          hostLabel: 'GitHub',
        ),
      );
      expect(find.text('GitHub 正在构建'), findsOneWidget);
    });

    testWidgets('排队：idle，detail 给「排队」', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r3',
          title: '改登录页',
          status: HarnessSessionStatus.idle,
          detail: '排队',
        ),
      );
      expect(find.text('排队'), findsOneWidget);
    });

    testWidgets('停在存好的地方：idle，detail 给「停在存好的地方」', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r4',
          title: '改登录页',
          status: HarnessSessionStatus.idle,
          detail: '停在存好的地方',
        ),
      );
      expect(find.text('停在存好的地方'), findsOneWidget);
    });

    testWidgets('断线：exited，detail 给「断线」', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r5',
          title: '改登录页',
          status: HarnessSessionStatus.exited,
          detail: '断线',
        ),
      );
      expect(find.text('断线'), findsOneWidget);
    });
  });

  group('动作反馈', () {
    testWidgets('working 且给 onStop：显示停按钮，点击回调', (tester) async {
      var stopped = false;
      await pump(
        tester,
        RunningRow(
          rowKey: 'r6',
          title: 't',
          status: HarnessSessionStatus.working,
          onStop: () => stopped = true,
        ),
      );
      expect(find.byKey(const ValueKey('running-row-stop-r6')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('running-row-stop-r6')));
      expect(stopped, isTrue);
    });

    testWidgets('exited 且给 onReconnect：显示重连按钮，点击回调', (tester) async {
      var reconnected = false;
      await pump(
        tester,
        RunningRow(
          rowKey: 'r7',
          title: 't',
          status: HarnessSessionStatus.exited,
          onReconnect: () => reconnected = true,
        ),
      );
      expect(
        find.byKey(const ValueKey('running-row-reconnect-r7')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('running-row-reconnect-r7')));
      expect(reconnected, isTrue);
    });

    testWidgets('working 不给 onStop：不显示停按钮', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r8',
          title: 't',
          status: HarnessSessionStatus.working,
        ),
      );
      expect(find.byKey(const ValueKey('running-row-stop-r8')), findsNothing);
    });

    testWidgets('手机按下缩 QfliMotion.pressScale、松开回 1，取消也回 1', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light.copyWith(platform: TargetPlatform.android),
          home: const Scaffold(
            body: RunningRow(
              rowKey: 'press',
              title: 't',
              status: HarnessSessionStatus.working,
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
      final row = find.byKey(const ValueKey('running-row-press'));

      final gesture = await tester.startGesture(tester.getCenter(row));
      await tester.pump();
      await tester.pump(PressableScale.duration);
      expect(scaleOf(), closeTo(PressableScale.pressedScale, 0.001));
      await gesture.up();
      await tester.pump();
      await tester.pump(PressableScale.duration);
      expect(scaleOf(), closeTo(1, 0.001));

      final cancel = await tester.startGesture(tester.getCenter(row));
      await tester.pump();
      await tester.pump(PressableScale.duration);
      expect(scaleOf(), closeTo(PressableScale.pressedScale, 0.001));
      await cancel.cancel();
      await tester.pump();
      await tester.pump(PressableScale.duration);
      expect(scaleOf(), closeTo(1, 0.001));
    });

    testWidgets('按下底色来自唯一 QfliTokens.ink', (tester) async {
      await pump(
        tester,
        RunningRow(
          rowKey: 'r16',
          title: 't',
          status: HarnessSessionStatus.idle,
          onTap: () {},
        ),
      );
      final ink = tester.widget<InkWell>(find.byType(InkWell));
      const tokens = QfliTokens.light();
      expect(
        ink.overlayColor?.resolve(<WidgetState>{WidgetState.pressed}),
        tokens.ink.withValues(alpha: 0.10),
      );
    });

    testWidgets('点击行触发 onTap', (tester) async {
      var tapped = false;
      await pump(
        tester,
        RunningRow(
          rowKey: 'r9',
          title: 't',
          status: HarnessSessionStatus.idle,
          onTap: () => tapped = true,
        ),
      );
      await tester.tap(find.byKey(const ValueKey('running-row-r9')));
      expect(tapped, isTrue);
    });
  });

  group('行高与圆角', () {
    testWidgets('默认行高至少 48，紧凑行高至少 32', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r10',
          title: 't',
          status: HarnessSessionStatus.idle,
        ),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('running-row-r10'))).height,
        greaterThanOrEqualTo(48),
      );

      await pump(
        tester,
        const RunningRow(
          rowKey: 'r10',
          title: 't',
          status: HarnessSessionStatus.idle,
          dense: true,
        ),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('running-row-r10'))).height,
        greaterThanOrEqualTo(32),
      );
    });

    testWidgets('状态圆点 10x10，颜色与 hub_status 固定语义色一致', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r11',
          title: 't',
          status: HarnessSessionStatus.working,
        ),
      );
      final dot = tester.widget<Container>(
        find.byKey(const ValueKey('running-row-dot-r11')),
      );
      expect(dot.constraints!.maxWidth, 10);
      expect(dot.constraints!.maxHeight, 10);
      final decoration = dot.decoration! as BoxDecoration;
      expect(decoration.shape, BoxShape.circle);
      expect(
        decoration.color,
        harnessStatusDotColor(HarnessSessionStatus.working),
      );
    });
  });

  group('副标题', () {
    testWidgets('host、目录、相对时间拼成一行，一行省略', (tester) async {
      final updatedAt = DateTime.now().subtract(const Duration(minutes: 2));
      await pump(
        tester,
        RunningRow(
          rowKey: 'r12',
          title: 't',
          status: HarnessSessionStatus.working,
          hostLabel: '这台电脑',
          directoryLabel: 'qflistudio-core',
          updatedAt: updatedAt,
        ),
      );
      final subtitle = tester.widget<Text>(
        find.byKey(const ValueKey('running-row-subtitle-r12')),
      );
      expect(subtitle.data, contains('这台电脑'));
      expect(subtitle.data, contains('qflistudio-core'));
      expect(subtitle.maxLines, 1);
      expect(subtitle.overflow, TextOverflow.ellipsis);
    });

    testWidgets('缺省状态字用 harnessStatusLabel', (tester) async {
      await pump(
        tester,
        const RunningRow(
          rowKey: 'r13',
          title: 't',
          status: HarnessSessionStatus.working,
        ),
      );
      expect(
        find.text(harnessStatusLabel(HarnessSessionStatus.working)),
        findsOneWidget,
      );
    });

    testWidgets('200% 文本缩放下长标题与副标题不溢出', (tester) async {
      final updatedAt = DateTime.now().subtract(const Duration(minutes: 2));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: RunningRow(
                rowKey: 'r14',
                title: '一个非常非常长的在跑任务标题需要被省略',
                status: HarnessSessionStatus.working,
                detail: '正在改 login_page.dart',
                hostLabel: '这台电脑',
                directoryLabel: 'qflistudio-core',
                updatedAt: updatedAt,
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('多按钮并列时 200% 窄屏不溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: RunningRow(
                rowKey: 'r15',
                title: '一个很长很长的在跑任务名字',
                status: HarnessSessionStatus.working,
                detail: '正在改某个文件',
                onStop: () {},
                onDetails: () {},
              ),
            ),
          ),
        ),
      );
      // 停与详情两个按钮同时存在。
      expect(
        find.byKey(const ValueKey('running-row-stop-r15')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('running-row-details-r15')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
