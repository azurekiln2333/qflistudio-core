import 'dart:convert';

enum AgentEventKind {
  user,
  assistant,
  reasoning,
  plan,
  toolCall,
  toolResult,
  fileChange,
  approval,
  system,
  unknown,
}

enum AgentEventStatus { queued, running, completed, error, cancelled, unknown }

const _absent = Object();

/// One recorded plan step. An unknown state is never presented as completed.
class AgentPlanStep {
  const AgentPlanStep({
    required this.text,
    this.status = AgentEventStatus.unknown,
    this.rawStatus,
    this.extra = const {},
  });

  final String text;
  final AgentEventStatus status;
  final String? rawStatus;
  final Map<String, Object?> extra;

  factory AgentPlanStep.fromJson(Map<String, Object?> json) {
    final status = _optionalString(json, 'status');
    return AgentPlanStep(
      text: _requiredString(json, 'text'),
      status: _status(status),
      rawStatus: _unknownStatus(status),
      extra: _extra(json, const {'text', 'status'}),
    );
  }

  AgentPlanStep copyWith({String? text, AgentEventStatus? status}) =>
      AgentPlanStep(
        text: text ?? this.text,
        status: status ?? this.status,
        rawStatus: status == null ? rawStatus : null,
        extra: extra,
      );

  Map<String, Object?> toJson() => {
    ...extra,
    'text': text,
    'status': status == AgentEventStatus.unknown
        ? rawStatus ?? status.name
        : status.name,
  };
}

/// Counts and diffs are optional source facts, not estimates.
class AgentFileChange {
  const AgentFileChange({
    required this.path,
    this.additions,
    this.deletions,
    this.diff,
    this.extra = const {},
  });

  final String path;
  final int? additions;
  final int? deletions;
  final String? diff;
  final Map<String, Object?> extra;

  factory AgentFileChange.fromJson(Map<String, Object?> json) =>
      AgentFileChange(
        path: _requiredString(json, 'path'),
        additions: _optionalCount(json, 'additions'),
        deletions: _optionalCount(json, 'deletions'),
        diff: _optionalString(json, 'diff'),
        extra: _extra(json, const {'path', 'additions', 'deletions', 'diff'}),
      );

  /// Passing null to an optional field explicitly clears that field.
  AgentFileChange copyWith({
    String? path,
    Object? additions = _absent,
    Object? deletions = _absent,
    Object? diff = _absent,
  }) => AgentFileChange(
    path: path ?? this.path,
    additions: _nullable<int>(additions, this.additions),
    deletions: _nullable<int>(deletions, this.deletions),
    diff: _nullable<String>(diff, this.diff),
    extra: extra,
  );

  Map<String, Object?> toJson() => {
    ...extra,
    'path': path,
    if (additions != null) 'additions': additions,
    if (deletions != null) 'deletions': deletions,
    if (diff != null) 'diff': diff,
  };
}

/// Provider-neutral conversation content, ordered by the source, not by time.
///
/// IDs must be stable across history/live replay and unique within the exact
/// session binding. A live update replaces the whole event with the same ID;
/// adapters assemble text deltas before publishing it. Treat supplied lists and
/// maps as immutable. JSON decoding creates unmodifiable collections.
class AgentConversationEvent {
  const AgentConversationEvent({
    required this.id,
    required this.kind,
    this.text = '',
    this.summary,
    this.status = AgentEventStatus.unknown,
    this.at,
    this.durationMs,
    this.turnId,
    this.parentId,
    this.toolCallId,
    this.toolName,
    this.plan = const [],
    this.files = const [],
    this.detailsAvailable = false,
    this.rawKind,
    this.rawStatus,
    this.extra = const {},
  });

  final String id;
  final AgentEventKind kind;
  final String text;
  final String? summary;
  final AgentEventStatus status;
  final DateTime? at;
  final int? durationMs;
  final String? turnId;
  final String? parentId;
  final String? toolCallId;
  final String? toolName;
  final List<AgentPlanStep> plan;
  final List<AgentFileChange> files;
  final bool detailsAvailable;

  /// Future enum values and extension fields survive decoding and re-encoding.
  final String? rawKind;
  final String? rawStatus;
  final Map<String, Object?> extra;

  factory AgentConversationEvent.fromJson(Map<String, Object?> json) {
    final kindName = _optionalString(json, 'kind');
    final statusName = _optionalString(json, 'status');
    final kind = _kind(kindName);
    final at = _optionalString(json, 'at');
    final parsedAt = at == null ? null : DateTime.tryParse(at);
    if (at != null && parsedAt == null) {
      throw const FormatException('Event at must be an ISO 8601 date.');
    }
    final details = json['detailsAvailable'];
    if (details != null && details is! bool) {
      throw const FormatException('detailsAvailable must be a boolean.');
    }
    return AgentConversationEvent(
      id: _requiredString(json, 'id', nonempty: true),
      kind: kind,
      text: _optionalString(json, 'text') ?? '',
      summary: _optionalString(json, 'summary'),
      status: _status(statusName),
      at: parsedAt,
      durationMs: _optionalCount(json, 'durationMs'),
      turnId: _optionalString(json, 'turnId'),
      parentId: _optionalString(json, 'parentId'),
      toolCallId: _optionalString(json, 'toolCallId'),
      toolName: _optionalString(json, 'toolName'),
      plan: _objects(json, 'plan', AgentPlanStep.fromJson),
      files: _objects(json, 'files', AgentFileChange.fromJson),
      detailsAvailable: details == true,
      rawKind: kind == AgentEventKind.unknown && kindName != 'unknown'
          ? kindName
          : null,
      rawStatus: _unknownStatus(statusName),
      extra: _extra(json, const {
        'id',
        'kind',
        'text',
        'summary',
        'status',
        'at',
        'durationMs',
        'turnId',
        'parentId',
        'toolCallId',
        'toolName',
        'plan',
        'files',
        'detailsAvailable',
      }),
    );
  }

