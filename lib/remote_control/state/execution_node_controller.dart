// Controller for per-project execution node binding & multi-device Relay
// coordination, ready for mounting in the 「在哪跑」 tab.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/execution_node.dart';
import '../models/paired_device.dart';
import '../transport/relay_grant_client.dart';
import 'remote_controller.dart';
import 'remote_store.dart';

/// Coordinates paired remote devices, per-project execution node bindings,
/// and `/api/relay/grants` + `/api/relay/introspect` validation.
class ExecutionNodeController extends ChangeNotifier {
  ExecutionNodeController({
    required RemoteStore store,
    required RemoteController remoteController,
    RelayGrantClient? grantClient,
    DateTime Function()? clock,
  }) : _store = store,
       _remote = remoteController,
       _grantClient = grantClient,
       _clock = clock ?? _utcNow {
    _remote.addListener(_onRemoteChanged);
  }

  final RemoteStore _store;
  final RemoteController _remote;
  final RelayGrantClient? _grantClient;
  final DateTime Function() _clock;

  final Set<String> _switchingProjects = <String>{};
  bool _refreshing = false;
  String? _lastError;
  bool _disposed = false;

  RemoteStore get store => _store;
  RemoteController get remoteController => _remote;

  /// All paired remote devices in persisted order.
  List<PairedDevice> get devices => _remote.devices;

  /// Currently active/default paired device ID.
  String? get activeDeviceId => _remote.activeDeviceId;

  /// Currently active/default paired device, if any.
  PairedDevice? get activeDevice => _remote.activeDevice;

  /// Whether a device status refresh is currently running.
  bool get isRefreshing => _refreshing;

  /// Most recent user-visible error message from switching/grant operations.
  String? get lastError => _lastError;

  /// Whether [projectId] is currently in the middle of a node switch.
  bool isSwitchingProject(String projectId) =>
      _switchingProjects.contains(projectId);

  /// Returns the persisted binding for [projectId], defaulting to `auto`.
  ProjectNodeBinding bindingForProject(String projectId) {
    return _store.projectNodeBinding(projectId) ??
        ProjectNodeBinding.defaultAuto(projectId, now: _clock());
  }

  /// Resolves the live reachability of [device] taking the active
  /// [RemoteController] connection into account.
  DeviceReachability liveReachabilityFor(PairedDevice device) {
    if (_remote.activeDeviceId == device.id) {
      return _reachabilityFromPhase(_remote.phase);
    }
    return device.reachability;
  }

  /// Resolves the effective execution node, live status, human-readable
  /// reason, and concrete next action for [projectId].
  ResolvedExecutionNode resolveNodeForProject(String projectId) {
    final binding = bindingForProject(projectId);
    if (_switchingProjects.contains(projectId)) {
      return ResolvedExecutionNode(
        projectId: projectId,
        binding: binding,
        effectiveKind: binding.nodeKind,
        status: ExecutionNodeStatus.switching,
        title: _titleForBinding(binding),
        statusLabel: '正在换机器',
        reason: '正在切换执行节点并确认连接状态',
      );
    }

    switch (binding.nodeKind) {
      case ExecutionNodeKind.localDevice:
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.localDevice,
          status: ExecutionNodeStatus.ready,
          title: ExecutionNodeKind.localDevice.label,
          statusLabel: '本机就绪',
          reason: '任务将在当前设备直接执行',
        );

      case ExecutionNodeKind.auto:
        final preferred = _pickBestOnlineDevice();
        if (preferred != null) {
          return ResolvedExecutionNode(
            projectId: projectId,
            binding: binding,
            effectiveKind: ExecutionNodeKind.remoteComputer,
            status: ExecutionNodeStatus.online,
            title: '自动 · ${preferred.displayName}',
            statusLabel: '在线',
            reason: '自动优先使用在线电脑 ${preferred.displayName}',
            device: preferred,
          );
        }
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.localDevice,
          status: ExecutionNodeStatus.ready,
          title: '自动 · ${ExecutionNodeKind.localDevice.label}',
          statusLabel: '本机就绪',
          reason: devices.isEmpty
              ? '尚未配对电脑，自动使用当前设备执行'
              : '已配对电脑当前不在线，自动回退到当前设备',
          nextActionLabel: devices.isEmpty ? '添加电脑' : '刷新状态',
        );

      case ExecutionNodeKind.remoteComputer:
        final deviceId = binding.deviceId;
        final device = deviceId == null ? null : _remote.deviceById(deviceId);
        if (device == null) {
          return ResolvedExecutionNode(
            projectId: projectId,
            binding: binding,
            effectiveKind: ExecutionNodeKind.remoteComputer,
            status: ExecutionNodeStatus.missingDevice,
            title: '已移除的电脑',
            statusLabel: '设备已移除',
            reason: '该项目之前绑定的电脑已从设备列表中移除',
            nextActionLabel: '换一台',
          );
        }
        return _resolveRemoteDevice(projectId, binding, device);

