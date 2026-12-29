import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/path_key.dart';

void main() {
  group('canonicalPathKey', () {
    test('normalizes Windows slashes, trailing slash and drive case', () {
      final a = canonicalPathKey(r'D:\Work\List\');
      final b = canonicalPathKey('d:/work/list');
      expect(a, b);
      expect(a, canonicalPathKey(r'D:\work\list'));
    });

    test('handles a bare drive root', () {
      expect(canonicalPathKey('D:'), canonicalPathKey(r'd:\'));
    });

    test('strips quotes and whitespace', () {
      expect(
        canonicalPathKey('  "d:/work/list"  '),
        canonicalPathKey(r'd:\work\list'),
      );
    });

    test('posix paths keep case sensitivity', () {
      expect(
        canonicalPathKey('/work/List'),
        isNot(canonicalPathKey('/work/list')),
      );
      expect(canonicalPathKey('/work/list/'), canonicalPathKey('/work/list'));
    });

    test('empty input stays empty', () {
      expect(canonicalPathKey(''), '');
      expect(canonicalPathKey('   '), '');
    });
  });
}
