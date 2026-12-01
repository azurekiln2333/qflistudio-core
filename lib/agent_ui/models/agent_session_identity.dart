import 'dart:convert';

/// Exact source binding, independent of a pane title or working directory.
///
/// [sourceKind] and [sourceRef] distinguish source branch/leaf bindings when
/// the provider's session ID alone is insufficient. Values are opaque and
/// case-sensitive. Adapters must not substitute a newest-by-directory match.
class AgentSessionIdentity {
  const AgentSessionIdentity({
    required this.hostId,
    required this.providerId,
    required this.sessionId,
    this.sourceRef,
    this.sourceKind,
  });

  final String hostId;
  final String providerId;
  final String sessionId;
  final String? sourceRef;
  final String? sourceKind;

  /// JSON tuple encoding avoids delimiter collisions and distinguishes null
  /// from an empty source binding. Never use this value as a file-system path.
  String get key => jsonEncode([
    hostId,
    providerId,
    sessionId,
    sourceKind,
    sourceRef,
  ]);

  factory AgentSessionIdentity.fromJson(Map<String, Object?> json) =>
      AgentSessionIdentity(
        hostId: _required(json, 'hostId'),
        providerId: _required(json, 'providerId'),
        sessionId: _required(json, 'sessionId'),
        sourceRef: _optional(json, 'sourceRef'),
        sourceKind: _optional(json, 'sourceKind'),
      );

  Map<String, Object?> toJson() => {
    'hostId': hostId,
    'providerId': providerId,
    'sessionId': sessionId,
    if (sourceRef != null) 'sourceRef': sourceRef,
    if (sourceKind != null) 'sourceKind': sourceKind,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AgentSessionIdentity &&
          hostId == other.hostId &&
          providerId == other.providerId &&
          sessionId == other.sessionId &&
          sourceKind == other.sourceKind &&
          sourceRef == other.sourceRef;

  @override
  int get hashCode => Object.hash(
    hostId,
    providerId,
    sessionId,
    sourceKind,
    sourceRef,
  );

  static String _required(Map<String, Object?> json, String key) {
    final value = _optional(json, key);
    if (value == null || value.isEmpty) {
      throw FormatException('$key must be a nonempty string.');
    }
    return value;
  }

  static String? _optional(Map<String, Object?> json, String key) {
    final value = json[key];
    if (value == null || value is String) return value as String?;
    throw FormatException('$key must be a string.');
  }
}
