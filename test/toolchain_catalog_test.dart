import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/toolchain_catalog.dart';
import 'package:qfli_studio_core/interop/interop_targets.dart';

void main() {
  group('ToolchainProducts identity catalog', () {
    const expected =
        <({String id, String language, String extension, String bundle})>[
          (
            id: 'qflistudio-cpp',
            language: 'cpp',
            extension: 'com.azurekiln.qfli.cpp.toolchain',
            bundle: 'com.azurekiln.qfli.cpp',
          ),
          (
            id: 'qflistudio-dart',
            language: 'dart',
            extension: 'com.azurekiln.qfli.dart.toolchain',
            bundle: 'com.azurekiln.qfli.dart',
          ),
          (
            id: 'qflistudio-go',
            language: 'go',
            extension: 'com.azurekiln.qfli.go.toolchain',
            bundle: 'com.azurekiln.qfli.go',
          ),
          (
            id: 'qflistudio-java',
            language: 'java',
            extension: 'com.azurekiln.qfli.java.toolchain',
            bundle: 'com.azurekiln.qfli.java',
          ),
          (
            id: 'qflistudio-json',
            language: 'json',
            extension: 'com.azurekiln.qfli.json.toolchain',
            bundle: 'com.azurekiln.qfli.json',
          ),
          (
            id: 'qflistudio-lua',
            language: 'lua',
            extension: 'com.azurekiln.qfli.script.toolchain',
            bundle: 'com.azurekiln.qfli.script',
          ),
          (
            id: 'qflistudio-note',
            language: 'note',
            extension: 'com.azurekiln.qfli.note.toolchain',
            bundle: 'com.azurekiln.qfli.note',
          ),
          (
            id: 'qflistudio-python',
            language: 'python',
            extension: 'com.azurekiln.qfli.pyflow.toolchain',
            bundle: 'com.azurekiln.qfli.pyflow',
          ),
          (
            id: 'qflistudio-rust',
            language: 'rust',
            extension: 'com.azurekiln.qfli.rust.toolchain',
            bundle: 'com.azurekiln.qfli.rust',
          ),
          (
            id: 'qflistudio-sql',
            language: 'sql',
            extension: 'com.azurekiln.qfli.sql.toolchain',
            bundle: 'com.azurekiln.qfli.sql',
          ),
          (
            id: 'qflistudio-web',
            language: 'web',
            extension: 'com.azurekiln.qfli.web.toolchain',
            bundle: 'com.azurekiln.qfli.web',
          ),
        ];

    test('exposes eleven identity-only rows in frozen order', () {
      expect(ToolchainProducts.all, hasLength(11));
      for (var index = 0; index < expected.length; index++) {
        final row = ToolchainProducts.all[index];
        final frozen = expected[index];
        expect(row.id, frozen.id);
        expect(row.primaryLanguage, frozen.language);
        expect(row.androidExtensionId, frozen.extension);
        expect(row.ohosBundleName, frozen.bundle);
      }
    });

    test('resolves only exact identity keys', () {
      for (final row in ToolchainProducts.all) {
        expect(ToolchainProducts.byId(row.id), same(row));
        expect(
          ToolchainProducts.byAndroidExtensionId(row.androidExtensionId),
          same(row),
        );
        expect(
          ToolchainProducts.byReceiverBundle(row.ohosBundleName),
          same(row),
        );
      }
      expect(ToolchainProducts.byId('cpp'), isNull);
      expect(
        ToolchainProducts.byAndroidExtensionId('com.azurekiln.qfli.cpp'),
        isNull,
      );
      expect(
        ToolchainProducts.byReceiverBundle('com.azurekiln.qfli.cpp.toolchain'),
        isNull,
      );
    });

    test('does not expand legacy InteropTargets routing', () {
      expect(InteropTargets.all, hasLength(3));
      expect(InteropTargets.forLanguage('java'), same(InteropTargets.java));
      expect(InteropTargets.forLanguage('cpp'), same(InteropTargets.cpp));
      expect(InteropTargets.forLanguage('python'), same(InteropTargets.python));
      expect(InteropTargets.forLanguage('go'), isNull);
      expect(InteropTargets.forEntryFile('main.go'), isNull);
    });

    test('catalog collection is immutable', () {
      expect(() => ToolchainProducts.all.clear(), throwsUnsupportedError);
    });
  });
}
