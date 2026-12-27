@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

/// 应用内「减弱动态效果」设置 → MediaQuery.disableAnimations（app.dart）。
///
/// design.md 动效表「减弱」列：应用内设置开启后，动画改淡入淡出，玻璃
/// 强制纯色（后者由 SettingsStore.effectiveGlassPreference 与
/// QfliGlassEnabledBuilder 合并，已在 settings_reduce_motion_test.dart
/// 覆盖）。本文件只验证 app.dart 的 MaterialApp.builder 把设置真实送进
/// Navigator 子树的 MediaQuery，与系统开关是叠加（OR）而不是覆盖，且
/// 不改动玻璃偏好的存储值与高对比度行为。
///
/// 不做文件 I/O、不走 path provider：SettingsStore 直接内存赋值，
/// ready 置 false 让首页停在 SplashScreen，不启动 GitHub 或首页。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 泵入 QfliApp 并捕获 Navigator 子树里的 MediaQuery。
  ///
  /// [reduceMotion] 直接写内存 SettingsStore，不落盘；
  /// [platformDisableAnimations] 与 [highContrast] 注入到 QfliApp 之上的
  /// MediaQuery，模拟系统开关。ready 为 false，应用停在 SplashScreen，
  /// 只测 builder 接线，不触碰首页与 GitHub 恢复。
  Future<({bool disableAnimations, bool highContrast, SettingsStore settings})>
  pumpApp(
    WidgetTester tester, {
    bool reduceMotion = false,
    bool platformDisableAnimations = false,
    bool highContrast = false,
  }) async {
    final settings = SettingsStore()..reduceMotion = reduceMotion;
    addTearDown(settings.dispose);
    final store = ProjectStore();
    addTearDown(store.dispose);
    final auth = AuthStore();
    addTearDown(auth.dispose);

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          disableAnimations: platformDisableAnimations,
          highContrast: highContrast,
        ),
        child: QfliApp(
          formFactor: AppFormFactor.phone,
          ready: ValueNotifier(false),
          store: store,
          auth: auth,
          settings: settings,
        ),
      ),
    );
    await tester.pump();
    final context = tester.element(find.byType(Navigator).first);
    return (
      disableAnimations: MediaQuery.disableAnimationsOf(context),
      highContrast: MediaQuery.highContrastOf(context),
      settings: settings,
    );
  }

  group('reduce-motion → MediaQuery.disableAnimations', () {
    testWidgets('默认关：disableAnimations 跟随系统 false', (tester) async {
      final result = await pumpApp(tester);
      expect(result.disableAnimations, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('应用内开启后 disableAnimations 为 true', (tester) async {
      final result = await pumpApp(tester, reduceMotion: true);
      expect(result.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统开启时也 true（叠加，不覆盖）', (tester) async {
      final result = await pumpApp(tester, platformDisableAnimations: true);
      expect(result.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统开 + 应用关：保持 true', (tester) async {
      final result = await pumpApp(
        tester,
        platformDisableAnimations: true,
        reduceMotion: false,
      );
      expect(result.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统关 + 应用开：true', (tester) async {
      final result = await pumpApp(
        tester,
        platformDisableAnimations: false,
        reduceMotion: true,
      );
      expect(result.disableAnimations, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('运行时切换设置，MediaQuery 跟随', (tester) async {
      final result = await pumpApp(tester);
      expect(result.disableAnimations, isFalse);

      await result.settings.setReduceMotion(true);
      await tester.pump();
      expect(
        MediaQuery.disableAnimationsOf(
          tester.element(find.byType(Navigator).first),
        ),
        isTrue,
      );

      await result.settings.setReduceMotion(false);
      await tester.pump();
      expect(
        MediaQuery.disableAnimationsOf(
          tester.element(find.byType(Navigator).first),
        ),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('不改玻璃偏好与高对比度', () {
    testWidgets('开启减弱动态不改 glassPreference 存储值', (tester) async {
      final result = await pumpApp(tester, reduceMotion: true);
      expect(result.settings.glassPreference, 'auto');
      expect(tester.takeException(), isNull);
    });

    testWidgets('高对比度原样透传', (tester) async {
      final result = await pumpApp(tester, highContrast: true);
      expect(result.highContrast, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
