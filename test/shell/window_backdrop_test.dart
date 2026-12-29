// setWindowBackdrop 通道封装与 WindowBackdropSync 同步（桌面磨砂已停用，
// 只发 material: 'none' 同步深浅色，frostedOf 恒为 false）。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/shell/window_title_bar.dart';

bool? _lastFrosted;

class _FrostedProbe extends StatelessWidget {
  const _FrostedProbe();

  @override
  Widget build(BuildContext context) {
    _lastFrosted = WindowBackdropSync.frostedOf(context);
    return const SizedBox.shrink();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// 记录真实通道上的调用，可注入原生错误。
  List<MethodCall> stubBackdrop({Object? error}) {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(qfliTitleBarChannel, (call) async {
      calls.add(call);
      if (error != null) throw error;
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(qfliTitleBarChannel, null);
    });
    return calls;
  }

  test('setWindowBackdrop 发出材质与深浅参数', () async {
    final calls = stubBackdrop();
    final ok = await setWindowBackdrop(material: 'mica', dark: true);
    expect(ok, isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'setWindowBackdrop');
    expect(calls.single.arguments, <String, Object?>{
      'material': 'mica',
      'dark': true,
    });
  });

  test('原生缺席与报错都被吞掉并回 false，不影响界面', () async {
    // 完全无实现（MissingPluginException）。
    final silent = const MethodChannel('qflistudio/title_bar_silent');
    expect(
      await setWindowBackdrop(material: 'mica', dark: false, channel: silent),
      isFalse,
    );
    // 原生抛 PlatformException。
    stubBackdrop(error: PlatformException(code: 'UNSUPPORTED'));
    expect(await setWindowBackdrop(material: 'none', dark: false), isFalse);
  });

  testWidgets('WindowBackdropSync 初始化与深色变化各发一次 material none', (
    tester,
  ) async {
    final calls = stubBackdrop();
    Widget host({required bool dark}) => MaterialApp(
      home: WindowBackdropSync(
        frosted: true,
        dark: dark,
        child: const SizedBox.shrink(),
      ),
    );

    await tester.pumpWidget(host(dark: false));
    await tester.pump();
    expect(calls, hasLength(1));
    expect(calls.single.arguments, <String, Object?>{
      'material': 'none',
      'dark': false,
    });

    // 深色开关变化再同步一次；材质始终是 'none'，不因 frosted 入参发
    // 'mica'（桌面磨砂已停用，t15）。
    await tester.pumpWidget(host(dark: true));
    await tester.pump();
    expect(calls, hasLength(2));
    expect(calls.last.arguments, <String, Object?>{
      'material': 'none',
      'dark': true,
    });
  });

  testWidgets('frostedOf 恒为 false：runner 受理也不走半透明分支', (
    tester,
  ) async {
    bool? inside;
    bool? outside;
    // 原生受理（通道返回成功）：磨砂状态也不下发。
    stubBackdrop();
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            WindowBackdropSync(
              frosted: true,
              dark: false,
              child: Builder(
                builder: (context) {
                  inside = WindowBackdropSync.frostedOf(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
            Builder(
              builder: (context) {
                outside = WindowBackdropSync.frostedOf(context);
                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(inside, isFalse);
    expect(outside, isFalse);

    // 原生缺席：同样恒 false，界面留在不透明底色。
    messenger.setMockMethodCallHandler(qfliTitleBarChannel, null);
    await tester.pumpWidget(
      const MaterialApp(
        home: WindowBackdropSync(
          key: ValueKey('unsupported'),
          frosted: true,
          dark: false,
          child: _FrostedProbe(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(_lastFrosted, isFalse);
  });
}
