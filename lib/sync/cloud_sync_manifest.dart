import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../remote_control/models/protocol.dart';
import '../services/cloud_cache_paths.dart';
import 'sync_ignore.dart';

/// Current schema version for [CloudSyncManifest].
const int kCloudSyncManifestVersion = 1;

/// Additional transient file suffixes skipped during workspace change scanning.
const List<String> kTransientSyncFileSuffixes = <String>[
  '.tmp',
  '.part',
  '.swp',
  '.swo',
  '~',
];

/// Exact file names skipped during workspace change scanning.
const Set<String> kTransientSyncFileNames = <String>{'.DS_Store', 'Thumbs.db'};

/// A single tracked file entry inside a [CloudSyncManifest].
class SyncManifestEntry {
  const SyncManifestEntry({
    required this.path,
    required this.sha256,
    required this.size,
    required this.mtimeMs,
  });

  factory SyncManifestEntry.fromJson(Map<String, dynamic> json) {
    final path = json['path'];
    final hash = json['sha256'];
    final size = json['size'];
    final mtimeMs = json['mtimeMs'];
    if (path is! String || hash is! String || size is! num || mtimeMs is! num) {
      throw const FormatException('Invalid SyncManifestEntry JSON');
    }
    return SyncManifestEntry(
      path: path,
      sha256: hash,
      size: size.toInt(),
      mtimeMs: mtimeMs.toInt(),
    );
  }

  /// Normalized POSIX relative path (e.g. `lib/main.dart`).
  final String path;

  /// Lowercase hexadecimal SHA-256 digest of the file bytes.
  final String sha256;

  /// File byte size at the time of scan/sync (`-1` when imported from a
  /// legacy hash-only baseline).
  final int size;

  /// File modification timestamp in UTC epoch milliseconds (`0` when unknown).
  final int mtimeMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'path': path,
    'sha256': sha256,
    'size': size,
    'mtimeMs': mtimeMs,
  };

  @override
  bool operator ==(Object other) =>
      other is SyncManifestEntry &&
      other.path == path &&
      other.sha256 == sha256 &&
      other.size == size &&
      other.mtimeMs == mtimeMs;

  @override
  int get hashCode => Object.hash(path, sha256, size, mtimeMs);
}

/// Persisted snapshot of the last-synced state for a project workspace.
class CloudSyncManifest {
  CloudSyncManifest({
    this.version = kCloudSyncManifestVersion,
    required this.revision,
    required DateTime syncedAt,
    this.ignoreVersion = kSyncIgnoreVersion,
    required Map<String, SyncManifestEntry> entries,
  }) : syncedAt = syncedAt.toUtc(),
       entries = Map<String, SyncManifestEntry>.unmodifiable(entries);

