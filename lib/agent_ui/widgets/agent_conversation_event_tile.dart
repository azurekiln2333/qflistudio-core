import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/agent_conversation_event.dart';
import 'agent_conversation_text.dart';

/// A provider-neutral event with detail that is built only while expanded.
///
/// Use a key containing both session and event identity when embedding this
/// directly in another transcript. PageStorage retains a user's expansion
/// choice after a lazy list disposes the row; no row is kept alive for this.
class AgentConversationEventTile extends StatefulWidget {
  const AgentConversationEventTile({
    super.key,
    required this.event,
    this.initiallyExpanded = false,
    this.onOpenFile,
    this.fileExists,
    this.liveText,
    this.trailingBuilder,
  });

  final AgentConversationEvent event;
  final bool initiallyExpanded;
  final ValueChanged<String>? onOpenFile;

  /// An adapter may disable deleted paths without doing filesystem work here.
  final bool Function(String path)? fileExists;
  final ValueListenable<String>? liveText;

  /// Lightweight actions, such as pending approval/question controls.
  ///
  /// Called only when the lazy row is built, outside its detail disclosure.
  /// Return null for historical events. Do not build hidden detail here.
  final Widget? Function(BuildContext, AgentConversationEvent)? trailingBuilder;

  @override
  State<AgentConversationEventTile> createState() =>
      _AgentConversationEventTileState();
}

