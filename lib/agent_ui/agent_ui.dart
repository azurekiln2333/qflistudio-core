/// Reusable, provider-neutral conversation presentation and paging state.
///
/// Source/process/transport adapters depend inward on this library. It has no
/// dependency on harness, remote control, vibe coding or editor modules.
library;

export 'controllers/agent_conversation_controller.dart';
export 'models/agent_conversation_event.dart';
export 'models/agent_conversation_page.dart';
export 'models/agent_session_identity.dart';
export 'widgets/agent_conversation_event_tile.dart';
export 'widgets/agent_conversation_timeline.dart';
export 'workspace/agent_workspace.dart';
