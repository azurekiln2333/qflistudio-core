import 'dart:io';

import 'package:path/path.dart' as p;

import '../harness/harness_host.dart';
import '../models/project.dart';
import 'path_key.dart';
import 'project_config.dart';

/// 项目列表 ↔ 外部/Herdr Agent 会话的双向路径匹配。
///
/// 解决三件事：
///
/// 1. **Git worktree 归属**：临时 worktree 的 `.git` 是一个
///    `gitdir: <主仓库>/.git/worktrees/<name>` 指针文件，沿它追溯回主仓
///    库根目录，让临时 worktree 里的 Agent 自动归属主项目，绝不把
///    `Temp` 下的临时 worktree 当成独立项目。
/// 2. **非项目目录排除**：会话 cwd 落在 `Temp`、`ARecyclerBin`、系统盘根
///    或用户家目录根本身时判定为非项目，不登记。
/// 3. **双向匹配**：精确路径（canonicalPathKey 相等）、子目录前缀（多嵌套
///    项目取最长前缀）、以及 worktree 追溯回主项目三种方式，无论项目是
///    经扫描还是手动加入 [ProjectStore]，外部任意终端 / Herdr 在该项目
///    目录、子目录或 worktree 里启动的 Agent 都能双向识别。
///
/// 项目识别标准与 `project_scanner.dart` 对齐：工程根由 `.qfli/project.json`、
/// `.git` 目录、`pubspec.yaml`、`package.json`、`Cargo.toml`、`go.mod`、
/// `pyproject.toml`、`CMakeLists.txt`、`pom.xml` 等标识文件判定。
abstract final class ProjectAgentMatcher {
  /// 工程根标识文件名（不含 `.qfli` 目录与 `.git`，两者单独判定）。
  ///
  /// 与 `project_scanner.dart` 的 `_inspectDirectory` 保持一致：任何一组
  /// 标识命中即认为该目录是工程根。这里用一个扁平集合覆盖全部单项标识。
  static const Set<String> _projectMarkerFiles = {
    'pubspec.yaml',
    'oh-package.json5',
    'cargo.toml',
    'go.mod',
    'package.json',
    'tsconfig.json',
    'pyproject.toml',
    'requirements.txt',
    'setup.py',
    'pom.xml',
    'build.gradle',
    'build.gradle.kts',
    'cmakelists.txt',
    'makefile',
    'composer.json',
    'gemfile',
  };

  /// 绝不视为项目根的目录名（小写比较）。
  ///
  /// 与 `project_scanner.dart` 的忽略目录对齐，但只保留「绝不该登记为
  /// 项目」的容器级目录：`Temp`（临时 worktree）与 `ARecyclerBin`
  /// （回收目录）。`node_modules`、`build` 这类子目录不会成为 cwd 的项目
  /// 根候选——它们向上查找时会命中父级工程根，不需要在这里排除。
  static const Set<String> _excludedContainerDirNames = {
    'temp',
    'arecyclerbin',
  };

  /// 解析 [dirPath] 所在 Git 仓库的主仓库根目录。
  ///
  /// 若 [dirPath] 或其祖先的 `.git` 是一个**文件**（内容为
  /// `gitdir: <path>`），说明这是 Git worktree 检出目录，沿 gitdir 指针
  /// 追溯回主仓库根目录返回。主仓库的 `.git` 是目录，不是文件，此时直接
  /// 返回 null（表示"不是 worktree，无需追溯"）。
  ///
  /// gitdir 指针通常形如 `<主仓>/.git/worktrees/<name>`，取其上两级即主仓
  /// 根。gitdir 也可能是相对路径（相对于 `.git` 文件所在目录），先解析成
  /// 绝对路径再追溯。读不到指针文件或解析不出主仓根时返回 null。
  static String? resolveGitWorktreeMainRoot(String dirPath) {
    var current = p.normalize(Directory(dirPath.trim()).absolute.path);
    while (true) {
      final gitPath = p.join(current, '.git');
      final gitFile = File(gitPath);
      // `.git` 是普通文件才是 worktree；是目录则为主仓/子仓，不追溯。
      if (gitFile.existsSync()) {
        final mainRoot = _mainRootFromGitFile(current, gitFile);
        if (mainRoot != null) return mainRoot;
      }
      final parent = p.dirname(current);
      if (parent == current) return null;
      current = parent;
    }
  }

