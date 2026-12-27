@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/qfli_glass_preference.dart';

/// 主题相关两个偏好（玻璃效果、减弱动态效果）在 SettingsStore 层的
/// 持久化与损坏字段回退。
///
/// 范围只到 SettingsStore：load、setGlassPreference、setReduceMotion、
/// effectiveGlassPreference。不碰设置页 UI（延后），也不进 testWidgets
/// 假时钟——文件 I/O 全在普通 test 里用注入的临时文件完成（与
/// widget_test.dart / ai_test.dart 同一套 storageFile fixture）。
void main() {
  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_theme_prefs_');
  });

  tearDownAll(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  /// 每个用例一个独立子目录里的 settings.json，互不污染。
  File settingsFile(String name) =>
      File(p.join(root.path, name, 'settings.json'));

  group('load 默认值', () {
    test('文件不存在时 glassPreference 默认 auto、reduceMotion 默认 false',
        () async {
      final store = SettingsStore(storageFile: settingsFile('missing'));
      addTearDown(store.dispose);
      await store.load();

      expect(store.glassPreference, 'auto');
      expect(store.reduceMotion, isFalse);
      expect(store.effectiveGlassPreference, QfliGlassPreference.auto);
    });
  });

  group('setGlassPreference 持久化', () {
    for (final value in ['on', 'off']) {
      test('保存 $value 写盘并能在新实例重载', () async {
        final file = settingsFile('reload_$value');
        final store = SettingsStore(storageFile: file);
        addTearDown(store.dispose);
        await store.load();
        await store.setGlassPreference(value);
        expect(store.glassPreference, value);

        // 落盘内容可复核。
        final data = jsonDecode(await file.readAsString()) as Map;
        expect(data['glassPreference'], value);

        // 模拟重启：新实例读同一文件。
        final restored = SettingsStore(storageFile: file);
        addTearDown(restored.dispose);
        await restored.load();
        expect(restored.glassPreference, value);
      });
    }

    // auto 是默认值，首次 setGlassPreference('auto') 因同值早退不写盘。
    // 先改成 off 让文件落盘，再改回 auto，才能复核写盘内容。
    test('保存 auto：先改 off 再改回 auto，写盘并能重载', () async {
      final file = settingsFile('reload_auto');
      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();
      await store.setGlassPreference('off');
      await store.setGlassPreference('auto');
      expect(store.glassPreference, 'auto');

      final data = jsonDecode(await file.readAsString()) as Map;
      expect(data['glassPreference'], 'auto');

      final restored = SettingsStore(storageFile: file);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.glassPreference, 'auto');
    });

    test('拒绝无效值且不写盘', () async {
      final file = settingsFile('reject');
      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();

      // setGlassPreference 是 async：内部 throw 返回 errored Future，
      // 同步 expect 捕不到，必须 await expectLater。
      await expectLater(
        store.setGlassPreference('blur'),
        throwsArgumentError,
      );
      expect(store.glassPreference, 'auto');
      expect(await file.exists(), isFalse);
    });

    test('设置相同值不改值也不重复写盘', () async {
      final file = settingsFile('same_value');
      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();

      var notified = 0;
      store.addListener(() => notified++);
      await store.setGlassPreference('auto'); // 已是默认值
      expect(store.glassPreference, 'auto');
      expect(notified, 0);
      // 同值早退，文件不创建。
      expect(await file.exists(), isFalse);
    });
  });

  group('setReduceMotion 持久化', () {
    test('保存 true 写盘并能在新实例重载', () async {
      final file = settingsFile('reduce_reload');
      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();
      await store.setReduceMotion(true);
      expect(store.reduceMotion, isTrue);

      final data = jsonDecode(await file.readAsString()) as Map;
      expect(data['reduceMotion'], isTrue);

      final restored = SettingsStore(storageFile: file);
      addTearDown(restored.dispose);
      await restored.load();
      expect(restored.reduceMotion, isTrue);
    });

    test('设置相同值不重复通知', () async {
      final store = SettingsStore(storageFile: settingsFile('reduce_same'));
      addTearDown(store.dispose);
      await store.load();

      var notified = 0;
      store.addListener(() => notified++);
      await store.setReduceMotion(false); // 已是默认值
      expect(store.reduceMotion, isFalse);
      expect(notified, 0);
    });
  });

  group('effectiveGlassPreference 合并', () {
    test('reduceMotion 开时强制 off，关掉后回到存储值', () async {
      final store = SettingsStore(storageFile: settingsFile('effective'));
      addTearDown(store.dispose);
      await store.load();
      await store.setGlassPreference('on');

      expect(store.effectiveGlassPreference, QfliGlassPreference.on);

      await store.setReduceMotion(true);
      expect(store.effectiveGlassPreference, QfliGlassPreference.off);

      await store.setReduceMotion(false);
      expect(store.effectiveGlassPreference, QfliGlassPreference.on);
    });

    test('reduceMotion 不改 glassPreference 存储值', () async {
      final store = SettingsStore(
        storageFile: settingsFile('reduce_untouched'),
      );
      addTearDown(store.dispose);
      await store.load();
      await store.setGlassPreference('on');
      await store.setReduceMotion(true);

      // 生效值被压成 off，但存储值保持 on。
      expect(store.effectiveGlassPreference, QfliGlassPreference.off);
      expect(store.glassPreference, 'on');
    });
  });

  group('损坏字段回退', () {
    test('非法 glassPreference 回退 auto，其余字段不受影响', () async {
      final file = settingsFile('corrupt_glass');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({'glassPreference': 'frosted', 'reduceMotion': true}),
      );

      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();

      expect(store.glassPreference, 'auto');
      expect(store.reduceMotion, isTrue);
    });

    test('非布尔 reduceMotion 回退 false', () async {
      final file = settingsFile('corrupt_reduce');
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({'reduceMotion': 'yes', 'glassPreference': 'off'}),
      );

      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();

      expect(store.reduceMotion, isFalse);
      expect(store.glassPreference, 'off');
    });

    test('整个文件不是合法 JSON 时用默认值', () async {
      final file = settingsFile('corrupt_json');
      await file.parent.create(recursive: true);
      await file.writeAsString('{ not valid json ');

      final store = SettingsStore(storageFile: file);
      addTearDown(store.dispose);
      await store.load();

      expect(store.glassPreference, 'auto');
      expect(store.reduceMotion, isFalse);
    });
  });
}
