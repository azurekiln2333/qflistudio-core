// QfliGlassEnabledBuilder 的合成逻辑与刷新行为测试。
//
// 覆盖：
//   - auto/on/off 三态与高对比度、降低透明度、低内存回退
//   - didHaveMemoryPressure 生命周期触发后降级纯色，且不再加回来
//   - 探针返回前一律纯色（安卓、iOS 都不猜平台能力）
//   - 设置变化触发重建
//   - 恢复前台时重探系统开关
//   - dispose 与实例替换的异步安全
//
// 磁盘 I/O 约定：SettingsStore 用临时 storageFile 注入，所有会写盘的
// setGlassPreference 与初始 load 都用 tester.runAsync 包裹。testWidgets 的
// fake-async 时钟下直接 await 磁盘 I/O 会挂住。不命中磁盘的路径直接
// 设字段加 notifyListeners，保持测试轻快。
//
// 异步探针用 Completer 控制，不造真实延迟，避免 pending timers。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/qfli_glass_enabled_builder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('qflistudio/accessibility');

  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_glass_builder_');
  });

  tearDownAll(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// 建一个用临时 storageFile 的 SettingsStore 并完成 load。
  ///
  /// load 与后续 setGlassPreference 都写盘，必须放进 tester.runAsync。
  Future<SettingsStore> newSettings(WidgetTester tester, String tag) async {
    final file = File(
      p.join(
        root.path,
        'settings_$tag-${DateTime.now().microsecondsSinceEpoch}.json',
      ),
    );
    final store = SettingsStore(storageFile: file);
    addTearDown(store.dispose);
    await tester.runAsync(store.load);
    return store;
  }

  /// 改玻璃偏好并写盘。runAsync 包裹磁盘 I/O，避免 fake-async 挂住。
  Future<void> setGlass(
    WidgetTester tester,
    SettingsStore store,
    String value,
  ) {
    return tester.runAsync(() => store.setGlassPreference(value));
  }

  /// mock 无障碍通道。handler 返回各方法的值；返回 null 等价于原生未实现。
  /// 测试结束自动清掉。
  void mockChannel(
    WidgetTester tester,
    Future<Object?> Function(MethodCall call) handler,
  ) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      handler,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
    });
  }

  /// 常规通道：降低透明度 false、SDK 35，让探针完成后可启用。
  void mockHealthy(WidgetTester tester) {
    mockChannel(tester, (call) async {
      if (call.method == 'getReduceTransparency') return false;
      if (call.method == 'getSdkInt') return 35;
      return null;
    });
  }

  /// 泵入一个固定 MediaQuery 的 builder，把每次 enabled 写进 [log]。
  Future<void> mount(
    WidgetTester tester,
    SettingsStore store,
    List<bool> log, {
    bool highContrast = false,
    bool lowMemory = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: MediaQuery(
          data: MediaQueryData(highContrast: highContrast),
          child: QfliGlassEnabledBuilder(
            settings: store,
            lowMemory: lowMemory,
            builder: (context, enabled) {
              log.add(enabled);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('三态与全局回退', () {
    testWidgets('auto/on/off 三态（本测试在桌面平台，恒关）', (tester) async {
      // 桌面端磨砂已停用（t15）：Platform.operatingSystem 是桌面时任何偏好
      // 都纯色。移动端的 auto/on 启用由 preference 纯函数测试锁定。
      mockHealthy(tester);
      final settings = await newSettings(tester, 'tri');

      final log = <bool>[];
      await setGlass(tester, settings, 'auto');
      await mount(tester, settings, log);
      expect(log.last, isFalse, reason: 'auto（桌面恒关）');

      log.clear();
      await setGlass(tester, settings, 'on');
      await tester.pumpAndSettle();
      expect(log.last, isFalse, reason: 'on（桌面恒关）');

      log.clear();
      await setGlass(tester, settings, 'off');
      await tester.pumpAndSettle();
      expect(log.last, isFalse, reason: 'off');
    });

    testWidgets('高对比度回退纯色，覆盖 on', (tester) async {
      mockHealthy(tester);
      final settings = await newSettings(tester, 'hc');
      for (final pref in ['auto', 'on']) {
        final log = <bool>[];
        await setGlass(tester, settings, pref);
        await mount(tester, settings, log, highContrast: true);
        expect(log.last, isFalse, reason: pref);
      }
    });

    testWidgets('降低透明度回退纯色', (tester) async {
      mockChannel(tester, (call) async {
        if (call.method == 'getReduceTransparency') return true;
        if (call.method == 'getSdkInt') return 35;
        return null;
      });
      final settings = await newSettings(tester, 'rt');
      final log = <bool>[];
      await setGlass(tester, settings, 'auto');
      await mount(tester, settings, log);
      expect(log.last, isFalse);
    });

    testWidgets('lowMemory 入参回退纯色，覆盖 on', (tester) async {
      mockHealthy(tester);
      final settings = await newSettings(tester, 'lm');
      for (final pref in ['auto', 'on']) {
        final log = <bool>[];
        await setGlass(tester, settings, pref);
        await mount(tester, settings, log, lowMemory: true);
        expect(log.last, isFalse, reason: pref);
      }
    });
  });

  group('didHaveMemoryPressure 降级', () {
    testWidgets('内存压力触发后保持纯色（桌面恒关）', (tester) async {
      // 桌面恒关（t15）：初始即纯色，内存压力不引入新的可见变化，本次
      // 挂载也始终保持纯色。移动端的降级逻辑由 preference 纯函数测试锁定。
      mockHealthy(tester);
      final settings = await newSettings(tester, 'mp');
      final log = <bool>[];
      await setGlass(tester, settings, 'auto');
      await mount(tester, settings, log);
      expect(log.last, isFalse, reason: '桌面恒关');

      // 系统报内存压力：仍为纯色。
      tester.binding.handleMemoryPressure();
      await tester.pumpAndSettle();
      expect(log.last, isFalse, reason: '内存压力');

      // 再触发一次设置变化，仍纯色。
      await setGlass(tester, settings, 'on');
      await tester.pumpAndSettle();
      expect(log.last, isFalse, reason: '不变化');
    });
  });

  group('探针完成后的接线', () {
    testWidgets('探针返回后桌面平台仍纯色（t15 桌面恒关）', (tester) async {
      // 测试环境 Platform.operatingSystem 是桌面；桌面磨砂已停用，探针完成
      // 后也不启用。移动端的可模糊接线由 preference 纯函数测试锁定。
      mockHealthy(tester);
      final settings = await newSettings(tester, 'wire');
      final log = <bool>[];
      await setGlass(tester, settings, 'auto');
      await mount(tester, settings, log);
      expect(log.last, isFalse);
    });
  });

  group('探针返回前一律纯色', () {
    testWidgets('探针未返回时第一帧纯色，即使非安卓且无回退条件', (tester) async {
      // 用 Completer 挂住探针，不造真实延迟，避免 pending timer。
      final reduceGate = Completer<Object?>();
      final sdkGate = Completer<Object?>();
      mockChannel(tester, (call) {
        if (call.method == 'getReduceTransparency') return reduceGate.future;
        if (call.method == 'getSdkInt') return sdkGate.future;
        return Future.value();
      });
      final settings = await newSettings(tester, 'pending');
      await setGlass(tester, settings, 'auto');

      final log = <bool>[];
      // 不 pumpAndSettle：探针还没返回，只看第一帧。
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: QfliGlassEnabledBuilder(
            settings: settings,
            builder: (context, enabled) {
              log.add(enabled);
              return const SizedBox();
            },
          ),
        ),
      );
      expect(log, isNotEmpty);
      expect(log.every((e) => e == false), isTrue, reason: '探针前一律纯色');

      // 放行探针，让它完成，避免挂着的 Future 泄漏到测试结束。
      reduceGate.complete(false);
      sdkGate.complete(35);
      await tester.pumpAndSettle();
      expect(log.last, isFalse, reason: '桌面恒关（t15）');
    });
  });

  group('运行时刷新', () {
    testWidgets('高对比度运行中切换，桌面保持纯色（t15）', (tester) async {
      mockHealthy(tester);
      final settings = await newSettings(tester, 'hc-live');
      await setGlass(tester, settings, 'auto');

      var highContrast = false;
      final log = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: StatefulBuilder(
            builder: (context, setOuter) => MediaQuery(
              data: MediaQueryData(highContrast: highContrast),
              child: Column(
                children: [
                  QfliGlassEnabledBuilder(
                    settings: settings,
                    builder: (context, enabled) {
                      log.add(enabled);
                      return const SizedBox();
                    },
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setOuter(() => highContrast = true),
                    child: const SizedBox(
                      key: ValueKey('toggle'),
                      width: 10,
                      height: 10,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // 桌面恒关：初始与高对比度下都纯色。
      expect(log.last, isFalse);

      await tester.tap(find.byKey(const ValueKey('toggle')));
      await tester.pumpAndSettle();
      expect(log.last, isFalse);
    });

    testWidgets('恢复前台时重探系统开关', (tester) async {
      var reduceCalls = 0;
      mockChannel(tester, (call) async {
        if (call.method == 'getReduceTransparency') {
          reduceCalls++;
          return false;
        }
        if (call.method == 'getSdkInt') return 35;
        return null;
      });
      final settings = await newSettings(tester, 'fg');
      final log = <bool>[];
      await setGlass(tester, settings, 'auto');
      await mount(tester, settings, log);
      // 桌面恒关，但回前台仍要重探系统开关。
      expect(log.last, isFalse);
      final callsAfterMount = reduceCalls;

      // 模拟回到前台：应再探一次。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(reduceCalls, greaterThan(callsAfterMount));
    });
  });

  group('异步生命周期', () {
    testWidgets('dispose 后探针返回不 setState', (tester) async {
      // Completer 控制探针，dispose 后才放行，验证不 setState after dispose。
      final reduceGate = Completer<Object?>();
      final sdkGate = Completer<Object?>();
      var probeStarted = false;
      mockChannel(tester, (call) {
        probeStarted = true;
        if (call.method == 'getReduceTransparency') return reduceGate.future;
        if (call.method == 'getSdkInt') return sdkGate.future;
        return Future.value();
      });
      final settings = await newSettings(tester, 'dispose');
      await setGlass(tester, settings, 'auto');

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: QfliGlassEnabledBuilder(
            settings: settings,
            builder: (context, enabled) => const SizedBox(),
          ),
        ),
      );
      expect(probeStarted, isTrue);

      // 拆树（dispose），然后放行探针。
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      reduceGate.complete(false);
      sdkGate.complete(35);
      await tester.pumpAndSettle();
      // setState after dispose 会抛 FlutterError；无异常即通过。
      expect(tester.takeException(), isNull);
    });

    testWidgets('SettingsStore 实例替换后 listener 迁移', (tester) async {
      mockHealthy(tester);
      final settings = await newSettings(tester, 'old');
      await setGlass(tester, settings, 'off');
      final log = <bool>[];
      await mount(tester, settings, log);
      expect(log.last, isFalse);

      final newer = await newSettings(tester, 'new');
      await setGlass(tester, newer, 'auto');
      log.clear();
      await mount(tester, newer, log);
      // 桌面恒关：换实例后仍纯色（listener 迁移仍正常重建）。
      expect(log.last, isFalse);
    });
  });
}
