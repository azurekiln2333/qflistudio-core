import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import '../models/cloud_project.dart';
import '../models/tutorial.dart';
import '../services/app_paths.dart';
import '../services/code_import_service.dart';
import '../services/external_folder_service.dart';
import '../services/file_service.dart';
import '../services/ios_sandbox_paths.dart';
import '../services/path_key.dart';
import '../services/project_config.dart';
import '../services/project_templates.dart';
import '../services/project_zip_service.dart';
import '../services/recycle_bin.dart';
import '../widgets/project_icon_resolver.dart';

/// 批量导入的一项：扫描结果的路径、名字与语言。
typedef BatchImportItem = ({String path, String? name, String? language});

/// 批量导入里每一项的落点：导入、跳过或失败。
typedef BatchImportOutcome = ({
  String path,
  String name,
  String language,
  bool imported,
  bool skipped,
  String? error,
});

/// 批量导入的后台准备结果（ isolate 内逐条产出）。
class _BatchPrepared {
  const _BatchPrepared({
    required this.path,
    required this.name,
    required this.language,
    required this.type,
    required this.error,
  });

  final String path;
  final String name;
  final String language;
  final String type;
  final String? error;
}

/// 后台 isolate 的入口：逐条校验目录、归一路径、读 .qfli 配置，
/// 把准备好的记录经 SendPort 发回。全部磁盘 IO 都在这里，不碰 UI 线程。
void _batchPrepareEntry(Map<String, Object?> message) async {
  final sendPort = message['sendPort'] as SendPort;
  final items = (message['items'] as List).cast<Map<String, String?>>();
  final writeConfig = message['writeConfig'] == true;
  for (final item in items) {
    final rawPath = (item['path'] ?? '').trim().replaceAll('"', '');
    if (rawPath.isEmpty) {
      sendPort.send(
        const _BatchPrepared(
          path: '',
          name: '',
          language: '',
          type: '',
          error: '请输入项目路径',
        ),
      );
      continue;
    }
    try {
      final dir = Directory(rawPath);
      if (!dir.existsSync()) {
        sendPort.send(
          _BatchPrepared(
            path: rawPath,
            name: item['name'] ?? '',
            language: '',
            type: '',
            error: '目录不存在：$rawPath',
          ),
        );
        continue;
      }
      final normalized = p.normalize(dir.absolute.path);
      final metadata = ProjectConfig.readMetadata(normalized);
      final passedName = item['name']?.trim() ?? '';
      var name =
          metadata.name ??
          (passedName.isNotEmpty ? passedName : p.basename(normalized));
      if (name.isEmpty) name = normalized; // 盘符根目录
      // 已传语言直接复用，绝不重扫磁盘；未传时先 .qfli 再扩展名检测。
      final passedLanguage = item['language']?.trim() ?? '';
      final language = passedLanguage.isNotEmpty
          ? passedLanguage
          : (metadata.language?.isNotEmpty == true
                ? metadata.language!
                : ProjectStore.detectLanguage(normalized));
      final type =
          metadata.type ?? ProjectTemplate.fromLanguage(language)?.type ?? '';
      if (writeConfig) {
        await ProjectConfig.write(
          projectRoot: normalized,
          name: name,
          language: language,
          type: type,
        );
      }
      sendPort.send(
        _BatchPrepared(
          path: normalized,
          name: name,
          language: language,
          type: type,
          error: null,
        ),
      );
    } on Object catch (error) {
      sendPort.send(
        _BatchPrepared(
          path: rawPath,
          name: item['name'] ?? '',
          language: '',
          type: '',
          error: '$error',
        ),
      );
    }
  }
  sendPort.send(null); // 结束标记
}

/// 登记已有文件夹前要读盘的三样：名称、语言、类型。只从后台 isolate 调用。
///
/// 名称和语言优先取 `.qfli/project.json`。没写语言才按扩展名检测。
({String name, String language, String type}) _inspectExistingFolder(
  String directory,
) {
  final metadata = ProjectConfig.readMetadata(directory);
  var name = metadata.name ?? p.basename(directory);
  if (name.isEmpty) name = directory; // 盘符根目录
  final configLanguage = metadata.language ?? '';
  final language = configLanguage.isNotEmpty
      ? configLanguage
      : ProjectStore.detectLanguage(directory);
  final type =
      metadata.type ?? ProjectTemplate.fromLanguage(language)?.type ?? '';
  return (name: name, language: language, type: type);
}

/// 创建/添加项目的结果：成功时 [error] 为 null。
typedef ProjectResult = ({String? error, Project? project});

Future<({String name, String language, String type})> _prepareImportedProject(
  String directory,
) async {
  final metadata = ProjectConfig.readMetadata(directory);
  final name = metadata.name ?? '导入项目';
  final language = metadata.language ?? ProjectStore.detectLanguage(directory);
  final type =
      metadata.type ?? ProjectTemplate.fromLanguage(language)?.type ?? '';
  await ProjectConfig.write(
    projectRoot: directory,
    name: name,
    language: language,
    type: type,
    strict: true,
  );
  return (name: name, language: language, type: type);
}