  /// Omitted optional fields are retained; an explicit null clears them.
  AgentConversationEvent copyWith({
    String? id,
    AgentEventKind? kind,
    String? text,
    Object? summary = _absent,
    AgentEventStatus? status,
    Object? at = _absent,
    Object? durationMs = _absent,
    Object? turnId = _absent,
    Object? parentId = _absent,
    Object? toolCallId = _absent,
    Object? toolName = _absent,
    List<AgentPlanStep>? plan,
    List<AgentFileChange>? files,
    bool? detailsAvailable,
  }) => AgentConversationEvent(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    text: text ?? this.text,
    summary: _nullable<String>(summary, this.summary),
    status: status ?? this.status,
    at: _nullable<DateTime>(at, this.at),
    durationMs: _nullable<int>(durationMs, this.durationMs),
    turnId: _nullable<String>(turnId, this.turnId),
    parentId: _nullable<String>(parentId, this.parentId),
    toolCallId: _nullable<String>(toolCallId, this.toolCallId),
    toolName: _nullable<String>(toolName, this.toolName),
    plan: plan ?? this.plan,
    files: files ?? this.files,
    detailsAvailable: detailsAvailable ?? this.detailsAvailable,
    rawKind: kind == null ? rawKind : null,
    rawStatus: status == null ? rawStatus : null,
    extra: extra,
  );

  Map<String, Object?> toJson() => {
    ...extra,
    'id': id,
    'kind': kind == AgentEventKind.unknown ? rawKind ?? kind.name : kind.name,
    'text': text,
    if (summary != null) 'summary': summary,
    'status': status == AgentEventStatus.unknown
        ? rawStatus ?? status.name
        : status.name,
    if (at != null) 'at': at!.toIso8601String(),
    if (durationMs != null) 'durationMs': durationMs,
    if (turnId != null) 'turnId': turnId,
    if (parentId != null) 'parentId': parentId,
    if (toolCallId != null) 'toolCallId': toolCallId,
    if (toolName != null) 'toolName': toolName,
    'plan': [for (final step in plan) step.toJson()],
    'files': [for (final file in files) file.toJson()],
    'detailsAvailable': detailsAvailable,
  };
}

T? _nullable<T>(Object? value, T? previous) =>
    identical(value, _absent) ? previous : value as T?;

String _requiredString(
  Map<String, Object?> json,
  String key, {
  bool nonempty = false,
}) {
  final value = _optionalString(json, key);
  if (value == null || (nonempty && value.isEmpty)) {
    throw FormatException(
      '$key must be ${nonempty ? 'a nonempty' : 'a'} string.',
    );
  }
  return value;
}

String? _optionalString(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null || value is String) return value as String?;
  throw FormatException('$key must be a string.');
}

int? _optionalCount(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is int && value >= 0) return value;
  throw FormatException('$key must be a nonnegative integer.');
}

AgentEventKind _kind(String? value) {
  for (final kind in AgentEventKind.values) {
    if (kind.name == value) return kind;
  }
  return AgentEventKind.unknown;
}

AgentEventStatus _status(String? value) {
  for (final status in AgentEventStatus.values) {
    if (status.name == value) return status;
  }
  return AgentEventStatus.unknown;
}

String? _unknownStatus(String? value) =>
    _status(value) == AgentEventStatus.unknown && value != 'unknown'
    ? value
    : null;

List<T> _objects<T>(
  Map<String, Object?> json,
  String key,
  T Function(Map<String, Object?>) decode,
) {
  final value = json[key];
  if (value == null) return List<T>.unmodifiable([]);
  if (value is! List) throw FormatException('$key must be a list.');
  return List<T>.unmodifiable([
    for (final item in value)
      if (item is Map<String, Object?>)
        decode(item)
      else
        throw FormatException('$key entries must be objects.'),
  ]);
}

Map<String, Object?> _extra(Map<String, Object?> json, Set<String> known) =>
    Map<String, Object?>.unmodifiable({
      for (final entry in json.entries)
        if (!known.contains(entry.key)) entry.key: _freezeJson(entry.value),
    });

Object? _freezeJson(Object? value) {
  if (value is Map<String, Object?>) {
    return Map<String, Object?>.unmodifiable({
      for (final entry in value.entries) entry.key: _freezeJson(entry.value),
    });
  }
  if (value is List) return List<Object?>.unmodifiable(value.map(_freezeJson));
  if (value == null || value is String || value is bool || value is num) {
    return value;
  }
  throw FormatException(
    'Extension content must be JSON: ${jsonEncode('$value')}',
  );
}
