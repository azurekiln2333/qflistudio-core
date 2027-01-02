import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/ohos_platform.dart';
import 'app_paths.dart';

/// Resolves only provider-owned durable directories, never a shared fallback.
abstract final class AppPrivateRoots {
  static Future<Map<String, String>> resolve(String storagePath) async {
    Future<String?> read(Future<Directory> Function() getter) async {
      try {
        final directory = await getter().timeout(const Duration(seconds: 2));
        return p.normalize(p.absolute(directory.path));
      } catch (_) {
        return null;
      }
    }

    final androidOrIos =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    // HarmonyOS is a mobile sandbox too, but its enum value only exists on the
    // OHOS fork.
    final mobile = isOhosPlatform || androidOrIos;
    final windows = defaultTargetPlatform == TargetPlatform.windows;
    final support = await read(getApplicationSupportDirectory);
    // Desktop Documents belongs to the user, not the application.
    final documents = mobile
        ? await read(getApplicationDocumentsDirectory)
        : null;
    if (mobile && (support == null || documents == null)) {
      throw const FileSystemException('无法完整读取应用私有数据目录，请稍后重试');
    }
    final storage = p.normalize(p.absolute(storagePath));
    var validStorage =
        p.equals(storage, support ?? '') || p.equals(storage, documents ?? '');
    if (!validStorage && windows) {
      // On Windows desktop, only the dedicated `<Documents>\QFLI Studio`
      // subdirectory is accepted as an application-owned storage root.
      // Never accept bare Documents or any other shared parent/sibling path.
      final rawDocuments = await read(getApplicationDocumentsDirectory);
      if (rawDocuments != null && rawDocuments.isNotEmpty) {
        final dedicated = p.normalize(
          p.absolute(
            p.join(rawDocuments, AppPaths.windowsDocumentsSubdirectoryName),
          ),
        );
        validStorage =
            p.equals(storage, dedicated) &&
            p.isWithin(rawDocuments, dedicated) &&
            !p.equals(storage, rawDocuments);
      }
    }
    if (!validStorage) {
      throw const FileSystemException('无法确认应用私有数据目录');
    }
    final roots = <String, String>{'storage': storage};
    if (!mobile) {
      return roots;
    }
    for (final entry in {'support': support, 'documents': documents}.entries) {
      final path = entry.value;
      if (path == null ||
          roots.values.any(
            (root) => p.equals(root, path) || p.isWithin(root, path),
          )) {
        continue;
      }
      if (roots.values.any((root) => p.isWithin(path, root))) {
        throw const FileSystemException('应用私有目录布局不受支持');
      }
      roots[entry.key] = path;
    }
    return roots;
  }
}