({List<Project> projects, String? browsedId, Set<String> deletedCloud})
_readProjectRegistry(({String path, IosSandboxPaths? iosPaths}) input) {
  final file = File(input.path);
  if (!file.existsSync()) {
    return (projects: <Project>[], browsedId: null, deletedCloud: <String>{});
  }
  final data = jsonDecode(file.readAsStringSync());
  if (data is! Map || data['projects'] is! List) {
    throw const FormatException('项目列表格式不正确');
  }
  final projects = <Project>[];
  final ids = <String>{};
  for (final item in data['projects'] as List) {
    if (item is! Map) continue;
    try {
      final project = Project.fromJson(Map<String, dynamic>.from(item));
      if (!ids.add(project.id)) continue;
      final iosPaths = input.iosPaths;
      if (iosPaths != null) {
        project.path = iosPaths.resolve(
          project.path,
          relative: item[IosSandboxPaths.relativePathKey],
        );
      }
      if (!project.isCloud) {
        final metadata = ProjectConfig.readMetadata(project.path);
        project.name = metadata.name ?? project.name;
        project.language = metadata.language ?? project.language;
        project.type = metadata.type ?? project.type;
      }
      projects.add(project);
    } catch (_) {
      // 单条损坏不影响其他项目。
    }
  }
  final deletedCloud = <String>{};
  for (final value
      in data['deletedCloud'] is List
          ? data['deletedCloud'] as List
          : const []) {
    if (value is String &&
        RegExp(
          r'^[a-f0-9]{64}/[a-f0-9]{64}/[A-Za-z0-9][A-Za-z0-9_-]{0,127}$',
        ).hasMatch(value)) {
      deletedCloud.add(value);
    }
  }
  return (
    projects: projects,
    browsedId: data['lastBrowsedProjectId'] as String?,
    deletedCloud: deletedCloud,
  );
}

/// 项目注册表管理身份、路径和列表状态；名称与语言优先读取项目配置。
class ProjectStore extends ChangeNotifier {
  ProjectStore({File? storageFile}) : _storageOverride = storageFile;

  final File? _storageOverride;
  final List<Project> _projects = [];
  final Set<Project> _pendingLocalRegistrations = {};
  File? _storage;
  bool _loaded = false;
  Future<void>? _writes;
  int _revision = 0;
  int _cloudGeneration = 0;
  CloudProjectScope? _cloudScope;
  final Set<String> _deletedCloud = {};

  /// Called on login-generation change, refresh start, and before deletion.
  int invalidateCloudRefresh([CloudProjectScope? scope]) {
    _cloudScope = scope;
    return ++_cloudGeneration;
  }

  /// Repeated facades in Home/editor share one store scope, not fresh tickets.
  void bindCloudScope(CloudProjectScope? scope) {
    if (_cloudScope != scope) invalidateCloudRefresh(scope);
  }

  bool cloudRefreshIsCurrent(CloudProjectScope scope, int generation) =>
      _cloudScope == scope && _cloudGeneration == generation;

  List<Project> cloudProjectsFor(CloudProjectScope scope) => projects
      .where(
        (project) =>
            project.belongsToCloudScope(scope) &&
            !_deletedCloud.contains('${scope.key}/${project.cloudId}'),
      )
      .toList();

  bool _isDeletedCloud(Project project) {
    if (!project.isCloud ||
        project.cloudOrigin == null ||
        project.cloudAccountId == null) {
      return false;
    }
    try {
      final scope = CloudProjectScope(
        origin: project.cloudOrigin!,
        accountId: project.cloudAccountId!,
      );
      return _deletedCloud.contains('${scope.key}/${project.cloudId}');
    } on CloudOperationException {
      return false; // Preserve malformed legacy metadata without adopting it.
    }
  }

  /// 文件树上一次浏览的项目（跨编辑器会话记忆）。
  String? lastBrowsedProjectId;

  bool get loaded => _loaded;
  bool _loading = false;
  bool get loading => _loading && !_loaded;

  /// 按最近打开时间倒序。
  List<Project> get projects {
    final list = [..._projects];
    list.sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    return list;
  }

  Future<void> load() async {
    _loading = true;
    try {
      await _reload();
    } catch (_) {
      // 配置文件损坏时保持空列表，避免应用无法启动。
    }
    _loading = false;
    _loaded = true;
    notifyListeners();
  }

  /// 重新读取注册表与项目元数据。重复刷新不追加记录，也不清理本地目录。
  Future<void> refresh() async {
    await _reload();
    notifyListeners();
  }

  Future<void> _reload() async {
    _storage ??= _storageOverride ?? await _resolveStorageFile();
    final iosPaths = AppPaths.isIos ? await AppPaths.iosSandboxPaths() : null;
    // New registrations can queue while refresh waits for an earlier write.
    while (true) {
      final pendingWrite = _writes;
      if (pendingWrite == null) break;
      await pendingWrite;
      if (identical(pendingWrite, _writes)) break;
    }
    final revision = _revision;
    final result = await compute(_readProjectRegistry, (
      path: _storage!.path,
      iosPaths: iosPaths,
    ));
    // 读取期间发生了创建、收藏等操作时保留较新的内存状态。
    if (revision != _revision) return;
    _deletedCloud.addAll(result.deletedCloud);
    _projects
      ..clear()
      ..addAll(result.projects.where((project) => !_isDeletedCloud(project)));
    lastBrowsedProjectId = result.browsedId;
    await _resolveExternalPaths();
  }

