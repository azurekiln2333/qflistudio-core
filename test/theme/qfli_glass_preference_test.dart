// 玻璃启用判定的纯函数规则与通道集成测试。
//
// 同步规则（resolveQfliGlassEnabled）：
//   1. 用户选 off、系统高对比度、系统降低透明度、低内存：任何平台都纯色。
//   2. HarmonyOS：auto 纯色，只有用户选 on 才模糊。
//   3. Android：API <29 或 API 未知（探针失败/原生未实现/回值无法识别）
//      都纯色，用户选 on 也不放宽（系统能力优先）。
//   4. iOS、未知平台：不读 SDK，按可模糊处理。
//   5. 桌面（Windows / macOS / Linux）：任何偏好都纯色（t15，磨砂已停用）。
//
// 通道契约（probe*）：
//   - `getReduceTransparency`：三端都该实现，缺席/异常/超时/非布尔回 false。
//   - `getSdkInt`：只有安卓有意义，缺席/异常/超时/非 int 回 null（未知）。

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:qfli_studio_core/theme/qfli_glass_preference.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('resolveQfliGlassEnabled Android SDK 门槛', () {
    test('API 29 及以上允许模糊，以下纯色', () {
      for (final (sdk, expected) in [(28, false), (29, true), (35, true)]) {
        final enabled = resolveQfliGlassEnabled(
          preference: QfliGlassPreference.auto,
          highContrast: false,
          reduceTransparency: false,
          operatingSystem: 'android',
          androidSdkInt: sdk,
        );
        expect(enabled, expected, reason: 'API $sdk');
      }
    });

    test('API 未知（null）时 auto 纯色', () {
      final enabled = resolveQfliGlassEnabled(
        preference: QfliGlassPreference.auto,
        highContrast: false,
        reduceTransparency: false,
        operatingSystem: 'android',
        androidSdkInt: null,
      );
      expect(enabled, isFalse);
    });

    test('API 未知或过低时用户选 on 也纯色（系统能力优先）', () {
      for (final sdk in [null, 28]) {
        final enabled = resolveQfliGlassEnabled(
          preference: QfliGlassPreference.on,
          highContrast: false,
          reduceTransparency: false,
          operatingSystem: 'android',
          androidSdkInt: sdk,
        );
        expect(enabled, isFalse, reason: 'API $sdk');
      }
    });
  });

  group('resolveQfliGlassEnabled 平台回退', () {
    test('HarmonyOS auto 纯色，on 才模糊', () {
      for (final os in ['ohos', 'harmonyos']) {
        expect(
          resolveQfliGlassEnabled(
            preference: QfliGlassPreference.auto,
            highContrast: false,
            reduceTransparency: false,
            operatingSystem: os,
          ),
          isFalse,
          reason: '$os auto',
        );
        expect(
          resolveQfliGlassEnabled(
            preference: QfliGlassPreference.on,
            highContrast: false,
            reduceTransparency: false,
            operatingSystem: os,
          ),
          isTrue,
          reason: '$os on',
        );
      }
    });

    test('iOS 与未知平台不读 SDK，按可模糊处理', () {
      for (final os in ['ios', 'fuchsia']) {
        final enabled = resolveQfliGlassEnabled(
          preference: QfliGlassPreference.auto,
          highContrast: false,
          reduceTransparency: false,
          operatingSystem: os,
        );
        expect(enabled, isTrue, reason: os);
      }
    });

    test('桌面平台任何偏好都纯色（t15 磨砂停用）', () {
      for (final os in ['windows', 'macos', 'linux']) {
        for (final preference in QfliGlassPreference.values) {
          final enabled = resolveQfliGlassEnabled(
            preference: preference,
            highContrast: false,
            reduceTransparency: false,
            operatingSystem: os,
          );
          expect(enabled, isFalse, reason: '$os ${preference.name}');
        }
      }
    });
  });

  group('resolveQfliGlassEnabled 全局回退路径', () {
    // 任一条件成立即纯色，且优先于用户偏好与平台能力。
    final overrides = [
      ('高对比度', {'highContrast': true}),
      ('降低透明度', {'reduceTransparency': true}),
      ('低内存', {'lowMemory': true}),
    ];

    for (final (label, flags) in overrides) {
      test('$label覆盖用户选 on 与 Android API 29+', () {
        final enabled = resolveQfliGlassEnabled(
          preference: QfliGlassPreference.on,
          highContrast: flags['highContrast'] ?? false,
          reduceTransparency: flags['reduceTransparency'] ?? false,
          lowMemory: flags['lowMemory'] ?? false,
          operatingSystem: 'android',
          androidSdkInt: 35,
        );
        expect(enabled, isFalse, reason: label);
      });
    }

    test('用户选 off 任何平台都纯色', () {
      for (final os in ['ios', 'android', 'ohos', 'macos']) {
        final enabled = resolveQfliGlassEnabled(
          preference: QfliGlassPreference.off,
          highContrast: false,
          reduceTransparency: false,
          operatingSystem: os,
          androidSdkInt: 35,
        );
        expect(enabled, isFalse, reason: os);
      }
    });
  });

  group('probeReduceTransparency 通道行为', () {
    late MethodChannel channel;

    setUp(() => channel = const MethodChannel('test/accessibility'));
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    void mock(Object? Function(MethodCall) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => handler(call));
    }

    test('读到原生回的布尔值', () async {
      final calls = <MethodCall>[];
      mock((call) {
        calls.add(call);
        return call.method == 'getReduceTransparency' ? true : null;
      });
      expect(await probeReduceTransparency(channel: channel), isTrue);
      expect(calls.single.method, 'getReduceTransparency');

      mock((call) => call.method == 'getReduceTransparency' ? false : null);
      expect(await probeReduceTransparency(channel: channel), isFalse);
    });

    test('缺席、PlatformException、超时、非布尔都回 false', () async {
      // 缺席（无 handler）。
      mock((_) => null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(await probeReduceTransparency(channel: channel), isFalse);

      // PlatformException。
      mock((_) => throw PlatformException(code: 'ERROR'));
      expect(await probeReduceTransparency(channel: channel), isFalse);

      // 超时。
      mock((_) async {
        await Future<void>.delayed(const Duration(seconds: 1));
        return true;
      });
      expect(await probeReduceTransparency(channel: channel), isFalse);

      // 非布尔回值。
      mock((_) => 'yes');
      expect(await probeReduceTransparency(channel: channel), isFalse);
    });
  });

  group('probeAndroidSdkInt 通道行为', () {
    late MethodChannel channel;

    setUp(() => channel = const MethodChannel('test/accessibility'));
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    void mock(Object? Function(MethodCall) handler) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => handler(call));
    }

    test('读到原生回的 int', () async {
      for (final sdk in [28, 29]) {
        mock((call) => call.method == 'getSdkInt' ? sdk : null);
        expect(await probeAndroidSdkInt(channel: channel), sdk);
      }
    });

    test('缺席、PlatformException、非 int 都回 null（未知）', () async {
      // 缺席。
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      expect(await probeAndroidSdkInt(channel: channel), isNull);

      // PlatformException。
      mock((_) => throw PlatformException(code: 'ERROR'));
      expect(await probeAndroidSdkInt(channel: channel), isNull);

      // 非 int 回值：字符串、布尔、浮点、null 都按「读不到」处理。
      for (final bad in ['29', true, 29.5, null]) {
        mock((call) => call.method == 'getSdkInt' ? bad : null);
        expect(
          await probeAndroidSdkInt(channel: channel),
          isNull,
          reason: '$bad',
        );
      }
    });
  });
}
