import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_status.dart';
import '../i18n/studio_localizations.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';

/// 电脑右栏：在跑的会话、在哪跑的主机。
///
/// 1280+ 常驻 292 宽；1100–1280 收成顶部右上角一个按钮，点开是浮层。
/// 右栏底色与桌面同色（bgDesktop）；每个区块是独立的圆角卡片（.right
/// section，圆角只有 8 一个数），卡间留白，不叠玻璃、不画硬分隔线。
///
/// 数据只来自 [HarnessHub]：「在跑」列全部在线会话（工作中/待处理在前，
/// 空闲在后，已结束的灰掉），「在哪跑」列这些会话所在的主机。没有数据的
/// 段直接不显示，不写假数据；两段都没有数据时只留一张空进度卡。「线上」
/// 这期没做，不渲染。
class SideStack extends StatelessWidget {
  const SideStack({
    super.key,
    required this.visible,
    required this.onToggle,
    this.hub,
    this.onOpenSession,
  });

  final bool visible;
  final VoidCallback onToggle;

  /// 会话数据来源。null 时没有真实数据，两段都不显示。
  final HarnessHub? hub;

  /// 点一行会话：回到该会话。null 时行只展示不可点。
  final ValueChanged<HarnessSessionInfo>? onOpenSession;

  /// 一个会话在右栏排第几。工作中最前，待处理其次，空闲再后，
  /// 已完成与未知更后，已结束垫底。
  static int statusSortRank(HarnessSessionStatus status) => switch (status) {
    HarnessSessionStatus.working => 0,
    HarnessSessionStatus.blocked => 1,
    HarnessSessionStatus.idle => 2,
    HarnessSessionStatus.done => 3,
    HarnessSessionStatus.unknown => 4,
    HarnessSessionStatus.exited => 5,
  };

  /// 「活跃」会话：工作中或待处理。活跃数与总数一起显示（`活跃/总数`）。
  static bool isActiveStatus(HarnessSessionStatus status) =>
      status == HarnessSessionStatus.working ||
      status == HarnessSessionStatus.blocked;