  /// 按书签重新解析外部根路径。
  ///
  /// 书签解析出新的容器路径时改写 `project.path`（不是目录迁移），并落盘。
  /// 原生通道缺失时安静返回，路径保持原值。
  Future<void> _resolveExternalPaths() async {
    if (!_projects.any((project) => project.isExternalFolder)) return;
    final folders = await ExternalFolderService.restore();
    if (folders.isEmpty) return;
    final byId = <String, String>{
      for (final folder in folders) folder.id: folder.path,
    };
    var changed = false;
    for (final project in _projects) {
      final id = project.externalFolderId;
      if (id == null) continue;
      final resolved = byId[id];
      if (resolved == null || resolved.isEmpty) continue;
      if (p.equals(p.normalize(project.path), p.normalize(resolved))) continue;
      project.path = resolved;
      changed = true;
    }
    if (changed) await _persist();
  }

  static Map<String, dynamic> _registryEntry(
    Project project,
    IosSandboxPaths? iosPaths,
  ) {
    final entry = project.toJson();
    final relative = iosPaths?.relativePath(project.path);
    if (relative != null) entry[IosSandboxPaths.relativePathKey] = relative;
    return entry;
  }

  Future<File> _resolveStorageFile() async {
    final base = await AppPaths.storageDirectory();
    if (base == null) {
      throw const FileSystemException('未找到可写的存储目录');
    }
    return File(p.join(base, 'projects.json'));
  }

  Future<void> _persist({
    VoidCallback? onFailure,
    Project? registering,
    VoidCallback? ensureCurrent,
  }) {
    _revision++;
    final file = _storage;
    if (file == null) {
      _pendingLocalRegistrations.remove(registering);
      return Future.value();
    }
    // 顺序落盘，避免收藏、最近打开与下拉刷新相互覆盖。
    Future<void> write() async {
      Directory? temporaryDirectory;
      File? temporaryFile;
      try {
        ensureCurrent?.call();
        final iosPaths = AppPaths.isIos
            ? await AppPaths.iosSandboxPaths()
            : null;
        ensureCurrent?.call();
        final data = {
          'version': 1,
          'deletedCloud': _deletedCloud.toList()..sort(),
          'projects': [
            for (final project in _projects)
              if (!_isDeletedCloud(project) &&
                  (!_pendingLocalRegistrations.contains(project) ||
                      identical(project, registering)))
                _registryEntry(project, iosPaths),
          ],
          if (lastBrowsedProjectId != null)
            'lastBrowsedProjectId': lastBrowsedProjectId,
        };
        final encoded = const JsonEncoder.withIndent('  ').convert(data);
        await file.parent.create(recursive: true);
        ensureCurrent?.call();
        temporaryDirectory = await file.parent.createTemp(
          '.qfli-project-registry-',
        );
        ensureCurrent?.call();
        temporaryFile = File(p.join(temporaryDirectory.path, 'registry.json'));
        await temporaryFile.writeAsString(encoded, flush: true);
        ensureCurrent?.call();
        // The final fence and atomic publication have no asynchronous gap.
        temporaryFile.renameSync(file.path);
        _pendingLocalRegistrations.remove(registering);
      } catch (_) {
        onFailure?.call();
        rethrow;
      } finally {
        if (temporaryFile != null) {
          try {
            await temporaryFile.delete();
          } on FileSystemException {
            // Successful replacement already moved the temporary file.
          }
        }
        if (temporaryDirectory != null) {
          try {
            await temporaryDirectory.delete();
          } on FileSystemException {
            // Leave any unrelated entries that appeared during the write.
          }
        }
      }
    }

    final previous = _writes;
    final pending = previous == null ? write() : previous.then((_) => write());
    // Callers receive the failure, while refresh and later writes can continue.
    _writes = pending.catchError((Object _) {});
    return pending;
  }

  Future<ProjectResult> _registerLocalProject(
    Project project, {
    CloudSession? session,
  }) async {
    if (!_loaded) await load();
    session?.ensureCurrent();
    _projects.add(project);
    _pendingLocalRegistrations.add(project);
    try {
      _storage ??= _storageOverride ?? await _resolveStorageFile();
      session?.ensureCurrent();
      await _persist(
        ensureCurrent: session?.ensureCurrent,
        registering: project,
        onFailure: () {
          _pendingLocalRegistrations.remove(project);
          _projects.remove(project);
          _revision++;
        },
      );
    } catch (error) {
      _pendingLocalRegistrations.remove(project);
      _projects.remove(project);
      _revision++;
      notifyListeners();
      return (
        error: error is FileSystemException ? error.message : '$error',
        project: null,
      );
    }
    // 只在真正落盘成功后才登记内存里的外部根。
    // 放在 `_persist` 之后，回滚分支就不需要任何撤销逻辑。
    // 只写映射，不碰通道，不会每次文件操作都多一次握手。
    // `pick()` 已经登记过选中的根，这里兼顾直接调 add 的调用方。
    final externalFolderId = project.externalFolderId;
    if (externalFolderId != null) {
      ExternalFolderService.adopt(
        ExternalFolder(
          id: externalFolderId,
          name: project.name,
          path: project.path,
        ),
      );
    }
    notifyListeners();
    return (error: null, project: project);
  }

