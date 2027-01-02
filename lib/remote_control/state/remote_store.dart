// Private JSON store for the remote-control module.
//
// Migrated from CloudTerminal's `lib/state/app_store.dart` (AppStore). The
// document is `qfli_remote_control.json` in the host app's private support
// directory — a new namespace, so a CloudTerminal installation's
// `cloudterminal.json` is never read automatically and no Studio login token is
// reused.
//
// The pairing secret grants control of the paired computer, so it lives only in
// app-private storage (not shared preferences that some platforms export in
// backups, and not external storage). This is app-private plaintext, not
// encryption: that limitation is deliberate and documented rather than implied.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/execution_node.dart';
import '../models/paired_device.dart';
import 'remote_store_backend.dart';
import 'remote_store_backend_stub.dart'
    if (dart.library.io) 'remote_store_backend_io.dart'
    as platform;

/// Credentials for one paired computer.
class Pairing {
  const Pairing({
    required this.relayUrl,
    required this.agentId,
    required this.secret,
    this.name = '',
  });

  factory Pairing.fromJson(Map<String, dynamic> json) => Pairing(
    relayUrl: json['relayUrl'] as String,
    agentId: json['agentId'] as String,
    secret: json['secret'] as String,
    name: json['name'] as String? ?? '',
  );

  final String relayUrl;
  final String agentId;
  final String secret;
  final String name;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'relayUrl': relayUrl,
    'agentId': agentId,
    'secret': secret,
    'name': name,
  };

  Pairing copyWith({String? name}) => Pairing(
    relayUrl: relayUrl,
    agentId: agentId,
    secret: secret,
    name: name ?? this.name,
  );

  /// Never renders the secret; used if a pairing ever reaches a log line.
  @override
  String toString() => 'Pairing(relayUrl: $relayUrl, agentId: $agentId)';
}

/// Tiny JSON key/value store in the app's private support directory.
class RemoteStore {
  RemoteStore._(this._backend, this._data);

  /// In-memory store for tests and platforms without a writable directory.
  RemoteStore.memory([Map<String, dynamic>? data])
    : _backend = null,
      _data = data ?? <String, dynamic>{};

  /// Opens the private document, falling back to memory.
  ///
  /// A missing plugin channel (host without `path_provider`) or a filesystem
  /// error must not stop the app from launching: the module keeps working for
  /// this run and simply cannot restore the pairing. Corrupt JSON is handled by
  /// the backend, which starts from an empty document.
  static Future<RemoteStore> open({RemoteStoreBackend? backend}) async {
    try {
      final resolved =
          backend ?? await platform.openDefaultRemoteStoreBackend();
      return RemoteStore._(resolved, await resolved.read());
    } on MissingPluginException catch (e) {
      debugPrint('RemoteStore: no storage plugin, using memory: $e');
      return RemoteStore.memory();
    } catch (e) {
      debugPrint('RemoteStore: falling back to memory: $e');
      return RemoteStore.memory();
    }
  }

  /// File name of the private document, for diagnostics and docs.
  static const String fileName = remoteStoreFileName;

  final RemoteStoreBackend? _backend;
  final Map<String, dynamic> _data;

  /// Serialises writes; see [_update].
  Future<void>? _writes;

  static const String _devicesKey = 'devices';
  static const String _activeDeviceIdKey = 'activeDeviceId';
  static const String _projectNodeBindingsKey = 'projectNodeBindings';

  /// Legacy single-device accessor.
  ///
  /// Returns the currently active paired device as a [Pairing], or falls back
  /// to the legacy `'pairing'` entry when no multi-device list has been written.
  Pairing? get pairing {
    final active = activeDevice;
    if (active != null) return active.toPairing();
    if (_data.containsKey(_devicesKey)) return null;
    return _legacyPairing;
  }

  Pairing? get _legacyPairing {
    final raw = _data['pairing'];
    if (raw is! Map<String, dynamic>) return null;
    try {
      return Pairing.fromJson(raw);
    } on TypeError {
      return null;
    }
  }

