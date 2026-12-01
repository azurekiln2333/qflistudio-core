import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/session/agent_session.dart';

// Source-only regressions for the real file store. Execute on GitHub Actions,
// not on a developer machine. No elapsed-time assertions or synthetic benchmarks.
void main() {
  const boundaryBlockSize = 256;
  for (final tailPadding in [0, 1, boundaryBlockSize - 1, boundaryBlockSize]) {
    test(
      'reverse paging preserves newline boundaries with $tailPadding tail bytes',
      () async {
        final fixture = await _createFixture(blockSize: boundaryBlockSize);
        final messages = [
          _message('m0', 'First line'),
          _message('m1', 'Middle line'),
          _message('m2', 'Last line'),
        ];
        final history = <Map<String, Object?>>[
          {'role': 'user', 'content': 'Question'},
          {'role': 'assistant', 'content': 'Answer'},
        ];
        final rows = [
          _paddedRow({'t': 'm', 'v': messages[0]}, boundaryBlockSize - 1),
          _paddedRow({'t': 'hs', 'v': history}, boundaryBlockSize - 1),
          _paddedRow({'t': 'm', 'v': messages[1]}, boundaryBlockSize - 1),
          _paddedRow({'t': 'm', 'v': messages[2]}, boundaryBlockSize - 1),
        ];
        await fixture.replaceRows(rows, suffix: ' ' * tailPadding);

        // Rows plus their LF occupy exactly one block. The suffix moves the
        // last LF to the right edge, adjacent to it, the left edge, or just
        // beyond a whole newline-free block, respectively.
        final bytes = await fixture.file.readAsBytes();
        final lastNewline = bytes.length - tailPadding - 1;
        expect(bytes[lastNewline], 0x0A);
        expect(
          (lastNewline - bytes.length + boundaryBlockSize) % boundaryBlockSize,
          boundaryBlockSize - 1 - tailPadding % boundaryBlockSize,
        );
        for (var index = 0; index < rows.length; index++) {
          final rowEnd = lastNewline - index * boundaryBlockSize;
          expect(bytes[rowEnd], 0x0A);
          expect(bytes[rowEnd - boundaryBlockSize + 1], 0x7B);
        }
        await _expectEquivalentReads(fixture, messages, history, pageSize: 1);
      },
    );
  }

  for (final blockSize in [1, 7, 31]) {
    test('UTF-8 and CRLF survive $blockSize-byte reverse blocks', () async {
      final fixture = await _createFixture(blockSize: blockSize);
      final messages = [
        _message('m0', 'First \u{1f9f0} \u4e2d\u6587\nsecond displayed line'),
        _message('m1', '\u03b1\u03b2\u03b3 \u{1f600} last message'),
      ];
      final history = <Map<String, Object?>>[
        {'role': 'user', 'content': '\u4e2d\u6587 \u{1f9f0}'},
        {'role': 'assistant', 'content': '\u03b1\u03b2\u03b3'},
      ];
      await fixture.replaceRows(
        [
          '',
          jsonEncode({'t': 'm', 'v': messages[0]}),
          ' \t ',
          // Reordered keys and leading whitespace require the real decoder.
          ' \t${jsonEncode({'v': messages[1], 't': 'm'})}',
          jsonEncode({'t': 'hs', 'v': history}),
        ],
        newline: '\r\n',
        trailingNewline: false,
      );

      await _expectEquivalentReads(fixture, messages, history, pageSize: 1);
    });
  }

  test(
    'multi-MB history between pages does not hide an oversized message',
    () async {
      final fixture = await _createFixture();
      final largeMessage =
          'message-start|${'\u{1f600}' * (280 * 1024)}|message-end';
      final largeHistory =
          'history-start|${'h' * (2 * 1024 * 1024)}|history-end';
      final messages = [
        _message('m0', 'Oldest'),
        {
          ..._message('m1', largeMessage),
          'sourceText': largeMessage,
          'attachedPaths': ['notes/original.txt'],
          'futureMetadata': {'retained': true},
        },
        for (var index = 2; index < 7; index++)
          _message('m$index', 'Message $index'),
      ];
      final history = <Map<String, Object?>>[
        {'role': 'user', 'content': 'Read the file'},
        {
          'role': 'assistant',
          'tool_calls': [
            {
              'id': 'tool-large',
              'type': 'function',
              'function': {
                'name': 'read_file',
                'arguments': '{"path":"notes"}',
              },
            },
          ],
        },
        {'role': 'tool', 'tool_call_id': 'tool-large', 'content': largeHistory},
      ];
      final historyRow = jsonEncode({'t': 'hs', 'v': history});
      expect(utf8.encode(largeMessage).length, greaterThan(1024 * 1024));
      expect(utf8.encode(historyRow).length, greaterThan(2 * 1024 * 1024));
      await fixture.replaceRows([
        jsonEncode({'t': 'm', 'v': messages[0]}),
        jsonEncode({'t': 'm', 'v': messages[1]}),
        jsonEncode({
          't': 'hs',
          'v': [
            {'role': 'assistant', 'content': 'Superseded snapshot'},
          ],
        }),
        for (var index = 2; index < 6; index++)
          jsonEncode({'t': 'm', 'v': messages[index]}),
        historyRow,
        jsonEncode({'t': 'm', 'v': messages[6]}),
      ]);

      // Paging must cross the big snapshot, not treat a byte/line limit as EOF.
      // The full oversized message and original attachment metadata must survive.
      await _expectEquivalentReads(fixture, messages, history, pageSize: 2);
    },
  );

  test('a valid final message is read without a trailing newline', () async {
    final fixture = await _createFixture(blockSize: 17);
    final messages = [
      _message('m0', 'First'),
      _message('m1', 'Complete final record \u{1f9f0}'),
    ];
    final history = <Map<String, Object?>>[
      {'role': 'user', 'content': 'Question'},
      {'role': 'assistant', 'content': 'Answer'},
    ];
    await fixture.replaceRows([
      jsonEncode({'t': 'm', 'v': messages[0]}),
      jsonEncode({'t': 'hs', 'v': history}),
      jsonEncode({'t': 'm', 'v': messages[1]}),
    ], trailingNewline: false);

    await _expectEquivalentReads(fixture, messages, history, pageSize: 1);
  });

  for (final newestIsEmpty in [false, true]) {
    test('partial and unknown records preserve the newest valid '
        '${newestIsEmpty ? 'empty' : 'nonempty'} snapshot', () async {
      final fixture = await _createFixture();
      final messages = [
        _message('m0', 'Before malformed record'),
        _message('m1', 'Reordered message \u4e2d\u6587'),
        _message('m2', 'After unknown record'),
      ];
      final history = <Map<String, Object?>>[
        if (!newestIsEmpty)
          {'role': 'assistant', 'content': 'Newest valid snapshot'},
      ];
      await fixture.replaceRows([
        jsonEncode({'t': 'm', 'v': messages[0]}),
        jsonEncode({
          't': 'hs',
          'v': [
            {'role': 'assistant', 'content': 'Do not fall back this far'},
          ],
        }),
        '{"t":"m","v":{"id":"unfinished",',
        ' ${jsonEncode({'v': messages[1], 't': 'm'})}',
        jsonEncode({
          't': 'future_record',
          'v': {'text': '{"t":"m","v":{"id":"not-a-message"}}'},
        }),
        // Escaped property names are valid JSON, not a canonical prefix.
        '{"\\u0074":"hs","v":${jsonEncode(history)}}',
        jsonEncode({'t': 'm', 'v': messages[2]}),
        '{"t":"hs","v":[{"role":"assistant","content":"'
            '${'z' * (300 * 1024)}',
      ], trailingNewline: false);

      await _expectEquivalentReads(fixture, messages, history, pageSize: 2);

      // Recovery appends a newline after the partial record. It must not glue
      // the new message onto that bad line or resurrect its incomplete ID.
      final appended = _message('m3', 'Appended after interrupted write');
      await fixture.store.appendMessage(fixture.sessionId, appended);
      await fixture.store.flush();
      await _expectEquivalentReads(
        fixture,
        [...messages, appended],
        history,
        pageSize: 2,
      );
    });
  }
}

