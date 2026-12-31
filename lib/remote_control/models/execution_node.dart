// Per-project execution node binding models for the 「在哪跑」 tab.

import 'package:flutter/foundation.dart';

import '../transport/relay_grant_client.dart';
import 'paired_device.dart';

/// Where a project executes its tasks/runs.
///
/// Mirrors the execution targets in the workbench specification:
/// auto, local device, a specific paired remote computer via Relay, and
/// upcoming remote targets (VPS, Codespaces, QFLI server).
enum ExecutionNodeKind {
  /// Automatically selects an online paired computer or falls back to local.
  auto,

  /// Runs directly on the current device.
  localDevice,

  /// Runs on a specific paired computer via Relay.
  remoteComputer,

  /// User-managed VPS host (not yet enabled).
  vps,

  /// Remote Codespaces environment (not yet enabled).
  codespaces,

  /// Managed QFLI execution host (not yet enabled).
  cloudServer;

  /// Whether this node kind is currently implemented and selectable.
  bool get isSupported =>
      this == ExecutionNodeKind.auto ||
      this == ExecutionNodeKind.localDevice ||
      this == ExecutionNodeKind.remoteComputer;

  String get label => switch (this) {
    ExecutionNodeKind.auto => '自动',
    ExecutionNodeKind.localDevice => '这台设备',
    ExecutionNodeKind.remoteComputer => '我的电脑',
    ExecutionNodeKind.vps => '我的 VPS',
    ExecutionNodeKind.codespaces => 'Codespaces',
    ExecutionNodeKind.cloudServer => 'QFLI 服务器',
  };
}

ExecutionNodeKind parseExecutionNodeKind(Object? raw) {
  if (raw is String) {
    for (final value in ExecutionNodeKind.values) {
      if (value.name == raw) return value;
    }
  }
  return ExecutionNodeKind.auto;
}

/// Live readiness state for a project's bound execution node.
enum ExecutionNodeStatus {
  /// Local device is ready to run immediately.
  ready,

  /// Bound remote device is online and ready via Relay.
  online,

  /// Establishing or reconnecting the Relay link.
  connecting,

  /// Bound remote device is offline or unreachable.
  offline,

  /// Saved credentials for the bound remote device were rejected.
  authFailed,

  /// Bound device ID no longer exists in the paired device list.
  missingDevice,

  /// Relay grant validation failed or expired.
  grantExpired,

  /// Currently switching execution nodes.
  switching,

  /// Selected target kind is not yet open.
  unavailable,
}

/// Persisted execution node binding for a single project.
@immutable
class ProjectNodeBinding {
  const ProjectNodeBinding({
    required this.projectId,
    required this.nodeKind,
    this.deviceId,
    required this.updatedAt,
    this.lastValidatedAt,
    this.lastGrantExpiresAt,
  });

  factory ProjectNodeBinding.defaultAuto(String projectId, {DateTime? now}) {
    return ProjectNodeBinding(
      projectId: projectId,
      nodeKind: ExecutionNodeKind.auto,
      updatedAt: (now ?? DateTime.now()).toUtc(),
    );
  }

  factory ProjectNodeBinding.fromJson(Map<String, dynamic> json) {
    return ProjectNodeBinding(
      projectId: json['projectId'] as String,
      nodeKind: parseExecutionNodeKind(json['nodeKind']),
      deviceId: json['deviceId'] as String?,
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastValidatedAt: DateTime.tryParse(
        json['lastValidatedAt'] as String? ?? '',
      )?.toUtc(),
      lastGrantExpiresAt: DateTime.tryParse(
        json['lastGrantExpiresAt'] as String? ?? '',
      )?.toUtc(),
    );
  }

  final String projectId;
  final ExecutionNodeKind nodeKind;

  /// Paired device ID when [nodeKind] is [ExecutionNodeKind.remoteComputer].
  final String? deviceId;

  /// Last time this binding was saved or switched.
  final DateTime updatedAt;

  /// Last time Relay grant/introspection validation succeeded for this binding.
  final DateTime? lastValidatedAt;

