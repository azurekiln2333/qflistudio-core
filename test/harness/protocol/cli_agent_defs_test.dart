import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/local/harness_provider.dart';
import 'package:qfli_studio_core/harness/protocol/cli_agent_defs.dart';

void main() {
  group('kBuiltInCliAgentDefs', () {
    test('contains exactly the six reviewed CLIs in catalog order', () {
      expect(kBuiltInCliAgentDefs.map((def) => def.id), <String>[
        'claude',
        'codex',
        'pi',
        'opencode',
        'agy',
        'kimi',
      ]);
    });

    test(
      'every protocol-routed provider also exists as a harness provider',
      () {
        final harnessIds = kBuiltInHarnessProviders
            .map((spec) => spec.id)
            .toSet();
        for (final def in kBuiltInCliAgentDefs) {
          expect(
            harnessIds,
            contains(def.id),
            reason: '${def.id} must resolve a CliToolId and a provider spec',
          );
        }
      },
    );

    test('claude, codex and pi keep their dedicated protocol kernels', () {
      expect(
        builtInCliAgentDefFor('claude')?.protocolKind,
        BuiltInCliProtocolKind.claude,
      );
      final codex = builtInCliAgentDefFor('codex');
      expect(codex?.protocolKind, BuiltInCliProtocolKind.codex);
      expect(codex?.launchArguments, <String>['app-server', '--stdio']);
      final pi = builtInCliAgentDefFor('pi');
      expect(pi?.protocolKind, BuiltInCliProtocolKind.piRpc);
      expect(pi?.requiresLogDirectory, isTrue);
    });

    test('opencode, agy and kimi share the ACP kernel with the acp argv', () {
      for (final id in <String>['opencode', 'agy', 'kimi']) {
        final def = builtInCliAgentDefFor(id);
        expect(def, isNotNull, reason: id);
        expect(def!.protocolKind, BuiltInCliProtocolKind.acp, reason: id);
        expect(def.launchArguments, <String>['acp'], reason: id);
        expect(def.requiresLogDirectory, isFalse, reason: id);
      }
    });

    test('unknown and custom providers get no protocol binding', () {
      expect(builtInCliAgentDefFor('gemini'), isNull);
      expect(builtInCliAgentDefFor('shell'), isNull);
      expect(builtInCliAgentDefFor('custom-cli'), isNull);
      expect(builtInCliAgentDefFor(''), isNull);
    });
  });
}
