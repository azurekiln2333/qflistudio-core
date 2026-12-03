import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_runner.dart';
import 'package:qfli_studio_core/interop/interop_targets.dart';

void main() {
  group(
    'legacy qfli-interop compatibility with the additive identity catalog',
    () {
      test('keeps existing target identities and scope unchanged', () {
        expect(InteropTargets.all, <InteropTarget>[
          InteropTargets.java,
          InteropTargets.cpp,
          InteropTargets.python,
        ]);
        expect(InteropTargets.java.language, 'java');
        expect(InteropTargets.java.bundleName, 'com.azurekiln.qfli.java');
        expect(InteropTargets.java.abilityName, 'InteropAbility');
        expect(InteropTargets.cpp.language, 'c');
        expect(InteropTargets.cpp.bundleName, 'com.azurekiln.qfli.cpp');
        expect(InteropTargets.cpp.languages, <String>{'c', 'cpp'});
        expect(InteropTargets.python.bundleName, 'com.azurekiln.qfli.pyflow');
      });

      test('does not infer legacy routing from new catalog identities', () {
        expect(InteropRunner.supports('java'), isTrue);
        expect(InteropRunner.supports('cpp'), isTrue);
        expect(InteropRunner.supports('python'), isTrue);
        for (final language in <String>[
          'go',
          'rust',
          'lua',
          'json',
          'note',
          'sql',
          'web',
        ]) {
          expect(InteropRunner.supports(language), isFalse, reason: language);
        }
        expect(InteropTargets.forEntryFile('main.go'), isNull);
        expect(InteropTargets.forEntryFile('index.html'), isNull);
      });
    },
  );
}
