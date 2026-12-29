import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import 'project_config.dart';

/// 扫描目录时发现的候选本地项目。
class ScannedProject {
  const ScannedProject({
    required this.path,
    required this.name,
    required this.language,
    required this.marker,
    required this.alreadyAdded,
  });

  final String path;
  final String name;
  final String language;
  final String marker;
  final bool alreadyAdded;
}

/// 一次本地目录扫描的结果。
class ProjectScanResult {
  const ProjectScanResult({
    required this.rootPath,
    required this.projects,
    required this.scannedDirs,
    required this.truncated,
  });

  final String rootPath;
  final List<ScannedProject> projects;
  final int scannedDirs;
  final bool truncated;
}

/// 后台扫描本机目录，识别 Git 仓库与常见工程标识，避免阻塞界面线程。
abstract final class ProjectScanner {
  static const int defaultMaxDepth = 3;
  static const int defaultMaxResults = 200;
  static const int defaultMaxScannedDirs = 4000;

  /// 默认忽略的目录名（小写比较，大小写不敏感）。含 `Temp`：扫描
  /// `MyNewProjects` 这类根目录时不会把临时 worktree 夹当成项目。
  static const Set<String> defaultIgnoredDirNames = _ignoredDirNames;

  /// 在后台 Isolate 中扫描 [rootPath] 下的项目。
  ///
  /// [existingPaths] 中已登记的项目会标记为 [ScannedProject.alreadyAdded]。
  ///
  /// [skipGitWorktrees] 为 true 时（默认）跳过 Git worktree 检出目录：
  /// 它们的 `.git` 是指向主仓库的 `gitdir:` 文件，不是独立项目。
  ///
  /// [ignoredDirNames] 覆盖默认忽略目录集合（小写比较）；null 时用默认。
  static Future<ProjectScanResult> scan(
    String rootPath, {
    Iterable<String> existingPaths = const [],
    int maxDepth = defaultMaxDepth,
    int maxResults = defaultMaxResults,
    int maxScannedDirs = defaultMaxScannedDirs,
    bool skipGitWorktrees = true,
    Set<String>? ignoredDirNames,
  }) {
    final existingKeys = <String>{
      for (final path in existingPaths)
        if (path.trim().isNotEmpty) p.canonicalize(path.trim()),
    };
    final ignored = ignoredDirNames == null
        ? _ignoredDirNames
        : <String>{for (final name in ignoredDirNames) name.toLowerCase()};
    return Isolate.run(
      () => _scanSync(
        rootPath,
        existingKeys: existingKeys,
        maxDepth: maxDepth < 0 ? 0 : maxDepth,
        maxResults: maxResults < 1 ? 1 : maxResults,
        maxScannedDirs: maxScannedDirs < 1 ? 1 : maxScannedDirs,
        skipGitWorktrees: skipGitWorktrees,
        ignoredDirNames: ignored,
      ),
    );
  }
}

const Set<String> _ignoredDirNames = {
  '.git',
  '.hg',
  '.svn',
  '.qfli',
  '.dart_tool',
  '.pub-cache',
  '.gradle',
  '.idea',
  '.vscode',
  '.vs',
  '.venv',
  'venv',
  '__pycache__',
  'node_modules',
  'bower_components',
  'build',
  'dist',
  'out',
  'target',
  'bin',
  'obj',
  'pods',
  'vendor',
  'temp',
  'arecyclerbin',
  r'$recycle.bin',
  'system volume information',
  'windows',
  'program files',
  'program files (x86)',
  'appdata',
};

const Map<String, String> _extToLanguage = {
  '.py': 'Python',
  '.java': 'Java',
  '.c': 'C',
  '.h': 'C',
  '.cpp': 'C++',
  '.hpp': 'C++',
  '.cc': 'C++',
  '.html': 'Web',
  '.htm': 'Web',
  '.dart': 'Dart',
  '.lua': 'Lua',
  '.js': 'JavaScript',
  '.mjs': 'JavaScript',
  '.ts': 'TypeScript',
  '.tsx': 'TypeScript',
  '.kt': 'Kotlin',
  '.go': 'Go',
  '.rs': 'Rust',
  '.cs': 'C#',
  '.php': 'PHP',
  '.rb': 'Ruby',
};