  factory CloudSyncManifest.empty({int revision = 0, DateTime? syncedAt}) =>
      CloudSyncManifest(
        revision: revision,
        syncedAt:
            (syncedAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true))
                .toUtc(),
        entries: const <String, SyncManifestEntry>{},
      );

  factory CloudSyncManifest.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    final revision = json['revision'];
    final syncedAtRaw = json['syncedAt'];
    final ignoreVersion = json['ignoreVersion'];
    final rawEntries = json['entries'];
    if (version is! int ||
        version != kCloudSyncManifestVersion ||
        revision is! int ||
        revision < 0 ||
        syncedAtRaw is! String ||
        ignoreVersion is! int ||
        rawEntries is! List) {
      throw const FormatException('Invalid CloudSyncManifest JSON');
    }
    final syncedAt = DateTime.tryParse(syncedAtRaw);
    if (syncedAt == null) {
      throw const FormatException('Invalid syncedAt timestamp');
    }
    final entries = <String, SyncManifestEntry>{};
    for (final raw in rawEntries) {
      if (raw is! Map) {
        throw const FormatException('Invalid manifest entry');
      }
      final entry = SyncManifestEntry.fromJson(Map<String, dynamic>.from(raw));
      if (!isSafeRelativePath(entry.path)) {
        throw FormatException(
          'Unsafe relative path in manifest: ${entry.path}',
        );
      }
      entries[entry.path] = entry;
    }
    return CloudSyncManifest(
      version: version,
      revision: revision,
      syncedAt: syncedAt.toUtc(),
      ignoreVersion: ignoreVersion,
      entries: entries,
    );
  }

  /// Imports a legacy `workspace.json` (`path -> sha256`) baseline so existing
  /// workspaces retain their last-synced hashes without flagging every file as
  /// newly added.
  factory CloudSyncManifest.fromLegacyWorkspaceBaseline(
    Map<String, dynamic> legacy, {
    DateTime? syncedAt,
  }) {
    final entries = <String, SyncManifestEntry>{};
    for (final item in legacy.entries) {
      final path = item.key;
      final hash = item.value;
      if (hash is! String || hash.isEmpty || !isSafeRelativePath(path)) {
        continue;
      }
      entries[path] = SyncManifestEntry(
        path: path,
        sha256: hash,
        size: -1,
        mtimeMs: 0,
      );
    }
    return CloudSyncManifest(
      revision: entries.isEmpty ? 0 : 1,
      syncedAt: (syncedAt ?? DateTime.now().toUtc()).toUtc(),
      entries: entries,
    );
  }

  final int version;
  final int revision;
  final DateTime syncedAt;
  final int ignoreVersion;
  final Map<String, SyncManifestEntry> entries;

  bool get isEmpty => entries.isEmpty;

  CloudSyncManifest copyWith({
    int? revision,
    DateTime? syncedAt,
    int? ignoreVersion,
    Map<String, SyncManifestEntry>? entries,
  }) => CloudSyncManifest(
    version: version,
    revision: revision ?? this.revision,
    syncedAt: (syncedAt ?? this.syncedAt).toUtc(),
    ignoreVersion: ignoreVersion ?? this.ignoreVersion,
    entries: entries ?? this.entries,
  );

  CloudSyncManifest withEntry(SyncManifestEntry entry, {DateTime? syncedAt}) {
    final next = Map<String, SyncManifestEntry>.of(entries);
    next[entry.path] = entry;
    return CloudSyncManifest(
      version: version,
      revision: revision + 1,
      syncedAt: (syncedAt ?? DateTime.now().toUtc()).toUtc(),
      ignoreVersion: ignoreVersion,
      entries: next,
    );
  }

  CloudSyncManifest withoutPath(String relativePath, {DateTime? syncedAt}) {
    final next = Map<String, SyncManifestEntry>.of(entries);
    next.remove(relativePath);
    return CloudSyncManifest(
      version: version,
      revision: revision + 1,
      syncedAt: (syncedAt ?? DateTime.now().toUtc()).toUtc(),
      ignoreVersion: ignoreVersion,
      entries: next,
    );
  }

  Map<String, dynamic> toJson() {
    final sortedKeys = entries.keys.toList()..sort();
    return <String, dynamic>{
      'version': version,
      'revision': revision,
      'syncedAt': syncedAt.toUtc().toIso8601String(),
      'ignoreVersion': ignoreVersion,
      'entries': <Map<String, dynamic>>[
        for (final key in sortedKeys) entries[key]!.toJson(),
      ],
    };
  }
}

/// Atomic disk persistence for [CloudSyncManifest].
class CloudSyncManifestStore {
  const CloudSyncManifestStore({
    required this.manifestPath,
    this.legacyWorkspaceJsonPath,
  });

  /// Canonical file name stored alongside project cache metadata.
  static const String fileName = 'sync_manifest.json';

  /// Path to `sync_manifest.json`.
  final String manifestPath;

  /// Optional path to legacy `workspace.json` for one-way baseline import.
  final String? legacyWorkspaceJsonPath;

  /// Loads the persisted manifest, falling back to [legacyWorkspaceJsonPath]
  /// if `sync_manifest.json` does not exist yet.
  ///
  /// Returns `null` when neither file exists or when the stored JSON is
  /// unreadable/corrupt (callers treat a missing baseline as requiring a fresh
  /// comparison rather than crashing on startup).
  Future<CloudSyncManifest?> load() async {
    final file = File(manifestPath);
    if (await file.exists()) {
      try {
        CloudCachePaths.noLinks(manifestPath);
        final raw = await file.readAsString();
        if (raw.trim().isEmpty) return null;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return null;
        return CloudSyncManifest.fromJson(Map<String, dynamic>.from(decoded));
      } on Object {
        return null;
      }
    }
    final legacyPath = legacyWorkspaceJsonPath;
    if (legacyPath == null) return null;
    final legacyFile = File(legacyPath);
    if (!await legacyFile.exists()) return null;
    try {
      CloudCachePaths.noLinks(legacyPath);
      final raw = await legacyFile.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return CloudSyncManifest.fromLegacyWorkspaceBaseline(
        Map<String, dynamic>.from(decoded),
      );
    } on Object {
      return null;
    }
  }

