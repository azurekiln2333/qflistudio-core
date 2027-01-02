import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/cloud_project.dart';
import 'file_service.dart';
import 'ios_sandbox_paths.dart';
import 'project_templates.dart';

/// 应用可写目录与配置文件的路径解析。
///
/// 在鸿蒙/Android 等移动平台上，插件缺失或沙箱限制都可能让
/// path_provider 失败，这里按候选顺序逐个探测真实可写性。
abstract final class AppPaths {
  static const String _probeMarker = '.qfli_write_probe';
  static const String _storageOverrideFileName = 'storage_override.json';

  /// Windows 默认持久化数据位于 `<Documents>\QFLI Studio`，与用户其他文档隔离。
  static const String windowsDocumentsSubdirectoryName = 'QFLI Studio';

  /// 用于识别已有 Windows 安装在 AppData 中留存的历史持久化数据。
  ///
  /// 刻意排除 `storage_override.json` 与各类缓存目录（`avatar_cache/`、
  /// `demo_runs/`、`points_*.json`），避免新安装在 AppData 写入缓存后被误判。
  static const List<String> _legacyPersistentFileMarkers = [
    'projects.json',
    'settings.json',
    'auth.json',
    'workspaces.json',
  ];
  static const List<String> _legacyPersistentDirMarkers = [
    'projects',
    'files_backup',
    'recyclebin',
  ];

  static Future<String?>? _storageFuture;
  static Future<String?>? _defaultStorageFuture;
  static Future<String?>? _supportFuture;
  static Future<String?>? _cacheFuture;
  static Future<String?>? _writableFuture;
  static Future<String?>? _iosDocumentsFuture;
  static Future<IosSandboxPaths>? _iosSandboxPathsFuture;
  static int _probeId = 0;
  static String? _storagePathCache;
  static _StorageOverride? _storageOverride;

  /// 测试专用：覆盖 Windows 平台判断，以便在非 Windows CI 上验证 Windows 路径解析。
  @visibleForTesting
  static bool? debugIsWindowsOverride;

  static bool get isIos => !kIsWeb && Platform.isIOS;

  static bool get isWindows =>
      debugIsWindowsOverride ?? (!kIsWeb && Platform.isWindows);

  /// Last resolved storage directory, or null when not resolved yet.
  ///
  /// Synchronous so callers that must not await (e.g. a terminal building its
  /// sandbox root inside initState) can use it without scheduling a probe timer.
  static String? get storageDirectoryIfResolved => _storagePathCache;

  /// 首个可写的候选目录；全部失败返回 null。
  static Future<String?> writableDirectory() =>
      _writableFuture ??= _findWritableDirectory();

  static Future<String?> _findWritableDirectory() async {
    final candidates = <String>[];

    Future<void> tryAdd(Future<Directory?> Function() getter) async {
      try {
        final dir = await getter().timeout(const Duration(seconds: 2));
        if (dir != null) candidates.add(dir.path);
      } catch (_) {
        // 平台实现缺失（如 ohos 未注册插件）时忽略。
      }
    }

    await tryAdd(() => getApplicationDocumentsDirectory());
    await tryAdd(() => getApplicationSupportDirectory());
    await tryAdd(() => getExternalStorageDirectory());

    for (final key in const ['HOME', 'USERPROFILE', 'TMPDIR', 'TEMP', 'TMP']) {
      final value = Platform.environment[key];
      if (value != null && value.isNotEmpty) candidates.add(value);
    }
    try {
      if (Directory.current.path.isNotEmpty) {
        candidates.add(Directory.current.path);
      }
    } catch (_) {}

    for (final path in candidates) {
      if (await _isWritable(path)) return path;
    }
    return null;
  }

  /// 配置文件所在目录：优先应用支持目录，其次文档目录，最后任意可写目录。
  ///
  /// 桌面端若配置了自定义数据目录且真实可写，优先返回该目录；未配置或
  /// 目录不可写时回退到系统默认目录。配置只存路径，不移动任何旧文件。
  static Future<String?> storageDirectory() =>
      _storageFuture ??= _findStorageDirectory();

  /// 系统默认的存储目录，忽略任何自定义覆盖。设置页用它显示「默认」。
  static Future<String?> defaultStorageDirectory() =>
      _defaultStorageFuture ??= _findDefaultStorageDirectory();