  /// 在 [location] 下按语言创建项目目录；显示名称独立保存在项目配置中。
  /// [template] 决定写入哪些初始 demo 文件。
  Future<ProjectResult> createProject({
    required String name,
    required String location,
    ProjectTemplate template = ProjectTemplate.empty,
  }) async {
    return _createProject(
      name: name,
      location: location,
      template: template,
      cloudId: null,
    );
  }

  /// Creates a real registered project and places an example in its entry file.
  Future<ProjectResult> createProjectFromExample({
    required String name,
    required ExampleCode example,
    String? location,
    String? fileName,
  }) async {
    final selectedFileName =
        fileName ?? CodeImportService.suggestedFileName(example.type);
    if (!CodeImportService.isValidFileName(selectedFileName)) {
      throw CodeImportException(
        CodeImportFailure.invalidFileName,
        selectedFileName,
      );
    }
    final root = location ?? await AppPaths.projectsRoot(create: true);
    if (root == null) {
      return (error: '未找到可写的项目目录', project: null);
    }
    final template =
        ProjectTemplate.fromType(example.type) ??
        ProjectTemplate.fromType(
          example.type.trim().toLowerCase() == 'html' ? 'web' : example.type,
        ) ??
        ProjectTemplate.empty;

    // Java: the entry file must be `<ClassName>.java` and the source's entry
    // class/constructors/self-references renamed to match. The dialog passes the
    // bare class name; resolveImport throws clearly when the source cannot be
    // safely interpreted or the rename would collide.
    var source = example.code;
    var entryName = selectedFileName;
    if (CodeImportService.isJavaType(example.type)) {
      final resolved = CodeImportService.resolveImport(
        example,
        selectedFileName,
      );
      entryName = resolved.fileName;
      source = resolved.code;
    }

    final entryFile = p.join(
      p.dirname(template.mainFile ?? 'src/snippet.txt'),
      entryName,
    );
    final importedFiles = CodeImportService.projectFiles(
      example: example,
      entryFile: entryFile,
      code: source,
    );
    final files = <TemplateFile>[
      for (final file in template.files)
        if (file.path != template.mainFile &&
            !importedFiles.keys.any(
              (name) => p.equals(p.normalize(name), p.normalize(file.path)),
            ))
          file,
      for (final entry in importedFiles.entries)
        TemplateFile(entry.key, entry.value),
    ];
    return _createProject(
      name: name,
      location: root,
      template: template,
      cloudId: null,
      files: files,
      entryFile: entryFile,
      // Imported examples get a unique ASCII `demo_*` directory so a Chinese
      // display title never becomes a filesystem name.
      asciiDemoDirectory: true,
      type: template == ProjectTemplate.empty
          ? example.type.trim().toLowerCase()
          : template.type,
      language: template == ProjectTemplate.empty
          ? example.type.trim()
          : template.language,
    );
  }

  Future<ProjectResult> _createProject({
    required String name,
    required String location,
    required ProjectTemplate template,
    required String? cloudId,
    List<TemplateFile>? files,
    String? entryFile,
    String? type,
    String? language,
    bool asciiDemoDirectory = false,
  }) async {
    final projectType = type ?? template.type;
    final projectLanguage = language ?? template.language;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return (error: '请输入项目名称', project: null);
    if (!FileService.isValidEntryName(trimmed) || trimmed.contains('\u0000')) {
      return (error: '项目名称不能包含 \\ / : * ? " < > | 等字符', project: null);
    }
    final locationPath = location.trim();
    final dir = Directory(locationPath);
    if (locationPath.isEmpty || !dir.existsSync()) {
      return (error: '位置目录不存在：$locationPath', project: null);
    }
    late final String fullPath;
    Directory? createdDirectory;
    Future<void> discardExampleDirectory() async {
      final directory = createdDirectory;
      if (files == null || directory == null) return;
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // Keep the original import failure if cleanup is also denied.
      }
    }

