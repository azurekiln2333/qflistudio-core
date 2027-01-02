// Multi-device models for paired remote computers managed via Relay.
//
// Each [PairedDevice] wraps the underlying [Pairing] credentials together with
// host metadata, reachability state, last-seen timestamps, and Relay grant
// metadata. Secrets are never included in `toString()` output.

import 'package:flutter/foundation.dart';

import '../state/remote_store.dart' show Pairing;
import 'protocol.dart';

/// Reachability state tracked for a paired remote device.
enum DeviceReachability {
  /// Device has not been probed in this session yet.
  unknown,

  /// Actively connecting to the Relay or waiting for `hello_ok`.
  connecting,

  /// Relay is reachable and the desktop agent is online.
  online,

  /// Relay is reachable, but the desktop agent is offline.
  offline,

  /// Relay rejected the saved credentials; re-pairing is required.
  authFailed,

  /// Relay could not be reached.
  disconnected,
}

DeviceReachability parseDeviceReachability(Object? raw) {
  if (raw is String) {
    for (final value in DeviceReachability.values) {
      if (value.name == raw) return value;
    }
  }
  return DeviceReachability.unknown;
}

/// Non-secret metadata recorded from `/api/relay/grants` and
/// `/api/relay/introspect`.
///
/// The raw one-time grant token (`qrg_...`) is deliberately not persisted here.
@immutable
class RelayGrantMetadata {
  const RelayGrantMetadata({
    this.audience = defaultAudience,
    this.scope = defaultScope,
    this.expiresAt,
    this.lastGrantedAt,
    this.introspectionActive,
    this.subject,
    this.issuer,
    this.accountName,
  });

  factory RelayGrantMetadata.fromJson(Map<String, dynamic> json) {
    return RelayGrantMetadata(
      audience: json['audience'] as String? ?? defaultAudience,
      scope: json['scope'] as String? ?? defaultScope,
      expiresAt: _parseDateTime(json['expiresAt']),
      lastGrantedAt: _parseDateTime(json['lastGrantedAt']),
      introspectionActive: json['introspectionActive'] as bool?,
      subject: json['subject'] as String?,
      issuer: json['issuer'] as String?,
      accountName: json['accountName'] as String?,
    );
  }

  static const String defaultAudience = 'cloudterminal-relay';
  static const String defaultScope = 'relay.connect';

  final String audience;
  final String scope;
  final DateTime? expiresAt;
  final DateTime? lastGrantedAt;

  /// Result of the most recent `/api/relay/introspect` check, if performed.
  final bool? introspectionActive;

  /// Subject (`sub` / `gateway_user_id`) returned by introspection.
  final String? subject;

  /// Issuer (`iss`) returned by introspection.
  final String? issuer;

  /// Display name returned by introspection.
  final String? accountName;

  /// Whether the recorded grant has expired relative to [now].
  bool isExpired([DateTime? now]) {
    final exp = expiresAt;
    if (exp == null) return true;
    final current = (now ?? DateTime.now()).toUtc();
    return !exp.toUtc().isAfter(current);
  }

  /// Whether the recorded grant metadata is currently valid.
  bool isValid([DateTime? now]) {
    if (introspectionActive == false) return false;
    return !isExpired(now);
  }

  RelayGrantMetadata copyWith({
    String? audience,
    String? scope,
    DateTime? expiresAt,
    DateTime? lastGrantedAt,
    bool? introspectionActive,
    String? subject,
    String? issuer,
    String? accountName,
  }) {
    return RelayGrantMetadata(
      audience: audience ?? this.audience,
      scope: scope ?? this.scope,
      expiresAt: expiresAt ?? this.expiresAt,
      lastGrantedAt: lastGrantedAt ?? this.lastGrantedAt,
      introspectionActive: introspectionActive ?? this.introspectionActive,
      subject: subject ?? this.subject,
      issuer: issuer ?? this.issuer,
      accountName: accountName ?? this.accountName,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'audience': audience,
    'scope': scope,
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
    if (lastGrantedAt != null)
      'lastGrantedAt': lastGrantedAt!.toUtc().toIso8601String(),
    if (introspectionActive != null) 'introspectionActive': introspectionActive,
    if (subject != null && subject!.isNotEmpty) 'subject': subject,
    if (issuer != null && issuer!.isNotEmpty) 'issuer': issuer,
    if (accountName != null && accountName!.isNotEmpty)
      'accountName': accountName,
  };
}

/// One paired remote computer/host tracked in the multi-device registry.
@immutable
class PairedDevice {
  const PairedDevice({
    required this.id,
    required this.relayUrl,
    required this.agentId,
    required this.secret,
    this.name = '',
    this.host,
    this.hostName,
    this.platform,
    this.os,
    this.osVersion,
    this.lanUrls = const <String>[],
    this.capabilities = const <String>[],
    this.reachability = DeviceReachability.unknown,
    this.lastSeenAt,
    this.pairedAt,
    this.grantMetadata,
  });