  static Future<String?> _findStorageDirectory() async {
    final fallback = await defaultStorageDirectory();
    if (isDesktop) {
      final custom = (await _loadStorageOverride()).dataDir;
      if (custom != null && await _isWritable(custom)) {
        return _storagePathCache = custom;
      }
    }
    return _storagePathCache = fallback;
  }

  /// 操作系统固定的应用支持目录（Windows 下为 AppData），与数据目录覆盖无关。
  ///
  /// 目录不存在时按需创建并验证可写。
  static Future<String?> supportDirectory() =>
      _supportFuture ??= _findSupportDirectory();

  static Future<String?> _findSupportDirectory() async {
    final path = await _defaultSupportDirectoryPath();
    if (path == null) return null;
    return _validatedWritableDirectory(path);
  }

  /// 临时与缓存数据根目录（头像缓存、积分缓存、示例临时运行目录等）。
  ///
  /// 固定优先解析至应用支持目录（Windows 下为 AppData），不随自定义数据目录
  /// 覆盖或 Windows 文档目录迁移，避免在用户可见文档目录中产生缓存文件。
  static Future<String?> cacheDirectory() =>
      _cacheFuture ??= _findCacheDirectory();

  static Future<String?> _findCacheDirectory() async {
    final support = await supportDirectory();
    if (support != null) return support;
    for (final getter in [
      getApplicationCacheDirectory,
      getTemporaryDirectory,
    ]) {
      final path = await _writableProviderPath(getter);
      if (path != null) return path;
    }
    return await storageDirectory() ?? await writableDirectory();
  }

  static Future<String?> _findDefaultStorageDirectory() async {
    if (isIos) {
      // Files exposes Documents. Keep the registry, settings and credentials
      // in Application Support even when it cannot be reached.
      return _writableProviderPath(getApplicationSupportDirectory);
    }
    if (isWindows) {
      return _findWindowsDefaultStorageDirectory();
    }
    // 三个 Store 共享一次探测；第一个候选成功后立即返回。
    for (final getter in [
      getApplicationSupportDirectory,
      getApplicationDocumentsDirectory,
    ]) {
      final path = await _writableProviderPath(getter);
      if (path != null) return path;
    }
    return writableDirectory();
  }

  /// Windows 默认持久化目录解析：
  ///
  /// 1. 若 AppData（`getApplicationSupportDirectory`）已存在历史持久化数据且
  ///    `<Documents>\QFLI Studio` 尚无数据，继续沿用 AppData，绝不静默搬迁或删除。
  /// 2. 否则使用 `<Documents>\QFLI Studio`（按需创建并验证可写）。
  /// 3. 文档专属目录不可用或不可写时回退到应用支持目录，再回退到任意可写目录。
  static Future<String?> _findWindowsDefaultStorageDirectory() async {
    final support = await _writableProviderPath(getApplicationSupportDirectory);
    final documentsRoot = await _providerPath(getApplicationDocumentsDirectory);
    final documentsAppDir = documentsRoot != null && documentsRoot.isNotEmpty
        ? p.normalize(
            p.absolute(p.join(documentsRoot, windowsDocumentsSubdirectoryName)),
          )
        : null;

    if (support != null &&
        await _hasPersistentData(support) &&
        (documentsAppDir == null ||
            !await _hasPersistentData(documentsAppDir))) {
      return support;
    }

    if (documentsAppDir != null) {
      final validated = await _validatedWritableDirectory(documentsAppDir);
      if (validated != null) return validated;
    }

    return support ?? await supportDirectory() ?? await writableDirectory();
  }

  static Future<bool> _hasPersistentData(String dirPath) async {
    try {
      if (!await Directory(dirPath).exists()) return false;
      for (final name in _legacyPersistentFileMarkers) {
        if (await File(p.join(dirPath, name)).exists()) return true;
      }
      for (final name in _legacyPersistentDirMarkers) {
        if (await Directory(p.join(dirPath, name)).exists()) return true;
      }
    } catch (_) {
      return false;
    }
    return false;
  }

