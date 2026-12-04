import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/interop/interop_project_snapshot.dart';

void main() {
  group('InteropProjectSnapshotInput', () {
    test('normalizes an absolute root lexically without accessing disk', () {
      final snapshot = InteropProjectSnapshotInput(
        projectRoot: '/missing/workspace/./nested/../project//',
        entry: 'lib/main.dart',
        overlays: const <String, List<int>>{},
      );

      expect(snapshot.projectRoot, '/missing/workspace/project');
      expect(snapshot.entry, 'lib/main.dart');
      expect(snapshot.overlays, isEmpty);
      expect(snapshot.overlayBytes, 0);
    });

    test(
      'captures replacement and new-entry overlays as exact supplied bytes',
      () {
        final replacement = utf8.encode('print("edited");\r\n');
        final newEntry = utf8.encode('print("unsaved entry");\r\n');
        final snapshot = InteropProjectSnapshotInput(
          projectRoot: '/workspace/project',
          entry: 'new/main.dart',
          overlays: <String, List<int>>{
            'lib/existing.dart': replacement,
            'new/main.dart': newEntry,
          },
        );

        expect(snapshot.overlays['lib/existing.dart'], replacement);
        expect(snapshot.overlays[snapshot.entry], newEntry);
        expect(snapshot.overlayBytes, replacement.length + newEntry.length);
      },
    );

    test('allows the selected entry to be captured from disk by Next', () {
      final snapshot = InteropProjectSnapshotInput(
        projectRoot: '/workspace/project',
        entry: 'disk-entry.dart',
        overlays: const <String, List<int>>{'other.dart': <int>[]},
      );

      expect(snapshot.entry, 'disk-entry.dart');
      expect(snapshot.overlays.containsKey('disk-entry.dart'), isFalse);
      expect(snapshot.overlays['other.dart'], isEmpty);
    });

    test('copies the input map and every mutable byte list', () {
      final typed = Uint8List.fromList(<int>[0, 255, 13, 10]);
      final plain = <int>[1, 2, 3];
      final overlays = <String, List<int>>{
        'typed.bin': typed,
        'plain.bin': plain,
      };
      final snapshot = _input(overlays: overlays);

      typed[0] = 99;
      plain
        ..[1] = 99
        ..add(4);
      overlays
        ..remove('typed.bin')
        ..['plain.bin'] = <int>[8]
        ..['later.bin'] = <int>[9];

      expect(snapshot.overlays, <String, List<int>>{
        'typed.bin': <int>[0, 255, 13, 10],
        'plain.bin': <int>[1, 2, 3],
      });
      expect(snapshot.overlayBytes, 7);
    });

    test('returned map and lists cannot mutate the frozen snapshot', () {
      final snapshot = _input(
        overlays: <String, List<int>>{
          'main.dart': <int>[1, 2, 3],
        },
      );
      final bytes = snapshot.overlays['main.dart']!;

      expect(
        () => snapshot.overlays['later.dart'] = <int>[],
        throwsUnsupportedError,
      );
      expect(
        () => snapshot.overlays.remove('main.dart'),
        throwsUnsupportedError,
      );
      expect(() => snapshot.overlays.clear(), throwsUnsupportedError);
      expect(() => bytes[0] = 9, throwsUnsupportedError);
      expect(() => bytes.add(9), throwsUnsupportedError);
      expect(() => bytes.setRange(0, 1, <int>[9]), throwsUnsupportedError);
      expect(() => bytes.clear(), throwsUnsupportedError);
      expect(snapshot.overlays['main.dart'], <int>[1, 2, 3]);
    });

    test('preserves Unicode paths, CRLF and non-UTF8 encoded bytes', () {
      final crlf = utf8.encode('第一行\r\nsecond 😀\r\n');
      final legacyEncoding = <int>[0xff, 0xfe, 0x00, 0x80, 0x0d, 0x0a];
      final snapshot = InteropProjectSnapshotInput(
        projectRoot: '/workspace/项目',
        entry: '源码/😀.dart',
        overlays: <String, List<int>>{
          '源码/😀.dart': crlf,
          'input/encoded.txt': legacyEncoding,
        },
      );

      expect(snapshot.projectRoot, '/workspace/项目');
      expect(snapshot.entry, '源码/😀.dart');
      expect(
        utf8.decode(snapshot.overlays[snapshot.entry]!),
        '第一行\r\nsecond 😀\r\n',
      );
      expect(snapshot.overlays['input/encoded.txt'], legacyEncoding);
    });

    test('rejects relative, NUL-bearing and invalid-Unicode project roots', () {
      for (final root in <String>[
        '',
        '.',
        'workspace/project',
        r'C:\workspace\project',
        '/workspace/\u0000project',
        '/workspace/\ud800',
        '/workspace/\udc00',
      ]) {
        expect(
          () => _input(projectRoot: root),
          throwsFormatException,
          reason: 'Must reject root code units ${root.codeUnits}',
        );
      }
    });

    test(
      'keeps internal source roots separate from staged driver root bounds',
      () {
        final root = '/${List<String>.filled(1400, '中').join('/')}';
        expect(utf8.encode(root).length, greaterThan(4096));
        expect(_input(projectRoot: root).projectRoot, root);
      },
    );

    test('rejects unsafe entry and overlay paths without repairing them', () {
      for (final path in <String>[
        '',
        '/main.dart',
        'C:/main.dart',
        r'lib\main.dart',
        './main.dart',
        '../main.dart',
        'lib/../main.dart',
        'lib//main.dart',
        'lib/main.dart/',
        'main.dart\u0000',
        'main\n.dart',
        'main\u007f.dart',
        '\ud800.dart',
        '\udc00.dart',
      ]) {
        expect(
          () => _input(entry: path),
          throwsFormatException,
          reason: 'Must reject entry code units ${path.codeUnits}',
        );
        expect(
          () => _input(overlays: <String, List<int>>{path: const <int>[]}),
          throwsFormatException,
          reason: 'Must reject overlay code units ${path.codeUnits}',
        );
      }
    });

    test('uses UTF8 bytes for the inclusive relative-path length bound', () {
      final exactly240 = '中' * 80;
      final over240 = '中' * 81;
      expect(_input(entry: exactly240).entry, exactly240);
      expect(
        _input(
          overlays: <String, List<int>>{exactly240: const <int>[]},
        ).overlays.keys,
        <String>[exactly240],
      );
      expect(() => _input(entry: over240), throwsFormatException);
      expect(
        () => _input(overlays: <String, List<int>>{over240: const <int>[]}),
        throwsFormatException,
      );
    });

    test(
      'accepts 64 path components and rejects 65 for entry and overlays',
      () {
        final atLimit = List<String>.filled(64, 'a').join('/');
        final overLimit = '$atLimit/a';
        expect(_input(entry: atLimit).entry, atLimit);
        expect(
          _input(
            overlays: <String, List<int>>{atLimit: const <int>[]},
          ).overlays.keys,
          <String>[atLimit],
        );
        expect(() => _input(entry: overLimit), throwsFormatException);
        expect(
          () => _input(overlays: <String, List<int>>{overLimit: const <int>[]}),
          throwsFormatException,
        );
      },
    );

    test('rejects out-of-range bytes without wrapping or truncation', () {
      for (final byte in <int>[-1, 256, 0x10000]) {
        expect(
          () => _input(
            overlays: <String, List<int>>{
              'main.dart': <int>[0, byte, 255],
            },
          ),
          throwsFormatException,
        );
      }
    });

    test('accepts 4096 overlay files and refuses 4097', () {
      final overlays = <String, List<int>>{
        for (
          var index = 0;
          index < InteropProjectSnapshotInput.maxProjectFiles;
          index++
        )
          'src/$index.dart': const <int>[],
      };
      final snapshot = _input(overlays: overlays);
      expect(snapshot.overlays.length, 4096);
      overlays['one-too-many.dart'] = const <int>[];
      expect(() => _input(overlays: overlays), throwsFormatException);
      expect(snapshot.overlays.length, 4096);
    });

    test('accepts exactly 32MiB without dropping its last byte', () {
      final bytes = Uint8List(InteropProjectSnapshotInput.maxProjectBytes);
      bytes[bytes.length - 1] = 255;
      final snapshot = _input(
        overlays: <String, List<int>>{'large.bin': bytes},
      );

      expect(
        snapshot.overlayBytes,
        InteropProjectSnapshotInput.maxProjectBytes,
      );
      expect(snapshot.overlays['large.bin']!.length, bytes.length);
      expect(snapshot.overlays['large.bin']!.last, 255);
      bytes[bytes.length - 1] = 0;
      expect(snapshot.overlays['large.bin']!.last, 255);
    });

    test('checks aggregate byte budget before reading or copying any list', () {
      final bytes = _UnreadableBytes(
        InteropProjectSnapshotInput.maxProjectBytes,
      );
      expect(
        () => _input(
          overlays: <String, List<int>>{
            'first.bin': bytes,
            'over.bin': const <int>[1],
          },
        ),
        throwsFormatException,
      );
      expect(bytes.reads, 0);
    });

    test('validates every overlay path before reading or copying bytes', () {
      final first = _UnreadableBytes(1);
      expect(
        () => _input(
          overlays: <String, List<int>>{
            'first.bin': first,
            '../outside.bin': const <int>[1],
          },
        ),
        throwsFormatException,
      );
      expect(first.reads, 0);
    });

    test('checks single-list and file-count caps before reading bytes', () {
      final tooLarge = _UnreadableBytes(
        InteropProjectSnapshotInput.maxProjectBytes + 1,
      );
      expect(
        () => _input(overlays: <String, List<int>>{'large.bin': tooLarge}),
        throwsFormatException,
      );
      expect(tooLarge.reads, 0);

      final first = _UnreadableBytes(1);
      final tooMany = <String, List<int>>{
        'first.bin': first,
        for (
          var index = 0;
          index < InteropProjectSnapshotInput.maxProjectFiles;
          index++
        )
          'src/$index.dart': const <int>[],
      };
      expect(() => _input(overlays: tooMany), throwsFormatException);
      expect(first.reads, 0);
    });
  });
}

InteropProjectSnapshotInput _input({
  String projectRoot = '/workspace/project',
  String entry = 'main.dart',
  Map<String, List<int>> overlays = const <String, List<int>>{},
}) => InteropProjectSnapshotInput(
  projectRoot: projectRoot,
  entry: entry,
  overlays: overlays,
);

class _UnreadableBytes extends ListBase<int> {
  _UnreadableBytes(this._length);

  final int _length;
  int reads = 0;

  @override
  int get length => _length;

  @override
  set length(int value) => throw UnsupportedError('read-only fixture');

  @override
  int operator [](int index) {
    reads++;
    throw StateError('The byte cap must fail before reading any bytes');
  }

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('read-only fixture');
}
