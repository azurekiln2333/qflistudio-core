// Standalone 「在哪跑」 execution-node panel and bottom-sheet switcher.
//
// Designed to be mounted directly inside the 「在哪跑」 tab of a project
// workbench without requiring invasive edits to the workbench shell.
//
// Visual rules: solid mint-green QfliTokens, no gradients, no colored shadows,
// single corner radius [QfliTokens.radius] (8). Every stopped/offline state
// displays a concrete reason and an actionable next step.

import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../models/execution_node.dart';
import '../models/paired_device.dart';
import '../state/execution_node_controller.dart';
import 'execution_node_status_badge.dart';
import 'multi_device_list_panel.dart';

/// Opens the 「在哪跑」 execution-node selector as a modal bottom sheet.
Future<NodeSwitchResult?> showProjectExecutionNodeSheet(
  BuildContext context, {
  required String projectId,
  required ExecutionNodeController controller,
  String? projectName,
  VoidCallback? onAddDevice,
  String? bearerToken,
  bool validateGrantOnSwitch = false,
}) {
  final tokens = qfliTokens(context);
  return showModalBottomSheet<NodeSwitchResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: tokens.panel,
    shape: QfliTokens.shapeTop,
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.outline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        projectName == null || projectName.trim().isEmpty
                            ? '在哪跑'
                            : '在哪跑 · ${projectName.trim()}',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      icon: Icon(Icons.close, color: tokens.mute, size: 20),
                      tooltip: '关闭',
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ProjectExecutionNodePanel(
                  projectId: projectId,
                  controller: controller,
                  onAddDevice: onAddDevice,
                  bearerToken: bearerToken,
                  validateGrantOnSwitch: validateGrantOnSwitch,
                  showDeviceManagement: false,
                  onSwitched: (result) {
                    if (result.isSuccess &&
                        Navigator.of(sheetContext).canPop()) {
                      Navigator.of(sheetContext).pop(result);
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Composable 「在哪跑」 tab panel for a single project.
class ProjectExecutionNodePanel extends StatelessWidget {
  const ProjectExecutionNodePanel({
    super.key,
    required this.projectId,
    required this.controller,
    this.onAddDevice,
    this.onSwitched,
    this.bearerToken,
    this.validateGrantOnSwitch = false,
    this.showUpcomingTargets = true,
    this.showDeviceManagement = true,
    this.padding = const EdgeInsets.all(16),
  });

  final String projectId;
  final ExecutionNodeController controller;

  /// Invoked when the user taps "添加电脑" or "重新配对".
  final VoidCallback? onAddDevice;

  /// Optional callback invoked with the [NodeSwitchResult] after a switch.
  final ValueChanged<NodeSwitchResult>? onSwitched;

  /// Optional QFLI bearer token used when [validateGrantOnSwitch] is enabled.
  final String? bearerToken;

  /// Whether switching to a remote computer should request `/api/relay/grants`.
  final bool validateGrantOnSwitch;

  /// Whether to render muted rows for upcoming targets (`我的 VPS`,
  /// `Codespaces`, `QFLI 服务器`) marked 「还没开放」.
  final bool showUpcomingTargets;

  /// Whether to include the inline [MultiDeviceListPanel] below the selector.
  final bool showDeviceManagement;

  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final tokens = qfliTokens(context);
        final resolved = controller.resolveNodeForProject(projectId);
        final binding = resolved.binding;
        final devices = controller.devices;
        final isSwitching = controller.isSwitchingProject(projectId);

        return Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _CurrentNodeSummaryCard(
                resolved: resolved,
                tokens: tokens,
                onPrimaryAction: () => _runNextAction(context, resolved),
              ),
              if (controller.lastError != null &&
                  controller.lastError!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                _ErrorBanner(message: controller.lastError!, tokens: tokens),
              ],
              const SizedBox(height: 16),
              Text(
                '选择执行节点',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
              const SizedBox(height: 8),
              _NodeOptionTile(
                key: const ValueKey('node-option-auto'),
                title: ExecutionNodeKind.auto.label,
                subtitle: devices.isEmpty
                    ? '优先在线电脑，当前回退到这台设备'
                    : '优先使用在线的已配对电脑，不在线时回退这台设备',
                icon: Icons.auto_mode_outlined,
                selected: binding.nodeKind == ExecutionNodeKind.auto,
                enabled: !isSwitching,
                tokens: tokens,
                trailing: ExecutionNodeStatusBadge.forNodeStatus(
                  context,
                  status: resolved.binding.nodeKind == ExecutionNodeKind.auto
                      ? resolved.status
                      : ExecutionNodeStatus.ready,
                  labelOverride:
                      resolved.binding.nodeKind == ExecutionNodeKind.auto
                      ? resolved.statusLabel
                      : '可用',
                ),
                onTap: () => _switchTo(ExecutionNodeKind.auto),
              ),
              const SizedBox(height: 8),
              _NodeOptionTile(
                key: const ValueKey('node-option-local'),
                title: ExecutionNodeKind.localDevice.label,
                subtitle: '直接在本机运行，不依赖网络与中继连接',
                icon: Icons.smartphone_outlined,
                selected: binding.nodeKind == ExecutionNodeKind.localDevice,
                enabled: !isSwitching,
                tokens: tokens,
                trailing: ExecutionNodeStatusBadge.forNodeStatus(
                  context,
                  status: ExecutionNodeStatus.ready,
                ),
                onTap: () => _switchTo(ExecutionNodeKind.localDevice),
              ),
              for (final device in devices) ...<Widget>[
                const SizedBox(height: 8),
                _NodeOptionTile(
                  key: ValueKey('node-option-device-${device.id}'),
                  title: device.displayName,
                  subtitle: _deviceSubtitle(device),
                  icon: Icons.computer_outlined,
                  selected:
                      binding.nodeKind == ExecutionNodeKind.remoteComputer &&
                      binding.deviceId == device.id,
                  enabled: !isSwitching,
                  tokens: tokens,
                  trailing: ExecutionNodeStatusBadge.forReachability(
                    context,
                    reachability: controller.liveReachabilityFor(device),
                  ),
                  onTap: () => _switchTo(
                    ExecutionNodeKind.remoteComputer,
                    deviceId: device.id,
                  ),
                ),
              ],
              if (showUpcomingTargets) ...<Widget>[
                for (final kind in const <ExecutionNodeKind>[
                  ExecutionNodeKind.vps,
                  ExecutionNodeKind.codespaces,
                  ExecutionNodeKind.cloudServer,
                ]) ...<Widget>[
                  const SizedBox(height: 8),
                  _NodeOptionTile(
                    key: ValueKey('node-option-${kind.name}'),
                    title: kind.label,
                    subtitle: '还没开放',
                    icon: _iconForKind(kind),
                    selected: false,
                    enabled: false,
                    tokens: tokens,
                    trailing: ExecutionNodeStatusBadge.forNodeStatus(
                      context,
                      status: ExecutionNodeStatus.unavailable,
                    ),
                    onTap: null,
                  ),
                ],
              ],
              if (showDeviceManagement) ...<Widget>[
                const SizedBox(height: 20),
                Divider(height: 1, color: tokens.line),
                const SizedBox(height: 16),
                MultiDeviceListPanel(
                  controller: controller,
                  onAddDevice: onAddDevice,
                  compact: true,
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _switchTo(ExecutionNodeKind kind, {String? deviceId}) async {
    final result = await controller.switchProjectNode(
      projectId,
      kind: kind,
      deviceId: deviceId,
      validateGrant:
          validateGrantOnSwitch && kind == ExecutionNodeKind.remoteComputer,
      bearerToken: bearerToken,
    );
    onSwitched?.call(result);
  }

  Future<void> _runNextAction(
    BuildContext context,
    ResolvedExecutionNode resolved,
  ) async {
    switch (resolved.status) {
      case ExecutionNodeStatus.missingDevice:
      case ExecutionNodeStatus.unavailable:
        await _switchTo(ExecutionNodeKind.auto);
      case ExecutionNodeStatus.authFailed:
        onAddDevice?.call();
      case ExecutionNodeStatus.offline:
      case ExecutionNodeStatus.grantExpired:
        await controller.refreshStatus(deviceId: resolved.device?.id);
      case ExecutionNodeStatus.online:
        if (resolved.device != null &&
            controller.activeDeviceId != resolved.device!.id) {
          await controller.selectDefaultDevice(resolved.device!.id);
        }
      case ExecutionNodeStatus.ready:
        if (controller.devices.isEmpty) {
          onAddDevice?.call();
        } else {
          await controller.refreshStatus();
        }
      case ExecutionNodeStatus.connecting:
      case ExecutionNodeStatus.switching:
        break;
    }
  }

  String _deviceSubtitle(PairedDevice device) {
    final parts = <String>[
      if (device.platformSummary != null) device.platformSummary!,
      '中继 ${device.relayHost}',
      if (device.grantMetadata != null && !device.grantMetadata!.isExpired())
        '授权有效',
    ];
    return parts.join(' · ');
  }

  static IconData _iconForKind(ExecutionNodeKind kind) => switch (kind) {
    ExecutionNodeKind.vps => Icons.dns_outlined,
    ExecutionNodeKind.codespaces => Icons.cloud_queue_outlined,
    ExecutionNodeKind.cloudServer => Icons.storage_outlined,
    ExecutionNodeKind.remoteComputer => Icons.computer_outlined,
    ExecutionNodeKind.localDevice => Icons.smartphone_outlined,
    ExecutionNodeKind.auto => Icons.auto_mode_outlined,
  };
}

class _CurrentNodeSummaryCard extends StatelessWidget {
  const _CurrentNodeSummaryCard({
    required this.resolved,
    required this.tokens,
    required this.onPrimaryAction,
  });

  final ResolvedExecutionNode resolved;
  final QfliTokens tokens;
  final VoidCallback onPrimaryAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('project-node-summary'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  resolved.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: tokens.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ExecutionNodeStatusBadge.forNodeStatus(
                context,
                status: resolved.status,
                labelOverride: resolved.statusLabel,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            resolved.reason,
            style: TextStyle(fontSize: 13, color: tokens.mute, height: 1.4),
          ),
          if (resolved.nextActionLabel != null) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                key: const ValueKey('project-node-next-action'),
                onPressed: onPrimaryAction,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.tonal,
                  foregroundColor: tokens.onTonal,
                  elevation: 0,
                  shape: QfliTokens.shape,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 32),
                ),
                child: Text(resolved.nextActionLabel!),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.tokens});

  final String message;
  final QfliTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('project-node-error-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.error),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline, size: 16, color: tokens.errorText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 13,
                color: tokens.errorText,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeOptionTile extends StatelessWidget {
  const _NodeOptionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.tokens,
    required this.trailing,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final QfliTokens tokens;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bgColor = !enabled
        ? tokens.sunk
        : selected
        ? tokens.tonal.withValues(alpha: 0.4)
        : tokens.card;
    final borderColor = selected ? tokens.brand : tokens.line;

    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: QfliTokens.radiusAll,
        side: BorderSide(color: borderColor, width: selected ? 1.5 : 1),
      ),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: QfliTokens.radiusAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: <Widget>[
              _RadioDot(selected: selected, enabled: enabled, tokens: tokens),
              const SizedBox(width: 10),
              Icon(
                icon,
                size: 18,
                color: !enabled
                    ? tokens.mute.withValues(alpha: 0.6)
                    : selected
                    ? tokens.brand
                    : tokens.mute,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: enabled
                            ? tokens.ink
                            : tokens.mute.withValues(alpha: 0.75),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: tokens.mute,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({
    required this.selected,
    required this.enabled,
    required this.tokens,
  });

  final bool selected;
  final bool enabled;
  final QfliTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: !enabled
              ? tokens.outline
              : selected
              ? tokens.brand
              : tokens.outline,
          width: selected ? 2 : 1.5,
        ),
      ),
      child: selected
          ? Center(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: tokens.brand,
                  shape: BoxShape.circle,
                ),
              ),
            )
          : null,
    );
  }
}
