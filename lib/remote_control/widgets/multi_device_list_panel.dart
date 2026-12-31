// Standalone multi-device Relay list widget.
//
// Displays all paired computers with host/platform metadata, online/offline
// status, last-seen time, active indicator, and actions (switch active,
// refresh status, rename, unlink, and add computer).

import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../models/paired_device.dart';
import '../state/execution_node_controller.dart';
import 'execution_node_status_badge.dart';

/// Composable panel listing all paired remote computers managed via Relay.
class MultiDeviceListPanel extends StatelessWidget {
  const MultiDeviceListPanel({
    super.key,
    required this.controller,
    this.onAddDevice,
    this.onDeviceSelected,
    this.onRemoveDevice,
    this.onRenameDevice,
    this.compact = false,
  });

  final ExecutionNodeController controller;

  /// Invoked when the user taps "添加电脑" (e.g. open PairScreen).
  final VoidCallback? onAddDevice;

  /// Optional callback after a device is selected as active.
  final ValueChanged<PairedDevice>? onDeviceSelected;

  /// Optional custom unlink handler; defaults to `controller.removeDevice`.
  final Future<void> Function(PairedDevice device)? onRemoveDevice;

  /// Optional custom rename handler; defaults to a rename dialog calling
  /// `controller.renameDevice`.
  final Future<void> Function(PairedDevice device)? onRenameDevice;

  /// Compact mode reduces vertical padding for embedding inside sheets/tabs.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final tokens = qfliTokens(context);
        final devices = controller.devices;
        final activeId = controller.activeDeviceId;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '已配对电脑（${devices.length}）',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('multi-device-refresh'),
                  onPressed: controller.isRefreshing
                      ? null
                      : () => controller.refreshStatus(),
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.runningText,
                    shape: QfliTokens.shape,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                  ),
                  icon: controller.isRefreshing
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tokens.brand,
                          ),
                        )
                      : const Icon(Icons.refresh, size: 16),
                  label: const Text('刷新状态'),
                ),
                if (onAddDevice != null) ...<Widget>[
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    key: const ValueKey('multi-device-add'),
                    onPressed: onAddDevice,
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.brand,
                      foregroundColor: tokens.onBrand,
                      elevation: 0,
                      shape: QfliTokens.shape,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.add_link, size: 16),
                    label: const Text('添加电脑'),
                  ),
                ],
              ],
            ),
            SizedBox(height: compact ? 8 : 12),
            if (devices.isEmpty)
              _EmptyDevicesCard(tokens: tokens, onAddDevice: onAddDevice)
            else
              Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  for (var i = 0; i < devices.length; i++) ...<Widget>[
                    _DeviceRowCard(
                      key: ValueKey('paired-device-${devices[i].id}'),
                      device: devices[i],
                      isActive: devices[i].id == activeId,
                      reachability: controller.liveReachabilityFor(devices[i]),
                      tokens: tokens,
                      onSelect: () async {
                        await controller.selectDefaultDevice(devices[i].id);
                        onDeviceSelected?.call(devices[i]);
                      },
                      onRename: () => _handleRename(context, devices[i]),
                      onRemove: () => _handleRemove(devices[i]),
                    ),
                    if (i < devices.length - 1) const SizedBox(height: 8),
                  ],
                ],
              ),
          ],
        );
      },
    );
  }

  Future<void> _handleRemove(PairedDevice device) async {
    if (onRemoveDevice != null) {
      await onRemoveDevice!(device);
      return;
    }
    await controller.removeDevice(device.id);
  }

  Future<void> _handleRename(BuildContext context, PairedDevice device) async {
    if (onRenameDevice != null) {
      await onRenameDevice!(device);
      return;
    }
    final nextName = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDeviceDialog(initialName: device.displayName),
    );
    if (nextName != null && nextName.isNotEmpty) {
      await controller.renameDevice(device.id, nextName);
    }
  }
}