  /// Creates a [PairedDevice] from a legacy single-device [Pairing].
  factory PairedDevice.fromPairing(
    Pairing pairing, {
    String? id,
    DeviceReachability reachability = DeviceReachability.unknown,
    DateTime? pairedAt,
    DateTime? lastSeenAt,
    RelayGrantMetadata? grantMetadata,
  }) {
    return PairedDevice(
      id: (id != null && id.trim().isNotEmpty) ? id.trim() : pairing.agentId,
      relayUrl: pairing.relayUrl,
      agentId: pairing.agentId,
      secret: pairing.secret,
      name: pairing.name,
      reachability: reachability,
      pairedAt: pairedAt,
      lastSeenAt: lastSeenAt,
      grantMetadata: grantMetadata,
    );
  }

  factory PairedDevice.fromJson(Map<String, dynamic> json) {
    final agentId = json['agentId'] as String;
    final rawId = json['id'] as String?;
    return PairedDevice(
      id: (rawId != null && rawId.trim().isNotEmpty) ? rawId.trim() : agentId,
      relayUrl: json['relayUrl'] as String,
      agentId: agentId,
      secret: json['secret'] as String,
      name: json['name'] as String? ?? '',
      host: _nonEmptyString(json['host']),
      hostName: _nonEmptyString(json['hostName']),
      platform: _nonEmptyString(json['platform']),
      os: _nonEmptyString(json['os']),
      osVersion: _nonEmptyString(json['osVersion']),
      lanUrls: _stringList(json['lanUrls']),
      capabilities: _stringList(json['capabilities']),
      reachability: parseDeviceReachability(json['reachability']),
      lastSeenAt: _parseDateTime(json['lastSeenAt']),
      pairedAt: _parseDateTime(json['pairedAt']),
      grantMetadata: json['grantMetadata'] is Map<String, dynamic>
          ? RelayGrantMetadata.fromJson(
              json['grantMetadata'] as Map<String, dynamic>,
            )
          : null,
    );
  }

  /// Stable device identifier in the local multi-device list.
  final String id;

  /// Normalized Relay WebSocket URL (`ws://` or `wss://`).
  final String relayUrl;

  /// Agent identifier assigned by the Relay.
  final String agentId;

  /// Pairing secret used to authenticate with the Relay.
  final String secret;

  /// User-facing label or computer name.
  final String name;

  /// Host identifier reported by `AgentInfo.host`.
  final String? host;

  /// Friendly host name reported by `AgentInfo.hostName`.
  final String? hostName;

  /// Platform string reported by `AgentInfo.platform` (e.g., `win32`, `darwin`, `linux`).
  final String? platform;

  /// Operating system name reported by `AgentInfo.os`.
  final String? os;

  /// Operating system version reported by `AgentInfo.osVersion`.
  final String? osVersion;

  /// Optional LAN URLs advertised by the desktop agent.
  final List<String> lanUrls;

  /// Capabilities advertised by the desktop agent.
  final List<String> capabilities;

  /// Most recently observed reachability state.
  final DeviceReachability reachability;

  /// Timestamp of the most recent successful contact with this device.
  final DateTime? lastSeenAt;

  /// Timestamp when this device was first paired.
  final DateTime? pairedAt;

  /// Metadata from the latest Relay grant / introspection operation.
  final RelayGrantMetadata? grantMetadata;

  /// Best human-readable label for UI rendering.
  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    if (hostName != null && hostName!.trim().isNotEmpty) {
      return hostName!.trim();
    }
    if (host != null && host!.trim().isNotEmpty) return host!.trim();
    return agentId.isNotEmpty ? agentId : '我的电脑';
  }

  /// Concise platform summary (e.g. `macOS 15.2` or `win32`), or null if unknown.
  String? get platformSummary {
    final osLabel = _formatPlatformLabel(os ?? platform);
    if (osLabel == null) return null;
    final ver = osVersion?.trim();
    if (ver != null && ver.isNotEmpty) return '$osLabel $ver';
    return osLabel;
  }

  /// Host portion of [relayUrl] for compact display.
  String get relayHost => Uri.tryParse(relayUrl)?.host ?? relayUrl;