ProjectScanResult _scanSync(
  String rawRootPath, {
  required Set<String> existingKeys,
  required int maxDepth,
  required int maxResults,
  required int maxScannedDirs,
  required bool skipGitWorktrees,
  required Set<String> ignoredDirNames,
}) {
  final trimmed = rawRootPath.trim().replaceAll('"', '');
  if (trimmed.isEmpty) {
    return const ProjectScanResult(
      rootPath: '',
      projects: [],
      scannedDirs: 0,
      truncated: false,
    );
  }
  final rootDir = Directory(trimmed);
  if (!rootDir.existsSync()) {
    return ProjectScanResult(
      rootPath: trimmed,
      projects: const [],
      scannedDirs: 0,
      truncated: false,
    );
  }
  final normalizedRoot = p.normalize(rootDir.absolute.path);
  final found = <ScannedProject>[];
  final seen = <String>{};
  var scannedDirs = 0;
  var truncated = false;

  void visit(Directory dir, int depth) {
    if (found.length >= maxResults || scannedDirs >= maxScannedDirs) {
      truncated = true;
      return;
    }
    scannedDirs++;

    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }

    // Git worktree 检出目录：`.git` 不是目录而是 `gitdir: <主仓库>` 指针
    // 文件。它不是独立项目，默认跳过；关闭开关后按普通 Git 项目识别。
    if (skipGitWorktrees && _isGitWorktree(entries)) return;

    final detected = _inspectDirectory(dir.path, entries);
    if (detected != null) {
      final normalizedPath = p.normalize(dir.absolute.path);
      final canonical = p.canonicalize(normalizedPath);
      if (seen.add(canonical)) {
        found.add(
          ScannedProject(
            path: normalizedPath,
            name: detected.name,
            language: detected.language,
            marker: detected.marker,
            alreadyAdded: existingKeys.contains(canonical),
          ),
        );
      }
      // 已识别为项目根目录后停止继续下钻，避免把子模块或构建夹重复当成顶层项目。
      return;
    }

    if (depth >= maxDepth) return;

    final subdirs = <Directory>[];
    for (final entity in entries) {
      if (entity is! Directory) continue;
      final base = p.basename(entity.path);
      if (base.isEmpty || base.startsWith('.')) continue;
      if (ignoredDirNames.contains(base.toLowerCase())) continue;
      subdirs.add(entity);
    }
    subdirs.sort(
      (a, b) => p
          .basename(a.path)
          .toLowerCase()
          .compareTo(p.basename(b.path).toLowerCase()),
    );

    for (final child in subdirs) {
      if (found.length >= maxResults || scannedDirs >= maxScannedDirs) {
        truncated = true;
        return;
      }
      visit(child, depth + 1);
    }
  }

  visit(Directory(normalizedRoot), 0);

  found.sort((a, b) {
    if (a.alreadyAdded != b.alreadyAdded) {
      return a.alreadyAdded ? 1 : -1;
    }
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.path.compareTo(b.path);
  });

  return ProjectScanResult(
    rootPath: normalizedRoot,
    projects: found,
    scannedDirs: scannedDirs,
    truncated: truncated,
  );
}

/// 目录是不是 Git worktree 检出：`.git` 是普通文件且内容带 `gitdir:`。
/// 主仓库的 `.git` 是目录，不会命中；指针文件读不动时不按 worktree 处理。
bool _isGitWorktree(List<FileSystemEntity> entries) {
  for (final entity in entries) {
    if (p.basename(entity.path).toLowerCase() != '.git') continue;
    if (entity is! File) return false;
    try {
      return entity.readAsStringSync().contains('gitdir:');
    } on FileSystemException {
      return false;
    }
  }
  return false;
}