  static Future<String?> _providerPath(
    Future<Directory> Function() getter,
  ) async {
    try {
      final dir = await getter().timeout(const Duration(seconds: 2));
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _writableProviderPath(
    Future<Directory> Function() getter,
  ) async {
    try {
      final dir = await getter().timeout(const Duration(seconds: 2));
      if (await _isWritable(dir.path)) return dir.path;
    } catch (_) {}
    return null;
  }

  static Future<String?> _iosDocumentsDirectory() => _iosDocumentsFuture ??=
      _writableProviderPath(getApplicationDocumentsDirectory);

  static Future<IosSandboxPaths?> iosSandboxPaths() async {
    if (!isIos) return null;
    return _iosSandboxPathsFuture ??= _resolveIosSandboxPaths();
  }

  static Future<IosSandboxPaths> _resolveIosSandboxPaths() async =>
      IosSandboxPaths(
        documents: await _iosDocumentsDirectory(),
        support: await storageDirectory(),
      );

  /// 新建项目的默认根目录。iOS 使用文档目录，其他平台使用应用数据目录。
  ///
  /// [create] 为 true 时确保目录存在（用于创建项目前）。
  static Future<String?> projectsRoot({bool create = false}) async {
    final base = isIos
        ? await _iosDocumentsDirectory()
        : await storageDirectory();
    if (base == null) return null;
    final dir = Directory(p.join(base, 'projects'));
    if (create) {
      try {
        await dir.create(recursive: true);
      } on FileSystemException {
        return null;
      }
    }
    return dir.path;
  }

  /// Canonical cloud ownership root. Does not adopt, move, or delete old mirrors.
  static Future<String> cloudProjectRoot({
    required CloudProjectScope scope,
    required String cloudId,
    String? projectsRootOverride,
  }) async {
    final root = projectsRootOverride ?? await projectsRoot(create: true);
    if (root == null) throw const FileSystemException('未找到可写的项目目录');
    return p.join(
      root,
      'cloudProjects',
      scope.originKey,
      scope.accountKey,
      CloudProjectScope.validateCloudId(cloudId),
    );
  }

  static String languageProjectsRoot(
    String location, {
    String type = '',
    String language = '',
  }) {
    final template =
        ProjectTemplate.fromType(type) ??
        ProjectTemplate.fromLanguage(language) ??
        ProjectTemplate.empty;
    final root = p.normalize(p.absolute(location.trim()));
    return p.equals(p.basename(root), template.directoryName)
        ? root
        : p.join(root, template.directoryName);
  }

  static String availableProjectPath({
    required String directory,
    required String name,
  }) {
    final trimmed = name.trim();
    if (!FileService.isValidEntryName(trimmed) || trimmed.contains('\u0000')) {
      throw const FileSystemException('项目名称无效');
    }
    bool occupied(String path) =>
        FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound;
    final original = p.join(directory, trimmed);
    if (!occupied(original)) return original;
    final stamped = '${trimmed}_${DateTime.now().millisecondsSinceEpoch}';
    var candidate = p.join(directory, stamped);
    var counter = 1;
    while (occupied(candidate)) {
      candidate = p.join(directory, '${stamped}_${counter++}');
    }
    return candidate;
  }

  static Directory createProjectDirectory({
    required String location,
    required String name,
    String type = '',
    String language = '',
  }) {
    final root = languageProjectsRoot(location, type: type, language: language);
    final directory = Directory(
      availableProjectPath(directory: root, name: name),
    );
    // Reserve the directory before template/archive writes yield to another creator.
    directory.createSync(recursive: true);
    return directory;
  }

  /// Creates a directory for an imported example whose **display name** may be a
  /// Chinese title. The on-disk basename is always unique ASCII of the form
  /// `demo_<timestamp>_<random>` so a non-ASCII title never becomes a directory
  /// name and repeated imports never collide.
  static Directory createAsciiDemoProjectDirectory({
    required String location,
    String type = '',
    String language = '',
  }) {
    final root = languageProjectsRoot(location, type: type, language: language);
    final directory = Directory(_uniqueAsciiDemoPath(root));
    directory.createSync(recursive: true);
    return directory;
  }

  static String _uniqueAsciiDemoPath(String root) {
    bool occupied(String path) =>
        FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.notFound;
    for (var attempt = 0; attempt < 1000; attempt++) {
      final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      final rand = Random().nextInt(46656).toRadixString(36).padLeft(3, '0');
      final candidate = p.join(root, 'demo_${stamp}_$rand');
      if (!occupied(candidate)) return candidate;
    }
    throw const FileSystemException('无法生成唯一的示例目录名');
  }

  /// 通过写入并删除探针文件验证目录可写。
  static Future<bool> _isWritable(String dirPath) async {
    try {
      if (!await Directory(dirPath).exists()) return false;
      final probe = File(
        p.join(
          dirPath,
          '$_probeMarker${DateTime.now().microsecondsSinceEpoch}_${_probeId++}',
        ),
      );
      await probe.writeAsString('ok', flush: false);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 是否为桌面平台（可访问任意磁盘路径）。
  static bool get isDesktop =>
      !kIsWeb && (isWindows || Platform.isMacOS || Platform.isLinux);

  // ---------------------------------------------------------------------
  // 桌面自定义数据目录 / 回收站目录
  //
  // 配置写在操作系统固定的默认应用支持目录下的 `storage_override.json`，
  // 与数据目录解耦：改了数据目录之后下次启动仍能读到这份配置。只存两个
  // 可选绝对路径，严禁移动或删除旧目录里的任何文件。
  // ---------------------------------------------------------------------

  /// 当前配置的自定义数据目录；未配置或配置不可写时为 null。
  ///
  /// 同步读取的是最近一次 [storageDirectory] / [loadStorageOverrides] 解析
  /// 出的缓存，供设置页在首屏渲染前已 `await` 过的路径使用。
  static String? get customDataDirectory => _storageOverride?.dataDir;

  /// 当前配置的自定义回收站目录；未配置时为 null（跟随数据目录）。
  static String? get customRecycleBinDirectory =>
      _storageOverride?.recycleBinDir;

  /// 显式加载覆盖配置，供设置页在读同步 getter 前调用。
  static Future<void> loadStorageOverrides() => _loadStorageOverride();

  /// 测试专用：清掉存储路径与覆盖配置的缓存，让下一次解析重读磁盘。
  /// 不删任何文件，只清内存缓存。
  @visibleForTesting
  static void debugResetStorageCaches() {
    _storageFuture = null;
    _defaultStorageFuture = null;
    _supportFuture = null;
    _cacheFuture = null;
    _writableFuture = null;
    _storagePathCache = null;
    _storageOverride = null;
  }

  /// 设定自定义数据目录。[path] 为 null 时恢复默认目录。
  ///
  /// 非桌面平台直接拒绝。目录必须真实可写（必要时先递归创建），校验通过
  /// 才落盘并清掉缓存的存储路径；不可写时不改动任何配置并返回 false。
  /// 绝不移动或删除旧数据目录里的文件。
  static Future<bool> setCustomDataDirectory(String? path) =>
      _setStorageOverride(dataDir: path, updateDataDir: true);

  /// 设定自定义回收站目录。[path] 为 null 时恢复跟随数据目录。
  static Future<bool> setCustomRecycleBinDirectory(String? path) =>
      _setStorageOverride(recycleBinDir: path, updateRecycleBinDir: true);

  /// 回收站根目录：优先自定义回收站目录，否则为 `<数据目录>/recyclebin`。
  static Future<String?> recycleBinRoot() async {
    if (isDesktop) {
      final custom = (await _loadStorageOverride()).recycleBinDir;
      if (custom != null) return custom;
    }
    final base = await storageDirectory();
    return base == null ? null : p.join(base, 'recyclebin');
  }

  static Future<bool> _setStorageOverride({
    String? dataDir,
    String? recycleBinDir,
    bool updateDataDir = false,
    bool updateRecycleBinDir = false,
  }) async {
    if (!isDesktop) return false;
    final current = await _loadStorageOverride();
    String? nextDataDir = current.dataDir;
    String? nextRecycleBinDir = current.recycleBinDir;
    if (updateDataDir) {
      if (dataDir == null) {
        nextDataDir = null;
      } else {
        final validated = await _validatedWritableDirectory(dataDir);
        if (validated == null) return false;
        nextDataDir = validated;
      }
    }
    if (updateRecycleBinDir) {
      if (recycleBinDir == null) {
        nextRecycleBinDir = null;
      } else {
        final validated = await _validatedWritableDirectory(recycleBinDir);
        if (validated == null) return false;
        nextRecycleBinDir = validated;
      }
    }
    final next = _StorageOverride(
      dataDir: nextDataDir,
      recycleBinDir: nextRecycleBinDir,
    );
    if (!await _writeStorageOverride(next)) return false;
    _storageOverride = next;
    // 数据目录变化要让下一次 storageDirectory() 重新探测；回收站不缓存，
    // recycleBinRoot() 每次读覆盖，立即生效。
    if (updateDataDir) _clearStorageCache();
    return true;
  }

  static void _clearStorageCache() {
    _storageFuture = null;
    _storagePathCache = null;
  }

  /// 校验并规范化一个用户选定目录：必要时创建，必须真实可写。
  static Future<String?> _validatedWritableDirectory(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;
    final normalized = p.normalize(p.absolute(trimmed));
    try {
      await Directory(normalized).create(recursive: true);
    } on FileSystemException {
      return null;
    }
    return await _isWritable(normalized) ? normalized : null;
  }

  static Future<_StorageOverride> _loadStorageOverride() async {
    final cached = _storageOverride;
    if (cached != null) return cached;
    var result = const _StorageOverride();
    final dir = await _defaultSupportDirectoryPath();
    if (dir != null) {
      try {
        final file = File(p.join(dir, _storageOverrideFileName));
        if (await file.exists()) {
          final raw = jsonDecode(await file.readAsString());
          if (raw is Map) {
            result = _StorageOverride(
              dataDir: _cleanOverridePath(raw['dataDir']),
              recycleBinDir: _cleanOverridePath(raw['recycleBinDir']),
            );
          }
        }
      } catch (_) {
        // 配置损坏时按未配置处理，绝不因读取失败而清空或改写。
      }
    }
    _storageOverride = result;
    return result;
  }

  static Future<bool> _writeStorageOverride(_StorageOverride next) async {
    final dir = await _defaultSupportDirectoryPath();
    if (dir == null) return false;
    try {
      await Directory(dir).create(recursive: true);
      final file = File(p.join(dir, _storageOverrideFileName));
      await file.writeAsString(
        jsonEncode({
          if (next.dataDir != null) 'dataDir': next.dataDir,
          if (next.recycleBinDir != null) 'recycleBinDir': next.recycleBinDir,
        }),
        flush: true,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static String? _cleanOverridePath(Object? value) {
    if (value is! String) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// 操作系统固定的默认应用支持目录，与是否设置了数据目录覆盖无关。
  static Future<String?> _defaultSupportDirectoryPath() async {
    try {
      final dir = await getApplicationSupportDirectory().timeout(
        const Duration(seconds: 2),
      );
      return dir.path;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // 设备同步目录
  //
  // 从配对电脑拉下来的项目副本与会话目录都放在应用数据目录下，不进用户
  // 自己的项目根：它们是缓存，删掉之后下一次同步会重新拉。
  // iOS 跟 `projectsRoot` 一样改用文档目录。
  // ---------------------------------------------------------------------

  /// App 数据目录下某个子目录的路径；[create] 为 true 时建好。
  static Future<String?> appDataSubdirectory(
    String name, {
    bool create = false,
  }) async {
    final base = isIos
        ? await _iosDocumentsDirectory()
        : await storageDirectory();
    if (base == null) return null;
    final dir = Directory(p.join(base, name));
    if (create) {
      try {
        await dir.create(recursive: true);
      } on FileSystemException {
        return null;
      }
    }
    return dir.path;
  }

  /// 设备项目副本的根目录：`<app data>/projects/deviceProjects`。
  static Future<String?> deviceProjectsRoot({bool create = false}) async {
    final projects = await projectsRoot(create: create);
    if (projects == null) return null;
    final dir = Directory(p.join(projects, 'deviceProjects'));
    if (create) {
      try {
        await dir.create(recursive: true);
      } on FileSystemException {
        return null;
      }
    }
    return dir.path;
  }

  /// 占位项目的根目录：`<app data>/projects/deviceSessions`。
  static Future<String?> deviceSessionsRoot({bool create = false}) async {
    final projects = await projectsRoot(create: create);
    if (projects == null) return null;
    final dir = Directory(p.join(projects, 'deviceSessions'));
    if (create) {
      try {
        await dir.create(recursive: true);
      } on FileSystemException {
        return null;
      }
    }
    return dir.path;
  }
}

/// 桌面路径覆盖配置的两个可选绝对路径。null 表示未配置（跟随系统默认）。
class _StorageOverride {
  const _StorageOverride({this.dataDir, this.recycleBinDir});

  /// 自定义数据目录。
  final String? dataDir;

  /// 自定义回收站目录。
  final String? recycleBinDir;
}
