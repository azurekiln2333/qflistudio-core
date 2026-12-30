import 'dart:io';
import 'dart:convert';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'app_paths.dart';
import 'project_config.dart';

/// 回收站：删除项目/文件前先压缩备份到应用数据目录。
///
/// 目录结构：`<应用数据>/recyclebin/projects_bin`（整个项目文件夹）
/// 与 `<应用数据>/recyclebin/files_bin`（编辑器里删除的文件/文件夹）。
abstract final class RecycleBin {
  static const String projectsBin = 'projects_bin';
  static const String filesBin = 'files_bin';

  /// 测试注入应用数据目录的覆盖项；为 null 时走 [AppPaths.recycleBinRoot]。
  @visibleForTesting
  static String? baseOverride;

  static Future<Directory> directory(String bin) async {
    if (bin != projectsBin && bin != filesBin) throw ArgumentError.value(bin);
    final root = await _binRoot();
    if (root == null) throw const FileSystemException('未找到应用数据目录');
    return Directory(p.join(root, bin));
  }

  /// 回收站根目录：测试注入优先，否则跟随 [AppPaths.recycleBinRoot]（自定
  /// 义回收站目录或 `<数据目录>/recyclebin`）。
  static Future<String?> _binRoot() async {
    final override = baseOverride;
    if (override != null) return p.join(override, 'recyclebin');
    return AppPaths.recycleBinRoot();
  }

  /// 删除整个项目文件夹前的备份。返回错误信息，null 表示成功。
  static Future<String?> backupProject(
    Directory projectDir, {
    String? projectName,
  }) => _zipToBin(
    sourcePath: projectDir.path,
    bin: projectsBin,
    namePrefix: projectName,
  );

  /// 删除文件/文件夹前的备份（files_bin），[projectName] 用于命名防混淆。
  static Future<String?> backupEntry(
    FileSystemEntity entity, {
    String? projectName,
  }) => _zipToBin(
    sourcePath: entity.path,
    bin: filesBin,
    namePrefix: projectName,
  );

  static Future<String?> _zipToBin({
    required String sourcePath,
    required String bin,
    String? namePrefix,
  }) async {
    try {
      final binPath = await _binRoot();
      if (binPath == null) {
        return '未找到可写的应用数据目录，无法备份到回收站';
      }
      final binDir = Directory(p.join(binPath, bin));
      await binDir.create(recursive: true);
      final target = File(
        p.join(
          binDir.path,
          await _zipName(
            binDir,
            sourcePath,
            bin == projectsBin ? null : namePrefix,
          ),
        ),
      );
      final bytes = await _compress(sourcePath, name: p.basename(sourcePath));
      await target.writeAsBytes(bytes, flush: true);
      final metadata = bin == projectsBin
          ? ProjectConfig.readMetadata(sourcePath)
          : null;
      await File('${target.path}.metadata.json').writeAsString(
        jsonEncode({
          'originalPath': p.normalize(p.absolute(sourcePath)),
          'projectName': metadata?.name ?? namePrefix,
          'name': bin == projectsBin
              ? metadata?.name ?? namePrefix ?? p.basename(sourcePath)
              : p.basename(sourcePath),
          if (metadata?.language != null) 'language': metadata!.language,
          if (metadata?.type != null) 'type': metadata!.type,
          'time': DateTime.now().toIso8601String(),
        }),
        flush: true,
      );
      return null;
    } catch (e) {
      return '备份失败：$e';
    }
  }

  static Future<String> _zipName(
    Directory binDir,
    String sourcePath,
    String? prefix,
  ) async {
    final stamp = _stamp(DateTime.now());
    final base = prefix == null || prefix.isEmpty
        ? '${p.basename(sourcePath)}-$stamp'
        : '$prefix-${p.basename(sourcePath)}-$stamp';
    var name = '$base.zip';
    var i = 1;
    while (await File(p.join(binDir.path, name)).exists()) {
      name = '$base-${i++}.zip';
    }
    return name;
  }

  static String _stamp(DateTime t) {
    String f2(int v) => v.toString().padLeft(2, '0');
    return '${t.year}${f2(t.month)}${f2(t.day)}-${f2(t.hour)}${f2(t.minute)}${f2(t.second)}';
  }

  /// 把 [sourcePath]（文件或目录）压缩为 zip 字节流，路径以 [name] 为根。
  ///
  /// 目录遍历（`typeSync`/`listSync`）与 `ZipEncoder().encode` 都是同步且
  /// CPU 密集的操作，绝不能在 UI isolate 上跑：删除项目/文件时它们会把主
  /// 线程卡死。整个递归与压缩迁进 [Isolate.run]，UI 只 await 结果字节。
  static Future<List<int>> _compress(
    String sourcePath, {
    required String name,
  }) => Isolate.run(() => _compressSync(sourcePath, name: name));

  /// 同步压缩实现，仅在后台 isolate 内运行。
  static List<int> _compressSync(String sourcePath, {required String name}) {
    final archive = Archive();
    _addToArchiveSync(archive, sourcePath, name);
    return ZipEncoder().encode(archive, level: DeflateLevel.defaultCompression);
  }

  static void _addToArchiveSync(
    Archive archive,
    String fsPath,
    String archivePath,
  ) {
    final type = FileSystemEntity.typeSync(fsPath, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      archive.add(ArchiveFile.directory('$archivePath/'));
      for (final entity in Directory(fsPath).listSync(followLinks: false)) {
        _addToArchiveSync(
          archive,
          entity.path,
          '$archivePath/${p.basename(entity.path)}',
        );
      }
    } else if (type == FileSystemEntityType.file) {
      final bytes = File(fsPath).readAsBytesSync();
      archive.add(ArchiveFile.bytes(archivePath, bytes));
    }
    // 符号链接等类型跳过，避免环引用。
  }
}