  /// Atomically persists [manifest] to [manifestPath].
  Future<void> save(CloudSyncManifest manifest) async {
    final file = File(manifestPath);
    await file.parent.create(recursive: true);
    CloudCachePaths.noLinks(file.parent.path);
    final temp = File('$manifestPath.tmp');
    await temp.writeAsString(jsonEncode(manifest.toJson()), flush: true);
    CloudCachePaths.noLinks(manifestPath);
    if (await file.exists()) {
      await file.delete();
    }
    await temp.rename(manifestPath);
  }

  /// Removes the persisted manifest if it exists.
  Future<void> clear() async {
    final file = File(manifestPath);
    if (await file.exists()) {
      await file.delete();
    }
  }
}

/// Kind of difference between a baseline manifest and a current workspace scan.
enum CloudSyncChangeKind { added, modified, deleted }

/// One changed file path and its classification.
class CloudSyncFileChange {
  const CloudSyncFileChange({
    required this.path,
    required this.kind,
    this.localEntry,
    this.baselineEntry,
  });

  final String path;
  final CloudSyncChangeKind kind;
  final SyncManifestEntry? localEntry;
  final SyncManifestEntry? baselineEntry;
}

/// Structured diff between a last-synced [CloudSyncManifest] and current disk
/// files.
class CloudSyncDiff {
  const CloudSyncDiff({
    this.added = const <SyncManifestEntry>[],
    this.modified = const <SyncManifestEntry>[],
    this.deleted = const <String>[],
    this.unchanged = const <SyncManifestEntry>[],
  });

  static const CloudSyncDiff empty = CloudSyncDiff();

  final List<SyncManifestEntry> added;
  final List<SyncManifestEntry> modified;
  final List<String> deleted;
  final List<SyncManifestEntry> unchanged;

  bool get hasChanges =>
      added.isNotEmpty || modified.isNotEmpty || deleted.isNotEmpty;

  int get totalChangedCount => added.length + modified.length + deleted.length;

  List<String> get changedPaths => <String>[
    for (final entry in added) entry.path,
    for (final entry in modified) entry.path,
    ...deleted,
  ]..sort();

  List<CloudSyncFileChange> get changes => <CloudSyncFileChange>[
    for (final entry in added)
      CloudSyncFileChange(
        path: entry.path,
        kind: CloudSyncChangeKind.added,
        localEntry: entry,
      ),
    for (final entry in modified)
      CloudSyncFileChange(
        path: entry.path,
        kind: CloudSyncChangeKind.modified,
        localEntry: entry,
      ),
    for (final path in deleted)
      CloudSyncFileChange(path: path, kind: CloudSyncChangeKind.deleted),
  ]..sort((a, b) => a.path.compareTo(b.path));
}

/// Remote file metadata from either a desktop [FsManifest] (with SHA-256) or
/// the cloud server `/cloud/projects/:id/files` listing (size + mtimeMs, and
/// optional SHA-256 when supported).
class RemoteFileDescriptor {
  const RemoteFileDescriptor({
    required this.path,
    required this.size,
    this.mtimeMs = 0,
    this.sha256,
  });

  factory RemoteFileDescriptor.fromFsEntry(FsEntry entry) =>
      RemoteFileDescriptor(
        path: entry.path,
        size: entry.size,
        sha256: entry.hash.isEmpty ? null : entry.hash,
      );

  factory RemoteFileDescriptor.fromCloudJson(Map<String, dynamic> json) {
    final path = CloudCachePaths.relative(json['path'] as String);
    final size = (json['size'] as num?)?.toInt() ?? 0;
    final mtimeMs = (json['mtime'] as num?)?.round() ?? 0;
    final hash = json['sha256'] ?? json['hash'];
    return RemoteFileDescriptor(
      path: path,
      size: size,
      mtimeMs: mtimeMs,
      sha256: hash is String && hash.isNotEmpty ? hash : null,
    );
  }

  final String path;
  final int size;
  final int mtimeMs;
  final String? sha256;
}

/// Outcome of comparing one path across base, local, and remote states.
enum ThreeWayFileOutcome {
  inSync,
  localOnly,
  remoteOnly,
  conflictBothModified,
  conflictLocalModifiedRemoteDeleted,
  conflictLocalDeletedRemoteModified,
  conflictBothAddedDifferent,
}

/// Per-path 3-way comparison result.
class ThreeWayFileComparison {
  const ThreeWayFileComparison({
    required this.path,
    required this.outcome,
    this.base,
    this.local,
    this.remote,
  });

  final String path;
  final ThreeWayFileOutcome outcome;
  final SyncManifestEntry? base;
  final SyncManifestEntry? local;
  final RemoteFileDescriptor? remote;

