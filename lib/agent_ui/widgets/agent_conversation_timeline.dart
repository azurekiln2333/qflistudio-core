import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/agent_conversation_event.dart';
import 'agent_conversation_event_tile.dart';

/// A lazy, oldest-to-newest transcript with session-scoped disclosure state.
///
/// Older pages grow above a stable center sliver, so variable-height prepends
/// do not require measuring or laying out the hidden page to repair an offset.
class AgentConversationTimeline extends StatefulWidget {
  const AgentConversationTimeline({
    super.key,
    required this.events,
    required this.sessionKey,
    this.hasEarlier = false,
    this.loadingEarlier = false,
    this.onLoadEarlier,
    this.onOpenFile,
    this.liveTextOf,
    this.padding = const EdgeInsets.all(12),
    this.trailingBuilder,
  });

  final List<AgentConversationEvent> events;
  final String sessionKey;
  final bool hasEarlier;
  final bool loadingEarlier;
  final VoidCallback? onLoadEarlier;
  final ValueChanged<String>? onOpenFile;
  final ValueListenable<String>? Function(String)? liveTextOf;
  final EdgeInsets padding;

  /// Visible, lightweight actions only. The tile invokes this for built rows,
  /// even when their recorded detail is collapsed. Return null otherwise.
  final Widget? Function(BuildContext, AgentConversationEvent)? trailingBuilder;

  @override
  State<AgentConversationTimeline> createState() =>
      _AgentConversationTimelineState();
}

