import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../config/api_config.dart';
import '../models/cloud_project.dart';
import '../models/project.dart';
import '../sync/cloud_sync_manifest.dart';
import '../sync/three_way_sync_state.dart';
import 'api_client.dart';
import 'cloud_cache_paths.dart';
import 'cloud_cache_service.dart';
import 'project_templates.dart';

/// 云端项目条目（服务器返回）。
class CloudProjectInfo {
  const CloudProjectInfo({
    required this.id,
    required this.name,
    required this.fileCount,
  });
  final String id;
  final String name;
  final int fileCount;
  static CloudProjectInfo fromJson(Map<String, dynamic> j) => CloudProjectInfo(
    id: j['id'] as String,
    name: j['name'] as String,
    fileCount: (j['files'] as num?)?.toInt() ?? 0,
  );
}

/// 云端文件条目。
class CloudFileInfo {
  const CloudFileInfo({required this.path, required this.mtime});
  final String path;
  final double mtime;
  static CloudFileInfo fromJson(Map<String, dynamic> j) => CloudFileInfo(
    path: CloudCachePaths.relative(j['path'] as String),
    mtime: (j['mtime'] as num).toDouble(),
  );
}

enum SyncState { idle, syncing, synced, offline }

/// Editor workspace sync. Complete remote snapshots live in a separate owner.
/// A pull may seed/update known clean files, but never prunes local edits.
class CloudSyncService {
  CloudSyncService._({
    required this.cloudId,
    required this.localPath,
    required this.scope,
    required this.session,
    required this.root,
    required this.name,
    required this.cache,
  }) : manifestStore = CloudSyncManifestStore(
         manifestPath: p.join(root, CloudSyncManifestStore.fileName),
         legacyWorkspaceJsonPath: p.join(root, 'workspace.json'),
       ) {
    if (scope != null) CloudWorkspaceActivity.open(_activityKey);
  }

  static CloudSession? activeSession;
  static const CloudSyncChangeDetector _changeDetector =
      CloudSyncChangeDetector();
  final String cloudId;
  final String localPath;
  final String root;
  final String name;
  final CloudProjectScope? scope;
  final CloudSession? session;
  final CloudCacheService cache;
  final CloudSyncManifestStore manifestStore;
  bool _disposed = false;
  final _stateController = StreamController<SyncState>.broadcast();
  Stream<SyncState> get stateStream => _stateController.stream;
  SyncState _state = SyncState.idle;
  final Map<String, Future<String?>> _pushes = {};
  SyncState get state => _state;
  String get _activityKey => CloudWorkspaceActivity.key(scope!, cloudId);

  void _setState(SyncState state) {
    _state = state;
    if (!_stateController.isClosed) _stateController.add(state);
  }

  static Future<CloudSyncService> open({
    required String cloudId,
    required String name,
    String? testHome,
    String? cachePath,
    CloudProjectScope? scope,
    CloudSession? session,
    CloudCacheService? cache,
  }) async {
    CloudProjectScope.validateCloudId(cloudId);
    final captured = session ?? activeSession;
    scope ??= captured?.scope;
    if (captured != null && captured.scope != scope) {
      throw const CloudOperationException('scope', '云端项目账号不匹配');
    }
    final owner =
        cache ??
        (testHome == null
            ? CloudCacheService.instance
            : CloudCacheService(
                projectsRootOverride: p.join(testHome, 'projects'),
              ));
    // No implicit account ownership for legacy callers. Preserve their old
    // files, but fail closed on every later network operation.
    final root = scope == null
        ? p.dirname(cachePath ?? '')
        : await owner.projectRoot(scope, cloudId);
    final path =
        cachePath ??
        (scope == null
            ? throw const CloudOperationException('scope', '请先登录云端账号')
            : p.join(root, 'workspace'));
    CloudCachePaths.noLinks(path);
    if (scope != null &&
        p.equals(p.absolute(path), p.join(p.absolute(root), 'workspace'))) {
      if (captured == null) {
        throw const CloudOperationException('scope', '请先登录云端账号');
      }
      captured.ensureCurrent();
      owner.ensureOwner(
        root,
        Project.create(
          name: name,
          path: path,
          cloudId: cloudId,
          cloudOrigin: scope.origin,
          cloudAccountId: scope.accountId,
        ),
        captured,
      );
      CloudCachePaths.directory(path);
      try {
        await owner.restoreWorkspace(
          Project.create(
            name: name,
            path: path,
            cloudId: cloudId,
            cloudOrigin: scope.origin,
            cloudAccountId: scope.accountId,
          ),
          captured,
          path,
        );
      } on CloudOperationException catch (error) {
        if (error.code != 'manifest') rethrow;
        // An invalid cache never replaces locally recoverable workspace bytes.
      } on FormatException {
        // Opening remains possible; pull reports the invalid cache separately.
      }
    }
    captured?.ensureCurrent();
    return CloudSyncService._(
      cloudId: cloudId,
      localPath: path,
      scope: scope,
      session: captured,
      root: root,
      name: name,
      cache: owner,
    );
  }