      case ExecutionNodeKind.vps:
      case ExecutionNodeKind.codespaces:
      case ExecutionNodeKind.cloudServer:
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: binding.nodeKind,
          status: ExecutionNodeStatus.unavailable,
          title: binding.nodeKind.label,
          statusLabel: '还没开放',
          reason: '${binding.nodeKind.label}尚未开放，请先选择这台设备或已配对电脑',
          nextActionLabel: '换一台',
        );
    }
  }

  ResolvedExecutionNode _resolveRemoteDevice(
    String projectId,
    ProjectNodeBinding binding,
    PairedDevice device,
  ) {
    final isActive = _remote.activeDeviceId == device.id;
    final reachability = liveReachabilityFor(device);
    final grant = device.grantMetadata;
    if (grant != null && grant.introspectionActive == false) {
      return ResolvedExecutionNode(
        projectId: projectId,
        binding: binding,
        effectiveKind: ExecutionNodeKind.remoteComputer,
        status: ExecutionNodeStatus.grantExpired,
        title: device.displayName,
        statusLabel: '授权失效',
        reason: '中继授权校验未通过，需要重新获取授权或重新连接',
        nextActionLabel: '重试连接',
        device: device,
      );
    }

    switch (reachability) {
      case DeviceReachability.online:
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.remoteComputer,
          status: ExecutionNodeStatus.online,
          title: device.displayName,
          statusLabel: '在线',
          reason: isActive
              ? '已通过中继连接到 ${device.displayName}'
              : '上次状态在线，点击切换将连到 ${device.displayName}',
          nextActionLabel: isActive ? null : '设为当前连接',
          device: device,
        );
      case DeviceReachability.connecting:
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.remoteComputer,
          status: ExecutionNodeStatus.connecting,
          title: device.displayName,
          statusLabel: '正在连接',
          reason: '正在通过中继连接 ${device.displayName}',
          device: device,
        );
      case DeviceReachability.authFailed:
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.remoteComputer,
          status: ExecutionNodeStatus.authFailed,
          title: device.displayName,
          statusLabel: '配对失效',
          reason: '中继拒绝了该电脑的配对凭据，需要重新配对',
          nextActionLabel: '重新配对',
          device: device,
        );
      case DeviceReachability.offline:
      case DeviceReachability.disconnected:
      case DeviceReachability.unknown:
        final reason = !isActive
            ? '${device.displayName} 当前未建立活动连接，切换后会尝试重新连接'
            : reachability == DeviceReachability.disconnected
            ? '中继服务器暂时无法访问，请检查网络后重试'
            : '${device.displayName} 当前不在线，请确认电脑端已启动';
        return ResolvedExecutionNode(
          projectId: projectId,
          binding: binding,
          effectiveKind: ExecutionNodeKind.remoteComputer,
          status: ExecutionNodeStatus.offline,
          title: device.displayName,
          statusLabel: '不在线',
          reason: reason,
          nextActionLabel: isActive ? '重试连接' : '连接这台',
          device: device,
        );
    }
  }

  /// Switches the execution node bound to [projectId].
  ///
  /// When [kind] is [ExecutionNodeKind.remoteComputer]:
  /// - Verifies [deviceId] exists in the multi-device registry.
  /// - Optionally mints a short-lived Relay grant via `/api/relay/grants`
  ///   when [validateGrant] is true (and [bearerToken] + [RelayGrantClient]
  ///   are supplied), and optionally verifies it via `/api/relay/introspect`
  ///   when [introspectCredentials] are supplied.
  /// - Activates the selected device on [RemoteController] when
  ///   [activateDevice] is true so the Relay socket connects to it.
  /// - Persists the binding even if the remote device is currently offline,
  ///   returning [NodeSwitchOutcome.boundOffline] so the UI can explain why
  ///   and offer "换一台 / 等它".
  Future<NodeSwitchResult> switchProjectNode(
    String projectId, {
    required ExecutionNodeKind kind,
    String? deviceId,
    bool activateDevice = true,
    bool validateGrant = false,
    String? bearerToken,
    RelayBasicCredentials? introspectCredentials,
  }) async {
    _lastError = null;
    if (!kind.isSupported) {
      final resolved = resolveNodeForProject(projectId);
      final msg = '${kind.label}尚未开放，请选择其他执行节点';
      _lastError = msg;
      _notify();
      return NodeSwitchResult(
        outcome: NodeSwitchOutcome.unsupportedTarget,
        resolved: resolved,
        errorMessage: msg,
      );
    }

    if (kind == ExecutionNodeKind.remoteComputer) {
      final targetId = deviceId?.trim();
      final device = (targetId == null || targetId.isEmpty)
          ? null
          : _remote.deviceById(targetId);
      if (device == null) {
        final resolved = resolveNodeForProject(projectId);
        const msg = '未找到指定的配对电脑，请刷新列表或重新配对';
        _lastError = msg;
        _notify();
        return NodeSwitchResult(
          outcome: NodeSwitchOutcome.deviceNotFound,
          resolved: resolved,
          errorMessage: msg,
        );
      }

      _switchingProjects.add(projectId);
      _notify();
      try {
        RelayGrantToken? grant;
        RelayIntrospectionResult? introspection;
        DateTime? validatedAt;

        if (validateGrant) {
          final client = _grantClient;
          if (client == null) {
            const msg = '未配置中继授权客户端，无法校验中继授权';
            _lastError = msg;
            return NodeSwitchResult(
              outcome: NodeSwitchOutcome.grantFailed,
              resolved: resolveNodeForProject(projectId),
              errorMessage: msg,
            );
          }
          final token = bearerToken?.trim() ?? '';
          try {
            grant = await client.mintGrant(bearerToken: token);
            final grantedAt = _clock();
            var metadata = RelayGrantMetadata(
              audience: grant.audience,
              scope: grant.scope,
              expiresAt: grant.expiresAt,
              lastGrantedAt: grantedAt,
            );
            if (introspectCredentials != null) {
              introspection = await client.introspectGrant(
                grant: grant.grant,
                credentials: introspectCredentials,
              );
              metadata = metadata.copyWith(
                introspectionActive: introspection.active,
                subject: introspection.subject,
                issuer: introspection.issuer,
                accountName: introspection.name,
                expiresAt: introspection.expiresAt ?? grant.expiresAt,
              );
              if (!introspection.active) {
                await _remote.updateDeviceGrantMetadata(device.id, metadata);
                const msg = '中继授权校验未通过（active=false），请重新获取授权';
                _lastError = msg;
                return NodeSwitchResult(
                  outcome: NodeSwitchOutcome.grantFailed,
                  resolved: resolveNodeForProject(projectId),
                  grant: grant,
                  introspection: introspection,
                  errorMessage: msg,
                );
              }
            }
            validatedAt = grantedAt;
            await _remote.updateDeviceGrantMetadata(device.id, metadata);
          } on RelayGrantError catch (error) {
            _lastError = error.message;
            return NodeSwitchResult(
              outcome: NodeSwitchOutcome.grantFailed,
              resolved: resolveNodeForProject(projectId),
              errorMessage: error.message,
              retryAfterSeconds: error.retryAfterSeconds,
            );
          }
        }

        final now = _clock();
        final binding = ProjectNodeBinding(
          projectId: projectId,
          nodeKind: ExecutionNodeKind.remoteComputer,
          deviceId: device.id,
          updatedAt: now,
          lastValidatedAt: validatedAt,
          lastGrantExpiresAt: grant?.expiresAt,
        );
        await _store.setProjectNodeBinding(binding);

        if (activateDevice && _remote.activeDeviceId != device.id) {
          await _remote.selectDevice(device.id);
        }

        // Remove switching state before resolving final status.
        _switchingProjects.remove(projectId);
        final resolved = resolveNodeForProject(projectId);
        final outcome = switch (resolved.status) {
          ExecutionNodeStatus.online ||
          ExecutionNodeStatus.ready ||
          ExecutionNodeStatus.connecting => NodeSwitchOutcome.switched,
          ExecutionNodeStatus.authFailed => NodeSwitchOutcome.authRequired,
          _ => NodeSwitchOutcome.boundOffline,
        };
        return NodeSwitchResult(
          outcome: outcome,
          resolved: resolved,
          grant: grant,
          introspection: introspection,
        );
      } finally {
        _switchingProjects.remove(projectId);
        _notify();
      }
    }

    // `auto` or `localDevice`
    final binding = ProjectNodeBinding(
      projectId: projectId,
      nodeKind: kind,
      updatedAt: _clock(),
    );
    await _store.setProjectNodeBinding(binding);
    final resolved = resolveNodeForProject(projectId);
    _notify();
    return NodeSwitchResult(
      outcome: NodeSwitchOutcome.switched,
      resolved: resolved,
    );
  }

  /// Resets [projectId] back to the default `auto` execution node.
  Future<void> unbindProject(String projectId) async {
    await _store.removeProjectNodeBinding(projectId);
    _notify();
  }

  /// Mints a short-lived Relay grant via `/api/relay/grants` and optionally
  /// records its non-secret metadata on [deviceId] (or the active device).
  Future<RelayGrantToken> requestRelayGrant({
    required String bearerToken,
    String? deviceId,
  }) async {
    final client = _grantClient;
    if (client == null) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.serviceUnavailable,
        message: '未配置中继授权客户端',
      );
    }
    final token = await client.mintGrant(bearerToken: bearerToken);
    final targetDeviceId = deviceId ?? _remote.activeDeviceId;
    if (targetDeviceId != null && _remote.deviceById(targetDeviceId) != null) {
      await _remote.updateDeviceGrantMetadata(
        targetDeviceId,
        RelayGrantMetadata(
          audience: token.audience,
          scope: token.scope,
          expiresAt: token.expiresAt,
          lastGrantedAt: _clock(),
        ),
      );
    }
    return token;
  }

  /// Introspects a Relay grant via `/api/relay/introspect` and records the
  /// non-secret result on [deviceId] (or the active device).
  Future<RelayIntrospectionResult> introspectRelayGrant({
    required String grant,
    required RelayBasicCredentials credentials,
    String? deviceId,
  }) async {
    final client = _grantClient;
    if (client == null) {
      throw const RelayGrantError(
        code: RelayGrantErrorCode.serviceUnavailable,
        message: '未配置中继授权客户端',
      );
    }
    final result = await client.introspectGrant(
      grant: grant,
      credentials: credentials,
    );
    final targetDeviceId = deviceId ?? _remote.activeDeviceId;
    if (targetDeviceId != null && _remote.deviceById(targetDeviceId) != null) {
      final existing = _remote.deviceById(targetDeviceId)?.grantMetadata;
      await _remote.updateDeviceGrantMetadata(
        targetDeviceId,
        (existing ?? const RelayGrantMetadata()).copyWith(
          introspectionActive: result.active,
          subject: result.subject,
          issuer: result.issuer,
          accountName: result.name,
          expiresAt: result.expiresAt,
          scope: result.scope,
        ),
      );
    }
    return result;
  }

  /// Refreshes status for [deviceId] (if provided and not active, activates
  /// it first) or the current active device.
  Future<void> refreshStatus({String? deviceId}) async {
    if (_refreshing) return;
    _refreshing = true;
    _lastError = null;
    _notify();
    try {
      if (deviceId != null &&
          deviceId.isNotEmpty &&
          _remote.activeDeviceId != deviceId &&
          _remote.deviceById(deviceId) != null) {
        await _remote.selectDevice(deviceId);
      } else {
        await _remote.refreshActiveDeviceStatus();
      }
    } on Object catch (error) {
      _lastError = error.toString();
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  /// Selects the active/default paired device.
  Future<void> selectDefaultDevice(String deviceId) =>
      _remote.selectDevice(deviceId);

  /// Removes a paired device from the registry.
  Future<void> removeDevice(String deviceId) => _remote.removeDevice(deviceId);

  /// Renames a paired device in the registry.
  Future<void> renameDevice(String deviceId, String name) =>
      _remote.renameDevice(deviceId, name);

  PairedDevice? _pickBestOnlineDevice() {
    final active = _remote.activeDevice;
    if (active != null &&
        liveReachabilityFor(active) == DeviceReachability.online) {
      return active;
    }
    for (final device in devices) {
      if (liveReachabilityFor(device) == DeviceReachability.online) {
        return device;
      }
    }
    return null;
  }

  String _titleForBinding(ProjectNodeBinding binding) {
    if (binding.nodeKind == ExecutionNodeKind.remoteComputer &&
        binding.deviceId != null) {
      return _remote.deviceById(binding.deviceId!)?.displayName ??
          ExecutionNodeKind.remoteComputer.label;
    }
    return binding.nodeKind.label;
  }

  void _onRemoteChanged() {
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _remote.removeListener(_onRemoteChanged);
    super.dispose();
  }
}

DeviceReachability _reachabilityFromPhase(ConnectionPhase phase) {
  return switch (phase) {
    ConnectionPhase.online => DeviceReachability.online,
    ConnectionPhase.connecting => DeviceReachability.connecting,
    ConnectionPhase.agentOffline => DeviceReachability.offline,
    ConnectionPhase.authFailed => DeviceReachability.authFailed,
    ConnectionPhase.disconnected => DeviceReachability.disconnected,
    ConnectionPhase.unpaired => DeviceReachability.unknown,
  };
}

DateTime _utcNow() => DateTime.now().toUtc();
