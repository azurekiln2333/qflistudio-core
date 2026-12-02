import 'agent_conversation_event.dart';

/// One bounded source page, ordered oldest to newest.
///
/// [beforeCursor] is opaque, exclusive and scoped to the exact session binding.
/// A null cursor requests the recent tail. An earlier page must advance the
/// cursor even if its records only update IDs already present in the view.
/// Source adapters bound bytes/records before decoding; a page must contain no
/// more events than the requested limit. Do not truncate oversized pages here,
/// since that would skip source content behind a cursor.
class AgentConversationPage {
  const AgentConversationPage({
    required this.events,
    this.beforeCursor,
    this.hasEarlier = false,
  });

  final List<AgentConversationEvent> events;
  final String? beforeCursor;
  final bool hasEarlier;

  factory AgentConversationPage.fromJson(Map<String, Object?> json) {
    final events = json['events'];
    final cursor = json['beforeCursor'];
    final hasEarlier = json['hasEarlier'];
    if (events is! List ||
        (cursor != null && cursor is! String) ||
        (hasEarlier != null && hasEarlier is! bool)) {
      throw const FormatException('Invalid conversation page.');
    }
    return AgentConversationPage(
      events: List<AgentConversationEvent>.unmodifiable([
        for (final event in events)
          if (event is Map<String, Object?>)
            AgentConversationEvent.fromJson(event)
          else
            throw const FormatException('Page events must be objects.'),
      ]),
      beforeCursor: cursor as String?,
      hasEarlier: hasEarlier == true,
    );
  }

  Map<String, Object?> toJson() => {
    'events': [for (final event in events) event.toJson()],
    if (beforeCursor != null) 'beforeCursor': beforeCursor,
    'hasEarlier': hasEarlier,
  };
}