  /// 从 worktree 的 `.git` 指针文件解析主仓库根目录。
  ///
  /// [dir] 是 `.git` 文件所在目录。读不到或解析不出时返回 null。
  static String? _mainRootFromGitFile(String dir, File gitFile) {
    String content;
    try {
      content = gitFile.readAsStringSync();
    } on FileSystemException {
      return null;
    }
    final match = RegExp(r'gitdir:\s*(.+)').firstMatch(content);
    if (match == null) return null;
    var gitdir = match.group(1)!.trim();
    if (gitdir.isEmpty) return null;
    if (!p.isAbsolute(gitdir)) {
      gitdir = p.normalize(p.join(dir, gitdir));
    }
    // gitdir 指向 `<主仓>/.git/worktrees/<name>`（或嵌套 worktree 的
    // `<主仓>/.git/worktrees/<a>/worktrees/<b>`）。沿 `/.git/worktrees/`
    // 标记截断：取 `.git` 段的父目录即主仓根。
    final normalized = p.normalize(gitdir);
    final segments = p.split(normalized);
    // 找最后一个 `.git` 段，主仓根是它前面的部分。
    final gitIndex = segments.lastIndexOf('.git');
    if (gitIndex > 0) {
      final rootSegments = segments.sublist(0, gitIndex);
      final root = p.joinAll(rootSegments);
      // Windows 盘符根（如 `C:\`）joinAll 后可能丢分隔符，补一次 normalize。
      return p.normalize(root);
    }
    // 没有 `.git` 段：gitdir 直接指向主仓的工作树父级少见，退回其父目录。
    return p.dirname(normalized);
  }

  /// 判定 [cwd] 是否为合法项目根，是则返回其规范化路径，否则返回 null。
  ///
  /// 流程：
  /// 1. 规范路径并追溯 Git worktree 主仓根（命中则用主仓根作为起点）；
  /// 2. 若起点落在 `Temp`、`ARecyclerBin`、系统盘根或用户家目录根本身，
  ///    判定为非项目目录，返回 null；
  /// 3. 否则从起点向上查找最近的工程根（`.qfli/project.json`、`.git`
  ///    目录或任一标识文件），命中即返回。
  static String? resolveProjectRootForCwd(String cwd) {
    final trimmed = cwd.trim().replaceAll('"', '');
    if (trimmed.isEmpty) return null;
    var start = p.normalize(Directory(trimmed).absolute.path);

    // worktree 先追溯主仓根：临时 worktree 里的会话归属主项目。
    final mainRoot = resolveGitWorktreeMainRoot(start);
    if (mainRoot != null) start = mainRoot;

    if (_isExcludedLocation(start)) return null;

    var current = start;
    while (true) {
      if (_isExcludedLocation(current)) return null;
      if (_hasProjectMarker(current)) return current;
      final parent = p.dirname(current);
      if (parent == current) return null;
      current = parent;
    }
  }

  /// 目录是否含有任一工程根标识。
  static bool _hasProjectMarker(String dir) {
    if (Directory(p.join(dir, ProjectConfig.dirName)).existsSync()) return true;
    if (File(ProjectConfig.configPath(dir)).existsSync()) return true;
    // `.git` 目录（主仓/子仓）算标识；`.git` 文件（worktree 指针）也保留：
    // 调用方已先追溯，这里兜底识别未追溯成功的 worktree 检出根。
    final gitPath = p.join(dir, '.git');
    if (Directory(gitPath).existsSync() || File(gitPath).existsSync()) {
      return true;
    }
    for (final marker in _projectMarkerFiles) {
      if (File(p.join(dir, marker)).existsSync()) return true;
    }
    // .NET 解决方案与工程文件按扩展名判定。
    try {
      for (final entity in Directory(dir).listSync(followLinks: false)) {
        if (entity is! File) continue;
        final lower = p.basename(entity.path).toLowerCase();
        if (lower.endsWith('.sln') || lower.endsWith('.csproj')) return true;
      }
    } on FileSystemException {
      // 读不动不代表不是工程根，继续按文件标识判断。
    }
    return false;
  }

  /// 路径是否落在绝不登记为项目的容器位置。
  ///
  /// 命中条件：路径本身就是 `Temp` / `ARecyclerBin` 目录、系统盘根，或
  /// 用户家目录根本身。子路径（`Temp` 下的 worktree 已先追溯主仓）不在
  /// 此列——它们向上查找时会命中各自工程根或被更早的排除规则拦下。
  static bool _isExcludedLocation(String normalizedPath) {
    final base = p.basename(normalizedPath).toLowerCase();
    if (_excludedContainerDirNames.contains(base)) return true;
    // 系统盘根 / 文件系统根：dirname 等于自身。
    if (p.dirname(normalizedPath) == normalizedPath) return true;
    // 用户家目录根本身：HOME / USERPROFILE 恰好等于该路径。
    final home = _homeDirectory();
    if (home != null &&
        canonicalPathKey(home) == canonicalPathKey(normalizedPath)) {
      return true;
    }
    return false;
  }

