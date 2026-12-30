/// Declarative registry of the built-in CLI agents that Studio drives through
/// a structured protocol instead of a raw PTY.
///
/// One list answers three questions that used to live in scattered switch
/// statements and whitelist sets inside local_harness_host.dart:
///
///   * Which provider ids route to a built-in protocol adapter
///     (`_isBuiltInProtocolProvider`)?
///   * Which adapter kind and launch arguments does a provider get
///     (`_LocalProtocolRegistry.adapterFor`, `_defaultProtocolArguments`)?
///   * Which providers need their log directory before they may bind (Pi)?
///
/// Protocol traffic rides on stdin/stdout JSON-RPC where the peer supports it
/// (ACP), which also keeps launches clear of the Windows CreateProcess argv
/// limit. Adding a reviewed CLI is a one-line entry here.
library;

import 'package:flutter/foundation.dart';

/// Which protocol kernel a built-in CLI speaks.
enum BuiltInCliProtocolKind {
  /// Claude Code stream-json over stdin/stdout.
  claude,

  /// Codex app-server JSON-RPC over stdio.
  codex,

  /// Pi `--mode rpc` framed JSON-RPC.
  piRpc,

  /// Agent Client Protocol (ACP v1) over stdio, e.g. `opencode acp`.
  acp,
}

/// One reviewed built-in CLI agent definition.
@immutable
class BuiltInCliAgentDef {
  const BuiltInCliAgentDef({
    required this.id,
    required this.protocolKind,
    this.launchArguments = const <String>[],
    this.requiresLogDirectory = false,
  });

  /// Provider id, identical to the harness provider spec and the CLI tool id.
  final String id;

  /// The protocol kernel this CLI is bound to.
  final BuiltInCliProtocolKind protocolKind;

  /// Arguments that select the protocol server (for example `['acp']`).
  /// Protocol kinds with session-dependent arguments (Claude's
  /// `--session-id/--resume`) keep their base list empty and build the final
  /// argv in the host.
  final List<String> launchArguments;

  /// Whether the provider must expose a readable log directory before it may
  /// bind a protocol adapter (Pi's session inventory lives on disk).
  final bool requiresLogDirectory;
}

/// Every built-in CLI with a reviewed protocol binding, in catalog order.
const List<BuiltInCliAgentDef> kBuiltInCliAgentDefs = <BuiltInCliAgentDef>[
  BuiltInCliAgentDef(
    id: 'claude',
    protocolKind: BuiltInCliProtocolKind.claude,
  ),
  BuiltInCliAgentDef(
    id: 'codex',
    protocolKind: BuiltInCliProtocolKind.codex,
    launchArguments: <String>['app-server', '--stdio'],
  ),
  // Pi's canonical rpc argv stays at PiRpcAdapter.rpcArguments; the host
  // reads it from there so the adapter and the registry cannot drift.
  BuiltInCliAgentDef(
    id: 'pi',
    protocolKind: BuiltInCliProtocolKind.piRpc,
    requiresLogDirectory: true,
  ),
  // OpenCode documents `opencode acp` at opencode.ai/docs/acp.
  BuiltInCliAgentDef(
    id: 'opencode',
    protocolKind: BuiltInCliProtocolKind.acp,
    launchArguments: <String>['acp'],
  ),
  // AGY exposes the same ACP stdio server as OpenCode via `agy acp`.
  BuiltInCliAgentDef(
    id: 'agy',
    protocolKind: BuiltInCliProtocolKind.acp,
    launchArguments: <String>['acp'],
  ),
  // Kimi CLI serves ACP natively via `kimi acp`.
  BuiltInCliAgentDef(
    id: 'kimi',
    protocolKind: BuiltInCliProtocolKind.acp,
    launchArguments: <String>['acp'],
  ),
];

/// The reviewed definition for [providerId], or null when the provider keeps
/// the plain PTY path (unknown or custom launch vectors).
BuiltInCliAgentDef? builtInCliAgentDefFor(String providerId) {
  for (final def in kBuiltInCliAgentDefs) {
    if (def.id == providerId) return def;
  }
  return null;
}
