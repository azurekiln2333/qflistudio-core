// Keep each authoritative production source module inside the ArkTS compile graph.
// These imports are compile-only and create no receiver host or runtime ports.
import './interop/shared/core/index';
import './interop/shared/core/receiver_host';
import './interop/shared/core/types';
import './interop/shared/core/identity';
import './interop/shared/core/request_codec';
import './interop/shared/core/session_registry';
import './interop/shared/core/payload_grants';
import './interop/shared/core/event_writer';
import './interop/shared/core/strict_json';
import './interop/shared/core/capability_codec';

export function requireAllReceiverModules(): void {
  return;
}