class _AgentConversationTimelineState extends State<AgentConversationTimeline> {
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);
  GlobalKey _centerKey = GlobalKey();
  PageStorageBucket _expansion = PageStorageBucket();
  Map<String, int> _indices = <String, int>{};
  final Map<String, BuildContext> _mountedRows = <String, BuildContext>{};
  String? _centerId;
  int _centerIndex = 0;
  int _generation = 0;
  bool _followBottom = true;
  bool _bottomScheduled = false;
  bool _programmaticScroll = false;
  double _lastPixels = 0;

  static const double _followSlack = 32;

  @override
  void initState() {
    super.initState();
    _indexEvents();
    _scroll.addListener(_onScroll);
    _scheduleBottomFollow();
  }

  @override
  void didUpdateWidget(covariant AgentConversationTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sessionKey != widget.sessionKey) {
      _generation++;
      _centerId = null;
      _mountedRows.clear();
      _centerKey = GlobalKey();
      _expansion = PageStorageBucket();
      _followBottom = true;
      _bottomScheduled = false;
      _lastPixels = 0;
    }
    _indexEvents();
    if (_followBottom) _scheduleBottomFollow();
  }

  void _indexEvents() {
    _indices = <String, int>{
      for (var index = 0; index < widget.events.length; index++)
        widget.events[index].id: index,
    };
    final previousCenter = _indices[_centerId];
    if (previousCenter != null) {
      _centerIndex = previousCenter;
      return;
    }
    // A bounded projection may evict its unseen prefix. Rebase around a
    // retained visible row, not an estimated total-height difference.
    final anchor = _centerId != null && !_followBottom
        ? _visibleAnchor()
        : null;
    if (anchor != null) {
      _centerId = anchor.id;
      _centerIndex = _indices[anchor.id]!;
      _restoreAnchor(anchor.top);
      return;
    }
    _centerIndex = 0;
    _centerId = widget.events.isEmpty ? null : widget.events.first.id;
  }

  void _mountRow(String id, BuildContext rowContext) {
    _mountedRows[id] = rowContext;
  }

  void _unmountRow(String id, BuildContext rowContext) {
    if (identical(_mountedRows[id], rowContext)) _mountedRows.remove(id);
  }

  ({String id, double top})? _visibleAnchor() {
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return null;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewport.size.height;
    ({String id, double top})? anchor;
    for (final row in _mountedRows.entries) {
      if (!_indices.containsKey(row.key)) continue;
      final box = row.value.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top >= viewportBottom || top + box.size.height <= viewportTop) {
        continue;
      }
      final relativeTop = top - viewportTop;
      if (anchor == null || relativeTop < anchor.top) {
        anchor = (id: row.key, top: relativeTop);
      }
    }
    return anchor;
  }

  void _restoreAnchor(double top) {
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation || !_scroll.hasClients) return;
      if (_followBottom) return;
      final position = _scroll.position;
      final target = (-top).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      _programmaticScroll = true;
      try {
        _scroll.jumpTo(target.toDouble());
        _lastPixels = _scroll.position.pixels;
      } finally {
        _programmaticScroll = false;
      }
    });
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final movingUp = position.pixels < _lastPixels;
    _lastPixels = position.pixels;
    if (_programmaticScroll) return;
    _followBottom = position.maxScrollExtent - position.pixels <= _followSlack;
    if (movingUp && position.pixels <= position.minScrollExtent + 32) {
      _loadEarlier();
    }
  }

  void _loadEarlier() {
    if (!widget.hasEarlier || widget.loadingEarlier) return;
    widget.onLoadEarlier?.call();
  }

  // A live ValueListenable changes only its row, not the timeline widget. Size
  // and viewport-metrics notifications keep that row following when appropriate.
  bool _onRowSizeChanged(SizeChangedLayoutNotification notification) {
    if (_followBottom) _scheduleBottomFollow();
    return false;
  }

  bool _onMetricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth == 0 && _followBottom) _scheduleBottomFollow();
    return false;
  }

  void _scheduleBottomFollow({int pass = 0}) {
    if (_bottomScheduled || !_followBottom) return;
    _bottomScheduled = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      _bottomScheduled = false;
      if (!_followBottom || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = position.maxScrollExtent;
      if ((position.pixels - target).abs() <= 0.5) return;
      _programmaticScroll = true;
      try {
        _scroll.jumpTo(target);
        _lastPixels = _scroll.position.pixels;
      } finally {
        _programmaticScroll = false;
      }
      // Lazy extents converge after reaching the tail. Bound correction work;
      // there are no periodic timers or per-event animation controllers.
      if (pass < 8) _scheduleBottomFollow(pass: pass + 1);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Widget _buildRow(BuildContext context, AgentConversationEvent event) {
    return _AgentTimelineRow(
      key: _AgentEventKey(widget.sessionKey, event.id),
      eventId: event.id,
      onMount: _mountRow,
      onUnmount: _unmountRow,
      child: AgentConversationEventTile(
        key: ValueKey((widget.sessionKey, event.id)),
        event: event,
        onOpenFile: widget.onOpenFile,
        liveText: widget.liveTextOf?.call(event.id),
        trailingBuilder: widget.trailingBuilder,
      ),
    );
  }

  int? _earlierIndexOf(Key key) {
    if (key == const ValueKey('agent-conversation-load-earlier')) {
      return _centerIndex;
    }
    if (key is! _AgentEventKey) return null;
    final index = _indices[key.eventId];
    if (index == null || index >= _centerIndex) return null;
    return _centerIndex - 1 - index;
  }

  int? _recentIndexOf(Key key) {
    if (key is! _AgentEventKey) return null;
    final index = _indices[key.eventId];
    if (index == null || index < _centerIndex) return null;
    return index - _centerIndex;
  }

  Widget _buildEarlierButton(BuildContext context) {
    return SizedBox(
      key: const ValueKey('agent-conversation-load-earlier'),
      height: 52,
      child: Center(
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: widget.loadingEarlier ? null : widget.onLoadEarlier,
          // Static progress avoids a permanent ticker in a history header.
          icon: Icon(widget.loadingEarlier ? Icons.hourglass_top : Icons.history),
          label: Text(
            widget.loadingEarlier ? '正在载入更早的消息…' : '载入更早的消息',
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final events = widget.events;
    final showEarlier = widget.hasEarlier || widget.loadingEarlier;
    return PageStorage(
      bucket: _expansion,
      child: NotificationListener<SizeChangedLayoutNotification>(
        onNotification: _onRowSizeChanged,
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: _onMetricsChanged,
          child: CustomScrollView(
            key: ValueKey(('agent-conversation', widget.sessionKey)),
            controller: _scroll,
            center: _centerKey,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  widget.padding.left,
                  widget.padding.top,
                  widget.padding.right,
                  0,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => index < _centerIndex
                        ? _buildRow(context, events[_centerIndex - 1 - index])
                        : _buildEarlierButton(context),
                    childCount: _centerIndex + (showEarlier ? 1 : 0),
                    findChildIndexCallback: _earlierIndexOf,
                  ),
                ),
              ),
              SliverPadding(
                key: _centerKey,
                padding: EdgeInsets.fromLTRB(
                  widget.padding.left,
                  0,
                  widget.padding.right,
                  widget.padding.bottom,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        _buildRow(context, events[_centerIndex + index]),
                    childCount: events.length - _centerIndex,
                    findChildIndexCallback: _recentIndexOf,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }
}

class _AgentEventKey extends ValueKey<(String, String)> {
  const _AgentEventKey(String sessionKey, String eventId)
      : super((sessionKey, eventId));

  String get eventId => value.$2;
}

// Register only mounted lazy rows. No event-wide measurement or GlobalKey map
// is retained, and registration never rebuilds the timeline.
class _AgentTimelineRow extends StatefulWidget {
  const _AgentTimelineRow({
    super.key,
    required this.eventId,
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final String eventId;
  final void Function(String, BuildContext) onMount;
  final void Function(String, BuildContext) onUnmount;
  final Widget child;

  @override
  State<_AgentTimelineRow> createState() => _AgentTimelineRowState();
}

class _AgentTimelineRowState extends State<_AgentTimelineRow> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.eventId, context);
  }

  @override
  Widget build(BuildContext context) =>
      SizeChangedLayoutNotifier(child: widget.child);

  @override
  void dispose() {
    widget.onUnmount(widget.eventId, context);
    super.dispose();
  }
}