  static String? _homeDirectory() {
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'];
    if (home == null || home.trim().isEmpty) return null;
    return p.normalize(home);
  }

  /// 为会话找到最匹配的已登记项目；没有匹配返回 null。
  ///
  /// 匹配优先级（先命中先返回）：
  /// 1. **worktree 追溯**：会话 cwd 是某项目的 Git worktree，追溯回主仓
  ///    根后与项目路径 canonicalPathKey 相等；
  /// 2. **精确路径**：会话 cwd 规范后与项目路径 canonicalPathKey 相等；
  /// 3. **子目录前缀**：会话 cwd 位于项目路径之下，多嵌套项目取最长前缀
  ///    （路径段数最多者），避免子项目被父项目抢先匹配。
  static Project? matchProjectForSession(
    String? sessionCwd,
    List<Project> projects,
  ) {
    final cwdKey = _compareKey(sessionCwd);
    if (cwdKey == null) return null;

    // worktree 追溯得到的主仓根也参与比较（需访问文件系统，仅真实 cwd 时有效）。
    final mainRootKey = _worktreeMainRootKey(sessionCwd);

    Project? bestPrefix;
    var bestPrefixDepth = -1;

    for (final project in projects) {
      final projectKey = _compareKey(project.path);
      if (projectKey == null) continue;

      // 精确匹配（含 worktree 追溯回主项目路径）。
      if (projectKey == cwdKey) return project;
      if (mainRootKey != null && projectKey == mainRootKey) return project;

      // 子目录前缀匹配：cwd 位于项目路径之下（取最长前缀）。
      if (_isWithinDirectory(cwdKey, projectKey)) {
        final depth = _keyDepth(projectKey);
        if (depth > bestPrefixDepth) {
          bestPrefixDepth = depth;
          bestPrefix = project;
        }
      }
    }
    return bestPrefix;
  }

  /// 反查：某项目下的全部会话。
  ///
  /// 会话归属项目的判定与 [matchProjectForSession] 单条规则一致：精确
  /// 路径、worktree 追溯回主项目、或会话 cwd 位于项目路径之下。
  static List<HarnessSessionInfo> sessionsForProject(
    Project project,
    List<HarnessSessionInfo> sessions,
  ) {
    final projectKey = _compareKey(project.path);
    if (projectKey == null) return const [];

    final matched = <HarnessSessionInfo>[];
    for (final session in sessions) {
      final cwdKey = _compareKey(session.cwd);
      if (cwdKey == null) continue;
      if (cwdKey == projectKey) {
        matched.add(session);
        continue;
      }
      final mainRootKey = _worktreeMainRootKey(session.cwd);
      if (mainRootKey != null && mainRootKey == projectKey) {
        matched.add(session);
        continue;
      }
      if (_isWithinDirectory(cwdKey, projectKey)) {
        matched.add(session);
      }
    }
    return matched;
  }

  /// 比较用的路径键：trim、去引号、按平台风格归一（canonicalPathKey）。
  ///
  /// 纯字符串操作，不调文件系统、不转绝对路径，因此 Windows 风格的硬编码
  /// 路径在 Linux CI 上也能正确归一比较。空输入返回 null。
  static String? _compareKey(String? rawPath) {
    final trimmed = rawPath?.trim().replaceAll('"', '');
    if (trimmed == null || trimmed.isEmpty) return null;
    final key = canonicalPathKey(trimmed);
    return key.isEmpty ? null : key;
  }

  /// 会话 cwd 经 Git worktree 追溯得到的主仓根比较键；非 worktree 或读不
  /// 到指针时为 null。只在真实存在的 cwd 上有效（需访问文件系统）。
  static String? _worktreeMainRootKey(String? sessionCwd) {
    final trimmed = sessionCwd?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (!Directory(trimmed).existsSync()) return null;
    final mainRoot = resolveGitWorktreeMainRoot(trimmed);
    if (mainRoot == null) return null;
    return _compareKey(mainRoot);
  }

  /// 比较键的路径段数，用于嵌套项目取最长前缀。
  static int _keyDepth(String key) =>
      key.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).length;

  /// [childKey] 是否位于 [parentKey] 之下（不含相等）。
  ///
  /// 两个键都经 [canonicalPathKey] 归一（Windows 全小写、统一分隔符），
  /// 用「父键 + 分隔符」前缀做段级比较，避免 `d:\proj2` 被当成
  /// `d:\proj` 的子目录。
  static bool _isWithinDirectory(String childKey, String parentKey) {
    if (childKey.isEmpty || parentKey.isEmpty) return false;
    if (childKey == parentKey) return false;
    final separator = parentKey.contains(r'\') ? r'\' : '/';
    return childKey.startsWith('$parentKey$separator');
  }
}