  CloudSession _capture(String token) {
    final captured = session;
    if (_disposed ||
        captured == null ||
        scope == null ||
        captured.scope != scope ||
        !captured.acceptsToken(token)) {
      throw const CloudOperationException('sessionChanged', '云端会话已变化，请重新打开项目');
    }
    captured.ensureCurrent();
    if (scope!.origin != ApiConfig.origin) {
      throw const CloudOperationException('origin', '云端服务来源不匹配');
    }
    if (!p.equals(
      p.absolute(localPath),
      p.join(p.absolute(root), 'workspace'),
    )) {
      throw const CloudOperationException('legacy', '旧镜像已保留，请从云端列表重新打开');
    }
    CloudCachePaths.noLinks(localPath);
    return captured;
  }

  Project get _project => Project.create(
    name: name,
    path: localPath,
    cloudId: cloudId,
    cloudOrigin: scope!.origin,
    cloudAccountId: scope!.accountId,
  );

  bool existsAnyFile() {
    final dir = Directory(localPath);
    if (!dir.existsSync()) return false;
    return dir
        .listSync(recursive: true, followLinks: false)
        .any((e) => e is File);
  }

  /// Compares current local workspace files against the persisted SHA-256
  /// manifest on disk. Accurately retains unsynced-change state across app
  /// restarts without relying on in-memory activity flags.
  Future<CloudSyncDiff> inspectLocalChanges({
    bool verifyAllHashes = false,
  }) async {
    final baseline = await manifestStore.load();
    final inspected = await _changeDetector.inspectWorkspace(
      localPath,
      baseline: baseline,
      verifyAllHashes: verifyAllHashes,
    );
    return inspected.diff;
  }

  /// Whether the local workspace differs from the last-synced manifest on disk.
  Future<bool> hasUnsyncedChanges({bool verifyAllHashes = false}) async {
    final diff = await inspectLocalChanges(verifyAllHashes: verifyAllHashes);
    return diff.hasChanges;
  }

  /// Persists the current workspace scan as the synced manifest baseline.
  Future<CloudSyncManifest> _persistWorkspaceManifest({
    DateTime? syncedAt,
  }) async {
    final previous = await manifestStore.load();
    final scanned = await _changeDetector.scanWorkspace(
      localPath,
      baseline: previous,
    );
    final updated = scanned.copyWith(
      revision: (previous?.revision ?? 0) + 1,
      syncedAt: (syncedAt ?? DateTime.now().toUtc()).toUtc(),
    );
    await manifestStore.save(updated);
    return updated;
  }

  Future<void> _recordManifestFile(
    String relative,
    List<int>? bytes,
    String absolutePath,
  ) async {
    final previous = await manifestStore.load() ?? CloudSyncManifest.empty();
    final now = DateTime.now().toUtc();
    if (bytes == null) {
      await manifestStore.save(previous.withoutPath(relative, syncedAt: now));
      return;
    }
    var mtimeMs = now.millisecondsSinceEpoch;
    try {
      final stat = await File(absolutePath).stat();
      if (stat.type == FileSystemEntityType.file) {
        mtimeMs = stat.modified.toUtc().millisecondsSinceEpoch;
      }
    } on FileSystemException {
      // Fall back to current UTC timestamp if the file was already moved.
    }
    final entry = SyncManifestEntry(
      path: relative,
      sha256: CloudSyncChangeDetector.hashBytes(bytes),
      size: bytes.length,
      mtimeMs: mtimeMs,
    );
    await manifestStore.save(previous.withEntry(entry, syncedAt: now));
  }

  Future<({int pulled, String? error})> pullAll({
    required String token,
    bool onlyIfMissing = false,
  }) async {
    _setState(SyncState.syncing);
    CloudSnapshot? snapshot;
    try {
      final session = _capture(token);
      snapshot = await cache.prepareSnapshot(
        project: _project,
        session: session,
      );
      final pulled = await cache.populateWorkspace(
        project: _project,
        session: session,
        workspace: localPath,
        snapshot: snapshot,
        onlyIfMissing: onlyIfMissing,
      );
      await _persistWorkspaceManifest();
      _setState(SyncState.synced);
      return (pulled: pulled, error: null);
    } catch (error) {
      _setState(SyncState.offline);
      return (pulled: 0, error: _message(error));
    } finally {
      await snapshot?.release();
    }
  }

