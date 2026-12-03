import 'dart:convert';

import 'protocol_types.dart';

export 'protocol_types.dart' show AgentProtocolRegistry;

/// A provider/executable binding enabled only after its launch protocol has
/// been verified. Executable discovery alone does not create a definition.
class AgentProtocolLaunchDefinition {
  const AgentProtocolLaunchDefinition({
    required this.providerId,
    required this.executable,
    required this.adapter,
    this.verified = true,
  });

  final String providerId;
  final String executable;
  final AgentProtocolAdapter adapter;
  final bool verified;
}

class VerifiedAgentProtocolRegistry implements AgentProtocolRegistry {
  VerifiedAgentProtocolRegistry({
    required Iterable<AgentProtocolLaunchDefinition> definitions,
    required this.isWindows,
  }) : _definitions = <String, AgentProtocolAdapter>{} {
    for (final definition in definitions) {
      if (!definition.verified) continue;
      if (definition.providerId.isEmpty || definition.executable.isEmpty) {
        throw ArgumentError(
          'Protocol bindings require exact provider IDs and paths.',
        );
      }
      if (definition.adapter.providerId != definition.providerId) {
        throw ArgumentError(
          'Adapter provider does not match its launch binding.',
        );
      }
      final key = _key(definition.providerId, definition.executable);
      if (_definitions.containsKey(key)) {
        throw ArgumentError('Duplicate protocol launch binding.');
      }
      _definitions[key] = definition.adapter;
    }
  }

  final bool isWindows;
  final Map<String, AgentProtocolAdapter> _definitions;

  @override
  AgentProtocolAdapter? adapterFor({
    required String providerId,
    required String executable,
  }) => _definitions[_key(providerId, executable)];

  String _key(String providerId, String executable) => jsonEncode(<String>[
    // Provider identifiers are opaque and remain case-sensitive everywhere.
    providerId,
    isWindows ? executable.toLowerCase() : executable,
  ]);
}
