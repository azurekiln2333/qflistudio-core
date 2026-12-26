import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/cloud_project.dart';
import '../services/api_client.dart';
import '../services/local_store_backend.dart';
import 'account_project.dart';
import 'project_registry_api.dart';

/// One project of the account, with the edits that wait on this device.
@immutable
class AccountProjectEntry {
  const AccountProjectEntry({
    required this.id,
    required this.content,
    this.server,
    this.pending = false,
    this.removed = false,
    this.mine,
    this.base,
    this.conflicts = const {},
  });

  final String id;

  /// What this device shows now, including edits that are not uploaded yet.
  final AccountProjectContent content;

  /// The last state that the server confirmed. Null before the first upload.
  final AccountProject? server;

  /// [content] waits for an upload.
  final bool pending;

  /// The user removed it here and the server does not know yet.
  final bool removed;

  /// The same merge with this device's side in [conflicts]. Uploads wait until
  /// the user chooses with [AccountProjectStore.resolve].
  final AccountProjectContent? mine;

  /// Where both sides of [conflicts] started. A later change from the server
  /// merges against it, so an open question never closes by itself.
  final AccountProjectContent? base;
  final Set<AccountProjectField> conflicts;

  List<AccountProjectDevice> get devices => server?.devices ?? const [];

  Map<String, Object?> _toJson() => {
    'id': id,
    'content': content.toJson(),
    'server': server?.toJson(),
    'pending': pending,
    'removed': removed,
    'mine': mine?.toJson(),
    'base': base?.toJson(),
    'conflicts': [for (final field in conflicts) field.name],
  };

  static AccountProjectEntry _fromJson(Map<String, Object?> json) {
    AccountProjectContent content(Object? value) =>
        AccountProjectContent.fromJson(Map<String, Object?>.from(value as Map));
    final names = (json['conflicts'] as List? ?? const []).toSet();
    return AccountProjectEntry(
      id: json['id'] as String,
      content: content(json['content']),
      server: json['server'] == null
          ? null
          : AccountProject.fromJson(json['server']),
      pending: json['pending'] == true,
      removed: json['removed'] == true,
      mine: json['mine'] == null ? null : content(json['mine']),
      base: json['base'] == null ? null : content(json['base']),
      conflicts: {
        for (final field in AccountProjectField.values)
          if (names.contains(field.name)) field,
      },
    );
  }
}

/// The account project list on this device.
///
/// Edits land here first and work without a connection. [sync] exchanges them
/// with the server. Each account has its own store and its own file, so a
/// change of account never shows or uploads the projects of another one.
class AccountProjectStore extends ChangeNotifier {
  AccountProjectStore({
    required CloudProjectScope scope,
    LocalStoreBackend? backend,
    Random? random,
  }) : _backend =
           backend ??
           LocalFileBackend(
             'account_projects_${scope.originKey.substring(0, 16)}_'
             '${scope.accountKey.substring(0, 32)}.json',
           ),
       _random = random ?? Random.secure();

  static const int _maxAttempts = 3;

  final LocalStoreBackend _backend;
  final Random _random;
  final Map<String, AccountProjectEntry> _entries = {};
  String? _cursor;
  late String _deviceId = _newDeviceId();
  Future<void>? _loading;
  Future<void> _writes = Future<void>.value();
  Future<void>? _syncing;
  bool _disposed = false;

  /// Random and only used by this account on this device.
  String get deviceId => _deviceId;

  List<AccountProjectEntry> get projects => [
    for (final entry in _entries.values)
      if (!entry.removed) entry,
  ];

  AccountProjectEntry? project(String id) {
    final entry = _entries[id];
    return entry == null || entry.removed ? null : entry;
  }

  /// Edits and removals that the server does not know yet.
  int get pendingCount => _entries.values
      .where((entry) => entry.pending || entry.removed)
      .length;

