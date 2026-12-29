// 桌面窗口最小尺寸与窗口位置持久化（所有者第 15 条）。
//
// 只钉三件事：
// - Breakpoints.windowMinWidth / windowMinHeight 的数值（900×560，屏幕可用
//   区域更小时以屏幕为准的限缩在接线方，数值只放 Breakpoints）；
// - SettingsStore.setWindowPlacement 写盘，重开后读回；
// - setWindowPlacement(null, ...) 清掉后持久化里不再带这四个键。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('window_placement_');
  });

  tearDown(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  File storage() => File(p.join(root.path, 'settings.json'));

  Future<SettingsStore> openStore({bool autoDispose = true}) async {
    final store = SettingsStore(storageFile: storage());
    await store.load();
    if (autoDispose) addTearDown(store.dispose);
    return store;
  }

  group('Breakpoints 窗口最小尺寸', () {
    test('最小宽 900、最小高 560', () {
      expect(Breakpoints.windowMinWidth, 900);
      expect(Breakpoints.windowMinHeight, 560);
    });
  });

  group('SettingsStore.setWindowPlacement', () {
    test('默认不带窗口位置', () async {
      final store = await openStore();
      expect(store.windowLeft, isNull);
      expect(store.windowTop, isNull);
      expect(store.windowWidth, isNull);
      expect(store.windowHeight, isNull);
    });

    test('写入后读回同一组值', () async {
      final store = await openStore();
      await store.setWindowPlacement(
        left: 120,
        top: 80,
        width: 1360,
        height: 860,
      );
      expect(store.windowLeft, 120);
      expect(store.windowTop, 80);
      expect(store.windowWidth, 1360);
      expect(store.windowHeight, 860);
    });

    test('写入持久化，重开后读回', () async {
      final first = await openStore(autoDispose: false);
      await first.setWindowPlacement(
        left: 24.5,
        top: 48,
        width: 1100,
        height: 700,
      );
      first.dispose();

      final second = await openStore();
      expect(second.windowLeft, 24.5);
      expect(second.windowTop, 48);
      expect(second.windowWidth, 1100);
      expect(second.windowHeight, 700);
    });

    test('持久化文件里是 windowLeft/Top/Width/Height 四个键', () async {
      final store = await openStore();
      await store.setWindowPlacement(
        left: 10,
        top: 20,
        width: 900,
        height: 560,
      );
      final data = jsonDecode(await storage().readAsString());
      expect(data, isA<Map>());
      expect(data['windowLeft'], 10);
      expect(data['windowTop'], 20);
      expect(data['windowWidth'], 900);
      expect(data['windowHeight'], 560);
    });

    test('清空后持久化里不再带窗口键', () async {
      final store = await openStore();
      await store.setWindowPlacement(
        left: 10,
        top: 20,
        width: 900,
        height: 560,
      );
      await store.setWindowPlacement();
      expect(store.windowLeft, isNull);
      expect(store.windowWidth, isNull);
      final data = jsonDecode(await storage().readAsString());
      expect(data.containsKey('windowLeft'), isFalse);
      expect(data.containsKey('windowTop'), isFalse);
      expect(data.containsKey('windowWidth'), isFalse);
      expect(data.containsKey('windowHeight'), isFalse);
    });

    test('旧设置文件没有窗口键也能读', () async {
      // 不写任何窗口键的旧文件。
      await storage().writeAsString(jsonEncode({'version': 1}));
      final store = await openStore();
      expect(store.windowLeft, isNull);
      expect(store.windowHeight, isNull);
    });

    test('重开后写入不影响其他设置', () async {
      final store = await openStore();
      await store.setWindowPlacement(
        left: 1,
        top: 2,
        width: 1000,
        height: 800,
      );
      final data = jsonDecode(await storage().readAsString());
      // 其他设置键照常落盘，不被窗口位置覆盖。
      expect(data['minimap'], store.minimap);
      expect(data['themeMode'], store.themeMode);
      expect(data['version'], 1);
    });
  });
}