  /// 右栏要展示的会话：全部在线会话按状态排序，空闲会话不再被丢弃。
  static List<HarnessSessionInfo> visibleSessions(
    Iterable<HarnessSessionInfo> sessions,
  ) => [...sessions]
    ..sort(
      (a, b) => statusSortRank(a.status).compareTo(statusSortRank(b.status)),
    );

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
    final tokens = Theme.of(context).extension<QfliTokens>();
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
            icon: const SymbolIcon(MaterialSymbols.viewSidebar),
          ),
        ),
      );
    }
    final hub = this.hub;
    return Container(
      key: stackKey,
      width: width,
      color: tokens?.bgDesktop ?? scheme.surface,
      child: hub == null
          ? _emptyBody(context, l)
          : ListenableBuilder(
              listenable: hub,
              builder: (context, _) => LayoutBuilder(
                builder: (context, constraints) =>
                    _body(context, l, hub, constraints),
              ),
            ),
    );
  }

  Widget _collapseButton(StudioLocalizations l, BuildContext context) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    return SizedBox(
      width: 24,
      height: 24,
      child: IconButton(
        tooltip: l.isEnglish ? 'Hide side panel' : '收起右栏',
        onPressed: onToggle,
        padding: EdgeInsets.zero,
        iconSize: 18,
        color: tokens?.mute ?? Theme.of(context).colorScheme.onSurfaceVariant,
        icon: const SymbolIcon(MaterialSymbols.chevronRight),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    StudioLocalizations l,
    HarnessHub hub,
    BoxConstraints constraints,
  ) {
    // 在跑：全部在线会话，工作中/待处理在前、空闲在后（见 visibleSessions）。
    final sessions = visibleSessions(hub.allSessions);
    final active = sessions.where((s) => isActiveStatus(s.status)).length;
    // 在哪跑：这些会话所在的主机，按 hub 的主机顺序去重。
    final hosts = <HarnessHost>[
      for (final host in hub.hosts)
        if (sessions.any((session) => session.hostId == host.id)) host,
    ];
    if (sessions.isEmpty && hosts.isEmpty) return _emptyBody(context, l);

    final theme = Theme.of(context);
    final mute =
        theme.extension<QfliTokens>()?.mute ??
        theme.colorScheme.onSurfaceVariant;

    // 卡片区域按剩余高度弹性分配（在跑 3 : 在哪跑 2），内容超出时在
    // 区域内滚动；不写死像素高度，也不让单个列表把整栏撑满。
    // 父级高度无界时（可滚动/不限高宿主）退回自然高度：Expanded/Flexible
    // 在无界约束下会在 performLayout 抛断言，卡内 ListView 也不滚。
    final bounded = constraints.hasBoundedHeight;
    final twoCards = sessions.isNotEmpty && hosts.isNotEmpty;
    // 只有「有界 + 双卡」走 Expanded 分配；单卡会放进滚动容器，
    // 高度又变成无界，所以列表和卡都按自然高度排。
    final flexed = bounded && twoCards;
    final runningList = ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: !flexed,
      physics: flexed ? null : const NeverScrollableScrollPhysics(),
      children: [
        if (sessions.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              l.isEnglish
                  ? '$active of ${sessions.length} active'
                  : '活跃 $active / ${sessions.length}',
              style: theme.textTheme.labelSmall?.copyWith(color: mute),
            ),
          ),
        for (var i = 0; i < sessions.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _RunningRow(
            session: sessions[i],
            hub: hub,
            onOpen: onOpenSession == null
                ? null
                : () => onOpenSession!(sessions[i]),
          ),
        ],
      ],
    );
    final hostsList = ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: !flexed,
      physics: flexed ? null : const NeverScrollableScrollPhysics(),
      children: [
        for (var i = 0; i < hosts.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _HostRow(host: hosts[i], hub: hub),
        ],
      ],
    );
    final runningCard = _Card(
      title: l.isEnglish ? 'Running' : '在跑',
      trailing: _collapseButton(l, context),
      expand: flexed,
      child: runningList,
    );
    final hostsCard = _Card(
      title: l.isEnglish ? 'Where it runs' : '在哪跑',
      trailing: sessions.isEmpty ? _collapseButton(l, context) : null,
      expand: flexed,
      child: hostsList,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 12, 12),
      child: !bounded
          // 无界高度：两张卡按自然高度竖排，不再按比例分配。
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sessions.isNotEmpty) runningCard,
                if (twoCards) const SizedBox(height: 12),
                if (hosts.isNotEmpty) hostsCard,
              ],
            )
          : twoCards
          ? Column(
              children: [
                Expanded(flex: 3, child: runningCard),
                const SizedBox(height: 12),
                Expanded(flex: 2, child: hostsCard),
              ],
            )
          : Align(
              alignment: Alignment.topCenter,
              heightFactor: 1,
              child: SingleChildScrollView(
                child: sessions.isNotEmpty ? runningCard : hostsCard,
              ),
            ),
    );
  }

  Widget _emptyBody(BuildContext context, StudioLocalizations l) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    return ListView(
      padding: const EdgeInsets.fromLTRB(6, 2, 12, 12),
      children: [
        _Card(
          title: l.isEnglish ? 'Progress' : '进度',
          titleKey: const ValueKey('side-stack-title'),
          trailing: _collapseButton(l, context),
          // ListView 高度无界，卡按内容收缩。
          expand: false,
          child: Text(
            l.isEnglish ? 'No active task' : '没有正在做的事',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color:
                  tokens?.mute ??
                  Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// 在跑状态呼吸圆点（1.6s，跟随减弱动态效果自动停闪）。
class _RunningDot extends StatefulWidget {
  const _RunningDot({required this.color, required this.borderColor});

  final Color? color;
  final Color borderColor;

  @override
  State<_RunningDot> createState() => _RunningDotState();
}

class _RunningDotState extends State<_RunningDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shouldPulse = QfliMotion.pulses(context) && widget.color != null;
    if (shouldPulse) {
      _controller ??= AnimationController(
        vsync: this,
        duration: QfliMotion.pulse,
      )..repeat();
    } else {
      _controller?.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    Widget dot(double opacity) => Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: widget.color?.withValues(alpha: opacity),
        shape: BoxShape.circle,
        border: widget.color == null
            ? Border.all(color: widget.borderColor)
            : null,
      ),
    );
    if (controller == null) return dot(1);
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final alpha = 0.625 + 0.375 * math.cos(controller.value * math.pi * 2);
        return dot(alpha);
      },
    );
  }
}

/// 「在跑」里的一行：状态点、会话标题、所在主机名。已结束的会话灰掉；
/// [onOpen] 不为 null 时整行可点，回到该会话。
class _RunningRow extends StatelessWidget {
  const _RunningRow({required this.session, required this.hub, this.onOpen});