({String name, String language, String marker})? _inspectDirectory(
  String dirPath,
  List<FileSystemEntity> entries,
) {
  var hasGit = false;
  var hasQfli = false;
  var hasPubspec = false;
  var hasOhPackage = false;
  var hasCargo = false;
  var hasGoMod = false;
  var hasPackageJson = false;
  var hasTsConfig = false;
  var hasPython = false;
  var hasJavaBuild = false;
  var hasKotlinDsl = false;
  var hasCMake = false;
  var hasMakefile = false;
  var hasComposer = false;
  var hasGemfile = false;
  var hasDotNet = false;

  for (final entity in entries) {
    final lower = p.basename(entity.path).toLowerCase();
    if (lower == '.git') {
      hasGit = true;
      continue;
    }
    if (lower == '.qfli' && entity is Directory) {
      hasQfli = true;
      continue;
    }
    if (entity is! File) continue;
    switch (lower) {
      case 'pubspec.yaml':
        hasPubspec = true;
      case 'oh-package.json5':
        hasOhPackage = true;
      case 'cargo.toml':
        hasCargo = true;
      case 'go.mod':
        hasGoMod = true;
      case 'package.json':
        hasPackageJson = true;
      case 'tsconfig.json':
        hasTsConfig = true;
      case 'pyproject.toml' || 'requirements.txt' || 'setup.py':
        hasPython = true;
      case 'pom.xml' || 'build.gradle':
        hasJavaBuild = true;
      case 'build.gradle.kts':
        hasKotlinDsl = true;
      case 'cmakelists.txt':
        hasCMake = true;
      case 'makefile':
        hasMakefile = true;
      case 'composer.json':
        hasComposer = true;
      case 'gemfile':
        hasGemfile = true;
      default:
        if (lower.endsWith('.sln') || lower.endsWith('.csproj')) {
          hasDotNet = true;
        }
    }
  }

  String? marker;
  var language = '';
  if (hasPubspec) {
    marker = 'Flutter / Dart';
    language = 'Dart';
  } else if (hasOhPackage) {
    marker = 'OHOS';
    language = 'TypeScript';
  } else if (hasCargo) {
    marker = 'Rust';
    language = 'Rust';
  } else if (hasGoMod) {
    marker = 'Go';
    language = 'Go';
  } else if (hasPackageJson) {
    marker = 'Node / Web';
    language = hasTsConfig ? 'TypeScript' : 'JavaScript';
  } else if (hasPython) {
    marker = 'Python';
    language = 'Python';
  } else if (hasJavaBuild || hasKotlinDsl) {
    marker = 'Java / Gradle';
    language = hasKotlinDsl && !hasJavaBuild ? 'Kotlin' : 'Java';
  } else if (hasCMake) {
    marker = 'CMake';
    language = 'C++';
  } else if (hasMakefile) {
    marker = 'Makefile';
  } else if (hasComposer) {
    marker = 'PHP';
    language = 'PHP';
  } else if (hasGemfile) {
    marker = 'Ruby';
    language = 'Ruby';
  } else if (hasDotNet) {
    marker = '.NET';
    language = 'C#';
  } else if (hasQfli) {
    marker = 'QFLI';
  } else if (hasGit) {
    marker = 'Git';
  }

  if (marker == null) return null;

  String? configuredName;
  String? configuredLanguage;
  if (hasQfli) {
    final metadata = ProjectConfig.readMetadata(dirPath);
    configuredName = metadata.name;
    configuredLanguage = metadata.language;
  }

  var name = configuredName ?? p.basename(dirPath);
  if (name.isEmpty) name = dirPath;
  if (configuredLanguage != null && configuredLanguage.isNotEmpty) {
    language = configuredLanguage;
  } else if (language.isEmpty) {
    language = _detectLanguageFromEntries(entries);
  }

  return (name: name, language: language, marker: marker);
}

String _detectLanguageFromEntries(List<FileSystemEntity> entries) {
  final counts = <String, int>{};
  void countFiles(List<FileSystemEntity> items, {required bool enterSrc}) {
    for (final entity in items) {
      if (entity is Directory) {
        if (enterSrc && p.basename(entity.path).toLowerCase() == 'src') {
          try {
            countFiles(entity.listSync(followLinks: false), enterSrc: false);
          } on FileSystemException {
            // 忽略无法读取的子目录。
          }
        }
      } else if (entity is File) {
        final lang = _extToLanguage[p.extension(entity.path).toLowerCase()];
        if (lang != null) counts[lang] = (counts[lang] ?? 0) + 1;
      }
    }
  }

  countFiles(entries, enterSrc: true);
  String? best;
  var bestCount = 0;
  counts.forEach((lang, count) {
    if (count > bestCount) {
      best = lang;
      bestCount = count;
    }
  });
  return best ?? '';
}
