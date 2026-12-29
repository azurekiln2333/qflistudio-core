// setWindowBackdrop 通道封装与 WindowBackdropSync 同步（桌面磨砂背景）。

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
    expect(
      calls.single.arguments,
      <String, Object?>{'material': 'mica', 'dark': true},
    );
  });

  test('原生缺席与报错都被吞掉并回 false，不影响界面', () async {
    // 完全无实现（MissingPluginException）。
    final silent = const MethodChannel('qflistudio/title_bar_silent');
    expect(
      await setWindowBackdrop(
        material: 'mica',
        dark: false,
        channel: silent,
      ),
      isFalse,
    );
    // 原生抛 PlatformException。
    stubBackdrop(error: PlatformException(code: 'UNSUPPORTED'));
    expect(await setWindowBackdrop(material: 'none', dark: false), isFalse);
  });

  testWidgets('WindowBackdropSync 初始化与开关变化各同步一次', (tester) async {
    final calls = stubBackdrop();
    Widget host({required bool frosted}) => MaterialApp(
      home: WindowBackdropSync(
        frosted: frosted,
        dark: false,
        child: const SizedBox.shrink(),
      ),
    );

    await tester.pumpWidget(host(frosted: true));
    await tester.pump();
    expect(calls, hasLength(1));
    expect(
      calls.single.arguments,
      <String, Object?>{'material': 'mica', 'dark': false},
    );

    // 状态不变不重复同步。
    await tester.pumpWidget(host(frosted: true));
    await tester.pump();
    expect(calls, hasLength(1));

    // 关闭磨砂回退 'none'。
    await tester.pumpWidget(host(frosted: false));
    await tester.pump();
    expect(calls, hasLength(2));
    expect(
      calls.last.arguments,
      <String, Object?>{'material': 'none', 'dark': false},
    );
  });

  testWidgets('frostedOf 跟随原生受理结果，缺挂载按 false', (tester) async {
    bool? inside;
    bool? outside;
    // 原生受理：磨砂状态下发。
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
    expect(inside, isTrue);
    expect(outside, isFalse);

    // 原生缺席：磨砂状态收回，界面留在不透明底色。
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