  /// Uploads all locally added, modified, and deleted files detected by
  /// [inspectLocalChanges] using the batch `/cloud/projects/:id/sync` endpoint.
  Future<({int uploaded, int deleted, String? error})> pushPendingChanges({
    required String token,
    void Function(ThreeWaySyncProgress progress)? onProgress,
  }) async {
    if (scope != null) CloudWorkspaceActivity.beginPush(_activityKey);
    _setState(SyncState.syncing);
    try {
      final session = _capture(token);
      if (cache.isBusy(scope!, cloudId)) {
        throw const CloudOperationException('busy', '缓存正在处理，已保留本地修改');
      }
      final diff = await inspectLocalChanges();
      if (!diff.hasChanges) {
        _setState(SyncState.synced);
        return (uploaded: 0, deleted: 0, error: null);
      }
      final toUpload = <SyncManifestEntry>[...diff.added, ...diff.modified];
      final toDelete = List<String>.of(diff.deleted);
      final totalFiles = toUpload.length + toDelete.length;
      final totalBytes = toUpload.fold<int>(0, (sum, item) => sum + item.size);

      var doneFiles = 0;
      var doneBytes = 0;
      const maxBatchOps = 512;

      final api = cache.api.scopedCloud(session);
      final pendingWrites = <({SyncManifestEntry entry, List<int> bytes})>[];
      for (final entry in toUpload) {
        final fullPath = CloudCachePaths.resolve(localPath, entry.path);
        CloudCachePaths.regularFile(fullPath);
        final bytes = await File(fullPath).readAsBytes();
        pendingWrites.add((entry: entry, bytes: bytes));
      }

      var writeCursor = 0;
      var deleteCursor = 0;
      while (writeCursor < pendingWrites.length ||
          deleteCursor < toDelete.length) {
        final batchFiles = <Map<String, dynamic>>[];
        final batchWrites = <({SyncManifestEntry entry, List<int> bytes})>[];
        final batchDeletes = <String>[];
        var ops = 0;
        while (writeCursor < pendingWrites.length && ops < maxBatchOps) {
          final item = pendingWrites[writeCursor++];
          batchFiles.add(<String, dynamic>{
            'path': item.entry.path,
            'content': base64Encode(item.bytes),
          });
          batchWrites.add(item);
          ops++;
        }
        while (deleteCursor < toDelete.length && ops < maxBatchOps) {
          batchDeletes.add(toDelete[deleteCursor++]);
          ops++;
        }

        await api.sync(cloudId, files: batchFiles, deletes: batchDeletes);

        for (final item in batchWrites) {
          final fullPath = CloudCachePaths.resolve(localPath, item.entry.path);
          CloudCacheService.recordSyncedFile(root, item.entry.path, item.bytes);
          CloudWorkspaceActivity.markSynced(_activityKey, fullPath);
          doneFiles++;
          doneBytes += item.bytes.length;
          onProgress?.call(
            ThreeWaySyncProgress(
              direction: ThreeWaySyncDirection.pushToCloud,
              doneFiles: doneFiles,
              totalFiles: totalFiles,
              doneBytes: doneBytes,
              totalBytes: totalBytes,
              currentPath: item.entry.path,
            ),
          );
        }
        for (final path in batchDeletes) {
          final fullPath = CloudCachePaths.resolve(localPath, path);
          CloudCacheService.recordSyncedFile(root, path, null);
          CloudWorkspaceActivity.markSynced(_activityKey, fullPath);
          doneFiles++;
          onProgress?.call(
            ThreeWaySyncProgress(
              direction: ThreeWaySyncDirection.pushToCloud,
              doneFiles: doneFiles,
              totalFiles: totalFiles,
              doneBytes: doneBytes,
              totalBytes: totalBytes,
              currentPath: path,
            ),
          );
        }
      }

      await _persistWorkspaceManifest();
      _setState(SyncState.synced);
      return (uploaded: toUpload.length, deleted: toDelete.length, error: null);
    } catch (error) {
      _setState(SyncState.offline);
      return (uploaded: 0, deleted: 0, error: _message(error));
    } finally {
      if (scope != null) CloudWorkspaceActivity.endPush(_activityKey);
    }
  }

  Future<String?> pushFile(String token, String absolutePath) async {
    try {
      return await pushBytes(
        token,
        absolutePath,
        await File(absolutePath).readAsBytes(),
      );
    } catch (error) {
      return _message(error);
    }
  }

