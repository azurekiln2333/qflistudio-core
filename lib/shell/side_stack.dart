import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_status.dart';
import '../i18n/studio_localizations.dart';
import '../theme/qfli_tokens.dart';

/// 电脑右栏：在跑的会话、在哪跑的主机。
///
/// 1280+ 常驻 292 宽；1100–1280 收成右上角一个按钮，点开是浮层。
/// 右栏内容本身用纯色，不叠玻璃。
///
/// 数据只来自 [HarnessHub]：「在跑」列正在工作的会话，「在哪跑」列这些
/// 会话所在的主机。没有数据的段直接不显示，不写假数据；两段都没有数据
/// 时只留一张空进度卡。「线上」这期没做，不渲染。
class SideStack extends StatelessWidget {
  const SideStack({
    super.key,
    required this.visible,
    required this.onToggle,
    this.hub,
  });

  final bool visible;
  final VoidCallback onToggle;

  /// 会话数据来源。null 时没有真实数据，两段都不显示。
  final HarnessHub? hub;

  /// 右栏常驻宽度。数值由 design.md 定死（292）；断点集中管理后由接线方
  /// 从 Breakpoints 传入同名值覆盖。
  static const double width = 292;

  static const ValueKey<String> stackKey = ValueKey<String>('side-stack');
  static const ValueKey<String> toggleKey = ValueKey<String>(
    'side-stack-toggle',
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    if (!visible) {
      return Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: IconButton(
            key: toggleKey,
            tooltip: l.isEnglish ? 'Show side panel' : '显示右栏',
            onPressed: onToggle,
            icon: const Icon(Icons.view_sidebar_outlined),
          ),
        ),
      );
    }
    final hub = this.hub;
    return Container(
      key: stackKey,
      width: width,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(left: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 40,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      key: const ValueKey('side-stack-title'),
                      l.isEnglish ? 'Progress' : '进度',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: l.isEnglish ? 'Hide side panel' : '收起右栏',
                  onPressed: onToggle,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: hub == null
                ? _emptyBody(context, l)
                : ListenableBuilder(
                    listenable: hub,
                    builder: (context, _) => _body(context, l, hub),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, StudioLocalizations l, HarnessHub hub) {
    // 在跑的会话：正在工作的，按主机给的顺序排。
    final running = <HarnessSessionInfo>[
      for (final session in hub.allSessions)
        if (session.status == HarnessSessionStatus.working) session,
    ];
    // 在哪跑：这些会话所在的主机，按 hub 的主机顺序去重。
    final hosts = <HarnessHost>[
      for (final host in hub.hosts)
        if (running.any((session) => session.hostId == host.id)) host,
    ];
    if (running.isEmpty && hosts.isEmpty) return _emptyBody(context, l);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (running.isNotEmpty) ...[
          _Card(
            title: l.isEnglish ? 'Running' : '在跑',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < running.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _RunningRow(session: running[i], hub: hub),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (hosts.isNotEmpty) ...[
          _Card(
            title: l.isEnglish ? 'Where it runs' : '在哪跑',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < hosts.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _HostRow(host: hosts[i], hub: hub),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _emptyBody(BuildContext context, StudioLocalizations l) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        _Card(
          title: l.isEnglish ? 'Progress' : '进度',
          child: Text(
            l.isEnglish ? 'No active task' : '没有正在做的事',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// 「在跑」里的一行：状态点、会话标题、所在主机名。
class _RunningRow extends StatelessWidget {
  const _RunningRow({required this.session, required this.hub});

  final HarnessSessionInfo session;
  final HarnessHub hub;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final host = hub.hostById(session.hostId);
    final dot = harnessStatusDotColor(session.status);
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: dot,
            shape: BoxShape.circle,
            border: dot == null
                ? Border.all(
                    color: harnessStatusDotBorderColor(scheme, session.status),
                  )
                : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                session.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (host != null)
                Text(
                  host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 「在哪跑」里的一行：设备图标、主机名，第二行在线时是 agent 数、
/// 不在线时写「不在线」。离线整行变灰（照参考图）。
class _HostRow extends StatelessWidget {
  const _HostRow({required this.host, required this.hub});

  final HarnessHost host;
  final HarnessHub hub;

  IconData get _icon => switch (host.kind) {
    HarnessHostKind.local => Icons.computer,
    HarnessHostKind.remote => Icons.dns,
    HarnessHostKind.studio => Icons.cloud_done,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    final state = hub.stateOf(host.id);
    final online = state == HarnessHostState.online;
    // 在线时第二行是在这台主机上干活的 agent 数（真实数据）；
    // 不在线时写状态。
    final String subtitle;
    if (online) {
      final agents = hub.allSessions
          .where(
            (session) =>
                session.hostId == host.id &&
                session.status == HarnessSessionStatus.working,
          )
          .length;
      subtitle = l.isEnglish
          ? '$agents agent${agents == 1 ? '' : 's'}'
          : '$agents 个 agent';
    } else {
      subtitle = switch (state) {
        HarnessHostState.connecting => l.isEnglish ? 'Connecting' : '正在连',
        HarnessHostState.offline => l.isEnglish ? 'Offline' : '不在线',
        HarnessHostState.unsupported => l.isEnglish ? 'Unavailable' : '不可用',
        HarnessHostState.online => '',
      };
    }
    return Opacity(
      opacity: online ? 1 : 0.55,
      child: Row(
        children: [
          Icon(_icon, size: 19, color: scheme.onSurfaceVariant),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// 1100–1280 宽度下的右栏：收成右上角一个按钮，点开是浮层。
///
/// 按钮显示在跑的会话数（真实数据，来自 [HarnessHub]；没有在跑的会话就只
/// 显示图标）。点开浮层就是 [SideStack] 的完整内容，宽 292，从右上角浮出。
/// 接线方把它放在右上角的槽位（Positioned 顶层），窗口 >=1280 时换回常驻
/// 的 [SideStack]。
class SideStackOverlay extends StatefulWidget {
  const SideStackOverlay({super.key, required this.hub});

  /// 会话数据来源。null 时按钮只显示图标，浮层只留一张空进度卡。
  final HarnessHub? hub;

  static const ValueKey<String> buttonKey = ValueKey<String>(
    'side-stack-overlay-button',
  );
  static const ValueKey<String> panelKey = ValueKey<String>(
    'side-stack-overlay-panel',
  );

  @override
  State<SideStackOverlay> createState() => _SideStackOverlayState();
}

class _SideStackOverlayState extends State<SideStackOverlay> {
  bool _open = false;

  void _toggle() => setState(() => _open = !_open);
  void _close() {
    if (_open) setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    final hub = widget.hub;
    return Stack(
      children: [
        // 按钮固定在右上角。
        Positioned(
          top: 4,
          right: 8,
          child: hub == null
              ? _button(l, running: 0)
              : ListenableBuilder(
                  listenable: hub,
                  builder: (context, _) => _button(
                    l,
                    running: hub.allSessions
                        .where(
                          (session) =>
                              session.status == HarnessSessionStatus.working,
                        )
                        .length,
                  ),
                ),
        ),
        if (_open) ...[
          // 点外面收起。
          Positioned.fill(
            child: GestureDetector(
              onTap: _close,
              child: ColoredBox(color: scheme.scrim.withValues(alpha: 0.12)),
            ),
          ),
          Positioned(
            key: SideStackOverlay.panelKey,
            top: 40,
            right: 0,
            bottom: 0,
            width: SideStack.width,
            child: SideStack(visible: true, onToggle: _close, hub: widget.hub),
          ),
        ],
      ],
    );
  }

  Widget _button(StudioLocalizations l, {required int running}) {
    return Tooltip(
      message: l.isEnglish ? 'Side panel' : '右栏',
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: QfliTokens.radiusAll,
        child: InkWell(
          key: SideStackOverlay.buttonKey,
          borderRadius: QfliTokens.radiusAll,
          onTap: _toggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.view_sidebar_outlined, size: 18),
                if (running > 0) ...[
                  const SizedBox(width: 4),
                  Text(
                    '$running',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