class _RenameDeviceDialog extends StatefulWidget {
  const _RenameDeviceDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDeviceDialog> createState() => _RenameDeviceDialogState();
}

class _RenameDeviceDialogState extends State<_RenameDeviceDialog> {
  late final TextEditingController _textController;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return AlertDialog(
      shape: QfliTokens.shape,
      title: const Text('重命名电脑'),
      content: TextField(
        key: const ValueKey('rename-device-input'),
        controller: _textController,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: '输入设备名称',
          border: OutlineInputBorder(borderRadius: QfliTokens.radiusAll),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: tokens.brand,
            foregroundColor: tokens.onBrand,
            elevation: 0,
            shape: QfliTokens.shape,
          ),
          onPressed: () =>
              Navigator.of(context).pop(_textController.text.trim()),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _EmptyDevicesCard extends StatelessWidget {
  const _EmptyDevicesCard({required this.tokens, required this.onAddDevice});

  final QfliTokens tokens;
  final VoidCallback? onAddDevice;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('multi-device-empty'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '还没有配对电脑',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '在电脑上启动伴侣程序并通过配对码或二维码连接后，这里会显示所有已配对电脑。',
            style: TextStyle(fontSize: 13, color: tokens.mute, height: 1.4),
          ),
          if (onAddDevice != null) ...<Widget>[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onAddDevice,
              style: FilledButton.styleFrom(
                backgroundColor: tokens.brand,
                foregroundColor: tokens.onBrand,
                elevation: 0,
                shape: QfliTokens.shape,
              ),
              icon: const Icon(Icons.add_link, size: 16),
              label: const Text('添加电脑'),
            ),
          ],
        ],
      ),
    );
  }
}

class _DeviceRowCard extends StatelessWidget {
  const _DeviceRowCard({
    super.key,
    required this.device,
    required this.isActive,
    required this.reachability,
    required this.tokens,
    required this.onSelect,
    required this.onRename,
    required this.onRemove,
  });

  final PairedDevice device;
  final bool isActive;
  final DeviceReachability reachability;
  final QfliTokens tokens;
  final VoidCallback onSelect;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (device.platformSummary != null) device.platformSummary!,
      device.relayHost,
      if (device.lastSeenAt != null) '最近在线 ${_formatClock(device.lastSeenAt!)}',
    ];

    return Container(
      decoration: BoxDecoration(
        color: isActive ? tokens.tonal.withValues(alpha: 0.35) : tokens.card,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(
          color: isActive ? tokens.brand : tokens.line,
          width: isActive ? 1.5 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.computer_outlined,
                  size: 18,
                  color: isActive ? tokens.brand : tokens.mute,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    device.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: tokens.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ExecutionNodeStatusBadge.forReachability(
                  context,
                  reachability: reachability,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              subtitleParts.join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: tokens.mute, height: 1.35),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                if (isActive)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.tonal,
                      borderRadius: QfliTokens.radiusAll,
                    ),
                    child: Text(
                      '当前默认',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: tokens.onTonal,
                      ),
                    ),
                  )
                else
                  OutlinedButton(
                    key: ValueKey('select-device-${device.id}'),
                    onPressed: onSelect,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: tokens.runningText,
                      side: BorderSide(color: tokens.brand),
                      shape: QfliTokens.shape,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: const Size(0, 30),
                    ),
                    child: const Text('设为当前'),
                  ),
                TextButton(
                  key: ValueKey('rename-device-${device.id}'),
                  onPressed: onRename,
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.mute,
                    shape: QfliTokens.shape,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                  ),
                  child: const Text('重命名'),
                ),
                TextButton(
                  key: ValueKey('remove-device-${device.id}'),
                  onPressed: onRemove,
                  style: TextButton.styleFrom(
                    foregroundColor: tokens.errorText,
                    shape: QfliTokens.shape,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: const Size(0, 30),
                  ),
                  child: const Text('移除'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _formatClock(DateTime time) {
    final local = time.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}
