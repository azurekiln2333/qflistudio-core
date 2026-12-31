// 桌面弹出层局部玻璃（Step 2 单）。
//
// 两条线：
// 1. resolveEnabled 的合成规则：桌面不一刀切纯色（与整窗磨砂的 t15 结论
//    不同），但高对比度、降低透明度、减弱动态、低内存、用户关玻璃都回落实色。
// 2. widget 表面：玻璃态是 card+alpha、1px line 描边、一层柔和阴影、一个
//    sigma<=12 的 BackdropFilter 且带裁剪；实色态没有 BackdropFilter、
//    底色是不透明 card。圆角只有 radiusAll，没有渐变。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_glass_preference.dart';
import 'package:qfli_studio_core/theme/qfli_popup_glass.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

void main() {
  group('resolveEnabled', () {
    bool resolve({
      bool callerEnabled = true,
      QfliGlassPreference preference = QfliGlassPreference.auto,
      bool reduceMotion = false,
      bool highContrast = false,
      bool reduceTransparency = false,
      bool lowMemory = false,
    }) => QfliPopupGlass.resolveEnabled(
      callerEnabled: callerEnabled,
      preference: preference,
      reduceMotion: reduceMotion,
      highContrast: highContrast,
      reduceTransparency: reduceTransparency,
      lowMemory: lowMemory,
    );

    test('默认信号全开：桌面弹出层允许玻璃（不一刀切纯色）', () {
      expect(resolve(), isTrue);
    });

    test('调用方关掉、用户关玻璃、减弱动态、高对比度、降低透明度、低内存都回落', () {
      expect(resolve(callerEnabled: false), isFalse);
      expect(resolve(preference: QfliGlassPreference.off), isFalse);
      expect(resolve(reduceMotion: true), isFalse);
      expect(resolve(highContrast: true), isFalse);
      expect(resolve(reduceTransparency: true), isFalse);
      expect(resolve(lowMemory: true), isFalse);
    });

    test('用户明确开玻璃不受其它 auto 语义影响', () {
      expect(resolve(preference: QfliGlassPreference.on), isTrue);
    });
  });

  group('surface', () {
    Future<void> pump(
      WidgetTester tester, {
      bool highContrast = false,
      bool disableAnimations = false,
    }) async {
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            highContrast: highContrast,
            disableAnimations: disableAnimations,
          ),
          child: MaterialApp(
            theme: AppTheme.light,
            home: const Scaffold(
              body: Center(child: QfliPopupGlass(child: Text('content'))),
            ),
          ),
        ),
      );
      // initState 里探「降低透明度」带了 200ms 超时：把定时器耗完，
      // 测试结束时没有 pending timer。
      await tester.pump(const Duration(milliseconds: 250));
    }

    testWidgets('玻璃态：一个 sigma 12 的 BackdropFilter，card 0.85、描边、阴影、裁剪', (
      tester,
    ) async {
      await pump(tester);
      final tokens = AppTheme.light.extension<QfliTokens>()!;
      final glass = find.byType(QfliPopupGlass);
      Finder inside(Type type) =>
          find.descendant(of: glass, matching: find.byType(type));

      final filter = tester.widget<BackdropFilter>(inside(BackdropFilter));
      // dart:ui 的 ImageFilter 不暴露 sigmaX/sigmaY getter：模糊上限由
      // QfliPopupGlass.sigma 常量保证，这里断言它不超过 12，组件确实用
      // 了它（toString 含 sigma 值）。
      expect(QfliPopupGlass.sigma, lessThanOrEqualTo(12));
      expect(filter.filter.toString(), contains('12.0'));
      expect(inside(ClipRRect), findsWidgets);

      final box = tester.widget<DecoratedBox>(inside(DecoratedBox));
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, tokens.card.withValues(alpha: 0.85));
      expect(decoration.borderRadius, QfliTokens.radiusAll);
      expect((decoration.border! as Border).top.color, tokens.line);
      expect(decoration.boxShadow, QfliPopupGlass.shadows);
      expect(decoration.gradient, isNull);
    });

    testWidgets('高对比度回落实色：无 BackdropFilter、底色不透明 card', (tester) async {
      await pump(tester, highContrast: true);
      final tokens = AppTheme.light.extension<QfliTokens>()!;
      final glass = find.byType(QfliPopupGlass);
      Finder inside(Type type) =>
          find.descendant(of: glass, matching: find.byType(type));

      expect(inside(BackdropFilter), findsNothing);
      final box = tester.widget<DecoratedBox>(inside(DecoratedBox));
      final decoration = box.decoration as BoxDecoration;
      expect(decoration.color, tokens.card);
      // 实色态描边与阴影保留，层次不丢。
      expect(decoration.border, isNotNull);
      expect(decoration.boxShadow, isNotEmpty);
    });

    testWidgets('减弱动态回落实色', (tester) async {
      await pump(tester, disableAnimations: true);
      expect(
        find.descendant(
          of: find.byType(QfliPopupGlass),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
    });
  });
}