  /// Expiration timestamp of the last validated Relay grant, if any.
  final DateTime? lastGrantExpiresAt;

  ProjectNodeBinding copyWith({
    ExecutionNodeKind? nodeKind,
    String? deviceId,
    bool clearDeviceId = false,
    DateTime? updatedAt,
    DateTime? lastValidatedAt,
    DateTime? lastGrantExpiresAt,
  }) {
    return ProjectNodeBinding(
      projectId: projectId,
      nodeKind: nodeKind ?? this.nodeKind,
      deviceId: clearDeviceId ? null : (deviceId ?? this.deviceId),
      updatedAt: updatedAt ?? this.updatedAt,
      lastValidatedAt: lastValidatedAt ?? this.lastValidatedAt,
      lastGrantExpiresAt: lastGrantExpiresAt ?? this.lastGrantExpiresAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'projectId': projectId,
    'nodeKind': nodeKind.name,
    if (deviceId != null && deviceId!.isNotEmpty) 'deviceId': deviceId,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (lastValidatedAt != null)
      'lastValidatedAt': lastValidatedAt!.toUtc().toIso8601String(),
    if (lastGrantExpiresAt != null)
      'lastGrantExpiresAt': lastGrantExpiresAt!.toUtc().toIso8601String(),
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ProjectNodeBinding &&
            other.projectId == projectId &&
            other.nodeKind == nodeKind &&
            other.deviceId == deviceId &&
            other.updatedAt == updatedAt &&
            other.lastValidatedAt == lastValidatedAt &&
            other.lastGrantExpiresAt == lastGrantExpiresAt);
  }

  @override
  int get hashCode => Object.hash(
    projectId,
    nodeKind,
    deviceId,
    updatedAt,
    lastValidatedAt,
    lastGrantExpiresAt,
  );
}

/// Resolved execution target and status for a project.
///
/// Every non-ready state carries an explicit [reason] and [nextActionLabel]
/// so the UI can guide the user to a concrete next step.
@immutable
class ResolvedExecutionNode {
  const ResolvedExecutionNode({
    required this.projectId,
    required this.binding,
    required this.effectiveKind,
    required this.status,
    required this.title,
    required this.statusLabel,
    required this.reason,
    this.nextActionLabel,
    this.device,
  });

  final String projectId;
  final ProjectNodeBinding binding;

  /// Effective kind after resolving [ExecutionNodeKind.auto].
  final ExecutionNodeKind effectiveKind;
  final ExecutionNodeStatus status;
  final String title;
  final String statusLabel;
  final String reason;
  final String? nextActionLabel;
  final PairedDevice? device;

  bool get isReady =>
      status == ExecutionNodeStatus.ready ||
      status == ExecutionNodeStatus.online;
}

/// Outcome of attempting to switch a project's execution node.
enum NodeSwitchOutcome {
  /// Binding saved and the target node is ready/online (or connecting).
  switched,

  /// Binding saved, but the target remote device is currently offline.
  boundOffline,

  /// Binding saved, but the target remote device needs re-pairing.
  authRequired,

  /// Requested device ID was not found in the multi-device registry.
  deviceNotFound,

  /// Relay grant minting or introspection validation failed.
  grantFailed,

  /// Selected target kind is not yet open.
  unsupportedTarget,
}

/// Result returned by switching a project's execution node.
@immutable
class NodeSwitchResult {
  const NodeSwitchResult({
    required this.outcome,
    required this.resolved,
    this.grant,
    this.introspection,
    this.errorMessage,
    this.retryAfterSeconds,
  });

  final NodeSwitchOutcome outcome;
  final ResolvedExecutionNode resolved;
  final RelayGrantToken? grant;
  final RelayIntrospectionResult? introspection;
  final String? errorMessage;
  final int? retryAfterSeconds;

  bool get isSuccess =>
      outcome == NodeSwitchOutcome.switched ||
      outcome == NodeSwitchOutcome.boundOffline ||
      outcome == NodeSwitchOutcome.authRequired;
}
