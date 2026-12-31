import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../services/cloud_cache_paths.dart';
import 'cloud_sync_manifest.dart';
import 'device_file_port.dart';
import 'device_sync.dart';
import 'sync_cache.dart';
import 'three_way_sync_state.dart';

/// Narrow transport interface for Cloud Project synchronization so
/// [ThreeWaySyncController] can coordinate with `ScopedCloudApi` in production
/// and deterministic fakes in tests.
abstract interface class CloudRemotePort {
  /// Lists files currently stored on the cloud server.
  Future<Map<String, RemoteFileDescriptor>> listFiles();

  /// Downloads raw file bytes for [relativePath] from the cloud server.
  Future<List<int>> readFile(String relativePath);

  /// Applies batch uploads and deletions to the cloud server.
  Future<void> syncBatch({
    required List<({String path, List<int> bytes})> writes,
    required List<String> deletes,
  });
}

/// Optional callback invoked when a sync detects conflicts that need
/// user-chosen resolutions before completing.
typedef SyncConflictPromptHandler =
    Future<Map<String, SyncConflictResolution>?> Function(
      List<SyncConflictItem> conflicts,
    );

/// Coordinates 3-way synchronization state across Phone (local workspace),
/// Desktop (paired computer via [DeviceFilePort] / [DeviceSyncService]), and
/// Server Cloud Projects ([CloudRemotePort]).
class ThreeWaySyncController extends ChangeNotifier {
  ThreeWaySyncController({
    required this.workspaceDir,
    required this.manifestStore,
    this.cloudPort,
    this.desktopPort,
    this.desktopRemoteRoot,
    this.desktopLocalRoot,
    this.desktopCacheKey = '',
    this.desktopCache,
    this.onConflictPrompt,
    CloudSyncChangeDetector? detector,
    String phoneLabel = '本机',
    String desktopLabel = '配对电脑',
    String cloudLabel = '云端项目',
  }) : _detector = detector ?? const CloudSyncChangeDetector() {
    _state = ThreeWaySyncSnapshot(
      endpoints: <SyncEndpoint, SyncEndpointStatus>{
        SyncEndpoint.phone: SyncEndpointStatus(
          endpoint: SyncEndpoint.phone,
          connection: SyncEndpointConnectionState.online,
          label: phoneLabel,
        ),
        SyncEndpoint.desktop: SyncEndpointStatus(
          endpoint: SyncEndpoint.desktop,
          connection: desktopPort == null
              ? SyncEndpointConnectionState.unconfigured
              : SyncEndpointConnectionState.unknown,
          label: desktopLabel,
        ),
        SyncEndpoint.cloud: SyncEndpointStatus(
          endpoint: SyncEndpoint.cloud,
          connection: cloudPort == null
              ? SyncEndpointConnectionState.unconfigured
              : SyncEndpointConnectionState.unknown,
          label: cloudLabel,
        ),
      },
    );
  }

  final String workspaceDir;
  final CloudSyncManifestStore manifestStore;
  final CloudRemotePort? cloudPort;
  final DeviceFilePort? desktopPort;
  final String? desktopRemoteRoot;
  final String? desktopLocalRoot;
  final String desktopCacheKey;
  final SyncCache? desktopCache;
  final SyncConflictPromptHandler? onConflictPrompt;
  final CloudSyncChangeDetector _detector;

  late ThreeWaySyncSnapshot _state;
  bool _disposed = false;

  ThreeWaySyncSnapshot get state => _state;

