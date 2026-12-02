import '../agent_ui/models/agent_conversation_event.dart';
import '../vibe_coding/vibe_agent_facade.dart';
import '../vibe_coding/vibe_coding_widgets.dart';

/// Built-in presentation adapter. Raw prompt/attachment metadata stays on the
/// message view and is never reconstructed from an event's displayed text.
AgentConversationEvent agentMessageEvent(AgentMessageView message) {
  final recorded = message.conversationEvent;
  if (recorded != null) return recorded;
  final kind = switch (message.role) {
    'user' => AgentEventKind.user,
    'assistant' => AgentEventKind.assistant,
    'reasoning' => AgentEventKind.reasoning,
    'tool' =>
      message.pending ? AgentEventKind.toolCall : AgentEventKind.toolResult,
    'system' => AgentEventKind.system,
    _ => AgentEventKind.unknown,
  };
  return AgentConversationEvent(
    id: message.id,
    kind: kind,
    text: message.text,
    status: message.isError
        ? AgentEventStatus.error
        : message.pending
        ? AgentEventStatus.running
        : AgentEventStatus.completed,
    durationMs: message.durationMs,
    summary: message.role == 'tool' && message.toolName != null
        ? vibeToolLabel(message.toolName!)
        : null,
    toolName: message.toolName,
    files: [
      for (final path in message.changedPaths) AgentFileChange(path: path),
    ],
    detailsAvailable:
        message.text.isNotEmpty || message.changedPaths.isNotEmpty,
  );
}
