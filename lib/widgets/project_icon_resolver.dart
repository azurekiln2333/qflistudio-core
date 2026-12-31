import 'dart:io';

import 'package:path/path.dart' as p;

import 'language_badge.dart';

/// 解析项目图标路径与语言吉祥物贴纸资源路径。
///
/// 项目图标优先级（design.md 2026-12-31 决定）：
/// 1. 用户给该项目选的图标（[iconPath]）；
/// 2. 项目目录里自带的应用图标（[projectPath] 下的常见图标位置）；
/// 3. 都没有则返回 null，由 `ProjectAvatar` 显示实心文件夹占位，不弹提示。
final Map<String, String?> _projectIconCache = <String, String?>{};

/// 常见的项目内应用图标相对路径，按清晰度与通用度排序。
const List<String> _appIconCandidates = <String>[
  '.qfli/icon.png',
  'assets/app_icon.png',
  'assets/icon.png',
  'web/icons/Icon-512.png',
  'web/icons/Icon-192.png',
  'web/favicon.png',
  'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
  'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png',
  'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png',
  'ohos/AppScope/resources/base/media/app_icon.png',
  'icon.png',
  'app_icon.png',
  'favicon.png',
];

/// 按优先级解析项目应显示的图标文件路径；找不到时返回 null。
String? resolveProjectIconPath({String? iconPath, String? projectPath}) {
  final chosen = iconPath?.trim() ?? '';
  final root = projectPath?.trim() ?? '';
  if (chosen.isEmpty && root.isEmpty) return null;

  final cacheKey = '$chosen\n$root';
  if (_projectIconCache.containsKey(cacheKey)) {
    return _projectIconCache[cacheKey];
  }

  String? resolved;
  if (chosen.isNotEmpty) {
    final candidate = p.isAbsolute(chosen) || root.isEmpty
        ? chosen
        : p.join(root, chosen);
    if (_fileExistsSync(candidate)) {
      resolved = candidate;
    }
  }

  if (resolved == null && root.isNotEmpty) {
    for (final relative in _appIconCandidates) {
      final candidate = p.join(root, relative);
      if (_fileExistsSync(candidate)) {
        resolved = candidate;
        break;
      }
    }
  }

  _projectIconCache[cacheKey] = resolved;
  return resolved;
}

/// 清空图标路径解析缓存（测试或用户更换项目图标后调用）。
void clearProjectIconCache() {
  _projectIconCache.clear();
}

bool _fileExistsSync(String path) {
  try {
    return File(path).existsSync();
  } on FileSystemException {
    return false;
  }
}

/// 返回语言对应的吉祥物贴纸资源路径；没有独立吉祥物的语言（如 Lua）返回 null。
///
/// 按 design.md 规定：C 共用 C++ 吉祥物；没有自己 logo 的语言不放。
String? languageMascotAsset(String? language) {
  if (language == null || language.trim().isEmpty) return null;
  final key = languageKey(language);
  final file = switch (key) {
    'c' || 'cpp' || 'c/c++' || 'cxx' => 'cpp.png',
    'dart' || 'flutter' => 'dart.png',
    'go' || 'golang' => 'go.png',
    'java' => 'java.png',
    'python' || 'py' => 'python.png',
    'rust' || 'rs' => 'rust.png',
    'sql' || 'sqlite' || 'mysql' || 'postgresql' => 'sql.png',
    'web' ||
    'html' ||
    'css' ||
    'javascript' ||
    'js' ||
    'typescript' ||
    'ts' => 'web.png',
    _ => null,
  };
  if (file == null) return null;
  return 'assets/language_mascots/$file';
}