  void _emit(ThreeWaySyncSnapshot next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  Map<SyncEndpoint, SyncEndpointStatus> _updateEndpoint(
    SyncEndpoint endpoint, {
    SyncEndpointConnectionState? connection,
    DateTime? lastSyncedAt,
    int? revision,
    String? detail,
    bool clearDetail = false,
  }) {
    final map = Map<SyncEndpoint, SyncEndpointStatus>.of(_state.endpoints);
    final existing = map[endpoint];
    if (existing != null) {
      map[endpoint] = existing.copyWith(
        connection: connection,
        lastSyncedAt: lastSyncedAt,
        revision: revision,
        detail: detail,
        clearDetail: clearDetail,
      );
    }
    return Map<SyncEndpoint, SyncEndpointStatus>.unmodifiable(map);
  }

  /// Scans local disk against the persisted SHA-256 manifest.
  ///
  /// Works completely offline and restores accurate "local changes pending"
  /// vs. "synced" state after an app restart.
  Future<ThreeWaySyncSnapshot> refreshLocalState({
    bool verifyAllHashes = false,
  }) async {
    try {
      final baseline = await manifestStore.load();
      final inspected = await _detector.inspectWorkspace(
        workspaceDir,
        baseline: baseline,
        verifyAllHashes: verifyAllHashes,
      );
      final diff = inspected.diff;
      final phase = diff.hasChanges
          ? ThreeWaySyncPhase.localChangesPending
          : (baseline == null
                ? ThreeWaySyncPhase.idle
                : ThreeWaySyncPhase.synced);
      final endpoints = _updateEndpoint(
        SyncEndpoint.phone,
        connection: SyncEndpointConnectionState.online,
        lastSyncedAt: baseline?.syncedAt,
        revision: baseline?.revision ?? 0,
        detail: diff.hasChanges ? '${diff.totalChangedCount} 处本地改动' : '与上次同步一致',
      );
      _emit(
        _state.copyWith(
          phase: phase,
          localDiff: diff,
          endpoints: endpoints,
          lastSyncedAt: baseline?.syncedAt,
          revision: baseline?.revision ?? 0,
          clearProgress: true,
          clearError: true,
        ),
      );
      return _state;
    } on Object catch (error) {
      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.error,
          errorMessage: _formatError('读取本地改动失败', error),
          clearProgress: true,
        ),
      );
      return _state;
    }
  }

  /// Checks 3-way status against Cloud (and optionally Desktop) without
  /// modifying local or remote files.
  Future<ThreeWaySyncSnapshot> checkStatus({
    bool includeDesktop = true,
    bool verifyAllHashes = false,
  }) async {
    _emit(
      _state.copyWith(
        phase: ThreeWaySyncPhase.syncing,
        progress: const ThreeWaySyncProgress(
          direction: ThreeWaySyncDirection.threeWayCheck,
          doneFiles: 0,
          totalFiles: 0,
        ),
        clearError: true,
      ),
    );

    final baseline = await manifestStore.load();
    final inspected = await _detector.inspectWorkspace(
      workspaceDir,
      baseline: baseline,
      verifyAllHashes: verifyAllHashes,
    );
    final localManifest = inspected.current;
    final localDiff = inspected.diff;

    var endpoints = _updateEndpoint(
      SyncEndpoint.phone,
      connection: SyncEndpointConnectionState.online,
      lastSyncedAt: baseline?.syncedAt,
      revision: baseline?.revision ?? 0,
      detail: localDiff.hasChanges
          ? '${localDiff.totalChangedCount} 处本地改动'
          : '与上次同步一致',
    );

    final conflicts = <SyncConflictItem>[];
    var remotePending = 0;
    var anyOffline = false;
    String? firstError;

    // 1. Check Server Cloud endpoint if configured.
    if (cloudPort != null) {
      try {
        final remoteFiles = await cloudPort!.listFiles();
        final comparisons = _detector.diffThreeWay(
          base: baseline,
          local: localManifest,
          remote: remoteFiles,
        );
        final cloudConflicts = _extractConflicts(
          comparisons,
          SyncEndpoint.cloud,
        );
        conflicts.addAll(cloudConflicts);
        final cloudRemoteChanges = comparisons
            .where((c) => c.outcome == ThreeWayFileOutcome.remoteOnly)
            .length;
        remotePending += cloudRemoteChanges;
        endpoints = _updateEndpointFrom(
          endpoints,
          SyncEndpoint.cloud,
          connection: SyncEndpointConnectionState.online,
          lastSyncedAt: baseline?.syncedAt,
          revision: baseline?.revision ?? 0,
          detail: cloudConflicts.isNotEmpty
              ? '${cloudConflicts.length} 个文件存在冲突'
              : cloudRemoteChanges > 0
              ? '云端有 $cloudRemoteChanges 处更新'
              : '已连接 · ${remoteFiles.length} 个文件',
        );
      } on SocketException catch (_) {
        anyOffline = true;
        endpoints = _updateEndpointFrom(
          endpoints,
          SyncEndpoint.cloud,
          connection: SyncEndpointConnectionState.offline,
          detail: '网络不可用',
        );
      } on Object catch (error) {
        if (_looksOffline(error)) {
          anyOffline = true;
          endpoints = _updateEndpointFrom(
            endpoints,
            SyncEndpoint.cloud,
            connection: SyncEndpointConnectionState.offline,
            detail: '暂时离线',
          );
        } else {
          firstError ??= _formatError('检查云端状态失败', error);
          endpoints = _updateEndpointFrom(
            endpoints,
            SyncEndpoint.cloud,
            connection: SyncEndpointConnectionState.offline,
            detail: firstError,
          );
        }
      }
    }

    // 2. Check Paired Desktop endpoint if configured.
    if (includeDesktop &&
        desktopPort != null &&
        desktopRemoteRoot != null &&
        desktopRemoteRoot!.isNotEmpty) {
      try {
        final fsManifest = await desktopPort!.manifest(desktopRemoteRoot!);
        final remoteMap = <String, RemoteFileDescriptor>{
          for (final entry in fsManifest.entries)
            if (entry.isFile)
              entry.path: RemoteFileDescriptor.fromFsEntry(entry),
        };
        final comparisons = _detector.diffThreeWay(
          base: baseline,
          local: localManifest,
          remote: remoteMap,
        );
        final desktopConflicts = _extractConflicts(
          comparisons,
          SyncEndpoint.desktop,
        );
        // Avoid duplicating paths already flagged by cloud.
        final seenPaths = conflicts.map((c) => c.path).toSet();
        for (final item in desktopConflicts) {
          if (seenPaths.add(item.path)) conflicts.add(item);
        }
        final desktopRemoteChanges = comparisons
            .where((c) => c.outcome == ThreeWayFileOutcome.remoteOnly)
            .length;
        remotePending += desktopRemoteChanges;
        endpoints = _updateEndpointFrom(
          endpoints,
          SyncEndpoint.desktop,
          connection: SyncEndpointConnectionState.online,
          detail: desktopConflicts.isNotEmpty
              ? '${desktopConflicts.length} 个文件与电脑冲突'
              : desktopRemoteChanges > 0
              ? '电脑有 $desktopRemoteChanges 处更新'
              : '在线 · ${remoteMap.length} 个文件',
        );
      } on Object catch (error) {
        if (_looksOffline(error)) {
          anyOffline = true;
          endpoints = _updateEndpointFrom(
            endpoints,
            SyncEndpoint.desktop,
            connection: SyncEndpointConnectionState.offline,
            detail: '电脑未在线',
          );
        } else {
          firstError ??= _formatError('检查电脑状态失败', error);
          endpoints = _updateEndpointFrom(
            endpoints,
            SyncEndpoint.desktop,
            connection: SyncEndpointConnectionState.offline,
            detail: firstError,
          );
        }
      }
    }

    final ThreeWaySyncPhase phase;
    if (conflicts.isNotEmpty) {
      phase = ThreeWaySyncPhase.conflict;
    } else if (firstError != null) {
      phase = ThreeWaySyncPhase.error;
    } else if (anyOffline &&
        cloudPort != null &&
        endpoints[SyncEndpoint.cloud]?.connection ==
            SyncEndpointConnectionState.offline) {
      phase = ThreeWaySyncPhase.offline;
    } else if (localDiff.hasChanges) {
      phase = ThreeWaySyncPhase.localChangesPending;
    } else if (remotePending > 0) {
      phase = ThreeWaySyncPhase.remoteChangesAvailable;
    } else {
      phase = ThreeWaySyncPhase.synced;
    }

    _emit(
      _state.copyWith(
        phase: phase,
        localDiff: localDiff,
        remotePendingCount: remotePending,
        conflicts: List<SyncConflictItem>.unmodifiable(conflicts),
        endpoints: endpoints,
        lastSyncedAt: baseline?.syncedAt,
        revision: baseline?.revision ?? 0,
        errorMessage: firstError,
        clearError: firstError == null,
        clearProgress: true,
      ),
    );
    return _state;
  }

  /// Synchronizes the local workspace with the Server Cloud Project.
  ///
  /// Performs a 3-way comparison first. If conflicts exist and
  /// [resolutions] does not cover them all, invokes [onConflictPrompt] when
  /// provided; otherwise transitions to [ThreeWaySyncPhase.conflict] and stops
  /// safely without overwriting either side.
  Future<ThreeWaySyncSnapshot> syncWithCloud({
    Map<String, SyncConflictResolution>? resolutions,
  }) async {
    final port = cloudPort;
    if (port == null) {
      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.error,
          errorMessage: '未配置云端项目同步通道',
          clearProgress: true,
        ),
      );
      return _state;
    }

    try {
      final baseline = await manifestStore.load();
      final inspected = await _detector.inspectWorkspace(
        workspaceDir,
        baseline: baseline,
      );
      final localManifest = inspected.current;

      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.syncing,
          localDiff: inspected.diff,
          progress: const ThreeWaySyncProgress(
            direction: ThreeWaySyncDirection.threeWayCheck,
            doneFiles: 0,
            totalFiles: 0,
          ),
          clearError: true,
        ),
      );

      final remoteFiles = await port.listFiles();
      final comparisons = _detector.diffThreeWay(
        base: baseline,
        local: localManifest,
        remote: remoteFiles,
      );
      final conflicts = _extractConflicts(comparisons, SyncEndpoint.cloud);

      var resolvedMap = Map<String, SyncConflictResolution>.of(
        resolutions ?? const <String, SyncConflictResolution>{},
      );
      if (conflicts.isNotEmpty) {
        final unresolved = conflicts
            .where((c) => !resolvedMap.containsKey(c.path))
            .toList();
        if (unresolved.isNotEmpty && onConflictPrompt != null) {
          final prompted = await onConflictPrompt!(unresolved);
          if (prompted != null) {
            resolvedMap.addAll(prompted);
          }
        }
        final stillUnresolved = conflicts
            .where((c) => !resolvedMap.containsKey(c.path))
            .toList();
        if (stillUnresolved.isNotEmpty) {
          _emit(
            _state.copyWith(
              phase: ThreeWaySyncPhase.conflict,
              localDiff: inspected.diff,
              conflicts: List<SyncConflictItem>.unmodifiable(stillUnresolved),
              endpoints: _updateEndpoint(
                SyncEndpoint.cloud,
                connection: SyncEndpointConnectionState.online,
                detail: '${stillUnresolved.length} 个文件存在冲突',
              ),
              clearProgress: true,
              clearError: true,
            ),
          );
          return _state;
        }
      }

      // Plan pushes, pulls, and local deletes from 3-way outcomes + resolutions.
      final toUpload = <String>[];
      final toDeleteRemote = <String>[];
      final toDownload = <String>[];
      final toDeleteLocal = <String>[];
      final conflictBackupLocal = <String>[];
      final skippedPaths = <String>{};

      for (final comp in comparisons) {
        switch (comp.outcome) {
          case ThreeWayFileOutcome.inSync:
            break;
          case ThreeWayFileOutcome.localOnly:
            if (comp.local != null) {
              toUpload.add(comp.path);
            } else {
              toDeleteRemote.add(comp.path);
            }
          case ThreeWayFileOutcome.remoteOnly:
            if (comp.remote != null) {
              toDownload.add(comp.path);
            } else {
              toDeleteLocal.add(comp.path);
            }
          case ThreeWayFileOutcome.conflictBothModified:
          case ThreeWayFileOutcome.conflictLocalModifiedRemoteDeleted:
          case ThreeWayFileOutcome.conflictLocalDeletedRemoteModified:
          case ThreeWayFileOutcome.conflictBothAddedDifferent:
            final choice = resolvedMap[comp.path]!;
            switch (choice) {
              case SyncConflictResolution.keepLocal:
                if (comp.local != null) {
                  toUpload.add(comp.path);
                } else {
                  toDeleteRemote.add(comp.path);
                }
              case SyncConflictResolution.keepRemote:
                if (comp.remote != null) {
                  toDownload.add(comp.path);
                } else {
                  toDeleteLocal.add(comp.path);
                }
              case SyncConflictResolution.keepBoth:
                if (comp.local != null) {
                  conflictBackupLocal.add(comp.path);
                }
                if (comp.remote != null) {
                  toDownload.add(comp.path);
                }
              case SyncConflictResolution.skip:
                skippedPaths.add(comp.path);
            }
        }
      }

      final totalOps =
          toUpload.length +
          toDeleteRemote.length +
          toDownload.length +
          toDeleteLocal.length;
      final totalBytes =
          toUpload.fold<int>(
            0,
            (sum, path) => sum + (localManifest.entries[path]?.size ?? 0),
          ) +
          toDownload.fold<int>(
            0,
            (sum, path) => sum + (remoteFiles[path]?.size ?? 0),
          );
      var doneOps = 0;
      var doneBytes = 0;

      // 1. Preserve local conflict copies when keepBoth was selected.
      for (final path in conflictBackupLocal) {
        final source = File(CloudCachePaths.resolve(workspaceDir, path));
        if (await source.exists()) {
          final backupRelative = _nextConflictCopyPath(workspaceDir, path);
          final backupTarget = File(
            CloudCachePaths.resolve(workspaceDir, backupRelative),
          );
          await backupTarget.parent.create(recursive: true);
          await source.copy(backupTarget.path);
          toUpload.add(backupRelative);
        }
      }

      // 2. Pull remote additions / updates.
      for (final path in toDownload) {
        final bytes = await port.readFile(path);
        final target = File(CloudCachePaths.resolve(workspaceDir, path));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(bytes, flush: true);
        doneOps++;
        doneBytes += bytes.length;
        _emit(
          _state.copyWith(
            phase: ThreeWaySyncPhase.syncing,
            progress: ThreeWaySyncProgress(
              direction: ThreeWaySyncDirection.pullFromCloud,
              doneFiles: doneOps,
              totalFiles: totalOps,
              doneBytes: doneBytes,
              totalBytes: totalBytes,
              currentPath: path,
            ),
          ),
        );
      }

      // 3. Apply remote deletions locally.
      for (final path in toDeleteLocal) {
        final target = File(CloudCachePaths.resolve(workspaceDir, path));
        if (await target.exists()) {
          await target.delete();
        }
        doneOps++;
        _emit(
          _state.copyWith(
            phase: ThreeWaySyncPhase.syncing,
            progress: ThreeWaySyncProgress(
              direction: ThreeWaySyncDirection.pullFromCloud,
              doneFiles: doneOps,
              totalFiles: totalOps,
              doneBytes: doneBytes,
              totalBytes: totalBytes,
              currentPath: path,
            ),
          ),
        );
      }

      // 4. Push local additions / modifications / deletions in batches.
      if (toUpload.isNotEmpty || toDeleteRemote.isNotEmpty) {
        final writes = <({String path, List<int> bytes})>[];
        for (final path in toUpload) {
          final file = File(CloudCachePaths.resolve(workspaceDir, path));
          final bytes = await file.readAsBytes();
          writes.add((path: path, bytes: bytes));
        }
        await port.syncBatch(writes: writes, deletes: toDeleteRemote);
        for (final item in writes) {
          doneOps++;
          doneBytes += item.bytes.length;
          _emit(
            _state.copyWith(
              phase: ThreeWaySyncPhase.syncing,
              progress: ThreeWaySyncProgress(
                direction: ThreeWaySyncDirection.pushToCloud,
                doneFiles: doneOps,
                totalFiles: totalOps,
                doneBytes: doneBytes,
                totalBytes: totalBytes,
                currentPath: item.path,
              ),
            ),
          );
        }
        for (final path in toDeleteRemote) {
          doneOps++;
          _emit(
            _state.copyWith(
              phase: ThreeWaySyncPhase.syncing,
              progress: ThreeWaySyncProgress(
                direction: ThreeWaySyncDirection.pushToCloud,
                doneFiles: doneOps,
                totalFiles: totalOps,
                doneBytes: doneBytes,
                totalBytes: totalBytes,
                currentPath: path,
              ),
            ),
          );
        }
      }

      // 5. Persist updated SHA-256 manifest (preserving baseline for skipped
      //    conflicts so they remain detected on subsequent checks).
      final rescanned = await _detector.scanWorkspace(workspaceDir);
      final nextEntries = Map<String, SyncManifestEntry>.of(rescanned.entries);
      for (final skipped in skippedPaths) {
        final prior = baseline?.entries[skipped];
        if (prior == null) {
          nextEntries.remove(skipped);
        } else {
          nextEntries[skipped] = prior;
        }
      }
      final now = DateTime.now().toUtc();
      final nextRevision = (baseline?.revision ?? 0) + 1;
      final savedManifest = CloudSyncManifest(
        revision: nextRevision,
        syncedAt: now,
        entries: nextEntries,
      );
      await manifestStore.save(savedManifest);

      final remainingConflicts = conflicts
          .where((c) => skippedPaths.contains(c.path))
          .toList();
      final postDiff = _detector.diff(
        baseline: savedManifest,
        current: rescanned,
      );
      final finalPhase = remainingConflicts.isNotEmpty
          ? ThreeWaySyncPhase.conflict
          : (postDiff.hasChanges
                ? ThreeWaySyncPhase.localChangesPending
                : ThreeWaySyncPhase.synced);

      var endpoints = _updateEndpoint(
        SyncEndpoint.phone,
        connection: SyncEndpointConnectionState.online,
        lastSyncedAt: now,
        revision: nextRevision,
        detail: postDiff.hasChanges
            ? '${postDiff.totalChangedCount} 处本地改动'
            : '已同步',
      );
      endpoints = _updateEndpointFrom(
        endpoints,
        SyncEndpoint.cloud,
        connection: SyncEndpointConnectionState.online,
        lastSyncedAt: now,
        revision: nextRevision,
        detail: remainingConflicts.isNotEmpty
            ? '${remainingConflicts.length} 个冲突待处理'
            : '已同步',
      );

      _emit(
        _state.copyWith(
          phase: finalPhase,
          localDiff: postDiff,
          remotePendingCount: 0,
          conflicts: List<SyncConflictItem>.unmodifiable(remainingConflicts),
          endpoints: endpoints,
          lastSyncedAt: now,
          revision: nextRevision,
          clearProgress: true,
          clearError: true,
        ),
      );
      return _state;
    } on Object catch (error) {
      final offline = _looksOffline(error);
      _emit(
        _state.copyWith(
          phase: offline ? ThreeWaySyncPhase.offline : ThreeWaySyncPhase.error,
          endpoints: _updateEndpoint(
            SyncEndpoint.cloud,
            connection: SyncEndpointConnectionState.offline,
            detail: offline ? '网络不可用' : _formatError('云端同步失败', error),
          ),
          errorMessage: offline
              ? '网络不可用，本地改动已保留'
              : _formatError('云端同步失败', error),
          clearProgress: true,
        ),
      );
      return _state;
    }
  }

  /// Synchronizes from the paired Desktop via [DeviceSyncService], emitting
  /// structured [ThreeWaySyncProgress] updates and updating the persisted
  /// manifest on completion.
  Future<ThreeWaySyncSnapshot> syncWithDesktop() async {
    final port = desktopPort;
    final remoteRoot = desktopRemoteRoot;
    final localRoot = desktopLocalRoot;
    if (port == null ||
        remoteRoot == null ||
        remoteRoot.isEmpty ||
        localRoot == null ||
        localRoot.isEmpty) {
      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.error,
          errorMessage: '未配置配对电脑同步路径',
          clearProgress: true,
        ),
      );
      return _state;
    }

    try {
      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.syncing,
          progress: const ThreeWaySyncProgress(
            direction: ThreeWaySyncDirection.pullFromDesktop,
            doneFiles: 0,
            totalFiles: 0,
          ),
          clearError: true,
        ),
      );
      final service = DeviceSyncService(port: port, cache: desktopCache);
      final plan = await service.plan(
        remoteRoot: remoteRoot,
        localRoot: localRoot,
        cacheKey: desktopCacheKey,
      );
      final report = await service.apply(
        plan,
        onProgress: (progress) {
          _emit(
            _state.copyWith(
              phase: ThreeWaySyncPhase.syncing,
              progress: ThreeWaySyncProgress(
                direction: ThreeWaySyncDirection.pullFromDesktop,
                doneFiles: progress.doneFiles,
                totalFiles: progress.totalFiles,
                doneBytes: progress.doneBytes,
                totalBytes: progress.totalBytes,
                currentPath: progress.path,
              ),
            ),
          );
        },
      );
      if (!report.completed) {
        _emit(
          _state.copyWith(
            phase: ThreeWaySyncPhase.error,
            errorMessage: report.failure ?? '从电脑同步未完成，请重试',
            clearProgress: true,
          ),
        );
        return _state;
      }

      final previous = await manifestStore.load();
      final now = DateTime.now().toUtc();
      final scanned = await _detector.scanWorkspace(workspaceDir);
      final nextRevision = (previous?.revision ?? 0) + 1;
      await manifestStore.save(
        scanned.copyWith(revision: nextRevision, syncedAt: now),
      );

      var endpoints = _updateEndpoint(
        SyncEndpoint.desktop,
        connection: SyncEndpointConnectionState.online,
        lastSyncedAt: now,
        revision: nextRevision,
        detail: '已同步 · 写入 ${report.writtenFiles} 个文件',
      );
      endpoints = _updateEndpointFrom(
        endpoints,
        SyncEndpoint.phone,
        connection: SyncEndpointConnectionState.online,
        lastSyncedAt: now,
        revision: nextRevision,
        detail: '已同步',
      );

      _emit(
        _state.copyWith(
          phase: ThreeWaySyncPhase.synced,
          localDiff: CloudSyncDiff.empty,
          remotePendingCount: 0,
          conflicts: const <SyncConflictItem>[],
          endpoints: endpoints,
          lastSyncedAt: now,
          revision: nextRevision,
          clearProgress: true,
          clearError: true,
        ),
      );
      return _state;
    } on Object catch (error) {
      final offline = _looksOffline(error);
      _emit(
        _state.copyWith(
          phase: offline ? ThreeWaySyncPhase.offline : ThreeWaySyncPhase.error,
          endpoints: _updateEndpoint(
            SyncEndpoint.desktop,
            connection: SyncEndpointConnectionState.offline,
            detail: offline ? '电脑未在线' : _formatError('从电脑同步失败', error),
          ),
          errorMessage: offline
              ? '配对电脑不在线，本地文件保持不变'
              : _formatError('从电脑同步失败', error),
          clearProgress: true,
        ),
      );
      return _state;
    }
  }

  /// Resolves a single conflict and re-runs cloud sync with that decision.
  Future<ThreeWaySyncSnapshot> resolveConflict(
    String path,
    SyncConflictResolution resolution,
  ) => syncWithCloud(
    resolutions: <String, SyncConflictResolution>{path: resolution},
  );

  /// Applies [resolution] to every currently detected conflict and completes
  /// cloud synchronization.
  Future<ThreeWaySyncSnapshot> resolveAllConflicts(
    SyncConflictResolution resolution,
  ) {
    final decisions = <String, SyncConflictResolution>{
      for (final conflict in _state.conflicts) conflict.path: resolution,
    };
    return syncWithCloud(resolutions: decisions);
  }

  List<SyncConflictItem> _extractConflicts(
    List<ThreeWayFileComparison> comparisons,
    SyncEndpoint remoteEndpoint,
  ) {
    final conflicts = <SyncConflictItem>[];
    for (final comp in comparisons) {
      final SyncConflictKind kind;
      switch (comp.outcome) {
        case ThreeWayFileOutcome.conflictBothModified:
          kind = SyncConflictKind.bothModified;
        case ThreeWayFileOutcome.conflictLocalModifiedRemoteDeleted:
          kind = SyncConflictKind.localModifiedRemoteDeleted;
        case ThreeWayFileOutcome.conflictLocalDeletedRemoteModified:
          kind = SyncConflictKind.localDeletedRemoteModified;
        case ThreeWayFileOutcome.conflictBothAddedDifferent:
          kind = SyncConflictKind.bothAddedDifferent;
        case ThreeWayFileOutcome.inSync:
        case ThreeWayFileOutcome.localOnly:
        case ThreeWayFileOutcome.remoteOnly:
          continue;
      }
      conflicts.add(
        SyncConflictItem(
          path: comp.path,
          kind: kind,
          localSide: SyncSideState(
            endpoint: SyncEndpoint.phone,
            exists: comp.local != null,
            sha256: comp.local?.sha256,
            size: comp.local?.size ?? 0,
            mtimeMs: comp.local?.mtimeMs ?? 0,
          ),
          remoteSide: SyncSideState(
            endpoint: remoteEndpoint,
            exists: comp.remote != null,
            sha256: comp.remote?.sha256,
            size: comp.remote?.size ?? 0,
            mtimeMs: comp.remote?.mtimeMs ?? 0,
          ),
          baseHash: comp.base?.sha256,
        ),
      );
    }
    return conflicts;
  }

  static Map<SyncEndpoint, SyncEndpointStatus> _updateEndpointFrom(
    Map<SyncEndpoint, SyncEndpointStatus> source,
    SyncEndpoint endpoint, {
    SyncEndpointConnectionState? connection,
    DateTime? lastSyncedAt,
    int? revision,
    String? detail,
  }) {
    final map = Map<SyncEndpoint, SyncEndpointStatus>.of(source);
    final existing = map[endpoint];
    if (existing != null) {
      map[endpoint] = existing.copyWith(
        connection: connection,
        lastSyncedAt: lastSyncedAt,
        revision: revision,
        detail: detail,
      );
    }
    return Map<SyncEndpoint, SyncEndpointStatus>.unmodifiable(map);
  }

  static String _nextConflictCopyPath(String workspaceDir, String relative) {
    final dir = p.posix.dirname(relative);
    final baseName = p.posix.basenameWithoutExtension(relative);
    final ext = p.posix.extension(relative);
    for (var i = 0; i < 1000; i++) {
      final suffix = i == 0 ? '.conflict-local' : '.conflict-local-$i';
      final candidateName = '$baseName$suffix$ext';
      final candidate = dir == '.' ? candidateName : '$dir/$candidateName';
      final resolved = CloudCachePaths.resolve(workspaceDir, candidate);
      if (!File(resolved).existsSync()) {
        return candidate;
      }
    }
    final ts = DateTime.now().toUtc().millisecondsSinceEpoch;
    final fallback = '$baseName.conflict-local-$ts$ext';
    return dir == '.' ? fallback : '$dir/$fallback';
  }

  static bool _looksOffline(Object error) {
    if (error is SocketException || error is TimeoutException) return true;
    final text = error.toString().toLowerCase();
    return text.contains('socketexception') ||
        text.contains('network') ||
        text.contains('offline') ||
        text.contains('timed out') ||
        text.contains('failed host lookup');
  }

  static String _formatError(String prefix, Object error) {
    final detail = error.toString().trim();
    if (detail.isEmpty) return prefix;
    return '$prefix：$detail';
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Default [CloudRemotePort] adapter backed by `ScopedCloudApi`-style calls.
class CallbackCloudRemotePort implements CloudRemotePort {
  const CallbackCloudRemotePort({
    required this.onListFiles,
    required this.onReadFile,
    required this.onSyncBatch,
  });

  final Future<Map<String, dynamic>> Function() onListFiles;
  final Future<Map<String, dynamic>> Function(String relativePath) onReadFile;
  final Future<void> Function(
    List<Map<String, dynamic>> files,
    List<String> deletes,
  )
  onSyncBatch;

  @override
  Future<Map<String, RemoteFileDescriptor>> listFiles() async {
    final body = await onListFiles();
    final raw = body['files'];
    if (raw is! List) {
      throw const FormatException('云端文件列表格式无效');
    }
    final map = <String, RemoteFileDescriptor>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final descriptor = RemoteFileDescriptor.fromCloudJson(
        Map<String, dynamic>.from(item),
      );
      map[descriptor.path] = descriptor;
    }
    return map;
  }

  @override
  Future<List<int>> readFile(String relativePath) async {
    final body = await onReadFile(relativePath);
    final content = body['content'];
    if (content is! String) {
      throw const FormatException('云端文件内容格式无效');
    }
    return base64Decode(content);
  }

  @override
  Future<void> syncBatch({
    required List<({String path, List<int> bytes})> writes,
    required List<String> deletes,
  }) async {
    const maxBatchOps = 512;
    var writeCursor = 0;
    var deleteCursor = 0;
    while (writeCursor < writes.length || deleteCursor < deletes.length) {
      final batchFiles = <Map<String, dynamic>>[];
      final batchDeletes = <String>[];
      var ops = 0;
      while (writeCursor < writes.length && ops < maxBatchOps) {
        final item = writes[writeCursor++];
        batchFiles.add(<String, dynamic>{
          'path': item.path,
          'content': base64Encode(item.bytes),
        });
        ops++;
      }
      while (deleteCursor < deletes.length && ops < maxBatchOps) {
        batchDeletes.add(deletes[deleteCursor++]);
        ops++;
      }
      await onSyncBatch(batchFiles, batchDeletes);
    }
  }
}
