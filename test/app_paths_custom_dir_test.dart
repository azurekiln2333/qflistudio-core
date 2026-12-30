@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/recycle_bin.dart';

/// 桌面自定义数据目录与回收站目录（storage_override.json）。
///
/// 校验：可写目录落盘并被 storageDirectory() 优先采用、不可写目录不落盘、
/// null 恢复默认、回收站目录路由 RecycleBin.directory()、旧目录文件不动。
/// 每个用例独立临时根并重置 AppPaths 静态缓存，互不串扰。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('qfli_custom_dir_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root.path);
    AppPaths.debugResetStorageCaches();
  });

  tearDown(() async {
    AppPaths.debugResetStorageCaches();
    PathProviderPlatform.instance = originalPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  File overrideFile() =>
      File(p.join(root.path, 'storage_override.json'));

  group('custom data directory', () {
    test('persists a writable dir and storageDirectory prefers it', () async {
      final custom = p.join(root.path, 'myData');
      expect(await AppPaths.setCustomDataDirectory(custom), isTrue);

      // 落盘到默认应用支持目录（测试注入的 root）。
      final saved =
          jsonDecode(await overrideFile().readAsString()) as Map;
      expect(saved['dataDir'], p.normalize(p.absolute(custom)));

      // 清空缓存后重新探测：优先返回自定义目录。
      AppPaths.debugResetStorageCaches();
      expect(await AppPaths.storageDirectory(), p.normalize(p.absolute(custom)));
      expect(AppPaths.customDataDirectory, p.normalize(p.absolute(custom)));
    });

    test('rejects an unwritable dir without touching the config', () async {
      // 用一个文件路径充当“目录”：create 会失败，判不可写。
      final blocker = File(p.join(root.path, 'blocker'));
      await blocker.writeAsString('x');
      expect(await AppPaths.setCustomDataDirectory(blocker.path), isFalse);
      expect(await overrideFile().exists(), isFalse);
      expect(AppPaths.customDataDirectory, isNull);
    });

    test('null restores the default directory', () async {
      final custom = p.join(root.path, 'myData');
      await AppPaths.setCustomDataDirectory(custom);
      expect(await AppPaths.setCustomDataDirectory(null), isTrue);

      final saved =
          jsonDecode(await overrideFile().readAsString()) as Map;
      expect(saved.containsKey('dataDir'), isFalse);

      AppPaths.debugResetStorageCaches();
      final resolved = await AppPaths.storageDirectory();
      expect(resolved, isNot(p.normalize(p.absolute(custom))));
      expect(AppPaths.customDataDirectory, isNull);
    });

    test('never deletes files from the old data directory', () async {
      final oldDir = Directory(p.join(root.path, 'oldData'))
        ..createSync(recursive: true);
      final keep = File(p.join(oldDir.path, 'keep.txt'));
      await keep.writeAsString('重要');

      await AppPaths.setCustomDataDirectory(oldDir.path);
      await AppPaths.setCustomDataDirectory(p.join(root.path, 'newData'));

      expect(await keep.exists(), isTrue);
      expect(await keep.readAsString(), '重要');
    });
  });

  group('custom recycle-bin directory', () {
    test('recycleBinRoot follows the data directory by default', () async {
      final root0 = await AppPaths.recycleBinRoot();
      final storage = await AppPaths.storageDirectory();
      expect(root0, p.join(storage, 'recyclebin'));
      expect(AppPaths.customRecycleBinDirectory, isNull);
    });

    test('routes RecycleBin.directory() to the custom dir', () async {
      final customBin = p.join(root.path, 'myBin');
      expect(
        await AppPaths.setCustomRecycleBinDirectory(customBin),
        isTrue,
      );
      AppPaths.debugResetStorageCaches();

      final bin = await RecycleBin.directory(RecycleBin.projectsBin);
      expect(
        bin.path,
        p.join(p.normalize(p.absolute(customBin)), RecycleBin.projectsBin),
      );
    });

    test('baseOverride test injection still wins over the custom dir', () async {
      final customBin = p.join(root.path, 'myBin');
      await AppPaths.setCustomRecycleBinDirectory(customBin);
      final injected = p.join(root.path, 'injected');
      final previous = RecycleBin.baseOverride;
      RecycleBin.baseOverride = injected;
      addTearDown(() => RecycleBin.baseOverride = previous);

      final bin = await RecycleBin.directory(RecycleBin.filesBin);
      expect(
        bin.path,
        p.join(injected, 'recyclebin', RecycleBin.filesBin),
      );
    });

    test('null restores following the data directory', () async {
      await AppPaths.setCustomRecycleBinDirectory(p.join(root.path, 'myBin'));
      expect(await AppPaths.setCustomRecycleBinDirectory(null), isTrue);
      AppPaths.debugResetStorageCaches();

      final root0 = await AppPaths.recycleBinRoot();
      final storage = await AppPaths.storageDirectory();
      expect(root0, p.join(storage, 'recyclebin'));
    });
  });
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'tmp');
}