  String _newDeviceId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final payload = await _backend.read();
      if (payload == null) return;
      final json = jsonDecode(payload);
      if (json is! Map || json['version'] != 1) return;
      if (json['deviceId'] case final String id) _deviceId = id;
      _cursor = json['cursor'] as String?;
      for (final item in json['entries'] as List) {
        final entry = AccountProjectEntry._fromJson(
          Map<String, Object?>.from(item as Map),
        );
        _entries[entry.id] = entry;
      }
    } on Object {
      // An unreadable copy is replaced by a full read from the server.
      _entries.clear();
      _cursor = null;
    }
    _notify();
  }

  /// Adds a project and returns its permanent ID.
  Future<String> add(AccountProjectContent added) async {
    await load();
    final content = added.withoutCredentials();
    final id = AccountProject.newId(_random);
    _entries[id] = AccountProjectEntry(id: id, content: content, pending: true);
    await _changed();
    return id;
  }

  Future<void> update(String id, AccountProjectContent changed) async {
    await load();
    final content = changed.withoutCredentials();
    final entry = project(id);
    if (entry == null || entry.content == content) return;
    _entries[id] = AccountProjectEntry(
      id: id,
      content: content,
      server: entry.server,
      pending:
          entry.conflicts.isNotEmpty || content != entry.server?.content,
      // An open question stays open. Edits to other fields go to both answers.
      mine: entry.mine?.withFieldsFrom(
        content,
        AccountProjectField.values.toSet().difference(entry.conflicts),
      ),
      base: entry.base,
      conflicts: entry.conflicts,
    );
    await _changed();
  }

  /// Takes the project off the list. Repositories and files stay.
  Future<void> remove(String id) async {
    await load();
    final entry = project(id);
    if (entry == null) return;
    if (entry.server == null) {
      _entries.remove(id);
    } else {
      _entries[id] = AccountProjectEntry(
        id: id,
        content: entry.content,
        server: entry.server,
        removed: true,
      );
    }
    await _changed();
  }

  /// Ends a conflict with this device's fields or with the other device's.
  Future<void> resolve(String id, {required bool keepMine}) async {
    await load();
    final entry = project(id);
    final mine = entry?.mine;
    if (entry == null || mine == null) return;
    final content = keepMine ? mine : entry.content;
    _entries[id] = AccountProjectEntry(
      id: id,
      content: content,
      server: entry.server,
      pending: content != entry.server?.content,
    );
    await _changed();
  }

  /// Exchanges changes with the server. Concurrent calls share one run.
  ///
  /// [onThisDevice] holds the copies on this device by project ID. Null leaves
  /// the device records as they are. A failure keeps all pending edits.
  Future<void> sync(
    ProjectRegistryApi api, {
    Map<String, AccountDeviceState>? onThisDevice,
    String deviceName = '',
  }) => _syncing ??= _sync(api, onThisDevice, deviceName).whenComplete(() {
    _syncing = null;
  });

  Future<void> _sync(
    ProjectRegistryApi api,
    Map<String, AccountDeviceState>? onThisDevice,
    String deviceName,
  ) async {
    await load();
    try {
      final page = await api.list(since: _cursor);
      final seen = <String>{};
      for (final project in page.items) {
        seen.add(project.id);
        _accept(project);
      }
      if (page.full) {
        for (final entry in _entries.values.toList()) {
          if (entry.server == null || seen.contains(entry.id)) continue;
          // Gone from the server. An edit from this device adds it again.
          if (entry.pending) {
            _entries[entry.id] = AccountProjectEntry(
              id: entry.id,
              content: entry.content,
              pending: true,
            );
          } else {
            _entries.remove(entry.id);
          }
        }
      }
      _cursor = page.cursor;
      for (final id in _entries.keys.toList()) {
        await _upload(api, id);
      }
      if (onThisDevice != null && deviceName.isNotEmpty) {
        for (final id in _entries.keys.toList()) {
          await _reportDevice(api, id, onThisDevice[id], deviceName);
        }
      }
    } finally {
      await _changed();
    }
  }

  /// Applies a server state and merges it with an edit that waits here.
  void _accept(AccountProject theirs, {AccountProjectContent? base}) {
    final entry = _entries[theirs.id];
    if (entry == null || !(entry.pending || entry.removed)) {
      if (theirs.deleted) {
        _entries.remove(theirs.id);
      } else {
        _entries[theirs.id] = AccountProjectEntry(
          id: theirs.id,
          content: theirs.content,
          server: theirs,
        );
      }
      return;
    }
    if (entry.removed) {
      if (theirs.deleted) {
        _entries.remove(theirs.id);
      } else if (theirs.content == entry.server?.content) {
        // Only a device record changed. The removal still stands.
        _entries[theirs.id] = AccountProjectEntry(
          id: theirs.id,
          content: entry.content,
          server: theirs,
          removed: true,
        );
      } else {
        // Someone edited it after this device last saw it, so it stays.
        _entries[theirs.id] = AccountProjectEntry(
          id: theirs.id,
          content: theirs.content,
          server: theirs,
        );
      }
      return;
    }
    if (theirs.deleted) {
      // An edit wins over a removal. The upload brings the project back.
      _entries[theirs.id] = AccountProjectEntry(
        id: theirs.id,
        content: entry.mine ?? entry.content,
        server: theirs,
        pending: true,
      );
      return;
    }
    // Without a confirmed state, the server holds this device's first upload
    // whose answer was lost. Later edits here build on it.
    final start =
        base ?? entry.base ?? entry.server?.content ?? theirs.content;
    final mine = entry.mine ?? entry.content;
    final (:content, :conflicts) = mergeAccountProject(
      base: start,
      mine: mine,
      theirs: theirs.content,
    );
    _entries[theirs.id] = conflicts.isEmpty
        ? AccountProjectEntry(
            id: theirs.id,
            content: content,
            server: theirs,
            pending: content != theirs.content,
          )
        : AccountProjectEntry(
            id: theirs.id,
            content: content,
            server: theirs,
            pending: true,
            mine: mergeAccountProject(
              base: start,
              mine: theirs.content,
              theirs: mine,
            ).content,
            base: theirs.content.withFieldsFrom(start, conflicts),
            conflicts: conflicts,
          );
  }

  Future<void> _upload(ProjectRegistryApi api, String id) async {
    var current = id;
    for (var attempt = 0; attempt < _maxAttempts; attempt++) {
      final entry = _entries[current];
      if (entry == null) return;
      try {
        if (entry.removed) {
          await api.remove(current, version: entry.server!.version);
          _entries.remove(current);
          return;
        }
        if (!entry.pending || entry.conflicts.isNotEmpty) return;
        final saved = await api.save(
          current,
          entry.content,
          baseVersion: entry.server?.version ?? 0,
        );
        final latest = _entries[current];
        // The user may have edited or removed it while the request ran.
        final edited = !identical(latest, entry);
        final removed = latest == null || latest.removed;
        _entries[current] = AccountProjectEntry(
          id: current,
          content: edited && !removed ? latest.content : saved.content,
          server: saved,
          pending: edited && !removed && latest.content != saved.content,
          removed: removed,
        );
        if (!edited) return;
      } on AccountProjectConflict catch (conflict) {
        if (conflict.duplicate) {
          current = _adopt(entry, conflict.current);
        } else {
          _accept(conflict.current);
        }
      } on AccountProjectMissing {
        if (entry.removed) {
          _entries.remove(current);
          return;
        }
        _entries[current] = AccountProjectEntry(
          id: current,
          content: entry.content,
          pending: true,
        );
      } on ApiException catch (error) {
        // A refused project must not hold back the others. It stays pending.
        if (error.statusCode case 400 || 413) return;
        rethrow;
      }
    }
  }

  /// Another device added the same repository first. Its entry is the project,
  /// and this device's additions move into it.
  String _adopt(AccountProjectEntry entry, AccountProject existing) {
    _entries.remove(entry.id);
    final own = entry.content;
    final theirs = existing.content;
    final sameRepository =
        own.primary?.identity != null &&
        own.primary?.identity == theirs.primary?.identity;
    final addition = AccountProjectContent(
      // Both devices named the same project. The first name stays.
      name: theirs.name,
      primary: sameRepository ? theirs.primary : own.primary ?? theirs.primary,
      mirrors: own.mirrors,
      defaultBranch: theirs.defaultBranch ?? own.defaultBranch,
      forkOf: theirs.forkOf ?? own.forkOf,
      cloudProjectId: own.cloudProjectId ?? theirs.cloudProjectId,
    );
    final start = AccountProjectContent(name: theirs.name);
    final known = _entries[existing.id];
    if (known != null && (known.pending || known.removed)) {
      _entries[existing.id] = AccountProjectEntry(
        id: existing.id,
        content: mergeAccountProject(
          base: start,
          mine: addition,
          theirs: known.content,
        ).content,
        server: known.server,
        pending: true,
        mine: known.mine,
        base: known.base,
        conflicts: known.conflicts,
      );
      _accept(existing);
    } else {
      _entries[existing.id] = AccountProjectEntry(
        id: existing.id,
        content: addition,
        pending: true,
      );
      _accept(existing, base: start);
    }
    return existing.id;
  }

  Future<void> _reportDevice(
    ProjectRegistryApi api,
    String id,
    AccountDeviceState? state,
    String deviceName,
  ) async {
    final entry = _entries[id];
    final server = entry?.server;
    if (entry == null || server == null || server.deleted || entry.removed) {
      return;
    }
    AccountProjectDevice? recorded;
    for (final device in server.devices) {
      if (device.id == _deviceId) recorded = device;
    }
    if (recorded?.state == state &&
        (state == null || recorded?.name == deviceName)) {
      return;
    }
    try {
      final saved = state == null
          ? await api.removeDevice(id, _deviceId)
          : await api.saveDevice(
              id,
              AccountProjectDevice(
                id: _deviceId,
                name: deviceName,
                state: state,
              ),
            );
      _accept(saved);
    } on AccountProjectMissing {
      // The next read removes it here.
    }
  }

  Future<void> _changed() async {
    _notify();
    final payload = jsonEncode({
      'version': 1,
      'deviceId': _deviceId,
      'cursor': _cursor,
      'entries': [for (final entry in _entries.values) entry._toJson()],
    });
    final write = _writes
        .catchError((Object _) {})
        .then((_) => _backend.write(payload));
    _writes = write;
    await write;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
