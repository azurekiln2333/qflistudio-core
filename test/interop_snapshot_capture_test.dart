import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/editor/open_file.dart';
import 'package:qfli_studio_core/interop/interop_snapshot_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  OpenFile file(
    String path, {
    String root = '/workspace/project',
    String text = 'original',
    String encoding = 'UTF-8',
    bool dirty = false,
    bool readOnly = false,
  }) {
    final open = OpenFile(
      path: path,
      content: text,
      highlightTheme: null,
      projectRootPath: root,
      encoding: encoding,
      readOnly: readOnly,
    )..dirty = dirty;
    addTearDown(open.dispose);
    return open;
  }

  group('captureInteropProjectSnapshot', () {
    test(
      'captures all live selected-project buffers, including clean tabs',
      () {
        final main = file(
          '/workspace/project/main.dart',
          text: 'original\r\n',
          dirty: true,
        );
        main.controller.text = 'unsaved entry\r\n';
        final helper = file(
          '/workspace/project/lib/helper.dart',
          text: 'clean helper\r\n',
        );
        final foreign = file(
          '/workspace/other/other.dart',
          root: '/workspace/other',
          text: 'foreign',
        );
        final nestedOwner = file(
          '/workspace/project/nested/foreign.dart',
          root: '/workspace/project/nested',
          text: 'another owner',
        );
        final misleadingOwner = file(
          '/workspace/project/foreign.dart',
          root: '/workspace/other',
          text: 'another owner at selected path',
        );

        final snapshot = captureInteropProjectSnapshot(
          projectRoot: '/workspace/project',
          entry: main.path,
          openFiles: [main, helper, foreign, nestedOwner, misleadingOwner],
        );

        expect(snapshot.entry, 'main.dart');
        expect(snapshot.overlays, <String, List<int>>{
          'main.dart': utf8.encode('unsaved entry\r\n'),
          'lib/helper.dart': utf8.encode('clean helper\r\n'),
        });
        expect(main.dirty, isTrue);
        expect(helper.dirty, isFalse);
      },
    );

    test('normalizes roots, entries and buffers using POSIX semantics', () {
      final open = file(
        '/workspace/project/src/../源码//main.dart',
        root: '/workspace/./project/nested/..',
        text: 'source',
      );

      for (final entry in <String>[
        '/workspace/project/源码/./main.dart',
        './src/../源码/main.dart',
      ]) {
        final snapshot = captureInteropProjectSnapshot(
          projectRoot: '/workspace/unused/../project//',
          entry: entry,
          openFiles: [open],
        );

        expect(snapshot.projectRoot, '/workspace/project');
        expect(snapshot.entry, '源码/main.dart');
        expect(snapshot.overlays, <String, List<int>>{
          '源码/main.dart': utf8.encode('source'),
        });
      }
    });

    test('accepts a disk-only entry without reading or requiring it', () {
      final snapshot = captureInteropProjectSnapshot(
        projectRoot: '/missing/qfli-snapshot-project',
        entry: 'unopened/main.dart',
        openFiles: const <OpenFile>[],
      );

      expect(snapshot.projectRoot, '/missing/qfli-snapshot-project');
      expect(snapshot.entry, 'unopened/main.dart');
      expect(snapshot.overlays, isEmpty);
    });

    test('excludes historical versions even when they share a live path', () {
      final live = file('/workspace/project/main.dart', text: 'current');
      final history = file(
        live.path,
        text: 'historical version',
        readOnly: true,
      );
      final historyOnly = file(
        '/workspace/project/old.dart',
        text: 'history only',
        readOnly: true,
      );

      for (final files in <List<OpenFile>>[
        [history, live, historyOnly],
        [live, history, historyOnly],
      ]) {
        final snapshot = captureInteropProjectSnapshot(
          projectRoot: '/workspace/project',
          entry: live.path,
          openFiles: files,
        );

        expect(snapshot.overlays, <String, List<int>>{
          'main.dart': utf8.encode('current'),
        });
      }
    });

    test('preserves CRLF and each buffer encoding', () {
      final latin1 = file(
        '/workspace/project/latin1.txt',
        text: 'café\r\n',
        encoding: 'Latin-1',
      );
      final utf16 = file(
        '/workspace/project/utf16.txt',
        text: '中\r\n',
        encoding: 'UTF-16 LE',
      );
      final gbk = file(
        '/workspace/project/gbk.txt',
        text: '中文\r\n',
        encoding: 'GBK',
      );

      final snapshot = captureInteropProjectSnapshot(
        projectRoot: '/workspace/project',
        entry: latin1.path,
        openFiles: [latin1, utf16, gbk],
      );

      expect(snapshot.overlays['latin1.txt'], <int>[
        0x63,
        0x61,
        0x66,
        0xe9,
        0x0d,
        0x0a,
      ]);
      expect(snapshot.overlays['utf16.txt'], <int>[
        0x2d,
        0x4e,
        0x0d,
        0x00,
        0x0a,
        0x00,
      ]);
      expect(snapshot.overlays['gbk.txt'], <int>[
        0xd6,
        0xd0,
        0xce,
        0xc4,
        0x0d,
        0x0a,
      ]);
      expect(snapshot.overlayBytes, 18);
    });

    test('freezes text and encoding while collecting, before encoding', () {
      final first = file(
        '/workspace/project/first.txt',
        text: 'café',
        encoding: 'Latin-1',
      );
      final second = file('/workspace/project/second.txt', text: 'second');
      Iterable<OpenFile> files() sync* {
        yield first;
        first.controller.text = 'later';
        first.encoding = 'UTF-16 LE';
        yield second;
      }

      final snapshot = captureInteropProjectSnapshot(
        projectRoot: '/workspace/project',
        entry: first.path,
        openFiles: files(),
      );

      expect(snapshot.overlays['first.txt'], <int>[0x63, 0x61, 0x66, 0xe9]);
      expect(snapshot.overlays['second.txt'], utf8.encode('second'));
    });

    test('collects every selected buffer before an encoding failure', () {
      final first = file(
        '/workspace/project/first.txt',
        text: '中',
        encoding: 'Latin-1',
      );
      final second = file('/workspace/project/second.txt');
      var collectedAll = false;
      Iterable<OpenFile> files() sync* {
        yield first;
        yield second;
        collectedAll = true;
      }

      expect(
        () => captureInteropProjectSnapshot(
          projectRoot: '/workspace/project',
          entry: first.path,
          openFiles: files(),
        ),
        throwsArgumentError,
      );
      expect(collectedAll, isTrue);
    });

    test('returned bytes survive later edits and reject mutations', () {
      final open = file('/workspace/project/main.dart', text: 'captured');
      final files = <OpenFile>[open];
      final snapshot = captureInteropProjectSnapshot(
        projectRoot: '/workspace/project',
        entry: open.path,
        openFiles: files,
      );

      open.controller.text = 'later';
      open.encoding = 'UTF-16 BE';
      files.clear();

      expect(snapshot.overlays['main.dart'], utf8.encode('captured'));
      expect(
        () => snapshot.overlays['main.dart']![0] = 0,
        throwsUnsupportedError,
      );
      expect(
        () => snapshot.overlays['other.dart'] = <int>[],
        throwsUnsupportedError,
      );
    });

    test('coalesces equivalent aliases and rejects conflicting buffers', () {
      final first = file('/workspace/project/main.dart', text: 'same');
      final alias = file('/workspace/project/lib/../main.dart', text: 'same');
      final snapshot = captureInteropProjectSnapshot(
        projectRoot: '/workspace/project',
        entry: first.path,
        openFiles: [first, alias],
      );

      expect(snapshot.overlays, <String, List<int>>{
        'main.dart': utf8.encode('same'),
      });
      alias.controller.text = 'conflicting';
      expect(
        () => captureInteropProjectSnapshot(
          projectRoot: '/workspace/project',
          entry: first.path,
          openFiles: [first, alias],
        ),
        throwsFormatException,
      );
      alias.controller.text = 'same';
      alias.encoding = 'Latin-1';
      expect(
        () => captureInteropProjectSnapshot(
          projectRoot: '/workspace/project',
          entry: first.path,
          openFiles: [first, alias],
        ),
        throwsFormatException,
      );
    });

    test('rejects entries outside the root or outside the path contract', () {
      for (final entry in <String>[
        '',
        '.',
        '/workspace/project',
        '../other/main.dart',
        '/workspace/project-other/main.dart',
        '/workspace/project/main.dart\u0000',
        r'lib\main.dart',
        r'C:\project\main.dart',
        '\ud800.dart',
        '${List<String>.filled(241, 'a').join()}.dart',
        '${List<String>.filled(65, 'a').join('/')}.dart',
      ]) {
        expect(
          () => captureInteropProjectSnapshot(
            projectRoot: '/workspace/project',
            entry: entry,
            openFiles: const <OpenFile>[],
          ),
          throwsFormatException,
          reason: 'Must reject entry code units ${entry.codeUnits}',
        );
      }
    });

    test('rejects selected-owner buffers with invalid paths', () {
      for (final path in <String>[
        'relative.dart',
        '/workspace/project',
        '/workspace/project/../other/main.dart',
        '/workspace/project-other/main.dart',
        '/workspace/project/main.dart\u0000',
        '/workspace/project/lib\\main.dart',
        '/workspace/project/\ud800.dart',
      ]) {
        final open = file(path);
        expect(
          () => captureInteropProjectSnapshot(
            projectRoot: '/workspace/project',
            entry: 'main.dart',
            openFiles: [open],
          ),
          throwsFormatException,
          reason: 'Must reject buffer path code units ${path.codeUnits}',
        );
      }
    });

    test('rejects roots outside the absolute POSIX path contract', () {
      for (final root in <String>[
        '',
        'workspace/project',
        r'C:\workspace\project',
        '/workspace/\u0000project',
        '/workspace/\ud800',
      ]) {
        expect(
          () => captureInteropProjectSnapshot(
            projectRoot: root,
            entry: 'main.dart',
            openFiles: const <OpenFile>[],
          ),
          throwsFormatException,
        );
      }
    });
  });
}
