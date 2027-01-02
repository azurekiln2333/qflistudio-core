// Status badge for execution nodes and paired remote devices.
//
// Follows QFLI design tokens: solid colors only, no gradients, no colored
// shadows, and [QfliTokens.radius] (8) on rectangular surfaces.

import 'package:flutter/material.dart';

import '../../theme/qfli_tokens.dart';
import '../models/execution_node.dart';
import '../models/paired_device.dart';

/// Compact status pill showing a circular status dot and concise label.
class ExecutionNodeStatusBadge extends StatelessWidget {
  const ExecutionNodeStatusBadge({
    super.key,
    required this.label,
    required this.dotColor,
    required this.backgroundColor,
    required this.textColor,
  });

  /// Builds a badge for a resolved [ExecutionNodeStatus].
  factory ExecutionNodeStatusBadge.forNodeStatus(
    BuildContext context, {
    Key? key,
    required ExecutionNodeStatus status,
    String? labelOverride,
  }) {
    final tokens = qfliTokens(context);
    final label =
        labelOverride ??
        switch (status) {
          ExecutionNodeStatus.ready => '本机就绪',
          ExecutionNodeStatus.online => '在线',
          ExecutionNodeStatus.connecting => '连接中',
          ExecutionNodeStatus.switching => '正在换机器',
          ExecutionNodeStatus.offline => '不在线',
          ExecutionNodeStatus.authFailed => '配对失效',
          ExecutionNodeStatus.missingDevice => '设备已移除',
          ExecutionNodeStatus.grantExpired => '授权失效',
          ExecutionNodeStatus.unavailable => '还没开放',
        };
    final (dot, bg, text) = switch (status) {
      ExecutionNodeStatus.ready || ExecutionNodeStatus.online => (
        tokens.running,
        tokens.tonal,
        tokens.onTonal,
      ),
      ExecutionNodeStatus.connecting || ExecutionNodeStatus.switching => (
        tokens.wait,
        tokens.sunk,
        tokens.waitText,
      ),
      ExecutionNodeStatus.authFailed ||
      ExecutionNodeStatus.missingDevice ||
      ExecutionNodeStatus.grantExpired => (
        tokens.error,
        tokens.sunk,
        tokens.errorText,
      ),
      ExecutionNodeStatus.offline || ExecutionNodeStatus.unavailable => (
        tokens.mute,
        tokens.sunk,
        tokens.mute,
      ),
    };
    return ExecutionNodeStatusBadge(
      key: key,
      label: label,
      dotColor: dot,
      backgroundColor: bg,
      textColor: text,
    );
  }

  /// Builds a badge for a [PairedDevice]'s live [DeviceReachability].
  factory ExecutionNodeStatusBadge.forReachability(
    BuildContext context, {
    Key? key,
    required DeviceReachability reachability,
  }) {
    final status = switch (reachability) {
      DeviceReachability.online => ExecutionNodeStatus.online,
      DeviceReachability.connecting => ExecutionNodeStatus.connecting,
      DeviceReachability.authFailed => ExecutionNodeStatus.authFailed,
      DeviceReachability.offline ||
      DeviceReachability.disconnected ||
      DeviceReachability.unknown => ExecutionNodeStatus.offline,
    };
    final label = switch (reachability) {
      DeviceReachability.online => '在线',
      DeviceReachability.connecting => '连接中',
      DeviceReachability.authFailed => '配对失效',
      DeviceReachability.offline => '不在线',
      DeviceReachability.disconnected => '中继断开',
      DeviceReachability.unknown => '未连接',
    };
    return ExecutionNodeStatusBadge.forNodeStatus(
      context,
      key: key,
      status: status,
      labelOverride: label,
    );
  }

  final String label;
  final Color dotColor;
  final Color backgroundColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textColor,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}