Map<String, Object?> _message(String id, String text) => {
  'id': id,
  'role': 'user',
  'text': text,
};

String _paddedRow(Map<String, Object?> record, int bytes) {
  final row = jsonEncode(record);
  final size = utf8.encode(row).length;
  expect(size, lessThanOrEqualTo(bytes));
  return '$row${' ' * (bytes - size)}';
}

Future<_TailFixture> _createFixture({int blockSize = 64 * 1024}) async {
  final root = await Directory.systemTemp.createTemp('local-store-tail-');
  final store = FileAgentSessionStore(root: root, blockSize: blockSize);
  addTearDown(() async {
    await store.migrationDone;
    await store.flush();
    store.dispose();
    await root.delete(recursive: true);
  });
  await store.load();
  await store.migrationDone;
  final meta = await store.create('fixture-project', title: 'Tail fixture');
  await store.flush();
  final file = File(p.join(root.path, '${meta.id}.jsonl'));
  final header = (await file.readAsString()).trim();
  return _TailFixture(store, meta.id, file, header);
}

class _TailFixture {
  const _TailFixture(this.store, this.sessionId, this.file, this.header);

  final FileAgentSessionStore store;
  final String sessionId;
  final File file;
  final String header;

  Future<void> replaceRows(
    List<String> rows, {
    String newline = '\n',
    bool trailingNewline = true,
    String suffix = '',
  }) async {
    await file.writeAsString(
      '${[header, ...rows].join(newline)}'
      '${trailingNewline ? newline : ''}$suffix',
      flush: true,
    );
  }
}