  /// Legacy single-device mutator.
  ///
  /// Passing a non-null [Pairing] upserts the device into the multi-device
  /// list and selects it as active. Passing `null` clears the active pairing
  /// without destroying other stored devices.
  Future<void> setPairing(Pairing? value) {
    if (value == null) {
      return _update((data) {
        data.remove('pairing');
        data.remove(_activeDeviceIdKey);
      });
    }
    final existing = _findDeviceByPairing(value);
    final merged = existing != null
        ? existing.copyWith(
            relayUrl: value.relayUrl,
            agentId: value.agentId,
            secret: value.secret,
            name: value.name.isNotEmpty ? value.name : existing.name,
          )
        : PairedDevice.fromPairing(value, pairedAt: DateTime.now().toUtc());
    return upsertDevice(merged, setActive: true);
  }

  /// All persisted paired devices, with automatic read-side migration from
  /// legacy single-device `'pairing'` documents.
  List<PairedDevice> get devices {
    final raw = _data[_devicesKey];
    if (raw is List) {
      final parsed = <PairedDevice>[];
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          try {
            parsed.add(PairedDevice.fromJson(item));
          } on TypeError {
            // Ignore malformed entries rather than breaking the whole store.
          }
        }
      }
      return List<PairedDevice>.unmodifiable(parsed);
    }
    final legacy = _legacyPairing;
    if (legacy != null) {
      return List<PairedDevice>.unmodifiable(<PairedDevice>[
        PairedDevice.fromPairing(legacy),
      ]);
    }
    return const <PairedDevice>[];
  }

  /// ID of the active/default paired device, if any.
  String? get activeDeviceId {
    final raw = _data[_activeDeviceIdKey];
    if (raw is String && raw.isNotEmpty) {
      return deviceById(raw) != null ? raw : null;
    }
    if (_data.containsKey(_devicesKey)) return null;
    return _legacyPairing?.agentId;
  }

  /// Active/default paired device, if any.
  PairedDevice? get activeDevice {
    final id = activeDeviceId;
    if (id == null) return null;
    return deviceById(id);
  }

  /// Looks up a paired device by its [id].
  PairedDevice? deviceById(String id) {
    for (final device in devices) {
      if (device.id == id) return device;
    }
    return null;
  }

  /// Adds or updates [device] in the persisted multi-device list.
  ///
  /// When [setActive] is true, [device] also becomes the active/default device
  /// and the legacy `'pairing'` field is kept synchronized.
  Future<void> upsertDevice(PairedDevice device, {bool setActive = false}) {
    return _update((data) {
      final list = devices.toList();
      final idx = list.indexWhere(
        (d) =>
            d.id == device.id ||
            (d.relayUrl == device.relayUrl && d.agentId == device.agentId),
      );
      final target = idx >= 0
          ? device.copyWith(
              id: list[idx].id,
              pairedAt: device.pairedAt ?? list[idx].pairedAt,
              grantMetadata: device.grantMetadata ?? list[idx].grantMetadata,
            )
          : device;
      if (idx >= 0) {
        list[idx] = target;
      } else {
        list.add(target);
      }
      data[_devicesKey] = <Map<String, dynamic>>[
        for (final d in list) d.toJson(),
      ];
      final currentActive = data[_activeDeviceIdKey] as String?;
      if (setActive || currentActive == target.id) {
        data[_activeDeviceIdKey] = target.id;
        data['pairing'] = target.toPairing().toJson();
      }
    });
  }

  /// Removes a paired device by [deviceId].
  ///
  /// If the removed device was active, clears the active device pointer and
  /// legacy `'pairing'` entry.
  Future<void> removeDevice(String deviceId) {
    return _update((data) {
      final list = devices.where((d) => d.id != deviceId).toList();
      data[_devicesKey] = <Map<String, dynamic>>[
        for (final d in list) d.toJson(),
      ];
      final currentActive = activeDeviceId;
      if (currentActive == deviceId) {
        data.remove(_activeDeviceIdKey);
        data.remove('pairing');
      }
    });
  }

  /// Sets the active/default paired device by [deviceId], or clears it when
  /// [deviceId] is null.
  Future<void> setActiveDeviceId(String? deviceId) {
    return _update((data) {
      // Materialize migrated legacy list before changing active pointer.
      final list = devices;
      data[_devicesKey] = <Map<String, dynamic>>[
        for (final d in list) d.toJson(),
      ];
      if (deviceId == null || deviceId.isEmpty) {
        data.remove(_activeDeviceIdKey);
        data.remove('pairing');
        return;
      }
      PairedDevice? found;
      for (final d in list) {
        if (d.id == deviceId) {
          found = d;
          break;
        }
      }
      if (found == null) {
        throw StateError('Paired device not found: $deviceId');
      }
      data[_activeDeviceIdKey] = found.id;
      data['pairing'] = found.toPairing().toJson();
    });
  }

  /// All persisted per-project execution node bindings keyed by project ID.
  Map<String, ProjectNodeBinding> get projectNodeBindings {
    final raw = _data[_projectNodeBindingsKey];
    if (raw is! Map<String, dynamic>) {
      return const <String, ProjectNodeBinding>{};
    }
    final result = <String, ProjectNodeBinding>{};
    for (final entry in raw.entries) {
      final value = entry.value;
      if (value is Map<String, dynamic>) {
        try {
          result[entry.key] = ProjectNodeBinding.fromJson(value);
        } on TypeError {
          // Ignore malformed binding entries.
        }
      }
    }
    return Map<String, ProjectNodeBinding>.unmodifiable(result);
  }

  /// Returns the persisted execution node binding for [projectId], if any.
  ProjectNodeBinding? projectNodeBinding(String projectId) =>
      projectNodeBindings[projectId];

  /// Persists a per-project execution node binding.
  Future<void> setProjectNodeBinding(ProjectNodeBinding binding) {
    return _update((data) {
      final current = Map<String, dynamic>.of(
        (data[_projectNodeBindingsKey] as Map<String, dynamic>?) ??
            const <String, dynamic>{},
      );
      current[binding.projectId] = binding.toJson();
      data[_projectNodeBindingsKey] = current;
    });
  }

  /// Removes a persisted per-project execution node binding.
  Future<void> removeProjectNodeBinding(String projectId) {
    return _update((data) {
      final raw = data[_projectNodeBindingsKey];
      if (raw is! Map<String, dynamic>) return;
      final current = Map<String, dynamic>.of(raw)..remove(projectId);
      if (current.isEmpty) {
        data.remove(_projectNodeBindingsKey);
      } else {
        data[_projectNodeBindingsKey] = current;
      }
    });
  }

  PairedDevice? _findDeviceByPairing(Pairing pairing) {
    for (final device in devices) {
      if (device.relayUrl == pairing.relayUrl &&
          device.agentId == pairing.agentId) {
        return device;
      }
    }
    return null;
  }

  String? getString(String key) => _data[key] as String?;

  Future<void> setString(String key, String? value) => _put(key, value);

  /// Last server address typed on the pair screen (kept after unpairing).
  String? get lastRelayUrl => getString('lastRelayUrl');

  /// Current document, for tests and diagnostics.
  ///
  /// Contains the pairing secret when one is stored; callers must not log it.
  @visibleForTesting
  Map<String, dynamic> get document => Map<String, dynamic>.unmodifiable(_data);

  /// Applies one key and persists.
  Future<void> _put(String key, Object? value) {
    return _update((data) {
      if (value == null) {
        data.remove(key);
      } else {
        data[key] = value;
      }
    });
  }

  /// Applies a batch mutation and persists atomically.
  ///
  /// Writes are **ordered**: each flush waits for the previous one, so two rapid
  /// updates cannot interleave their temporary files, and the last snapshot
  /// flushed is the one that stays on disk. A failed write is still reported to
  /// this caller but does not poison the chain, so a later pairing can be saved.
  Future<void> _update(void Function(Map<String, dynamic> data) mutate) {
    mutate(_data);
    final backend = _backend;
    if (backend == null) return Future<void>.value();
    final previous = _writes ?? Future<void>.value();
    final next = previous
        .catchError((Object _) {})
        .then((_) => backend.write(_data));
    _writes = next.catchError((Object _) {});
    return next;
  }
}