  Future<String?> pushBytes(
    String token,
    String absolutePath,
    List<int> bytes,
  ) {
    final previous = _pushes[absolutePath];
    // Count queued work as well as active uploads. Clearing cannot run in the
    // gap while an earlier upload is still finishing.
    if (scope != null) {
      CloudWorkspaceActivity.markDirty(_activityKey, absolutePath);
      CloudWorkspaceActivity.beginPush(_activityKey);
    }
    final ownedBytes = List<int>.of(bytes);
    final next = () async {
      if (previous != null) await previous;
      return _pushBytes(token, absolutePath, ownedBytes);
    }();
    _pushes[absolutePath] = next;
    return next.whenComplete(() {
      if (scope != null) CloudWorkspaceActivity.endPush(_activityKey);
      if (identical(_pushes[absolutePath], next)) _pushes.remove(absolutePath);
    });
  }

  String _relative(String absolutePath) {
    if (!p.isWithin(p.absolute(localPath), p.absolute(absolutePath))) {
      throw const CloudOperationException('path', '文件不在云端项目目录内');
    }
    CloudCachePaths.noLinks(absolutePath);
    return CloudCachePaths.relative(
      p.relative(absolutePath, from: localPath).replaceAll(r'\', '/'),
    );
  }

  Future<String?> _pushBytes(
    String token,
    String absolutePath,
    List<int> bytes,
  ) async {
    _setState(SyncState.syncing);
    try {
      final session = _capture(token);
      final relative = _relative(absolutePath);
      if (cache.isBusy(scope!, cloudId)) {
        throw const CloudOperationException('busy', '缓存正在处理，已保留本地修改');
      }
      await cache.api
          .scopedCloud(session)
          .writeFile(cloudId, relative, base64Encode(bytes));
      CloudCacheService.recordSyncedFile(root, relative, bytes);
      await _recordManifestFile(relative, bytes, absolutePath);
      CloudWorkspaceActivity.markSynced(_activityKey, absolutePath);
      _setState(SyncState.synced);
      return null;
    } catch (error) {
      _setState(SyncState.offline);
      return _message(error);
    }
  }

  Future<String?> pushDelete(String token, String absolutePath) async {
    if (scope != null) {
      CloudWorkspaceActivity.markDirty(_activityKey, absolutePath);
      CloudWorkspaceActivity.beginPush(_activityKey);
    }
    _setState(SyncState.syncing);
    try {
      final session = _capture(token);
      final relative = _relative(absolutePath);
      if (cache.isBusy(scope!, cloudId)) {
        throw const CloudOperationException('busy', '缓存正在处理，已保留本地修改');
      }
      await cache.api.scopedCloud(session).deleteFile(cloudId, relative);
      CloudCacheService.recordSyncedFile(root, relative, null);
      await _recordManifestFile(relative, null, absolutePath);
      CloudWorkspaceActivity.markSynced(_activityKey, absolutePath);
      _setState(SyncState.synced);
      return null;
    } catch (error) {
      _setState(SyncState.offline);
      return _message(error);
    } finally {
      if (scope != null) CloudWorkspaceActivity.endPush(_activityKey);
    }
  }

  static Future<({String? id, String? error})> createCloudProject({
    required String token,
    required String name,
    required ProjectTemplate template,
    CloudProjectScope? scope,
    CloudSession? session,
  }) async {
    CloudSyncService? service;
    try {
      final captured = session ?? activeSession;
      scope ??= captured?.scope;
      if (captured == null ||
          captured.scope != scope ||
          !captured.acceptsToken(token)) {
        throw const CloudOperationException('scope', '请先登录云端账号');
      }
      final created = await ApiClient.instance
          .scopedCloud(captured)
          .createProject(name);
      final id = CloudProjectScope.validateCloudId(created['id'] as String);
      service = await open(
        cloudId: id,
        name: name,
        scope: scope,
        session: captured,
      );
      final files = template.files.isEmpty
          ? [const TemplateFile('src/.gitkeep', '')]
          : template.files;
      for (final file in files) {
        captured.ensureCurrent();
        final path = CloudCachePaths.resolve(service.localPath, file.path);
        CloudCachePaths.directory(p.dirname(path));
        CloudCachePaths.noLinks(path);
        File(path).writeAsStringSync(file.content, flush: true);
        final error = await service.pushFile(token, path);
        if (error != null) return (id: id, error: error);
      }
      return (id: id, error: null);
    } catch (error) {
      return (id: null, error: _message(error));
    } finally {
      service?.dispose();
    }
  }

  Future<({String stdout, String stderr, int exitCode})> git(
    String token,
    String action, {
    String? message,
    String? url,
  }) async {
    final captured = _capture(token);
    final result = await cache.api.cloudGit(
      captured.token,
      cloudId,
      action: action,
      message: message,
      url: url,
    );
    captured.ensureCurrent();
    return result;
  }

  static String _message(Object error) => error is CloudOperationException
      ? error.message
      : error is FileSystemException
      ? '同步文件读写失败'
      : '云端同步失败，请重试';
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (scope != null) CloudWorkspaceActivity.close(_activityKey);
    unawaited(_stateController.close());
  }
}