Future<void> _expectEquivalentReads(
  _TailFixture fixture,
  List<Map<String, Object?>> messages,
  List<Map<String, Object?>> history, {
  required int pageSize,
}) async {
  final original = await fixture.file.readAsBytes();
  final store = fixture.store;
  final id = fixture.sessionId;
  final reconstructed = <Map<String, Object?>>[];
  var end = messages.length;
  var page = await store.readTail(id, limit: pageSize);
  while (true) {
    final start = end > pageSize ? end - pageSize : 0;
    expect(page.messages, equals(messages.sublist(start, end)));
    expect(page.hasEarlier, start > 0);
    reconstructed.insertAll(0, page.messages);
    if (start == 0) break;
    end = start;
    page = await store.readBefore(
      id,
      beforeId: page.messages.first['id']! as String,
      limit: pageSize,
    );
  }
  expect(reconstructed, equals(messages));
  final beforeFirst = await store.readBefore(
    id,
    beforeId: messages.first['id']! as String,
    limit: pageSize,
  );
  expect(beforeFirst.messages, isEmpty);
  expect(beforeFirst.hasEarlier, isFalse);
  final missing = await store.readBefore(
    id,
    beforeId: 'missing-id',
    limit: pageSize,
  );
  expect(missing.messages, isEmpty);
  expect(missing.hasEarlier, isFalse);
  final allMessages = await store.readTail(id, limit: messages.length + 1);
  expect(allMessages.messages, equals(messages));
  expect(allMessages.hasEarlier, isFalse);
  expect(await store.readHistory(id), equals(history));
  expect(
    await fixture.file.readAsBytes(),
    equals(original),
    reason: 'Message paging and history lookup must not rewrite the source',
  );

  // Use the independent forward reader as a second oracle after all bounded
  // reads. Await maintenance first so read() cannot leave a background scan
  // racing the fixture cleanup; maintenance is never part of the paging path.
  await store.compactIfNeeded(id);
  final full = await store.read(id);
  expect(full.messages, equals(messages));
  expect(full.history, equals(history));
}