  bool get isOnline => reachability == DeviceReachability.online;

  /// Converts back to a legacy [Pairing] for backward-compatible consumers.
  Pairing toPairing() => Pairing(
    relayUrl: relayUrl,
    agentId: agentId,
    secret: secret,
    name: name.isNotEmpty ? name : (hostName ?? host ?? ''),
  );

  /// Returns a copy enriched with live metadata from [AgentInfo].
  PairedDevice mergeAgentInfo(AgentInfo info, {DateTime? seenAt}) {
    return copyWith(
      host: _nonEmptyString(info.host) ?? host,
      hostName: _nonEmptyString(info.hostName) ?? hostName,
      platform: _nonEmptyString(info.platform) ?? platform,
      os: _nonEmptyString(info.os) ?? os,
      osVersion: _nonEmptyString(info.osVersion) ?? osVersion,
      lanUrls: info.lanUrls.isNotEmpty ? info.lanUrls : lanUrls,
      capabilities: info.capabilities.isNotEmpty
          ? info.capabilities
          : capabilities,
      reachability: DeviceReachability.online,
      lastSeenAt: seenAt ?? DateTime.now().toUtc(),
    );
  }

  PairedDevice copyWith({
    String? id,
    String? relayUrl,
    String? agentId,
    String? secret,
    String? name,
    String? host,
    String? hostName,
    String? platform,
    String? os,
    String? osVersion,
    List<String>? lanUrls,
    List<String>? capabilities,
    DeviceReachability? reachability,
    DateTime? lastSeenAt,
    DateTime? pairedAt,
    RelayGrantMetadata? grantMetadata,
    bool clearGrantMetadata = false,
  }) {
    return PairedDevice(
      id: id ?? this.id,
      relayUrl: relayUrl ?? this.relayUrl,
      agentId: agentId ?? this.agentId,
      secret: secret ?? this.secret,
      name: name ?? this.name,
      host: host ?? this.host,
      hostName: hostName ?? this.hostName,
      platform: platform ?? this.platform,
      os: os ?? this.os,
      osVersion: osVersion ?? this.osVersion,
      lanUrls: lanUrls ?? this.lanUrls,
      capabilities: capabilities ?? this.capabilities,
      reachability: reachability ?? this.reachability,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      pairedAt: pairedAt ?? this.pairedAt,
      grantMetadata: clearGrantMetadata
          ? null
          : (grantMetadata ?? this.grantMetadata),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'relayUrl': relayUrl,
    'agentId': agentId,
    'secret': secret,
    'name': name,
    if (host != null) 'host': host,
    if (hostName != null) 'hostName': hostName,
    if (platform != null) 'platform': platform,
    if (os != null) 'os': os,
    if (osVersion != null) 'osVersion': osVersion,
    if (lanUrls.isNotEmpty) 'lanUrls': lanUrls,
    if (capabilities.isNotEmpty) 'capabilities': capabilities,
    'reachability': reachability.name,
    if (lastSeenAt != null) 'lastSeenAt': lastSeenAt!.toUtc().toIso8601String(),
    if (pairedAt != null) 'pairedAt': pairedAt!.toUtc().toIso8601String(),
    if (grantMetadata != null) 'grantMetadata': grantMetadata!.toJson(),
  };

  /// Never renders the pairing secret.
  @override
  String toString() =>
      'PairedDevice(id: $id, relayUrl: $relayUrl, agentId: $agentId, '
      'name: $displayName, reachability: ${reachability.name})';
}

DateTime? _parseDateTime(Object? raw) {
  if (raw is String && raw.isNotEmpty) {
    return DateTime.tryParse(raw);
  }
  if (raw is num) {
    return DateTime.fromMillisecondsSinceEpoch(raw.toInt(), isUtc: true);
  }
  return null;
}

String? _nonEmptyString(Object? raw) {
  if (raw is! String) return null;
  final trimmed = raw.trim();
  return trimmed.isEmpty ? null : trimmed;
}

List<String> _stringList(Object? raw) {
  if (raw is! List) return const <String>[];
  return <String>[
    for (final item in raw)
      if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
}

String? _formatPlatformLabel(String? raw) {
  final value = raw?.trim();
  if (value == null || value.isEmpty) return null;
  switch (value.toLowerCase()) {
    case 'win32':
    case 'windows':
      return 'Windows';
    case 'darwin':
    case 'macos':
      return 'macOS';
    case 'linux':
      return 'Linux';
    default:
      return value;
  }
}