  final HarnessSessionInfo session;
  final HarnessHub hub;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final host = hub.hostById(session.hostId);
    final dot = harnessStatusDotColor(session.status);
    final exited = session.status == HarnessSessionStatus.exited;
    final row = Row(
      children: [
        _RunningDot(
          color: dot,
          borderColor: harnessStatusDotBorderColor(scheme, session.status),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                session.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: exited
                      ? (tokens?.mute ?? scheme.onSurfaceVariant)
                      : tokens?.ink,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (host != null)
                Text(
                  host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: tokens?.mute ?? scheme.onSurfaceVariant,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    final open = onOpen;
    if (open == null) return row;
    return InkWell(
      borderRadius: QfliTokens.radiusAll,
      onTap: open,
      child: Padding(padding: const EdgeInsets.all(2), child: row),
    );
  }
}

/// 「在哪跑」里的一行：设备图标、主机名，第二行在线时是 agent 数、
/// 不在线时写「不在线」。离线整行变灰（照参考图）。
class _HostRow extends StatelessWidget {
  const _HostRow({required this.host, required this.hub});

  final HarnessHost host;
  final HarnessHub hub;

  String get _icon => switch (host.kind) {
    HarnessHostKind.local => MaterialSymbols.computer,
    HarnessHostKind.remote => MaterialSymbols.dns,
    HarnessHostKind.studio => MaterialSymbols.cloudDone,
  };

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final l = StudioLocalizations.of(context);
    final state = hub.stateOf(host.id);
    final online = state == HarnessHostState.online;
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
          SymbolIcon(
            _icon,
            size: 19,
            color: tokens?.mute ?? scheme.onSurfaceVariant,
          ),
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
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: tokens?.ink,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (subtitle.isNotEmpty)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: tokens?.mute ?? scheme.onSurfaceVariant,
                      fontSize: 12.5,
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
  const _Card({
    required this.title,
    required this.child,
    this.titleKey,
    this.trailing,
    this.expand = true,
  });

  final String title;

  /// 卡片区的主体。通常是 [ListView]：在 [Expanded] 分配的高度内，内容
  /// 超出时在区域内滚动；在自然高度分支里随内容收缩。
  final Widget child;
  final Key? titleKey;
  final Widget? trailing;

  /// 是否让卡内主体用 [Flexible] 占满父级分配的高度。父级高度无界时
  /// （可滚动/不限高宿主）必须传 false，退回自然高度，否则 [Flexible] /
  /// [Expanded] 会在 performLayout 抛断言。
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    return Container(
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
      // 高度交给父级（Expanded 分配或自然高度），这里只负责裁掉溢出。
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // 右栏每个区块是独立的圆角卡片（.right section，圆角只有 8 一个数），
        // 卡间留白，保持不透明（t15），靠底色深浅分层次，不加描边和阴影。
        color: tokens?.card ?? scheme.surfaceContainerLow,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        // 无界高度宿主下不能 Expanded，退回自然高度，避免 performLayout 炸。
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  key: titleKey,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // .ph5：14px 加粗，右上角计数灰字（trailing）。
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: tokens?.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 10),
          if (expand) Flexible(child: child) else child,
        ],
      ),
    );
  }
}

/// 右栏浮层的触发按钮：显示在跑的会话数，可放到顶部标题栏或浮层右上角。
class SideStackOverlayButton extends StatelessWidget {
  const SideStackOverlayButton({
    super.key,
    required this.hub,
    required this.onPressed,
    this.active = false,
  });

  final HarnessHub? hub;
  final VoidCallback onPressed;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final l = StudioLocalizations.of(context);
    final hub = this.hub;
    if (hub == null) return _buildButton(context, l, running: 0);
    return ListenableBuilder(
      listenable: hub,
      builder: (context, _) => _buildButton(
        context,
        l,
        running: hub.allSessions
            .where((session) => SideStack.isActiveStatus(session.status))
            .length,
      ),
    );
  }

  Widget _buildButton(
    BuildContext context,
    StudioLocalizations l, {
    required int running,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    return Tooltip(
      message: l.isEnglish ? 'Side panel' : '右栏',
      child: AnimatedContainer(
        duration: QfliMotion.duration(context, QfliMotion.tap),
        decoration: BoxDecoration(
          color: active
              ? (tokens?.tonal ?? scheme.secondaryContainer)
              : (tokens?.panel ?? scheme.surfaceContainer),
          borderRadius: QfliTokens.radiusAll,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: SideStackOverlay.buttonKey,
            borderRadius: QfliTokens.radiusAll,
            onTap: onPressed,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SymbolIcon(
                    MaterialSymbols.viewSidebar,
                    size: 17,
                    color: active
                        ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
                        : (tokens?.ink ?? scheme.onSurface),
                  ),
                  if (running > 0) ...[
                    const SizedBox(width: 4),
                    Text(
                      '$running',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: active
                            ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
                            : (tokens?.ink ?? scheme.onSurface),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1100–1280 宽度下的右栏：收成右上角一个按钮，点开是浮层。
class SideStackOverlay extends StatefulWidget {
  const SideStackOverlay({super.key, required this.hub, this.onOpenSession});

  /// 会话数据来源。null 时按钮只显示图标，浮层只留一张空进度卡。
  final HarnessHub? hub;

  /// 点浮层里一行会话：回到该会话并收起浮层。null 时行只展示不可点。
  final ValueChanged<HarnessSessionInfo>? onOpenSession;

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
    return Stack(
      children: [
        Positioned(
          top: 4,
          right: 8,
          child: SideStackOverlayButton(
            hub: widget.hub,
            active: _open,
            onPressed: _toggle,
          ),
        ),
        if (_open) ...[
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
            child: SideStack(
              visible: true,
              onToggle: _close,
              hub: widget.hub,
              onOpenSession: widget.onOpenSession == null
                  ? null
                  : (session) {
                      _close();
                      widget.onOpenSession!(session);
                    },
            ),
          ),
        ],
      ],
    );
  }
}
