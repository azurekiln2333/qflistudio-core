import 'dart:math' as math;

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

  /// Visible, lightweight actions only. Invoked for mounted rows, outside
  /// both group and event detail. Return null when no actions are available.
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
  final Map<String, BuildContext> _mountedTiles = <String, BuildContext>{};
  final Map<String, bool> _eventChoices = <String, bool>{};
  final Map<_GroupIdentity, _GroupChoice> _groupChoices =
      <_GroupIdentity, _GroupChoice>{};
  int _choiceRevision = 0;
  int _anchorRevision = 0;
  List<_TimelineEntry> _earlierEntries = <_TimelineEntry>[];
  List<_TimelineEntry> _recentEntries = <_TimelineEntry>[];
  Map<Key, int> _earlierChildIndices = <Key, int>{};
  Map<Key, int> _recentChildIndices = <Key, int>{};
  String? _centerId;
  int _centerIndex = 0;
  int _generation = 0;
  bool _followBottom = true;
  bool _bottomScheduled = false;
  bool _programmaticScroll = false;
  double _lastPixels = 0;

  static const double _followSlack = 32;
  static const double _transcriptMaxWidth = 760;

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
    final sameSession = oldWidget.sessionKey == widget.sessionKey;
    final anchor = sameSession && !_followBottom ? _visibleAnchor() : null;
    if (!sameSession) {
      _generation++;
      _centerId = null;
      _mountedRows.clear();
      _mountedTiles.clear();
      _eventChoices.clear();
      _groupChoices.clear();
      _choiceRevision = 0;
      _centerKey = GlobalKey();
      _expansion = PageStorageBucket();
      _followBottom = true;
      _bottomScheduled = false;
      _lastPixels = 0;
    }
    _indexEvents(anchor: anchor);
    if (_followBottom) _scheduleBottomFollow();
  }

  void _indexEvents({({String id, double top})? anchor}) {
    _indices = <String, int>{
      for (var index = 0; index < widget.events.length; index++)
        widget.events[index].id: index,
    };
    final previousCenter = _indices[_centerId];
    final rebased = previousCenter == null && anchor != null;
    if (previousCenter != null) {
      _centerIndex = previousCenter;
    } else if (anchor != null && _indices.containsKey(anchor.id)) {
      // A bounded projection may evict its unseen prefix. Rebase around a
      // retained visible event, including an event inside an expanded group.
      _centerId = anchor.id;
      _centerIndex = _indices[anchor.id]!;
    } else {
      _centerIndex = 0;
      _centerId = widget.events.isEmpty ? null : widget.events.first.id;
    }
    _alignCenterToGroupStart();
    _partitionEntries();
    if (anchor != null && _indices.containsKey(anchor.id)) {
      _restoreAnchor(anchor, rebased: rebased);
    }
  }

  void _alignCenterToGroupStart() {
    while (_centerIndex > 0 && _centerIndex < widget.events.length) {
      final previous = _processIdentity(widget.events[_centerIndex - 1]);
      final current = _processIdentity(widget.events[_centerIndex]);
      if (previous == null || previous != current) return;
      _centerIndex--;
      _centerId = widget.events[_centerIndex].id;
    }
  }

  void _partitionEntries() {
    _earlierEntries = _groupEntries(0, _centerIndex);
    _recentEntries = _groupEntries(_centerIndex, widget.events.length);
    _earlierChildIndices = <Key, int>{
      for (var index = 0; index < _earlierEntries.length; index++)
        _earlierEntries[index].key(widget.sessionKey):
            _earlierEntries.length - index - 1,
      if (widget.hasEarlier || widget.loadingEarlier)
        const ValueKey<String>('agent-conversation-load-earlier'):
            _earlierEntries.length,
    };
    _recentChildIndices = <Key, int>{
      for (var index = 0; index < _recentEntries.length; index++)
        _recentEntries[index].key(widget.sessionKey): index,
    };
  }

  List<_TimelineEntry> _groupEntries(int start, int end) {
    final entries = <_TimelineEntry>[];
    var index = start;
    while (index < end) {
      final event = widget.events[index];
      final identity = _processIdentity(event);
      if (identity == null) {
        entries.add(_TimelineEntry(index, index + 1, event.id));
        index++;
        continue;
      }

      var next = index + 1;
      while (next < end && _processIdentity(widget.events[next]) == identity) {
        next++;
      }
      // Single process steps retain the ordinary event tile. A group requires
      // adjacent events with the same evidenced turn and parent identity.
      if (next - index >= 2) {
        final groupIdentity = (identity.$1, identity.$2, event.id);
        final choice = _groupChoice(groupIdentity, index, next);
        if (choice != null) {
          // Copy an explicit choice to newly joined members so a prepend or
          // bounded-page eviction cannot replace it with an automatic default.
          _rememberGroupChoice(groupIdentity, index, next, choice);
        }
        entries.add(
          _TimelineEntry(index, next, event.id, identity: groupIdentity),
        );
      } else {
        entries.add(_TimelineEntry(index, index + 1, event.id));
      }
      index = next;
    }
    return entries;
  }

  _ProcessIdentity? _processIdentity(AgentConversationEvent event) {
    final turnId = event.turnId;
    final parentId = event.parentId;
    final groupableKind = switch (event.kind) {
      AgentEventKind.reasoning ||
      AgentEventKind.plan ||
      AgentEventKind.toolCall ||
      AgentEventKind.toolResult => true,
      _ => false,
    };
    if (!groupableKind ||
        event.files.isNotEmpty ||
        event.status == AgentEventStatus.error ||
        event.status == AgentEventStatus.cancelled ||
        event.status == AgentEventStatus.queued ||
        turnId == null ||
        turnId.trim().isEmpty) {
      return null;
    }
    // A known turn with no parent is an evidenced top-level process. A tool
    // result may join only when its actual parent matches, never by call ID.
    final normalizedParent = parentId == null || parentId.trim().isEmpty
        ? null
        : parentId;
    return (turnId, normalizedParent);
  }

  _GroupChoice? _groupChoice(_GroupIdentity identity, int start, int end) {
    _GroupChoice? latest;
    for (var index = start; index < end; index++) {
      final choice =
          _groupChoices[(identity.$1, identity.$2, widget.events[index].id)];
      if (choice != null &&
          (latest == null || choice.revision > latest.revision)) {
        latest = choice;
      }
    }
    return latest;
  }

  void _rememberGroupChoice(
    _GroupIdentity identity,
    int start,
    int end,
    _GroupChoice choice,
  ) {
    for (var index = start; index < end; index++) {
      final member = (identity.$1, identity.$2, widget.events[index].id);
      _groupChoices[member] = choice;
    }
  }

  void _mountRows(List<String> ids, BuildContext rowContext) {
    for (final id in ids) {
      _mountedRows[id] = rowContext;
    }
  }

  void _unmountRows(List<String> ids, BuildContext rowContext) {
    for (final id in ids) {
      if (identical(_mountedRows[id], rowContext)) _mountedRows.remove(id);
    }
  }

  void _mountTiles(List<String> ids, BuildContext tileContext) {
    for (final id in ids) {
      _mountedTiles[id] = tileContext;
    }
  }

  void _unmountTiles(List<String> ids, BuildContext tileContext) {
    for (final id in ids) {
      if (identical(_mountedTiles[id], tileContext)) _mountedTiles.remove(id);
    }
  }

  ({String id, double top})? _visibleAnchor() {
    final viewport = context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) return null;
    final viewportTop = viewport.localToGlobal(Offset.zero).dy;
    final viewportBottom = viewportTop + viewport.size.height;
    final retainedIds = widget.events.map((event) => event.id).toSet();
    ({String id, double top})? findAnchor(Map<String, BuildContext> rows) {
      ({String id, double top})? anchor;
      for (final row in rows.entries) {
        if (!retainedIds.contains(row.key)) continue;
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

    // Prefer an actual visible child over the top of a very tall group. The
    // row fallback also anchors a group whose header is the only visible part.
    return findAnchor(_mountedTiles) ?? findAnchor(_mountedRows);
  }

  void _restoreAnchor(
    ({String id, double top}) anchor, {
    bool rebased = false,
    int pass = 0,
  }) {
    final generation = _generation;
    final revision = ++_anchorRevision;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _generation ||
          revision != _anchorRevision) {
        return;
      }
      if (_followBottom || !_scroll.hasClients) return;
      final row = _mountedTiles[anchor.id] ?? _mountedRows[anchor.id];
      final box = row?.findRenderObject();
      final viewport = context.findRenderObject();
      final position = _scroll.position;
      double? measuredTop;
      if (box is RenderBox &&
          box.attached &&
          box.hasSize &&
          viewport is RenderBox &&
          viewport.hasSize) {
        measuredTop =
            box.localToGlobal(Offset.zero).dy -
            viewport.localToGlobal(Offset.zero).dy;
      }
      if (measuredTop == null && (!rebased || pass > 0)) return;
      // Rebase can move an anchor outside the first lazy layout. Bring the
      // new center into view, then measure its mounted event on the next frame.
      final target = measuredTop == null
          ? -anchor.top
          : position.pixels + measuredTop - anchor.top;
      if ((target - position.pixels).abs() > 0.5) {
        _programmaticScroll = true;
        try {
          _scroll.jumpTo(
            target
                .clamp(position.minScrollExtent, position.maxScrollExtent)
                .toDouble(),
          );
          _lastPixels = _scroll.position.pixels;
        } finally {
          _programmaticScroll = false;
        }
      }
      if (measuredTop == null && pass == 0) {
        _restoreAnchor(anchor, rebased: rebased, pass: pass + 1);
        WidgetsBinding.instance.scheduleFrame();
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

  // A live ValueListenable changes only its row, not the timeline widget.
  // Size and viewport-metrics notifications keep the live tail following.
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

  Widget _buildTile(
    BuildContext context,
    AgentConversationEvent event, {
    bool initiallyExpanded = false,
    bool includeTrailing = true,
  }) => _AgentTimelineRow(
    key: ValueKey(('agent-conversation-child', widget.sessionKey, event.id)),
    eventIds: [event.id],
    onMount: _mountTiles,
    onUnmount: _unmountTiles,
    child: AgentConversationEventTile(
      key: ValueKey((widget.sessionKey, event.id)),
      event: event,
      initiallyExpanded: initiallyExpanded,
      expanded: _eventChoices[event.id],
      onExpansionChanged: (expanded) => setState(() {
        _eventChoices[event.id] = expanded;
      }),
      onOpenFile: widget.onOpenFile,
      liveText: widget.liveTextOf?.call(event.id),
      trailingBuilder: includeTrailing ? widget.trailingBuilder : null,
    ),
  );

  Widget _buildEntry(BuildContext context, _TimelineEntry entry) {
    final events = widget.events.sublist(entry.start, entry.end);
    final ids = events.map((event) => event.id).toList(growable: false);
    final child = entry.isGroup
        ? _buildGroup(entry, events)
        : _buildTile(
            context,
            events.single,
            initiallyExpanded: events.single.status == AgentEventStatus.running,
          );
    return _AgentTimelineRow(
      key: entry.key(widget.sessionKey),
      eventIds: ids,
      onMount: _mountRows,
      onUnmount: _unmountRows,
      child: _centered(
        Padding(
          padding: EdgeInsets.only(bottom: entry.isGroup ? 20 : 8),
          child: child,
        ),
      ),
    );
  }

  Widget _buildGroup(
    _TimelineEntry entry,
    List<AgentConversationEvent> events,
  ) {
    final identity = entry.identity!;
    final latestRunning = events.lastIndexWhere(
      (event) => event.status == AgentEventStatus.running,
    );
    final running = latestRunning >= 0;
    final expanded =
        _groupChoice(identity, entry.start, entry.end)?.expanded ?? running;
    final tools = <String>{
      for (final event in events)
        if (event.kind == AgentEventKind.toolCall ||
            event.kind == AgentEventKind.toolResult)
          if (event.toolName case final name? when name.trim().isNotEmpty) name,
    };
    final summary = events.reversed
        .map((event) => event.summary)
        .whereType<String>()
        .firstWhere((value) => value.trim().isNotEmpty, orElse: () => '');
    final status = _groupStatus(events);
    final duration = _groupDuration(events);
    final actions = <Widget>[
      if (widget.trailingBuilder case final builder?)
        for (final event in events)
          if (builder(context, event) case final action?)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: action,
            ),
    ];
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context).textTheme;
    final firstId = events.first.id;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          type: MaterialType.transparency,
          child: Semantics(
            button: true,
            value: expanded ? '已展开' : '已收起',
            child: InkWell(
              key: ValueKey('agent-process-group-toggle-$firstId'),
              onTap: () => setState(() {
                _rememberGroupChoice(
                  identity,
                  entry.start,
                  entry.end,
                  _GroupChoice(!expanded, ++_choiceRevision),
                );
              }),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_tree_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '过程步骤 · ${events.length} 项',
                              style: theme.labelLarge,
                            ),
                            if (summary.isNotEmpty)
                              Text(
                                summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            if (tools.isNotEmpty ||
                                duration != null ||
                                status != null)
                              Text(
                                [
                                  if (tools.isNotEmpty) tools.join(' · '),
                                  if (duration != null) duration,
                                  if (status != null) status,
                                ].join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.labelSmall,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // A source may attach a pending question to a process event. Its
        // lightweight controls stay mounted even while process detail is shut.
        ...actions,
        if (expanded)
          Padding(
            key: ValueKey('agent-process-group-details-$firstId'),
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: scheme.outlineVariant, width: 1),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < events.length; index++)
                      _buildTile(
                        context,
                        events[index],
                        initiallyExpanded: index == latestRunning,
                        includeTrailing: false,
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  String? _groupStatus(List<AgentConversationEvent> events) {
    final unknownCount = events
        .where((event) => event.status == AgentEventStatus.unknown)
        .length;
    if (events.any((event) => event.status == AgentEventStatus.running)) {
      return unknownCount == 0
          ? '执行中'
          : '执行中 · $unknownCount 项状态未知';
    }
    if (unknownCount > 0) return '$unknownCount 项状态未知';
    if (events.every((event) => event.status == AgentEventStatus.completed)) {
      return '已完成';
    }
    return null;
  }

  String? _groupDuration(List<AgentConversationEvent> events) {
    var minimumMs = 0;
    var maximumMs = 0;
    var knownCount = 0;
    for (final event in events) {
      final durationMs = event.durationMs;
      if (durationMs == null || durationMs < 0) continue;
      if (knownCount == 0) {
        minimumMs = durationMs;
        maximumMs = durationMs;
      } else {
        if (durationMs < minimumMs) minimumMs = durationMs;
        if (durationMs > maximumMs) maximumMs = durationMs;
      }
      knownCount++;
    }
    final missingCount = events.length - knownCount;
    if (knownCount == 0) return '$missingCount 项无时长';
    final duration = minimumMs == maximumMs
        ? '事件时长 ${_formatDuration(minimumMs)}'
        : '事件时长范围 ${_formatDuration(minimumMs)}'
              '–${_formatDuration(maximumMs)}';
    return [duration, if (missingCount > 0) '$missingCount 项无时长'].join(' · ');
  }

  static String _formatDuration(int milliseconds) => milliseconds < 1000
      ? '$milliseconds 毫秒'
      : '${(milliseconds / 1000).toStringAsFixed(1)} 秒';

  Widget _centered(Widget child) => LayoutBuilder(
    builder: (context, constraints) {
      final compact = constraints.maxWidth < 480;
      final horizontal = math
          .max(widget.padding.left, compact ? 12.0 : 16.0)
          .toDouble();
      final right = math
          .max(widget.padding.right, compact ? 12.0 : 16.0)
          .toDouble();
      final available = constraints.maxWidth.isFinite
          ? math.max(0.0, constraints.maxWidth - horizontal - right).toDouble()
          : _transcriptMaxWidth;
      return Padding(
        padding: EdgeInsets.only(left: horizontal, right: right),
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: math.min(_transcriptMaxWidth, available).toDouble(),
            child: child,
          ),
        ),
      );
    },
  );

  int? _earlierIndexOf(Key key) => _earlierChildIndices[key];

  int? _recentIndexOf(Key key) => _recentChildIndices[key];

  Widget _buildEarlierButton(BuildContext context) => KeyedSubtree(
    key: const ValueKey<String>('agent-conversation-load-earlier'),
    child: _centered(
      SizedBox(
        height: 52,
        child: Center(
          child: TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: widget.loadingEarlier ? null : widget.onLoadEarlier,
            // Static progress avoids a permanent ticker in a history header.
            icon: Icon(
              widget.loadingEarlier ? Icons.hourglass_top : Icons.history,
            ),
            label: Text(widget.loadingEarlier ? '正在载入更早的消息…' : '载入更早的消息'),
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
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
                padding: EdgeInsets.only(top: widget.padding.top),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => index < _earlierEntries.length
                        ? _buildEntry(
                            context,
                            _earlierEntries[_earlierEntries.length - index - 1],
                          )
                        : _buildEarlierButton(context),
                    childCount: _earlierEntries.length + (showEarlier ? 1 : 0),
                    findChildIndexCallback: _earlierIndexOf,
                  ),
                ),
              ),
              SliverPadding(
                key: _centerKey,
                padding: EdgeInsets.only(bottom: widget.padding.bottom),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        _buildEntry(context, _recentEntries[index]),
                    childCount: _recentEntries.length,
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

typedef _ProcessIdentity = (String, String?);
typedef _GroupIdentity = (String, String?, String);

class _GroupChoice {
  const _GroupChoice(this.expanded, this.revision);

  final bool expanded;
  final int revision;
}

class _TimelineEntry {
  const _TimelineEntry(
    this.start,
    this.end,
    this.firstEventId, {
    this.identity,
  });

  final int start;
  final int end;
  final String firstEventId;
  final _GroupIdentity? identity;

  bool get isGroup => identity != null;

  Key key(String sessionKey) {
    if (identity case final group?) {
      return _AgentGroupKey(sessionKey, group.$1, group.$2, group.$3);
    }
    return _AgentEventKey(sessionKey, firstEventId);
  }
}

class _AgentEventKey extends ValueKey<(String, String)> {
  const _AgentEventKey(String sessionKey, String eventId)
    : super((sessionKey, eventId));
}

class _AgentGroupKey extends ValueKey<(String, String, String?, String)> {
  const _AgentGroupKey(
    String sessionKey,
    String turnId,
    String? parentId,
    String firstEventId,
  ) : super((sessionKey, turnId, parentId, firstEventId));
}

// Register only mounted lazy rows. No event-wide measurement or GlobalKey map
// is retained, and registration never rebuilds the timeline.
class _AgentTimelineRow extends StatefulWidget {
  const _AgentTimelineRow({
    super.key,
    required this.eventIds,
    required this.onMount,
    required this.onUnmount,
    required this.child,
  });

  final List<String> eventIds;
  final void Function(List<String>, BuildContext) onMount;
  final void Function(List<String>, BuildContext) onUnmount;
  final Widget child;

  @override
  State<_AgentTimelineRow> createState() => _AgentTimelineRowState();
}

class _AgentTimelineRowState extends State<_AgentTimelineRow> {
  @override
  void initState() {
    super.initState();
    widget.onMount(widget.eventIds, context);
  }

  @override
  void didUpdateWidget(covariant _AgentTimelineRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.eventIds, widget.eventIds)) {
      widget.onUnmount(oldWidget.eventIds, context);
      widget.onMount(widget.eventIds, context);
    }
  }

  @override
  Widget build(BuildContext context) =>
      SizeChangedLayoutNotifier(child: widget.child);

  @override
  void dispose() {
    widget.onUnmount(widget.eventIds, context);
    super.dispose();
  }
}
