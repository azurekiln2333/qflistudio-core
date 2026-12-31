import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import '../services/app_paths.dart';
import '../services/picker_service.dart';

/// 测试钩子：覆盖项目图标选择行为，返回选中的本地图片路径（null 表示取消）。
@visibleForTesting
Future<String?> Function(Project project)? debugPickProjectIconOverride;

/// 弹出系统图片选择器为 [project] 选择一张自定义图标，返回可读本地路径；
/// 用户取消时返回 null。
///
/// 桌面端直接返回选中的本地文件路径；移动端/鸿蒙若返回 content URI，
/// 则通过 [PickerService.readUri] 读出字节并写入项目 `.qfli/` 或应用数据目录。
Future<String?> pickProjectIconPath(Project project) async {
  final override = debugPickProjectIconOverride;
  if (override != null) return override(project);

  final picked = await PickerService.pickPhotos();
  if (picked.isEmpty) return null;
  final first = picked.first;
  if (first.isLocalFile) {
    return first.path;
  }
  final uri = first.uri;
  if (uri == null || uri.isEmpty) return null;

  final bytes = await PickerService.readUri(uri);
  if (bytes.isEmpty) return null;

  final ext = _safeImageExtension(first.name ?? uri);
  final dest = await _resolveIconDestination(project, ext);
  if (dest == null) return null;

  final file = File(dest);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes, flush: true);
  return file.path;
}

String _safeImageExtension(String source) {
  final raw = p.extension(source).toLowerCase();
  const allowed = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.bmp'};
  return allowed.contains(raw) ? raw : '.png';
}

Future<String?> _resolveIconDestination(Project project, String ext) async {
  if (!project.isCloud && project.path.trim().isNotEmpty) {
    final projectDir = Directory(project.path);
    if (await projectDir.exists()) {
      return p.join(project.path, '.qfli', 'icon$ext');
    }
  }
  final storage = await AppPaths.storageDirectory();
  if (storage == null || storage.isEmpty) return null;
  final safeId = project.id.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  return p.join(storage, 'project_icons', '$safeId$ext');
}