  bool get isConflict =>
      outcome == ThreeWayFileOutcome.conflictBothModified ||
      outcome == ThreeWayFileOutcome.conflictLocalModifiedRemoteDeleted ||
      outcome == ThreeWayFileOutcome.conflictLocalDeletedRemoteModified ||
      outcome == ThreeWayFileOutcome.conflictBothAddedDifferent;
}

/// Scans a workspace directory, computes SHA-256 digests, and produces 2-way
/// and 3-way diffs while respecting [sync_ignore.dart] rules.
class CloudSyncChangeDetector {
  const CloudSyncChangeDetector();

  /// Whether [relativePath] should be ignored during workspace scanning.
  static bool isIgnoredPath(String relativePath) {
    if (isIgnoredRelativePath(relativePath)) return true;
    final segments = relativePath.split('/');
    if (segments.isEmpty) return false;
    final fileName = segments.last;
    if (kTransientSyncFileNames.contains(fileName)) return true;
    for (final suffix in kTransientSyncFileSuffixes) {
      if (fileName.endsWith(suffix)) return true;
    }
    return false;
  }

  /// Scans [workspaceDir] and builds a current [CloudSyncManifest] snapshot.
  ///
  /// When [baseline] is provided and [verifyAllHashes] is `false`, files whose
  /// byte size and `mtimeMs` exactly match the baseline entry reuse the cached
  /// SHA-256 digest without re-reading file bytes.
  Future<CloudSyncManifest> scanWorkspace(
    String workspaceDir, {
    CloudSyncManifest? baseline,
    bool verifyAllHashes = false,
    bool Function(String relativePath)? isIgnored,
  }) async {
    final root = Directory(workspaceDir);
    if (!await root.exists()) {
      return CloudSyncManifest.empty(
        revision: baseline?.revision ?? 0,
        syncedAt: DateTime.now().toUtc(),
      );
    }
    final ignoreFilter = isIgnored ?? isIgnoredPath;
    final entries = <String, SyncManifestEntry>{};
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relative = p
          .relative(entity.path, from: root.path)
          .split(p.separator)
          .join('/');
      if (!isSafeRelativePath(relative)) continue;
      if (ignoreFilter(relative)) continue;

      final stat = await entity.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      final mtimeMs = stat.modified.toUtc().millisecondsSinceEpoch;
      final prior = baseline?.entries[relative];
      final String digest;
      if (!verifyAllHashes &&
          prior != null &&
          prior.size >= 0 &&
          prior.mtimeMs > 0 &&
          prior.size == stat.size &&
          prior.mtimeMs == mtimeMs) {
        digest = prior.sha256;
      } else {
        digest = await hashFile(entity);
      }
      entries[relative] = SyncManifestEntry(
        path: relative,
        sha256: digest,
        size: stat.size,
        mtimeMs: mtimeMs,
      );
    }
    return CloudSyncManifest(
      revision: baseline?.revision ?? 0,
      syncedAt: DateTime.now().toUtc(),
      ignoreVersion: kSyncIgnoreVersion,
      entries: entries,
    );
  }

  /// Computes a 2-way diff between [baseline] (last synced) and [current].
  CloudSyncDiff diff({
    required CloudSyncManifest? baseline,
    required CloudSyncManifest current,
  }) {
    final baseEntries =
        baseline?.entries ?? const <String, SyncManifestEntry>{};
    final added = <SyncManifestEntry>[];
    final modified = <SyncManifestEntry>[];
    final unchanged = <SyncManifestEntry>[];

    final currentKeys = current.entries.keys.toList()..sort();
    for (final path in currentKeys) {
      final entry = current.entries[path]!;
      final base = baseEntries[path];
      if (base == null) {
        added.add(entry);
      } else if (base.sha256 != entry.sha256) {
        modified.add(entry);
      } else {
        unchanged.add(entry);
      }
    }

    final deleted = <String>[
      for (final path in baseEntries.keys)
        if (!current.entries.containsKey(path)) path,
    ]..sort();

    return CloudSyncDiff(
      added: added,
      modified: modified,
      deleted: deleted,
      unchanged: unchanged,
    );
  }

  /// Convenience helper: scans [workspaceDir] against [baseline] and returns
  /// both the scanned manifest and the computed [CloudSyncDiff].
  Future<({CloudSyncManifest current, CloudSyncDiff diff})> inspectWorkspace(
    String workspaceDir, {
    CloudSyncManifest? baseline,
    bool verifyAllHashes = false,
    bool Function(String relativePath)? isIgnored,
  }) async {
    final current = await scanWorkspace(
      workspaceDir,
      baseline: baseline,
      verifyAllHashes: verifyAllHashes,
      isIgnored: isIgnored,
    );
    return (current: current, diff: diff(baseline: baseline, current: current));
  }

  /// Computes a 3-way comparison across [base] (last-synced manifest),
  /// [local] (current workspace scan), and [remote] (desktop or cloud listing).
  List<ThreeWayFileComparison> diffThreeWay({
    required CloudSyncManifest? base,
    required CloudSyncManifest local,
    required Map<String, RemoteFileDescriptor> remote,
  }) {
    final baseEntries = base?.entries ?? const <String, SyncManifestEntry>{};
    final allPaths = <String>{
      ...baseEntries.keys,
      ...local.entries.keys,
      ...remote.keys,
    }.toList()..sort();

    final results = <ThreeWayFileComparison>[];
    for (final path in allPaths) {
      final b = baseEntries[path];
      final l = local.entries[path];
      final r = remote[path];

      final outcome = _classifyThreeWay(b, l, r);
      results.add(
        ThreeWayFileComparison(
          path: path,
          outcome: outcome,
          base: b,
          local: l,
          remote: r,
        ),
      );
    }
    return results;
  }

  ThreeWayFileOutcome _classifyThreeWay(
    SyncManifestEntry? base,
    SyncManifestEntry? local,
    RemoteFileDescriptor? remote,
  ) {
    // Case 1: Present in neither local nor remote.
    if (local == null && remote == null) {
      return ThreeWayFileOutcome.inSync;
    }

    // Case 2: Both exist, and remote carries a SHA-256 hash matching local.
    if (local != null &&
        remote != null &&
        remote.sha256 != null &&
        local.sha256 == remote.sha256) {
      return ThreeWayFileOutcome.inSync;
    }

    // Case 3: Not in base (newly added on one or both sides).
    if (base == null) {
      if (local != null && remote == null) {
        return ThreeWayFileOutcome.localOnly;
      }
      if (local == null && remote != null) {
        return ThreeWayFileOutcome.remoteOnly;
      }
      // Both added without matching hashes.
      return ThreeWayFileOutcome.conflictBothAddedDifferent;
    }

    // Case 4: Existed in base. Determine whether each side changed.
    final localChanged = local == null || local.sha256 != base.sha256;
    final remoteChanged = _remoteChangedFromBase(base, remote);

    if (!localChanged && !remoteChanged) {
      return ThreeWayFileOutcome.inSync;
    }
    if (localChanged && !remoteChanged) {
      return ThreeWayFileOutcome.localOnly;
    }
    if (!localChanged && remoteChanged) {
      return ThreeWayFileOutcome.remoteOnly;
    }

    // Both changed differently.
    if (local != null && remote == null) {
      return ThreeWayFileOutcome.conflictLocalModifiedRemoteDeleted;
    }
    if (local == null && remote != null) {
      return ThreeWayFileOutcome.conflictLocalDeletedRemoteModified;
    }
    return ThreeWayFileOutcome.conflictBothModified;
  }

  bool _remoteChangedFromBase(
    SyncManifestEntry base,
    RemoteFileDescriptor? remote,
  ) {
    if (remote == null) return true;
    if (remote.sha256 != null) {
      return remote.sha256 != base.sha256;
    }
    // Metadata fallback when server does not yet provide SHA-256 hashes.
    if (base.size >= 0 && remote.size != base.size) {
      return true;
    }
    if (base.mtimeMs > 0 &&
        remote.mtimeMs > 0 &&
        remote.mtimeMs != base.mtimeMs) {
      return true;
    }
    // If legacy baseline had no size/mtime metadata and remote has no hash,
    // conservatively treat remote as changed so we never silently overwrite.
    if (base.size < 0 && base.mtimeMs <= 0) {
      return true;
    }
    return false;
  }

  /// Streams [file] chunk by chunk and returns its lowercase SHA-256 hex.
  static Future<String> hashFile(File file) async {
    final sink = _DigestCollector();
    final input = sha256.startChunkedConversion(sink);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return sink.digest.toString();
  }

  /// Computes lowercase SHA-256 hex for in-memory [bytes].
  static String hashBytes(List<int> bytes) => sha256.convert(bytes).toString();
}

class _DigestCollector implements Sink<Digest> {
  Digest? _digest;

  Digest get digest => _digest!;

  @override
  void add(Digest data) => _digest = data;

  @override
  void close() {}
}