class _AgentConversationEventTileState
    extends State<AgentConversationEventTile> {
  late bool _expanded = widget.initiallyExpanded;
  bool _restored = false;

  Object get _storageId => (widget.key, widget.event.id);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restoreExpansion();
  }

  @override
  void didUpdateWidget(covariant AgentConversationEventTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.event.id != widget.event.id) {
      _expanded = widget.initiallyExpanded;
      _restored = false;
      _restoreExpansion();
    }
  }

  void _restoreExpansion() {
    if (_restored) return;
    _restored = true;
    final stored = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageId);
    if (stored is bool) _expanded = stored;
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, _expanded, identifier: _storageId);
  }

  bool get _ordinary => switch (widget.event.kind) {
    AgentEventKind.user || AgentEventKind.assistant => true,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final event = widget.event;
    final trailing = widget.trailingBuilder?.call(context, event);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: event.kind == AgentEventKind.user
            ? scheme.primaryContainer
            : scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_ordinary)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: Text(
                  _title(event),
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: event.kind == AgentEventKind.user
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              _buildHeader(context),
            // No Offstage, maintainState, cross-fade or eager detail subtree.
            // In particular, collapsed live reasoning has no text listener.
            if (_ordinary || _expanded) _buildDetails(context),
            // Pending decisions are not hidden with historical tool details.
            if (trailing != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                child: trailing,
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final event = widget.event;
    final summary = event.summary;
    final metadata = <String>[
      if (event.status != AgentEventStatus.unknown) _status(event.status),
      if (event.durationMs case final duration? when duration >= 0)
        _duration(duration),
      if (event.kind == AgentEventKind.fileChange && event.files.isNotEmpty)
        _fileSummary(event.files),
    ];
    return Semantics(
      button: true,
      value: _expanded ? '已展开' : '已收起',
      child: InkWell(
        key: ValueKey('agent-event-toggle-${event.id}'),
        onTap: _toggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                _buildLeading(context),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_title(event), style: theme.textTheme.labelLarge),
                      if (summary != null && summary.isNotEmpty)
                        Text(
                          summary,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      if (metadata.isNotEmpty)
                        Text(
                          metadata.join(' · '),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  _expanded ? Icons.expand_less : Icons.expand_more,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeading(BuildContext context) {
    final event = widget.event;
    final scheme = Theme.of(context).colorScheme;
    final isTool =
        event.kind == AgentEventKind.toolCall ||
        event.kind == AgentEventKind.toolResult;
    if (!isTool) {
      return Icon(_icon(event.kind), size: 20, color: scheme.primary);
    }
    final status = event.status;
    final icon = switch (status) {
      AgentEventStatus.running => Icons.hourglass_top,
      AgentEventStatus.completed => Icons.check_circle_outline,
      AgentEventStatus.error ||
      AgentEventStatus.cancelled => Icons.cancel_outlined,
      AgentEventStatus.queued => Icons.schedule,
      AgentEventStatus.unknown => _icon(event.kind),
    };
    final key = switch (status) {
      AgentEventStatus.running => 'tool-spinner-${event.id}',
      AgentEventStatus.completed ||
      AgentEventStatus.error => 'tool-done-${event.id}',
      _ => 'agent-event-status-${event.id}',
    };
    // Preserve status hooks without an animation controller/ticker per row.
    return Icon(
      icon,
      key: ValueKey(key),
      size: 20,
      color: status == AgentEventStatus.error ? scheme.error : scheme.primary,
      semanticLabel: _status(status),
    );
  }

  Widget _buildDetails(BuildContext context) {
    final event = widget.event;
    return Padding(
      key: ValueKey('agent-event-details-${event.id}'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.liveText case final liveText?)
            ValueListenableBuilder<String>(
              valueListenable: liveText,
              builder: (context, text, _) =>
                  _buildText(context, text.isEmpty ? event.text : text),
            )
          else if (event.text.isNotEmpty)
            _buildText(context, event.text)
          else if (_ordinary && event.summary != null)
            _buildText(context, event.summary!),
          for (final step in event.plan)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(_stepIcon(step.status), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      step.text,
                      semanticsLabel: step.status == AgentEventStatus.unknown
                          ? step.text
                          : '${_status(step.status)}: ${step.text}',
                    ),
                  ),
                ],
              ),
            ),
          for (final file in event.files) _buildFile(context, file),
          if (!_ordinary &&
              event.text.isEmpty &&
              widget.liveText == null &&
              event.plan.isEmpty &&
              event.files.isEmpty)
            Text(
              event.detailsAvailable ? '详情尚未载入' : '没有已记录的详情',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  Widget _buildText(BuildContext context, String text) {
    if (text.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return AgentConversationText(
      text: text,
      keyPrefix: 'agent-event-${widget.event.id}',
      selectable: widget.liveText == null,
      style: theme.textTheme.bodyMedium?.copyWith(
        height: 1.5,
        color: widget.event.status == AgentEventStatus.error
            ? theme.colorScheme.error
            : widget.event.kind == AgentEventKind.user
            ? theme.colorScheme.onPrimaryContainer
            : theme.colorScheme.onSurface,
      ),
    );
  }

  Widget _buildFile(BuildContext context, AgentFileChange file) {
    final counts = <String>[
      if (file.additions case final count?) '+$count',
      if (file.deletions case final count?) '−$count',
    ];
    final label = Row(
      children: [
        const Icon(Icons.description_outlined, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(file.path)),
        if (counts.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(counts.join(' ')),
        ],
      ],
    );
    final openFile = widget.onOpenFile;
    final exists = widget.fileExists?.call(file.path) ?? true;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (openFile == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: label,
            )
          else
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 44),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: exists ? () => openFile(file.path) : null,
              child: label,
            ),
          if (file.diff case final diff? when diff.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: AgentConversationText(
                text: diff,
                keyPrefix: 'agent-event-${widget.event.id}-diff-${file.path}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontFamily: 'RobotoMono',
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  static String _title(AgentConversationEvent event) => switch (event.kind) {
    AgentEventKind.user => '你',
    AgentEventKind.assistant => '助手',
    AgentEventKind.reasoning => '思考过程',
    AgentEventKind.plan => '执行计划',
    AgentEventKind.toolCall => event.toolName ?? '工具调用',
    AgentEventKind.toolResult =>
      event.toolName == null ? '工具结果' : '${event.toolName} 结果',
    AgentEventKind.fileChange => '文件改动',
    AgentEventKind.approval => '等待确认',
    AgentEventKind.system => '系统消息',
    AgentEventKind.unknown => '已记录的事件',
  };

  static String _status(AgentEventStatus status) => switch (status) {
    AgentEventStatus.queued => '排队中',
    AgentEventStatus.running => '执行中',
    AgentEventStatus.completed => '已完成',
    AgentEventStatus.error => '失败',
    AgentEventStatus.cancelled => '已取消',
    AgentEventStatus.unknown => '状态未知',
  };

  static String _duration(int milliseconds) => milliseconds < 1000
      ? '$milliseconds 毫秒'
      : '${(milliseconds / 1000).toStringAsFixed(1)} 秒';

  static String _fileSummary(List<AgentFileChange> files) {
    var additions = 0;
    var deletions = 0;
    var hasAllAdditions = true;
    var hasAllDeletions = true;
    for (final file in files) {
      if (file.additions case final count?) {
        additions += count;
      } else {
        hasAllAdditions = false;
      }
      if (file.deletions case final count?) {
        deletions += count;
      } else {
        hasAllDeletions = false;
      }
    }
    return <String>[
      '${files.length} 个文件',
      if (hasAllAdditions) '+$additions',
      if (hasAllDeletions) '−$deletions',
    ].join(' ');
  }

  static IconData _stepIcon(AgentEventStatus status) => switch (status) {
    AgentEventStatus.completed => Icons.check_circle_outline,
    AgentEventStatus.running => Icons.play_circle_outline,
    AgentEventStatus.error => Icons.error_outline,
    AgentEventStatus.cancelled => Icons.cancel_outlined,
    _ => Icons.radio_button_unchecked,
  };

  static IconData _icon(AgentEventKind kind) => switch (kind) {
    AgentEventKind.user => Icons.person_outline,
    AgentEventKind.assistant => Icons.smart_toy_outlined,
    AgentEventKind.reasoning => Icons.psychology_outlined,
    AgentEventKind.plan => Icons.checklist,
    AgentEventKind.toolCall => Icons.build_outlined,
    AgentEventKind.toolResult => Icons.terminal,
    AgentEventKind.fileChange => Icons.difference_outlined,
    AgentEventKind.approval => Icons.rule_outlined,
    AgentEventKind.system => Icons.info_outline,
    AgentEventKind.unknown => Icons.article_outlined,
  };
}