    try {
      final directory = asciiDemoDirectory && files != null
          ? AppPaths.createAsciiDemoProjectDirectory(
              location: dir.path,
              type: projectType,
              language: projectLanguage,
            )
          : AppPaths.createProjectDirectory(
              location: dir.path,
              name: trimmed,
              type: projectType,
              language: projectLanguage,
            );
      createdDirectory = directory;
      fullPath = directory.path;
      await Directory(p.join(fullPath, 'src')).create(recursive: true);
      for (final file in files ?? template.files) {
        final target = File(p.join(fullPath, file.path));
        await target.parent.create(recursive: true);
        await target.create(exclusive: true);
        await target.writeAsString(file.content, flush: true);
      }
      await ProjectConfig.write(
        projectRoot: fullPath,
        name: trimmed,
        language: projectLanguage,
        type: projectType,
        entryFile: entryFile,
        strict: true,
      );
    } on FileSystemException catch (e) {
      await discardExampleDirectory();
      return (error: '创建项目失败：${e.message}', project: null);
    }
    final project = Project.create(
      name: trimmed,
      path: fullPath,
      cloudId: cloudId,
      language: projectLanguage,
      type: projectType,
    );
    final result = await _registerLocalProject(project);
    if (result.error != null) await discardExampleDirectory();
    return result;
  }

  /// Import a .qsz ZIP into its own private directory and register a fresh local
  /// identity. Existing projects and their files are never replaced.
  Future<ProjectResult> importProjectArchive(Uint8List bytes) async {
    String? createdPath;
    try {
      _storage ??= _storageOverride ?? await _resolveStorageFile();
      final root = await AppPaths.projectsRoot(create: true);
      if (root == null) {
        return (error: '未找到可写的项目目录', project: null);
      }
      createdPath = await ProjectZipService.restoreProject(
        bytes,
        projectsRoot: root,
      );
      final metadata = await compute(_prepareImportedProject, createdPath);
      final project = Project.create(
        name: metadata.name,
        path: createdPath,
        language: metadata.language,
        type: metadata.type,
      );
      final result = await _registerLocalProject(project);
      if (result.error == null) return result;
      await Directory(createdPath).delete(recursive: true);
      return result;
    } catch (error) {
      if (createdPath != null) {
        try {
          await Directory(createdPath).delete(recursive: true);
        } on FileSystemException {
          // Keep the import/registry error if cleaning up also fails.
        }
      }
      return (
        error: error is FileSystemException ? error.message : '$error',
        project: null,
      );
    }
  }

  /// 注册一个磁盘上已存在的文件夹。
  Future<ProjectResult> addExisting(String rawPath) =>
      _registerExistingFolder(rawPath);

  /// 注册一个用户选择的外部文件夹。
  ///
  /// [folderId] 是原生书签 id。外部目录不写 `.qfli`（裁定 R5），
  /// 名称与语言只落在注册表。
  Future<ProjectResult> addExistingExternal(
    String rawPath, {
    required String folderId,
  }) => _registerExistingFolder(rawPath, externalFolderId: folderId);

  /// 登记一个外部 / Herdr Agent 会话发现的项目根目录。
  ///
  /// 与 [addExisting] 的差别：
  ///
  /// * **幂等**：按 canonicalPathKey 去重，已存在时直接返回既有
  ///   [Project]，不重复添加，也不覆盖用户已有的 `cloudId`、
  ///   `favorite`、`lastOpenedAt`；
  /// * **不污染原目录**：绝不往目录里写 `.qfli/project.json`（外部可能
  ///   是未授权的干净 Git 仓库，写入会污染 `git status`），元数据只
  ///   落进主程序总表 `projects.json`；
  /// * **只读项目内配置**：目录内已有 `.qfli/project.json` 时读取其
  ///   name / language / type，没有才按扩展名 [detectLanguage]。
  ///
  /// 返回 null 表示路径无效（空、不存在或不是目录）。
  Future<Project?> registerDiscoveredProject(String rawRootPath) async {
    final path = rawRootPath.trim().replaceAll('"', '');
    if (path.isEmpty) return null;
    final dir = Directory(path);
    if (!dir.existsSync()) return null;
    final normalized = p.normalize(dir.absolute.path);
    final key = canonicalPathKey(normalized);
    if (key.isEmpty) return null;

    // 幂等去重：已登记（含云端镜像、外部书签、设备占位）直接复用，
    // 不覆盖任何用户已有状态。canonicalPathKey 归一 Windows 盘符与大小写。
    Project? registered() {
      for (final existing in _projects) {
        if (canonicalPathKey(existing.path) == key) return existing;
      }
      return null;
    }

    final known = registered();
    if (known != null) return known;

    // 只读项目内已有的 .qfli/project.json；不写入，避免污染外部 Git 仓库。
    // 大目录读得久，放到后台 isolate，界面线程不等。
    final folder = await compute(_inspectExistingFolder, normalized);
    // 等的这段时间里同一个目录可能已经登记，不加第二条。
    final registeredMeanwhile = registered();
    if (registeredMeanwhile != null) return registeredMeanwhile;

    final project = Project.create(
      name: folder.name,
      path: normalized,
      language: folder.language,
      type: folder.type,
    );
    final result = await _registerLocalProject(project);
    return result.project;
  }

  Future<ProjectResult> _registerExistingFolder(
    String rawPath, {
    String? externalFolderId,
  }) async {
    final path = rawPath.trim().replaceAll('"', '');
    if (path.isEmpty) return (error: '请输入项目路径', project: null);
    final dir = Directory(path);
    if (!dir.existsSync()) return (error: '目录不存在：$path', project: null);
    final normalized = p.normalize(dir.absolute.path);
    bool registered() => _projects.any(
      (e) => p.canonicalize(e.path) == p.canonicalize(normalized),
    );
    if (registered()) return (error: '该项目已在列表中', project: null);
    // 语言优先取项目配置文件（.qfli/project.json），没有才做扩展名检测。
    // 大目录读得久，放到后台 isolate，界面线程不等。
    final folder = await compute(_inspectExistingFolder, normalized);
    // 等的这段时间里同一个目录可能已经登记，不加第二条。
    if (registered()) return (error: '该项目已在列表中', project: null);
    if (externalFolderId == null) {
      await ProjectConfig.write(
        projectRoot: normalized,
        name: folder.name,
        language: folder.language,
        type: folder.type,
      );
    }
    final project = Project.create(
      name: folder.name,
      path: normalized,
      language: folder.language,
      type: folder.type,
      externalFolderId: externalFolderId,
    );
    return _registerLocalProject(project);
  }

  /// 批量异步导入本地项目：扫描对话框与导入控制器用。
  ///
  /// 目录校验、路径归一、读取 .qfli 配置与语言检测全部放进单个后台
  /// isolate（已传语言直接复用，绝不重扫磁盘）。每一项准备好后立刻在
  /// 内存里登记并经 [onItem] 回调汇报落点，整个批次只落盘一次、只
  /// 通知一次监听者。
  ///
  /// [writeProjectConfig] 默认 false：扫描导入外部项目时不往项目目录写
  /// `.qfli/project.json`（不污染干净仓库，也避免逐个目录 fsync）。
  /// 单条手动创建仍走 [addExisting]，保持原有行为。
  Future<({int imported, int skipped, String? firstError})> addExistingBatch(
    List<BatchImportItem> items, {
    bool writeProjectConfig = false,
    void Function(int done, int total, BatchImportOutcome outcome)? onItem,
  }) async {
    if (items.isEmpty) return (imported: 0, skipped: 0, firstError: null);
    // 静默装载：load() 末尾会 notifyListeners，加上批次结尾的一次就变
    // 成两次通知。这里复用 _reload 的语义但不发通知，保证整个批次只在
    // 末尾通知一次监听者。
    if (!_loaded) {
      try {
        await _reload();
      } catch (_) {
        // 配置文件损坏时保持空列表，与 load() 的行为一致。
      }
      _loaded = true;
    }
    // 已登记的路径键：canonicalPathKey 归一后比较，幂等去重。
    final known = <String>{
      for (final project in _projects)
        if (canonicalPathKey(project.path).isNotEmpty)
          canonicalPathKey(project.path),
    };
    final total = items.length;
    var done = 0;
    var imported = 0;
    var skipped = 0;
    String? firstError;
    final added = <Project>[];

    // 后台 isolate 逐条准备（全部磁盘 IO），UI isolate 只负责登记。
    final prepared = <_BatchPrepared>[];
    Object? spawnError;
    try {
      final port = ReceivePort();
      await Isolate.spawn(_batchPrepareEntry, {
        'sendPort': port.sendPort,
        'items': [
          for (final item in items)
            {'path': item.path, 'name': item.name, 'language': item.language},
        ],
        'writeConfig': writeProjectConfig,
      });
      await for (final message in port) {
        if (message == null) break; // 结束标记
        prepared.add(message as _BatchPrepared);
      }
      port.close();
    } on Object catch (error) {
      spawnError = error;
    }
    // isolate 起不来（极少数嵌入环境）时整体报错，不落回主线程逐条扫盘。
    if (spawnError != null) {
      return (imported: 0, skipped: 0, firstError: '批量准备失败：$spawnError');
    }

    for (final record in prepared) {
      done++;
      if (record.error != null || record.path.isEmpty) {
        firstError ??= record.error ?? '未知错误';
        onItem?.call(done, total, (
          path: record.path,
          name: record.name,
          language: record.language,
          imported: false,
          skipped: false,
          error: record.error ?? '未知错误',
        ));
        continue;
      }
      final key = canonicalPathKey(record.path);
      if (key.isNotEmpty && !known.add(key)) {
        skipped++;
        onItem?.call(done, total, (
          path: record.path,
          name: record.name,
          language: record.language,
          imported: false,
          skipped: true,
          error: null,
        ));
        continue;
      }
      final project = Project.create(
        name: record.name,
        path: record.path,
        language: record.language,
        type: record.type,
      );
      _projects.add(project);
      added.add(project);
      imported++;
      onItem?.call(done, total, (
        path: record.path,
        name: record.name,
        language: record.language,
        imported: true,
        skipped: false,
        error: null,
      ));
    }

    if (added.isEmpty) {
      return (imported: 0, skipped: skipped, firstError: firstError);
    }
    try {
      _storage ??= _storageOverride ?? await _resolveStorageFile();
      // 整个批次只落盘一次。
      await _persist(
        onFailure: () {
          for (final project in added) {
            _projects.remove(project);
          }
          _revision++;
        },
      );
    } catch (error) {
      for (final project in added) {
        _projects.remove(project);
      }
      _revision++;
      notifyListeners();
      return (
        imported: 0,
        skipped: skipped,
        firstError: error is FileSystemException ? error.message : '$error',
      );
    }
    // 内存一次性 addAll 后只通知这一次。
    notifyListeners();
    return (imported: imported, skipped: skipped, firstError: firstError);
  }

  /// 注册一个云端项目（本地镜像目录 + 服务器 cloudId）。
  Future<ProjectResult> addCloudProject({
    required String name,
    required String cloudId,
    required String cachePath,
    String language = '',
    CloudProjectScope? scope,
    CloudSession? session,
  }) async {
    scope ??= session?.scope;
    session?.ensureCurrent();
    if (session != null && session.scope != scope) {
      return (error: '云端项目账号不匹配', project: null);
    }
    if (scope == null) return (error: '请先登录云端账号', project: null);
    if (_projects.any(
      (e) => e.cloudId == cloudId && e.belongsToCloudScope(scope!),
    )) {
      return (error: '该云端项目已在列表中', project: null);
    }
    CloudProjectScope.validateCloudId(cloudId);
    if (_deletedCloud.contains('${scope.key}/$cloudId')) {
      return (error: '该云端项目已删除，请刷新列表', project: null);
    }
    final project = Project.create(
      name: name,
      path: cachePath,
      cloudId: cloudId,
      cloudOrigin: scope.origin,
      cloudAccountId: scope.accountId,
      language: language,
    );
    return _registerLocalProject(project, session: session);
  }

  /// 合并云端目录信息；保留本地收藏、最近打开时间和未同步文件。
  Future<void> remapCloudId(
    String oldId,
    String newId, {
    CloudProjectScope? scope,
    int? generation,
  }) async {
    if (scope == null ||
        generation == null ||
        !cloudRefreshIsCurrent(scope, generation)) {
      return;
    }
    for (final project in _projects) {
      if (project.cloudId == oldId && project.belongsToCloudScope(scope)) {
        project.cloudId = newId;
      }
    }
    await _persist();
    notifyListeners();
  }

  Future<void> mergeCloudProjects(
    Iterable<Project> projects, {
    CloudProjectScope? scope,
    int? generation,
    CloudSession? session,
    bool reconcile = false,
  }) async {
    session?.ensureCurrent();
    if (scope == null ||
        generation == null ||
        !cloudRefreshIsCurrent(scope, generation)) {
      return;
    }
    final rows = projects.toList();
    final liveIds = rows
        .where((p) => p.belongsToCloudScope(scope))
        .map((p) => p.cloudId)
        .toSet();
    final removed = reconcile
        ? _projects
              .where(
                (p) =>
                    p.belongsToCloudScope(scope) &&
                    !liveIds.contains(p.cloudId),
              )
              .toList()
        : <Project>[];
    _projects.removeWhere(removed.contains);
    final priorGeneration = _cloudGeneration;
    final added = <Project>[];
    final renamed = <Project, String>{};
    for (final project in rows) {
      if (!project.belongsToCloudScope(scope) ||
          _deletedCloud.contains('${scope.key}/${project.cloudId}')) {
        continue;
      }
      final existing = _projects.where(
        (item) =>
            item.cloudId == project.cloudId && item.belongsToCloudScope(scope),
      );
      if (existing.isEmpty) {
        _projects.add(project);
        added.add(project);
      } else {
        // Do not move an old mirror: it may hold unsent editor changes.
        renamed[existing.first] = existing.first.name;
        existing.first.name = project.name;
      }
    }
    void ensureCurrent() {
      session?.ensureCurrent();
      if (!cloudRefreshIsCurrent(scope, priorGeneration)) {
        throw const CloudOperationException('staleRefresh', '云端列表已更新，请重试');
      }
    }

    try {
      await _persist(ensureCurrent: ensureCurrent);
    } catch (_) {
      // Roll back only this merge's entries, never a newer refresh/delete.
      if (_cloudGeneration == priorGeneration) {
        _projects.removeWhere(added.contains);
        _projects.addAll(removed.where((p) => !_isDeletedCloud(p)));
        for (final entry in renamed.entries) {
          entry.key.name = entry.value;
        }
      }
      rethrow;
    }
    notifyListeners();
  }

  /// Records a server-confirmed fact for exactly one origin/account/id.
  /// removeDeletedCloudProject persists this set with the registry.
  void recordCloudDeletion(Project project, CloudProjectScope scope) {
    if (!project.belongsToCloudScope(scope)) {
      throw const CloudOperationException('scope', '云端项目账号不匹配');
    }
    _deletedCloud.add('${scope.key}/${project.cloudId}');
    ++_cloudGeneration;
    ++_revision;
  }

  /// Remote deletion has already succeeded. Keep bytes, await durable registry
  /// removal, and retain a tombstone even when disk persistence fails.
  Future<void> removeDeletedCloudProject(
    Project project,
    CloudProjectScope scope,
  ) async {
    // A confirmed remote deletion is a durable fact, not a current-session
    // request. Finish its exact scoped registry mutation even after logout.
    if (!project.belongsToCloudScope(scope)) {
      throw const CloudOperationException('scope', '云端项目账号不匹配');
    }
    recordCloudDeletion(project, scope);
    _projects.removeWhere(
      (item) =>
          item.cloudId == project.cloudId && item.belongsToCloudScope(scope),
    );
    try {
      if (!_loaded) await load();
      // load may have observed a pre-delete registry. Apply only this exact
      // scope again after it completes, preserving all other loaded rows.
      _projects.removeWhere(
        (item) =>
            item.cloudId == project.cloudId && item.belongsToCloudScope(scope),
      );
      _storage ??= _storageOverride ?? await _resolveStorageFile();
      await _persist();
    } finally {
      notifyListeners();
    }
  }

  /// 仅从列表移除，不删除磁盘文件（适用于目录已失效的项目）。
  void remove(Project project) {
    _projects.removeWhere((e) => e.id == project.id);
    unawaited(_persist());
    notifyListeners();
  }

  /// 删除项目。默认只从列表移除，不碰磁盘目录（安全第一）。
  ///
  /// 仅当 [deleteFiles] 为 true 且项目不是外部文件夹时，才先压缩整个文件夹
  /// 备份到回收站 projects_bin，再从磁盘删除并移出列表。返回错误信息，null
  /// 表示成功。外部文件夹只移出列表并释放书签（裁定 R6），用户目录保持不动。
  Future<String?> deleteProject(
    Project project, {
    bool deleteFiles = false,
  }) async {
    if (project.isCloud) return '云端项目请在云端管理中删除';
    if (!deleteFiles || project.isExternalFolder) {
      _projects.removeWhere((e) => e.id == project.id);
      await _persist();
      if (project.isExternalFolder) {
        final folderId = project.externalFolderId;
        if (folderId != null) {
          await ExternalFolderService.release(folderId);
        }
      }
      notifyListeners();
      return null;
    }
    final dir = Directory(project.path);
    if (dir.existsSync()) {
      final backupError = await RecycleBin.backupProject(
        dir,
        projectName: project.name,
      );
      if (backupError != null) return backupError;
      try {
        await dir.delete(recursive: true);
      } on FileSystemException catch (e) {
        return '删除项目文件夹失败：${e.message}';
      }
    }
    _projects.removeWhere((e) => e.id == project.id);
    await _persist();
    notifyListeners();
    return null;
  }

  /// 按 ID 查找项目。
  Project? projectById(String? id) {
    if (id == null) return null;
    for (final p in _projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// 记录文件树当前浏览的项目（持久化）。
  void setBrowsedProject(Project project) {
    if (lastBrowsedProjectId == project.id) return;
    lastBrowsedProjectId = project.id;
    unawaited(_persist());
  }

  /// 切换收藏状态。
  Future<void> setFavorite(Project project, bool value) async {
    project.favorite = value;
    await _persist();
    notifyListeners();
  }

  /// 设置或清除项目的自定义图标路径（传 null 或空白恢复默认图标）。
  Future<void> setIconPath(Project project, String? iconPath) async {
    final normalized = iconPath?.trim();
    project.iconPath = (normalized == null || normalized.isEmpty)
        ? null
        : normalized;
    clearProjectIconCache();
    await _persist();
    notifyListeners();
  }

  /// 目录语言检测：按扩展名统计，取出现最多的一类。
  static String detectLanguage(String dirPath) {
    const extToLang = {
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
    final counts = <String, int>{};
    void scan(Directory dir) {
      for (final e in dir.listSync(followLinks: false)) {
        if (e is Directory) {
          if (p.basename(e.path) == 'src') scan(e);
        } else {
          final lang = extToLang[p.extension(e.path).toLowerCase()];
          if (lang != null) counts[lang] = (counts[lang] ?? 0) + 1;
        }
      }
    }

    try {
      scan(Directory(dirPath));
    } on FileSystemException {
      return '';
    }
    String? best;
    var bestCount = 0;
    counts.forEach((lang, n) {
      if (n > bestCount) {
        best = lang;
        bestCount = n;
      }
    });
    return best ?? '';
  }

  /// 更新最近打开时间并持久化。
  void touch(Project project) {
    project.lastOpenedAt = DateTime.now();
    unawaited(_persist());
    notifyListeners();
  }

  // -------------------------------------------------------------------------
  // 设备项目（追加块，不改动上面的既有方法）
  //
  // 占位项目只为一个配对电脑上的会话而存在。它们和其他项目一样进列表、
  // 一样持久化，差别只在删除时的判定：没拉过文件的占位项目可以随会话一起
  // 消失，拉过文件的就当成用户自己的项目。
  // -------------------------------------------------------------------------

  /// 已在列表里的同一个会话占位项目，没有则返回 null。
  Project? deviceProjectFor({
    required String hostId,
    required String sessionId,
  }) {
    for (final project in _projects) {
      if (project.deviceHostId == hostId &&
          project.deviceSessionId == sessionId) {
        return project;
      }
    }
    return null;
  }

  /// 登记一个设备占位项目；同会话已存在时直接复用。
  Future<ProjectResult> registerDeviceProject(Project project) async {
    final existing = deviceProjectFor(
      hostId: project.deviceHostId ?? '',
      sessionId: project.deviceSessionId ?? '',
    );
    if (existing != null) {
      existing.placeholder = project.placeholder;
      existing.deviceRoot = project.deviceRoot;
      existing.lastOpenedAt = DateTime.now();
      unawaited(_persist());
      notifyListeners();
      return (error: null, project: existing);
    }
    return _registerLocalProject(project);
  }

  /// 会话结束后清理占位项目：没拉过文件就移除记录，拉过文件的保留。
  Future<bool> discardDevicePlaceholder({
    required String hostId,
    required String sessionId,
  }) async {
    final project = deviceProjectFor(hostId: hostId, sessionId: sessionId);
    if (project == null) return false;
    if (project.filesPulled || !project.placeholder) return false;
    remove(project);
    return true;
  }
}
