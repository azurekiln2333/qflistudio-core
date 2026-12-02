import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/agent_conversation_event.dart';
import 'agent_conversation_text.dart';

/// A provider-neutral event tile that keeps process detail lazy.
///
/// Use a key containing both session and event identity when embedding this
/// directly in another transcript. PageStorage retains a user's expansion
/// choice after a lazy list disposes the row; no row is kept alive for this.
class AgentConversationEventTile extends StatefulWidget {
  const AgentConversationEventTile({
    super.key,
    required this.event,
    this.initiallyExpanded = false,
    this.expanded,
    this.onExpansionChanged,
    this.onOpenFile,
    this.fileExists,
    this.liveText,
    this.trailingBuilder,
  });

  final AgentConversationEvent event;
  final bool initiallyExpanded;

  /// Explicit state owned by the timeline. Null follows [initiallyExpanded].
  /// When [onExpansionChanged] is set, the caller persists each choice by
  /// session and event identity and supplies it here on subsequent builds.
  final bool? expanded;
  final ValueChanged<bool>? onExpansionChanged;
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
  bool? _localExpansion;
  bool _restored = false;

  bool get _expanded =>
      widget.expanded ??
      (widget.onExpansionChanged == null ? _localExpansion : null) ??
      widget.initiallyExpanded;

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
      _localExpansion = null;
      _restored = false;
      _restoreExpansion();
    } else if ((oldWidget.expanded != null ||
            oldWidget.onExpansionChanged != null) &&
        widget.expanded == null &&
        widget.onExpansionChanged == null) {
      _localExpansion = null;
      _restored = false;
      _restoreExpansion();
    }
  }

  void _restoreExpansion() {
    if (_restored) return;
    _restored = true;
    if (widget.expanded != null || widget.onExpansionChanged != null) return;
    final stored = PageStorage.maybeOf(
      context,
    )?.readState(context, identifier: _storageId);
    if (stored is bool) _localExpansion = stored;
  }

  void _toggle() {
    final next = !_expanded;
    widget.onExpansionChanged?.call(next);
    if (widget.expanded != null || widget.onExpansionChanged != null) return;
    setState(() => _localExpansion = next);
    PageStorage.maybeOf(
      context,
    )?.writeState(context, next, identifier: _storageId);
  }

  bool get _ordinary => switch (widget.event.kind) {
    AgentEventKind.user || AgentEventKind.assistant => true,
    _ => false,
  };

  bool get _isProcessEvent => switch (widget.event.kind) {
    AgentEventKind.reasoning ||
    AgentEventKind.plan ||
    AgentEventKind.toolCall ||
    AgentEventKind.toolResult ||
    AgentEventKind.fileChange => true,
    _ => false,
  };

  bool get _hasExpandableDetails {
    final event = widget.event;
    if (!_isProcessEvent) return false;
    return event.detailsAvailable ||
        (!_textIsAlwaysVisible && event.text.isNotEmpty) ||
        (!_textIsAlwaysVisible && widget.liveText != null) ||
        event.plan.isNotEmpty ||
        event.files.any((file) => file.diff?.isNotEmpty ?? false);
  }

  bool get _textIsAlwaysVisible =>
      !_isProcessEvent ||
      widget.event.status == AgentEventStatus.error ||
      widget.event.kind == AgentEventKind.approval;

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final userMessage = event.kind == AgentEventKind.user;
    final trailing = widget.trailingBuilder?.call(context, event);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_ordinary)
          _buildMessage(context)
        else
          _buildHeader(context),
        if (!_ordinary || event.files.isNotEmpty) _buildVisibleContent(context),
        if (_hasExpandableDetails && _expanded) _buildDetails(context),
        // Pending decisions are not hidden with historical process details.
        if (trailing != null)
          Padding(
            padding: EdgeInsets.fromLTRB(userMessage ? 0 : 8, 0, 8, 8),
            child: trailing,
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: userMessage
          ? Material(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: content,
              ),
            )
          : content,
    );
  }

  Widget _buildMessage(BuildContext context) {
    final event = widget.event;
    final text = widget.liveText;
    if (text != null) {
      return ValueListenableBuilder<String>(
        valueListenable: text,
        builder: (context, value, _) => _buildText(
          context,
          value.isEmpty ? event.text : value,
        ),
      );
    }
    if (event.text.isNotEmpty) return _buildText(context, event.text);
    if (event.summary case final summary? when summary.isNotEmpty) {
      return _buildText(context, summary);
    }
    return const SizedBox.shrink();
  }

  Widget _buildVisibleContent(BuildContext context) {
    final event = widget.event;
    final liveText = widget.liveText;
    final fallbackText = event.text;
    final visibleText = liveText == null
        ? _buildText(context, fallbackText)
        : ValueListenableBuilder<String>(
            valueListenable: liveText,
            builder: (context, text, _) =>
                _buildText(context, text.isEmpty ? fallbackText : text),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if ((_textIsAlwaysVisible && !_ordinary && fallbackText.isNotEmpty) ||
            (_textIsAlwaysVisible && !_ordinary && liveText != null))
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: visibleText,
          ),
        for (final file in event.files) _buildFile(context, file),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final event = widget.event;
    final expandable = _hasExpandableDetails;
    final summary = _textIsAlwaysVisible && event.text.isNotEmpty
        ? null
        : event.summary;
    final metadata = <String>[
      if (event.status != AgentEventStatus.unknown) _status(event.status),
      if (event.durationMs case final duration? when duration >= 0)
        _duration(duration),
      if (event.files.isNotEmpty) _fileSummary(event.files),
    ];
    return Semantics(
      button: expandable,
      value: expandable ? (_expanded ? '已展开' : '已收起') : null,
      child: InkWell(
        key: ValueKey('agent-event-toggle-${event.id}'),
        onTap: expandable ? _toggle : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
                if (expandable) ...[
                  const SizedBox(width: 8),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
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
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!_textIsAlwaysVisible && widget.liveText case final liveText?)
            ValueListenableBuilder<String>(
              valueListenable: liveText,
              builder: (context, text, _) =>
                  _buildText(context, text.isEmpty ? event.text : text),
            )
          else if (!_textIsAlwaysVisible && event.text.isNotEmpty)
            _buildText(context, event.text),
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
          for (final file in event.files)
            if (file.diff case final diff? when diff.isNotEmpty)
              _buildFileDiff(context, file, diff),
          if (!_hasDetailContent)
            Text(
              event.detailsAvailable ? '详情尚未载入' : '没有已记录的详情',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  bool get _hasDetailContent {
    final event = widget.event;
    return (!_textIsAlwaysVisible &&
            (event.text.isNotEmpty || widget.liveText != null)) ||
        event.plan.isNotEmpty ||
        event.files.any((file) => file.diff?.isNotEmpty ?? false);
  }

  Widget _buildText(BuildContext context, String text) {
    if (text.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return AgentConversationText(
      text: text,
      keyPrefix: 'agent-event-${widget.event.id}',
      selectable: widget.liveText == null,
      style: theme.textTheme.bodyMedium?.copyWith(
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
      if (file.deletions case final count?) '-$count',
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
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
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
        ],
      ),
    );
  }

  Widget _buildFileDiff(
    BuildContext context,
    AgentFileChange file,
    String diff,
  ) =>
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: AgentConversationText(
          text: diff,
          keyPrefix: 'agent-event-${widget.event.id}-diff-${file.path}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontFamily: 'RobotoMono',
          ),
        ),
      );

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
      if (hasAllDeletions) '-$deletions',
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
