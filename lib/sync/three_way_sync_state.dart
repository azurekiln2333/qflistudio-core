import 'cloud_sync_manifest.dart';

/// The three participating endpoints in QFLI 3-way project sync.
enum SyncEndpoint { phone, desktop, cloud }

/// Connectivity state of a single sync endpoint.
enum SyncEndpointConnectionState { unknown, online, offline, unconfigured }

/// Status summary for one endpoint (Phone, Desktop, or Cloud).
class SyncEndpointStatus {
  const SyncEndpointStatus({
    required this.endpoint,
    required this.connection,
    required this.label,
    this.lastSyncedAt,
    this.revision = 0,
    this.detail,
  });

  final SyncEndpoint endpoint;
  final SyncEndpointConnectionState connection;
  final String label;
  final DateTime? lastSyncedAt;
  final int revision;
  final String? detail;

  SyncEndpointStatus copyWith({
    SyncEndpointConnectionState? connection,
    String? label,
    DateTime? lastSyncedAt,
    int? revision,
    String? detail,
    bool clearDetail = false,
  }) => SyncEndpointStatus(
    endpoint: endpoint,
    connection: connection ?? this.connection,
    label: label ?? this.label,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    revision: revision ?? this.revision,
    detail: clearDetail ? null : (detail ?? this.detail),
  );
}

/// High-level lifecycle phase of 3-way project synchronization.
enum ThreeWaySyncPhase {
  idle,
  synced,
  localChangesPending,
  remoteChangesAvailable,
  syncing,
  conflict,
  offline,
  error,
}

/// Direction of an active sync transfer.
enum ThreeWaySyncDirection {
  pushToCloud,
  pullFromCloud,
  pullFromDesktop,
  threeWayCheck,
}

/// Progress snapshot reported during an active sync operation.
class ThreeWaySyncProgress {
  const ThreeWaySyncProgress({
    required this.direction,
    required this.doneFiles,
    required this.totalFiles,
    this.doneBytes = 0,
    this.totalBytes = 0,
    this.currentPath = '',
  });

  final ThreeWaySyncDirection direction;
  final int doneFiles;
  final int totalFiles;
  final int doneBytes;
  final int totalBytes;
  final String currentPath;

  /// Completion fraction in `[0.0, 1.0]`.
  double get fraction {
    if (totalBytes > 0) {
      return (doneBytes / totalBytes).clamp(0.0, 1.0);
    }
    if (totalFiles > 0) {
      return (doneFiles / totalFiles).clamp(0.0, 1.0);
    }
    return 0.0;
  }

  /// Rounded integer percentage in `[0, 100]`.
  int get percentage => (fraction * 100).round().clamp(0, 100);
}

/// Classification of a file-level sync conflict.
enum SyncConflictKind {
  bothModified,
  localModifiedRemoteDeleted,
  localDeletedRemoteModified,
  bothAddedDifferent,
}

/// Metadata of one side (local or remote) involved in a conflict.
class SyncSideState {
  const SyncSideState({
    required this.endpoint,
    required this.exists,
    this.sha256,
    this.size = 0,
    this.mtimeMs = 0,
  });

  final SyncEndpoint endpoint;
  final bool exists;
  final String? sha256;
  final int size;
  final int mtimeMs;
}

/// A single conflicting file requiring user or policy resolution.
class SyncConflictItem {
  const SyncConflictItem({
    required this.path,
    required this.kind,
    required this.localSide,
    required this.remoteSide,
    this.baseHash,
  });

  final String path;
  final SyncConflictKind kind;
  final SyncSideState localSide;
  final SyncSideState remoteSide;
  final String? baseHash;
}

/// User-selected resolution for a [SyncConflictItem].
enum SyncConflictResolution { keepLocal, keepRemote, keepBoth, skip }

/// Complete, immutable snapshot of 3-way sync state for a project.
class ThreeWaySyncSnapshot {
  const ThreeWaySyncSnapshot({
    this.phase = ThreeWaySyncPhase.idle,
    this.localDiff = CloudSyncDiff.empty,
    this.remotePendingCount = 0,
    this.progress,
    this.conflicts = const <SyncConflictItem>[],
    this.endpoints = const <SyncEndpoint, SyncEndpointStatus>{},
    this.lastSyncedAt,
    this.revision = 0,
    this.errorMessage,
  });

  final ThreeWaySyncPhase phase;
  final CloudSyncDiff localDiff;
  final int remotePendingCount;
  final ThreeWaySyncProgress? progress;
  final List<SyncConflictItem> conflicts;
  final Map<SyncEndpoint, SyncEndpointStatus> endpoints;
  final DateTime? lastSyncedAt;
  final int revision;
  final String? errorMessage;

  bool get hasUnsyncedLocalChanges => localDiff.hasChanges;
  bool get hasConflicts => conflicts.isNotEmpty;
  bool get isSyncing => phase == ThreeWaySyncPhase.syncing;

  ThreeWaySyncSnapshot copyWith({
    ThreeWaySyncPhase? phase,
    CloudSyncDiff? localDiff,
    int? remotePendingCount,
    ThreeWaySyncProgress? progress,
    bool clearProgress = false,
    List<SyncConflictItem>? conflicts,
    Map<SyncEndpoint, SyncEndpointStatus>? endpoints,
    DateTime? lastSyncedAt,
    int? revision,
    String? errorMessage,
    bool clearError = false,
  }) => ThreeWaySyncSnapshot(
    phase: phase ?? this.phase,
    localDiff: localDiff ?? this.localDiff,
    remotePendingCount: remotePendingCount ?? this.remotePendingCount,
    progress: clearProgress ? null : (progress ?? this.progress),
    conflicts: conflicts ?? this.conflicts,
    endpoints: endpoints ?? this.endpoints,
    lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
    revision: revision ?? this.revision,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}
