// Source-only regressions. Execute only on GitHub-hosted runners.
// Files created below are synthetic runtime fixtures, never developer logs.
@Timeout(Duration(seconds: 20))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/local/codex_log_reader.dart';
import 'package:qfli_studio_core/harness/local/exact_local_transcript.dart';
import 'package:qfli_studio_core/harness/local/exact_source_resolver.dart';
import 'package:qfli_studio_core/harness/local/harness_provider.dart';
import 'package:qfli_studio_core/harness/local/pi_log_reader.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';

void main() {
  late Directory root;
  late File file;
  late _FixtureReader reader;
  String? leaseDiagnostic;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('agent-local-regression-');
    file = File(p.join(root.path, 'session.jsonl'));
    await file.writeAsString('');
    reader = _FixtureReader(rootPath: root.path);
  });

  tearDown(() async {
    if (leaseDiagnostic != null) print('lease-phase: $leaseDiagnostic teardown start');
    if (await root.exists()) await root.delete(recursive: true);
    if (leaseDiagnostic != null) print('lease-phase: $leaseDiagnostic teardown done');
    leaseDiagnostic = null;
  });

  group('bounded local reader pages', () {
    test('recent page has bounded I/O and preserves source order', () async {
      await file.writeAsString(
        [
          for (var index = 0; index < 40; index++)
            _row(['row-$index'], padding: 'x' * 400),
        ].join(),
      );
      expect(await file.length(), greaterThan(2048));

      final page = await reader.readPage(file.path, limit: 3, maxBytes: 2048);

      expect(_texts(page.events), ['row-37', 'row-38', 'row-39']);
      expect(page.hasEarlier, isTrue);
      expect(page.beforeCursor, isNotNull);
      expect(page.liveCursor, isNotNull);
      expect(page.bytesRead, inInclusiveRange(1, 2048));
      expect(page.recordsRead, inInclusiveRange(1, 8));
    });

    test(
      'exclusive paging retains every part of a multi-event record',
      () async {
        await file.writeAsString(
          _row(['part-0', 'part-1', 'part-2', 'part-3', 'part-4']),
        );
        final expected = reader.parseRecord(
          (await file.readAsString()).trim(),
          logSessionId(reader.providerId, file.path, rootPath: root.path),
          0,
        );
        final events = <TranscriptEvent>[];
        final cursors = <String>{};
        var page = await reader.readPage(file.path, limit: 2);

        for (var attempt = 0; attempt < 8; attempt++) {
          expect(page.events.length, lessThanOrEqualTo(2));
          events.insertAll(0, page.events);
          if (!page.hasEarlier) break;
          final cursor = page.beforeCursor;
          expect(cursor, isNotNull);
          expect(
            cursors.add(cursor!),
            isTrue,
            reason: 'Earlier cursor must advance.',
          );
          page = await reader.readPage(
            file.path,
            limit: 2,
            beforeCursor: cursor,
          );
        }

        expect(page.hasEarlier, isFalse);
        expect(_texts(events), _texts(expected));
        expect(
          events.map((event) => event.id),
          expected.map((event) => event.id),
        );
        expect(
          events.map((event) => event.id).toSet(),
          hasLength(expected.length),
        );
      },
    );

    test(
      'page cursors reject another exact path and another provider',
      () async {
        await file.writeAsString(_row(['a']) + _row(['b']) + _row(['c']));
        final otherFile = File(p.join(root.path, 'other', 'session.jsonl'));
        await otherFile.parent.create();
        await otherFile.writeAsString(await file.readAsString());
        final page = await reader.readPage(file.path, limit: 1);
        expect(page.beforeCursor, isNotNull);

        await expectLater(
          reader.readPage(otherFile.path, beforeCursor: page.beforeCursor),
          throwsA(isA<FormatException>()),
        );
        final otherProvider = _FixtureReader(
          rootPath: root.path,
          providerId: 'other',
        );
        await expectLater(
          otherProvider.readPage(file.path, beforeCursor: page.beforeCursor),
          throwsA(isA<FormatException>()),
        );
        await expectLater(
          reader.readPage(file.path, beforeCursor: 'not-an-opaque-cursor'),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'a valid final record without LF has stable IDs across a later LF',
      () async {
        final row = _row(['last \u{1f600}'], newline: false);
        await file.writeAsString(row);
        final first = await reader.readPage(file.path, limit: 2);
        expect(_texts(first.events), ['last \u{1f600}']);

        await file.writeAsString('\n', mode: FileMode.append);
        final second = await reader.readPage(file.path, limit: 2);
        expect(_texts(second.events), ['last \u{1f600}']);
        expect(second.events.single.id, first.events.single.id);
      },
    );

    test(
      'a byte window beginning immediately after LF retains that complete row',
      () async {
        final rows = [
          _row(['a']),
          _row(['b']),
          _row(['c']),
        ];
        await file.writeAsString(rows.join());
        final page = await reader.readPage(
          file.path,
          limit: 2,
          maxBytes: utf8.encode(rows[1] + rows[2]).length,
        );
        expect(_texts(page.events), ['b', 'c']);
        expect(page.hasEarlier, isTrue);
      },
    );

    test(
      'empty metadata-only windows advance until older events are reachable',
      () async {
        await file.writeAsString(
          [
            _row(['oldest']),
            for (var index = 0; index < 24; index++)
              '${jsonEncode({'metadata': index, 'padding': 'x' * 80})}\n',
            _row(['newest']),
          ].join(),
        );
        final events = <TranscriptEvent>[];
        final cursors = <String>{};
        var sawEmptyEarlier = false;
        var page = await reader.readPage(file.path, limit: 1, maxBytes: 256);
        for (var attempt = 0; attempt < 64; attempt++) {
          expect(page.bytesRead, lessThanOrEqualTo(256));
          if (page.events.isEmpty && page.hasEarlier) sawEmptyEarlier = true;
          events.insertAll(0, page.events);
          if (!page.hasEarlier) break;
          expect(page.beforeCursor, isNotNull);
          expect(cursors.add(page.beforeCursor!), isTrue);
          page = await reader.readPage(
            file.path,
            limit: 1,
            maxBytes: 256,
            beforeCursor: page.beforeCursor,
          );
        }
        expect(page.hasEarlier, isFalse);
        expect(sawEmptyEarlier, isTrue);
        expect(_texts(events), ['oldest', 'newest']);
      },
    );

    test(
      'oversized records are explicit and cannot hide older messages',
      () async {
        await file.writeAsString(
          _row(['before']) +
              _row(['unavailable'], padding: 'x' * (kLogTailBytes + 1024)),
        );
        var page = await reader.readPage(file.path, limit: 2);
        final events = <TranscriptEvent>[];
        final cursors = <String>{};
        for (var attempt = 0; attempt < 32; attempt++) {
          expect(page.bytesRead, lessThanOrEqualTo(kLogTailBytes));
          events.insertAll(0, page.events);
          if (!page.hasEarlier) break;
          expect(page.beforeCursor, isNotNull);
          expect(cursors.add(page.beforeCursor!), isTrue);
          page = await reader.readPage(
            file.path,
            limit: 2,
            beforeCursor: page.beforeCursor,
          );
        }
        expect(page.hasEarlier, isFalse);
        expect(_texts(events), contains('before'));
        final markers = events.where(
          (event) => event.conversationEvent?.rawKind == 'oversizedRecord',
        );
        expect(markers, isNotEmpty);
        for (final marker in markers) {
          expect(marker.conversationEvent!.kind, AgentEventKind.unknown);
          expect(marker.conversationEvent!.detailsAvailable, isFalse);
          expect(marker.conversationEvent!.summary, isNotEmpty);
        }
      },
    );

    test(
      'supported-source read errors are not an empty successful page',
      () async {
        await file.delete();
        await expectLater(
          reader.readPage(file.path),
          throwsA(isA<FileSystemException>()),
        );
      },
    );
  });

  group('incremental local reader continuations', () {
    test(
      'page live cursor captures appends without re-decoding history',
      () async {
        await file.writeAsString(_row(['history']));
        final page = await reader.readPage(file.path);
        expect(page.liveCursor, isNotNull);
        await file.writeAsString(_row(['after-page']), mode: FileMode.append);

        final delta = await reader.readDelta(file.path, page.liveCursor!);
        expect(_texts(delta.events), ['after-page']);
        expect(delta.reset, isFalse);
        expect(delta.hasMore, isFalse);
        var cursor = delta.cursor;
        for (var poll = 0; poll < 3; poll++) {
          final unchanged = await reader.readDelta(file.path, cursor);
          expect(unchanged.events, isEmpty);
          expect(unchanged.bytesRead, 0);
          expect(unchanged.recordsRead, 0);
          expect(unchanged.hasMore, isFalse);
          expect(unchanged.reset, isFalse);
          cursor = unchanged.cursor;
        }
      },
    );

    test(
      'small forward budgets preserve carry and all multi-record parts',
      () async {
        await file.writeAsString(
          [
            _row(['a-0', 'a-1', 'a-2', 'a-3', 'a-4']),
            _row(['b-0', 'b-1', 'b-2']),
            _row(['c-0']),
          ].join(),
        );
        final cursor = await reader.startDelta(file.path, fromOffset: 0);
        final result = await _drain(
          reader,
          file.path,
          cursor,
          maxBytes: 37,
          maxRecords: 2,
        );

        expect(_texts(result.events), [
          'a-0',
          'a-1',
          'a-2',
          'a-3',
          'a-4',
          'b-0',
          'b-1',
          'b-2',
          'c-0',
        ]);
        expect(result.events.map((event) => event.id).toSet(), hasLength(9));
        final unchanged = await reader.readDelta(file.path, result.cursor);
        expect(unchanged.events, isEmpty);
        expect(unchanged.recordsRead, 0);
      },
    );

    test(
      'partial JSON and split UTF-8 survive append without replacement text',
      () async {
        final bytes = utf8.encode(_row(['before \u4e2d \u{1f600} after']));
        final emojiStart = bytes.indexOf(0xf0);
        expect(emojiStart, greaterThan(0));
        final split = emojiStart + 2;
        await file.writeAsBytes(bytes.sublist(0, split));
        final initial = await reader.startDelta(file.path, fromOffset: 0);
        final incomplete = await _drain(
          reader,
          file.path,
          initial,
          maxBytes: 11,
        );
        expect(incomplete.events, isEmpty);

        await file.writeAsBytes(bytes.sublist(split), mode: FileMode.append);
        final completed = await _drain(
          reader,
          file.path,
          incomplete.cursor,
          maxBytes: 11,
        );
        expect(_texts(completed.events), ['before \u4e2d \u{1f600} after']);
        expect(_texts(completed.events).single, isNot(contains('\ufffd')));
        final unchanged = await reader.readDelta(file.path, completed.cursor);
        expect(unchanged.events, isEmpty);
      },
    );

    test(
      'valid JSON at EOF is emitted once even when LF arrives later',
      () async {
        await file.writeAsString(_row(['first'], newline: false));
        final cursor = await reader.startDelta(file.path, fromOffset: 0);
        final first = await _drain(reader, file.path, cursor);
        expect(_texts(first.events), ['first']);
        final unchanged = await reader.readDelta(file.path, first.cursor);
        expect(unchanged.events, isEmpty);

        await file.writeAsString(
          '\n${_row(['second'])}',
          mode: FileMode.append,
        );
        final second = await _drain(reader, file.path, unchanged.cursor);
        expect(_texts(second.events), ['second']);
        expect(second.events.single.id, isNot(first.events.single.id));
      },
    );

    test(
      'a record-limited burst drains after writes stop even when its byte budget fits',
      () async {
        final initial = await reader.startDelta(file.path, fromOffset: 0);
        await file.writeAsString(
          [
            for (var index = 0; index < 12; index++) _row(['buffered-$index']),
          ].join(),
        );
        final first = await reader.readDelta(
          file.path,
          initial,
          maxBytes: 4096,
          maxRecords: 1,
        );
        expect(first.bytesRead, inInclusiveRange(1, await file.length()));
        expect(first.recordsRead, inInclusiveRange(0, 1));
        expect(
          first.hasMore,
          isTrue,
          reason: 'Unread or buffered rows are still work.',
        );
        final remaining = await _drain(
          reader,
          file.path,
          first.cursor,
          maxBytes: 4096,
          maxRecords: 1,
        );
        expect(_texts([...first.events, ...remaining.events]), [
          for (var index = 0; index < 12; index++) 'buffered-$index',
        ]);
      },
    );

    test(
      'a page retains valid UTF-8 but incomplete JSON until append completes it',
      () async {
        await file.writeAsString('${_row(['history'])}{"parts":["unfinished');
        final page = await reader.readPage(file.path);
        expect(_texts(page.events), ['history']);
        expect(page.liveCursor, isNotNull);
        await file.writeAsString(' value"]}\n', mode: FileMode.append);
        final completed = await _drain(reader, file.path, page.liveCursor!);
        expect(_texts(completed.events), ['unfinished value']);
      },
    );

    test(
      'a page final record is not replayed by a later LF and append',
      () async {
        await file.writeAsString(_row(['shown-by-page'], newline: false));
        final page = await reader.readPage(file.path);
        expect(_texts(page.events), ['shown-by-page']);
        await file.writeAsString(
          '\n${_row(['new-only'])}',
          mode: FileMode.append,
        );
        final delta = await _drain(reader, file.path, page.liveCursor!);
        expect(_texts(delta.events), ['new-only']);
      },
    );

    test(
      'initial live cursor detects a larger replacement, not just truncation',
      () async {
        await file.writeAsString(_row(['old-a']) + _row(['old-b']));
        final oldPage = await reader.readPage(file.path, limit: 1);
        expect(oldPage.beforeCursor, isNotNull);
        await file.writeAsString(_row(['replacement'], padding: 'z' * 400));
        final reset = await reader.readDelta(file.path, oldPage.liveCursor!);
        expect(reset.reset, isTrue);
        expect(reset.events, isEmpty);
        await expectLater(
          reader.readPage(file.path, beforeCursor: oldPage.beforeCursor),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'oversized append state emits an explicit marker and retains later records',
      () async {
        final initial = await reader.startDelta(file.path, fromOffset: 0);
        await file.writeAsString(
          _row(['before']) +
              _row(['unavailable'], padding: 'x' * (kLogMaxLineChars + 1024)) +
              _row(['after']),
        );
        final result = await _drain(
          reader,
          file.path,
          initial,
          maxBytes: 64 * 1024,
        );
        expect(_texts(result.events), containsAllInOrder(['before', 'after']));
        final markers = result.events.where(
          (event) => event.conversationEvent?.rawKind == 'oversizedRecord',
        );
        expect(markers, hasLength(1));
        expect(markers.single.conversationEvent!.detailsAvailable, isFalse);
      },
    );

    test('malformed records do not hide later valid records', () async {
      await file.writeAsString(
        _row(['before']) + '{malformed}\n' + _row(['after']),
      );
      final cursor = await reader.startDelta(file.path, fromOffset: 0);
      final result = await _drain(reader, file.path, cursor, maxBytes: 29);
      expect(_texts(result.events), ['before', 'after']);
    });

    test(
      'a burst larger than the read budget drains exactly once in order',
      () async {
        final initial = await reader.startDelta(file.path, fromOffset: 0);
        await file.writeAsString(
          [
            for (var index = 0; index < 25; index++) _row(['append-$index']),
          ].join(),
          mode: FileMode.append,
        );
        final result = await _drain(
          reader,
          file.path,
          initial,
          maxBytes: 61,
          maxRecords: 2,
        );

        expect(_texts(result.events), [
          for (var index = 0; index < 25; index++) 'append-$index',
        ]);
        expect(result.events.map((event) => event.id).toSet(), hasLength(25));
        final unchanged = await reader.readDelta(file.path, result.cursor);
        expect(unchanged.events, isEmpty);
        expect(unchanged.bytesRead, 0);
      },
    );

    test('delta cursors reject path and provider substitution', () async {
      await file.writeAsString(_row(['one']));
      final initial = await reader.startDelta(file.path, fromOffset: 0);
      final other = File(p.join(root.path, 'another.jsonl'));
      await other.writeAsString(_row(['different']));
      await expectLater(
        reader.readDelta(other.path, initial),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        _FixtureReader(
          rootPath: root.path,
          providerId: 'different',
        ).readDelta(file.path, initial),
        throwsA(isA<FormatException>()),
      );
    });

    test('read failure leaves the old cursor retryable', () async {
      await file.writeAsString(_row(['old']));
      final page = await reader.readPage(file.path);
      final moved = await file.rename('${file.path}.saved');
      await expectLater(
        reader.readDelta(file.path, page.liveCursor!),
        throwsA(isA<FileSystemException>()),
      );
      await moved.rename(file.path);
      await file.writeAsString(_row(['after-retry']), mode: FileMode.append);
      final retry = await reader.readDelta(file.path, page.liveCursor!);
      expect(retry.reset, isFalse);
      expect(_texts(retry.events), ['after-retry']);
    });

    test(
      'a same-size middle rewrite resets delta without replaying events',
      () async {
        final bytes = await _writeMiddleRewrite(file);
        final page = await reader.readPage(file.path, limit: 2, maxBytes: 512);
        expect(page.liveCursor, isNotNull);
        expect(page.beforeCursor, isNotNull);

        final rewritten = await _rewriteMiddle(file, bytes);
        expect(rewritten.length, bytes.length);
        expect(rewritten.take(64), bytes.take(64));
        expect(
          rewritten.skip(rewritten.length - 64),
          bytes.skip(bytes.length - 64),
        );

        final reset = await reader.readDelta(file.path, page.liveCursor!);
        expect(reset.reset, isTrue);
        expect(reset.events, isEmpty);
      },
    );

    test(
      'a same-size middle rewrite rejects an old earlier-page cursor',
      () async {
        final bytes = await _writeMiddleRewrite(file);
        final page = await reader.readPage(file.path, limit: 2, maxBytes: 512);
        final beforeCursor = page.beforeCursor;
        expect(beforeCursor, isNotNull);

        final rewritten = await _rewriteMiddle(file, bytes);
        expect(rewritten.length, bytes.length);
        expect(rewritten.take(64), bytes.take(64));
        expect(
          rewritten.skip(rewritten.length - 64),
          bytes.skip(bytes.length - 64),
        );

        await expectLater(
          reader.readPage(
            file.path,
            limit: 2,
            maxBytes: 512,
            beforeCursor: beforeCursor,
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    for (final sameLength in [false, true]) {
      test(
        '${sameLength ? 'same-size replacement' : 'truncation'} fences the old generation',
        () async {
          await file.writeAsString(_row(['old-content']));
          final page = await reader.readPage(file.path);
          final replacement = _row([sameLength ? 'new-content' : 'new']);
          if (sameLength)
            expect(utf8.encode(replacement).length, await file.length());
          await file.writeAsString(replacement, flush: true);
          await file.setLastModified(DateTime.utc(2031, 1, 2));

          final reset = await reader.readDelta(file.path, page.liveCursor!);
          expect(reset.reset, isTrue);
          expect(_texts(reset.events), isNot(contains('old-content')));
          final reopened = await reader.readPage(file.path);
          expect(_texts(reopened.events), [sameLength ? 'new-content' : 'new']);
        },
      );
    }
  });

  group('independent exact transcript leases', () {
    test(
      'separate views retain stable IDs and detach only their own lease',
      () async {
        await file.writeAsString(
          [
                for (var index = 0; index < 6; index++)
                  jsonEncode(_piMessage('assistant', 'message-$index')),
              ].join('\n') +
              '\n',
        );
        final source = _piSource(file.path);
        final first = (await openExactLocalTranscript(
          source: source,
          info: _info(source),
        ))!;
        addTearDown(first.detach);
        final second = (await openExactLocalTranscript(
          source: source,
          info: _info(source),
        ))!;
        addTearDown(second.detach);
        expect(first, isNot(same(second)));
        expect(first.sessionIdentity.key, second.sessionIdentity.key);
        final firstPage = await first.readTranscriptPage(limit: 2);
        final secondPage = await second.readTranscriptPage(limit: 2);
        expect(_texts(firstPage.events), ['message-4', 'message-5']);
        expect(
          secondPage.events.map((event) => event.id),
          firstPage.events.map((event) => event.id),
        );
        final initial = await second.transcript!
            .take(secondPage.events.length)
            .toList();
        expect(
          initial.map((event) => event.id),
          secondPage.events.map((event) => event.id),
        );

        first.setViewActive(false);
        await first.detach();
        await first.detach();
        await expectLater(
          first.readTranscriptPage(),
          throwsA(isA<StateError>()),
        );
        final earlier = await second.loadEarlier();
        expect(_texts(earlier.events), [
          'message-0',
          'message-1',
          'message-2',
          'message-3',
        ]);
        expect(earlier.hasEarlier, isFalse);
        expect(second.hasEarlier, isFalse);
        expect(second.beforeCursor, isNull);
        expect(await file.exists(), isTrue);
      },
    );

    test(
      'Codex lease uses resolved path for I/O but retains original ID identity',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(
          root,
          uuid,
          uuid,
          'Codex exact body',
        );
        final source = _codexSource(uuid);
        final resolved = (await resolveExactLocalTranscriptSource(
          source: source,
          homeDirectory: root.path,
        ))!;
        final lease = ExactLocalTranscriptLease(
          reader: CodexLogReader(
            providerId: 'codex',
            rootPath: selected.parent.path,
          ),
          source: source,
          filePath: resolved.filePath,
          info: _info(source),
        );
        addTearDown(lease.detach);
        final page = await lease.readTranscriptPage(limit: 1);
        expect(_texts(page.events), ['Codex exact body']);
        expect(lease.info.source, source);
        expect(lease.info.sourceRef, uuid);
        expect(lease.sessionIdentity.sourceKind, 'id');
        expect(lease.sessionIdentity.sourceRef, uuid);
        expect(lease.sessionIdentity.sessionId, contains(uuid));
        expect(lease.sessionIdentity.sessionId, isNot(contains(selected.path)));
      },
    );

    test(
      'opaque lease cursors reject another exact tuple even for the same file',
      () async {
        await file.writeAsString(
          '${jsonEncode(_piMessage('user', 'old'))}\n'
          '${jsonEncode(_piMessage('assistant', 'new'))}\n',
        );
        final pathSource = _piSource(file.path);
        final fileSource = HarnessSessionSource(
          agent: 'pi',
          kind: 'file',
          source: 'local',
          value: file.path,
        );
        final first = (await openExactLocalTranscript(
          source: pathSource,
          info: _info(pathSource),
        ))!;
        addTearDown(first.detach);
        final second = (await openExactLocalTranscript(
          source: fileSource,
          info: _info(fileSource),
        ))!;
        addTearDown(second.detach);
        final page = await first.readTranscriptPage(limit: 1);
        expect(page.beforeCursor, isNotNull);
        expect(first.sessionIdentity.key, isNot(second.sessionIdentity.key));
        await expectLater(
          second.readTranscriptPage(beforeCursor: page.beforeCursor),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test('initial page and stream share one read and raw replay IDs', () async {
      final cursor = await reader.startDelta(file.path);
      final gate = Completer<LogTranscriptPage>();
      final scripted = _LeaseReader(
        root.path,
        const LogTranscriptPage(events: []),
      );
      scripted.onPage = (_, _) => gate.future;
      final lease = _lease(scripted, file.path);
      addTearDown(lease.detach);
      final delivered = <TranscriptEvent>[];
      final subscription = lease.transcript.listen(delivered.add);
      addTearDown(subscription.cancel);
      final opening = lease.readTranscriptPage();
      await pumpEventQueue();
      expect(scripted.pageCalls, hasLength(1));
      final event = const TranscriptEvent(
        id: 'raw-event',
        role: TranscriptRole.system,
        text: 'approval',
        requestId: 'raw-request',
        options: ['allow-once', 'deny'],
      );
      gate.complete(LogTranscriptPage(events: [event], liveCursor: cursor));
      final page = await opening;
      await pumpEventQueue();
      expect(scripted.pageCalls, hasLength(1));
      expect(page.events.single, same(event));
      expect(delivered, [event]);
      expect(delivered.single.requestId, 'raw-request');
      expect(delivered.single.options, ['allow-once', 'deny']);
    });

    test('a failed initial page remains retryable on the same lease', () async {
      final cursor = await reader.startDelta(file.path);
      final scripted = _LeaseReader(
        root.path,
        LogTranscriptPage(events: [], liveCursor: cursor),
      );
      scripted.onPage = (_, _) async =>
          throw FileSystemException('temporary read failure');
      final lease = _lease(scripted, file.path);
      addTearDown(lease.detach);
      await expectLater(
        lease.readTranscriptPage(),
        throwsA(isA<FileSystemException>()),
      );
      scripted.onPage = null;
      expect((await lease.readTranscriptPage()).events, isEmpty);
      expect(scripted.pageCalls, hasLength(2));
    });

    test('a late initial response cannot revive a detached lease', () async {
      final cursor = await reader.startDelta(file.path);
      final gate = Completer<LogTranscriptPage>();
      final scripted = _LeaseReader(
        root.path,
        const LogTranscriptPage(events: []),
      );
      scripted.onPage = (_, _) => gate.future;
      final lease = _lease(scripted, file.path);
      addTearDown(lease.detach);
      final opening = lease.readTranscriptPage();
      final assertion = expectLater(opening, throwsA(isA<StateError>()));
      await lease.detach();
      gate.complete(
        LogTranscriptPage(
          events: [
            const TranscriptEvent(
              id: 'stale',
              role: TranscriptRole.assistant,
              text: 'late',
            ),
          ],
          liveCursor: cursor,
        ),
      );
      await assertion;
      expect(lease.beforeCursor, isNull);
      expect(lease.hasEarlier, isFalse);
    });

    testWidgets('hidden and detached leases do not stop another view polling', (
      tester,
    ) async {
      leaseDiagnostic = 'independent';
      print('lease-phase: independent cursor start');
      final cursor = (await tester.runAsync(
        () => reader.startDelta(file.path),
      ))!;
      print('lease-phase: independent cursor ready');
      final firstReader = _LeaseReader(
        root.path,
        LogTranscriptPage(events: [], liveCursor: cursor),
      );
      final secondReader = _LeaseReader(
        root.path,
        LogTranscriptPage(events: [], liveCursor: cursor),
      );
      final first = _lease(
        firstReader,
        file.path,
        pollInterval: const Duration(milliseconds: 10),
      );
      final second = _lease(
        secondReader,
        file.path,
        pollInterval: const Duration(milliseconds: 10),
      );
      addTearDown(first.detach);
      addTearDown(second.detach);
      final firstSubscription = first.transcript.listen((_) {});
      final secondSubscription = second.transcript.listen((_) {});
      addTearDown(firstSubscription.cancel);
      addTearDown(secondSubscription.cancel);
      print('lease-phase: independent pump start');
      await tester.pump();
      await tester.pump(Duration.zero);
      print('lease-phase: independent first poll ready');
      expect(firstReader.deltaCalls, greaterThan(0));
      expect(secondReader.deltaCalls, greaterThan(0));
      first.setViewActive(false);
      final firstCount = firstReader.deltaCalls;
      final secondCount = secondReader.deltaCalls;
      await tester.pump(const Duration(milliseconds: 25));
      expect(firstReader.deltaCalls, firstCount);
      expect(secondReader.deltaCalls, greaterThan(secondCount));

      print('lease-phase: independent resume start');
      first.setViewActive(true);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(firstReader.deltaCalls, greaterThan(firstCount));
      print('lease-phase: independent detach start');
      await first.detach();
      print('lease-phase: independent detach done');
      final detachedCount = firstReader.deltaCalls;
      final stillActiveCount = secondReader.deltaCalls;
      await tester.pump(const Duration(milliseconds: 25));
      expect(firstReader.deltaCalls, detachedCount);
      expect(secondReader.deltaCalls, greaterThan(stillActiveCount));
      print('lease-phase: independent cancel first');
      await firstSubscription.cancel();
      print('lease-phase: independent cancel second');
      await secondSubscription.cancel();
      print('lease-phase: independent detach second');
      await second.detach();
      print('lease-phase: independent body done');
    }, timeout: const Timeout(Duration(seconds: 45)));

    testWidgets('hiding during an in-flight delta preserves its final batch', (
      tester,
    ) async {
      leaseDiagnostic = 'in-flight';
      print('lease-phase: in-flight cursor start');
      final cursor = (await tester.runAsync(
        () => reader.startDelta(file.path),
      ))!;
      print('lease-phase: in-flight cursor ready');
      final gate = Completer<LogTranscriptDelta>();
      final scripted = _LeaseReader(
        root.path,
        LogTranscriptPage(events: [], liveCursor: cursor),
      );
      scripted.onDelta = (_) => gate.future;
      final lease = _lease(
        scripted,
        file.path,
        pollInterval: const Duration(milliseconds: 10),
      );
      addTearDown(lease.detach);
      final delivered = <TranscriptEvent>[];
      final subscription = lease.transcript.listen(delivered.add);
      addTearDown(subscription.cancel);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(scripted.deltaCalls, 1);
      lease.setViewActive(false);
      gate.complete(
        LogTranscriptDelta(
          events: [
            const TranscriptEvent(
              id: 'final',
              role: TranscriptRole.assistant,
              text: 'final output',
            ),
          ],
          cursor: cursor,
        ),
      );
      await tester.pump();
      expect(_texts(delivered), ['final output']);
      await tester.pump(const Duration(seconds: 1));
      expect(scripted.deltaCalls, 1);
      await subscription.cancel();
      await lease.detach();
      print('lease-phase: in-flight body done');
    }, timeout: const Timeout(Duration(seconds: 45)));
  });

  group('Pi selected branch fidelity', () {
    test(
      'paging follows the active leaf ancestry, not physical append order',
      () async {
        final rows = [
          {'type': 'session', 'id': 'session', 'cwd': '/same/cwd'},
          _piEntry('root', null, 'user', 'root question'),
          _piEntry('abandoned', 'root', 'assistant', 'abandoned sibling'),
          _piEntry('chosen-user', 'root', 'user', 'chosen branch prompt'),
          _piEntry(
            'chosen-leaf',
            'chosen-user',
            'assistant',
            'chosen branch answer',
          ),
        ];
        await file.writeAsString('${rows.map(jsonEncode).join('\n')}\n');
        final pi = PiLogReader(providerId: 'pi', rootPath: root.path);
        final all = <TranscriptEvent>[];
        final cursors = <String>{};
        var page = await pi.readPage(file.path, limit: 1);
        for (var attempt = 0; attempt < 16; attempt++) {
          all.insertAll(0, page.events);
          if (!page.hasEarlier) break;
          expect(page.beforeCursor, isNotNull);
          expect(cursors.add(page.beforeCursor!), isTrue);
          page = await pi.readPage(
            file.path,
            limit: 1,
            beforeCursor: page.beforeCursor,
          );
        }
        expect(page.hasEarlier, isFalse);
        final messages = all.where(
          (event) =>
              event.conversationEvent?.kind == AgentEventKind.user ||
              event.conversationEvent?.kind == AgentEventKind.assistant,
        );
        expect(_texts(messages), [
          'root question',
          'chosen branch prompt',
          'chosen branch answer',
        ]);
        expect(_texts(messages), isNot(contains('abandoned sibling')));
        expect(messages.last.conversationEvent!.parentId, 'chosen-user');
      },
    );

    test(
      'a direct active-leaf continuation is incremental, not a branch reset',
      () async {
        await file.writeAsString(
          '${jsonEncode(_piEntry('root', null, 'user', 'question'))}\n'
          '${jsonEncode(_piEntry('leaf', 'root', 'assistant', 'answer'))}\n',
        );
        final pi = PiLogReader(providerId: 'pi', rootPath: root.path);
        final page = await pi.readPage(file.path);
        expect(page.liveCursor, isNotNull);
        await file.writeAsString(
          '${jsonEncode(_piEntry('next', 'leaf', 'user', 'continue chosen branch'))}\n',
          mode: FileMode.append,
        );
        final delta = await pi.readDelta(file.path, page.liveCursor!);
        expect(delta.reset, isFalse);
        expect(_texts(delta.events), ['continue chosen branch']);
        expect(delta.events.single.conversationEvent!.parentId, 'leaf');
      },
    );

    test(
      'switching a Pi leaf cannot append a sibling into the old branch',
      () async {
        await file.writeAsString(
          '${jsonEncode(_piEntry('root', null, 'user', 'question'))}\n'
          '${jsonEncode(_piEntry('leaf', 'root', 'assistant', 'old branch answer'))}\n',
        );
        final pi = PiLogReader(providerId: 'pi', rootPath: root.path);
        final page = await pi.readPage(file.path);
        expect(page.liveCursor, isNotNull);
        await file.writeAsString(
          '${jsonEncode(_piEntry('new-leaf', 'root', 'assistant', 'replacement branch answer'))}\n',
          mode: FileMode.append,
        );
        final delta = await pi.readDelta(file.path, page.liveCursor!);
        expect(
          delta.reset,
          isTrue,
          reason: 'Existing visible ancestry cannot be merged with a sibling.',
        );
        expect(delta.events, isEmpty);
        final reopened = await pi.readPage(file.path);
        expect(_texts(reopened.events), contains('replacement branch answer'));
        expect(_texts(reopened.events), isNot(contains('old branch answer')));
      },
    );
  });

  group('real Herdr exact-source tuples', () {
    test(
      'Pi path/herdr:pi opens the supplied absolute file, not a newer decoy',
      () async {
        final records = [
          _piMessage('user', 'selected question'),
          _piMessage('assistant', 'selected answer'),
          {
            'type': 'permission_request',
            'requestId': 'approval-original',
            'prompt': 'Keep the raw approval',
            'options': ['allow-once', 'deny'],
          },
        ];
        await file.writeAsString('${records.map(jsonEncode).join('\n')}\n');
        final decoy = File(p.join(root.path, 'newest-same-title.jsonl'));
        await decoy.writeAsString(
          '${jsonEncode(_piMessage('assistant', 'wrong session'))}\n',
        );
        await decoy.setLastModified(DateTime.utc(2032, 1, 2));
        final source = _piSource(file.path);
        final resolved = await resolveExactLocalTranscriptSource(
          source: source,
          homeDirectory: root.path,
        );
        expect(resolved, isNotNull);
        expect(resolved!.format, HarnessLogFormat.pi);
        expect(p.normalize(resolved.filePath), p.normalize(file.path));

        final handle = await openExactLocalTranscript(
          source: source,
          info: _info(source),
        );
        expect(handle, isNotNull);
        final lease = handle!;
        addTearDown(lease.detach);
        final page = await lease.readTranscriptPage(limit: 10);
        expect(_texts(page.events).take(2), [
          'selected question',
          'selected answer',
        ]);
        expect(_texts(page.events), isNot(contains('wrong session')));
        final approval = page.events.singleWhere(
          (event) => event.requestId != null,
        );
        expect(approval.requestId, 'approval-original');
        expect(approval.options, ['allow-once', 'deny']);
        expect(approval.conversationEvent?.kind, AgentEventKind.approval);
        expect(lease.info.source, source);
        expect(lease.sessionIdentity.sourceKind, 'path');
        expect(lease.sessionIdentity.sourceRef, file.path);
        expect(lease.terminal, isNull);
        expect(lease.info.capabilities, {HarnessCapability.transcript});
        await expectLater(
          lease.sendPrompt('do not send'),
          throwsA(isA<UnsupportedError>()),
        );
        await expectLater(
          lease.reply(
            const HarnessReply(
              requestId: 'approval-original',
              choice: 'allow-once',
            ),
          ),
          throwsA(isA<UnsupportedError>()),
        );
        await expectLater(lease.stop(), throwsA(isA<UnsupportedError>()));
        await lease.detach();
        expect(await file.exists(), isTrue);
      },
    );

    test(
      'Codex id/herdr:codex resolves exact UUID filename and metadata',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        const otherUuid = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
        final selected = await _codexFixture(
          root,
          uuid,
          uuid,
          'selected Codex',
        );
        final decoy = await _codexFixture(
          root,
          otherUuid,
          otherUuid,
          'newer wrong session',
        );
        await decoy.setLastModified(DateTime.utc(2032, 1, 2));
        const source = HarnessSessionSource(
          agent: 'codex',
          kind: 'id',
          source: 'herdr:codex',
          value: uuid,
        );

        final resolved = await resolveExactLocalTranscriptSource(
          source: source,
          homeDirectory: root.path,
        );
        expect(resolved, isNotNull);
        expect(resolved!.format, HarnessLogFormat.codex);
        expect(p.normalize(resolved.filePath), p.normalize(selected.path));
        expect(
          source.value,
          uuid,
          reason: 'Resolving a path must not rewrite the opaque source.',
        );
        final codex = CodexLogReader(providerId: 'codex', rootPath: root.path);
        final page = await codex.readPage(resolved.filePath);
        expect(_texts(page.events), contains('selected Codex'));
        expect(_texts(page.events), isNot(contains('newer wrong session')));
      },
    );

    test(
      'Codex UUID filename with a different session_meta.id is rejected',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        await _codexFixture(
          root,
          uuid,
          'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee',
          'wrong ID',
        );
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: const HarnessSessionSource(
              agent: 'codex',
              kind: 'id',
              source: 'herdr:codex',
              value: uuid,
            ),
            homeDirectory: root.path,
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'supported missing exact sources throw rather than returning null',
      () async {
        final missingPi = _piSource(p.join(root.path, 'missing.jsonl'));
        await expectLater(
          openExactLocalTranscript(source: missingPi, info: _info(missingPi)),
          throwsA(isA<FileSystemException>()),
        );
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: const HarnessSessionSource(
              agent: 'codex',
              kind: 'id',
              source: 'herdr:codex',
              value: '11111111-2222-4333-8444-555555555555',
            ),
            homeDirectory: root.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test('Codex does not search outside its exact sessions root', () async {
      const uuid = '11111111-2222-4333-8444-555555555555';
      final elsewhere = File(p.join(root.path, '$uuid.jsonl'));
      await elsewhere.writeAsString(
        '${jsonEncode({
          'type': 'session_meta',
          'payload': {'id': uuid},
        })}\n',
      );
      await Directory(
        p.join(root.path, '.codex', 'sessions'),
      ).create(recursive: true);
      await expectLater(
        resolveExactLocalTranscriptSource(
          source: _codexSource(uuid),
          homeDirectory: root.path,
        ),
        throwsA(isA<FileSystemException>()),
      );
    });

    test(
      'Codex accepts only an entire exact filename suffix, not a prefix match',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(root, uuid, uuid, 'body');
        await selected.rename('${selected.path}.extra');
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: _codexSource(uuid),
            homeDirectory: root.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test(
      'Codex metadata requires strict UTF-8 before JSON validation',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(root, uuid, uuid, 'body');
        await selected.writeAsBytes([0xff, 0x0a]);
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: _codexSource(uuid),
            homeDirectory: root.path,
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'duplicate exact Codex filenames fail before any header is selected',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        await _codexFixture(root, uuid, uuid, 'valid first candidate');
        final duplicate = await _codexFixture(
          root,
          uuid,
          uuid,
          'duplicate',
          day: '02',
        );
        await duplicate.writeAsString('{invalid header}\n');
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: _codexSource(uuid),
            homeDirectory: root.path,
          ),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    for (final header in [
      '',
      '{not-json}',
      jsonEncode({
        'type': 'event_msg',
        'payload': {'id': '11111111-2222-4333-8444-555555555555'},
      }),
      jsonEncode({'type': 'session_meta', 'payload': {}}),
    ]) {
      test(
        'Codex rejects missing or invalid initial metadata: $header',
        () async {
          const uuid = '11111111-2222-4333-8444-555555555555';
          final selected = await _codexFixture(root, uuid, uuid, 'body');
          await selected.writeAsString(header.isEmpty ? '' : '$header\n');
          await expectLater(
            resolveExactLocalTranscriptSource(
              source: _codexSource(uuid),
              homeDirectory: root.path,
            ),
            throwsA(isA<FormatException>()),
          );
        },
      );
    }

    test(
      'Codex metadata is bounded to 256KiB, not searched in the body',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(root, uuid, uuid, 'body');
        await selected.writeAsString(
          '${jsonEncode({
            'type': 'session_meta',
            'payload': {'id': uuid, 'padding': 'x' * (256 * 1024)},
          })}\n',
        );
        await expectLater(
          resolveExactLocalTranscriptSource(
            source: _codexSource(uuid),
            homeDirectory: root.path,
          ),
          throwsA(isA<FormatException>()),
        );
      },
    );

    test(
      'valid bounded Codex header does not decode a large malformed body',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(root, uuid, uuid, 'body');
        await selected.writeAsString(
          '\ufeff \n\t\r\n${jsonEncode({
            'type': 'session_meta',
            'payload': {'id': uuid},
          })}\r\n'
          '${'not-json' * (128 * 1024)}',
        );
        final resolved = await resolveExactLocalTranscriptSource(
          source: _codexSource(uuid),
          homeDirectory: root.path,
        );
        expect(resolved!.filePath, selected.path);
      },
    );

    test(
      'Codex exact bare UUID filename is supported without rollout naming',
      () async {
        const uuid = '11111111-2222-4333-8444-555555555555';
        final selected = await _codexFixture(root, uuid, uuid, 'body');
        final bare = await selected.rename(
          p.join(selected.parent.path, '$uuid.jsonl'),
        );
        final resolved = await resolveExactLocalTranscriptSource(
          source: _codexSource(uuid),
          homeDirectory: root.path,
        );
        expect(resolved!.filePath, bare.path);
      },
    );

    for (final malformed in [
      '',
      'not-a-uuid',
      '11111111-2222-4333-8444-555555555555\n',
    ]) {
      test(
        'supported Codex malformed UUID is rejected verbatim: ${jsonEncode(malformed)}',
        () async {
          await expectLater(
            resolveExactLocalTranscriptSource(
              source: _codexSource(malformed),
              homeDirectory: root.path,
            ),
            throwsA(isA<FormatException>()),
          );
        },
      );
    }

    for (final malformed in [
      '',
      'relative.jsonl',
      'relative/../selected.jsonl',
    ]) {
      test(
        'supported Pi path must be absolute: ${jsonEncode(malformed)}',
        () async {
          await expectLater(
            resolveExactLocalTranscriptSource(
              source: _piSource(malformed),
              homeDirectory: root.path,
            ),
            throwsA(isA<FormatException>()),
          );
        },
      );
    }

    for (final provider in ['pi', 'codex', 'claude', 'claude-code']) {
      test(
        'explicit local file support remains additive for $provider',
        () async {
          final source = HarnessSessionSource(
            agent: provider,
            kind: 'file',
            source: 'local',
            value: file.path,
          );
          final resolved = await resolveExactLocalTranscriptSource(
            source: source,
            homeDirectory: root.path,
          );
          expect(resolved, isNotNull);
          expect(resolved!.filePath, file.path);
          expect(
            resolved.format,
            provider == 'pi'
                ? HarnessLogFormat.pi
                : provider == 'codex'
                ? HarnessLogFormat.codex
                : HarnessLogFormat.claude,
          );
        },
      );
    }

    for (final tuple in [
      (agent: 'pi', kind: 'future-kind', source: 'herdr:pi'),
      (agent: 'pi', kind: 'path', source: 'future:source'),
      (agent: 'claude', kind: 'path', source: 'herdr:claude'),
      (agent: 'codex', kind: 'id', source: 'future:source'),
    ]) {
      test(
        'unknown tuple returns null before validating its invalid value: $tuple',
        () async {
          final source = HarnessSessionSource(
            agent: tuple.agent,
            kind: tuple.kind,
            source: tuple.source,
            value: '\u0000',
          );
          expect(
            await resolveExactLocalTranscriptSource(
              source: source,
              homeDirectory: '\u0000',
            ),
            isNull,
          );
        },
      );
    }

    test(
      'genuinely unknown tuples stay unsupported even with a readable file',
      () async {
        await file.writeAsString(
          '${jsonEncode(_piMessage('assistant', 'not evidence of support'))}\n',
        );
        final source = HarnessSessionSource(
          agent: 'unknown-agent',
          kind: 'future-kind',
          source: 'future:source',
          value: file.path,
        );
        expect(
          await resolveExactLocalTranscriptSource(
            source: source,
            homeDirectory: root.path,
          ),
          isNull,
        );
        expect(
          await openExactLocalTranscript(source: source, info: _info(source)),
          isNull,
        );
      },
    );
  });
}

List<String> _texts(Iterable<TranscriptEvent> events) => [
  for (final event in events) event.conversationEvent?.text ?? event.text,
];

Future<List<int>> _writeMiddleRewrite(File file) async {
  final rows = [
    for (var index = 0; index < 16; index++)
      _row(['old-${index.toString().padLeft(2, '0')}'], padding: 'x' * 128),
  ];
  final original = utf8.encode(rows.join());
  await file.writeAsBytes(original, flush: true);
  await file.setLastModified(DateTime.utc(2042, 6, 7, 8, 9, 0));
  return original;
}

Future<List<int>> _rewriteMiddle(File file, List<int> original) async {
  final rows = [
    for (var index = 0; index < 16; index++)
      _row([
        index == 8
            ? 'new-${index.toString().padLeft(2, '0')}'
            : 'old-${index.toString().padLeft(2, '0')}',
      ], padding: 'x' * 128),
  ];
  final rewritten = utf8.encode(rows.join());
  expect(rewritten.length, original.length);
  expect(rewritten.take(64).toList(), original.take(64).toList());
  expect(
    rewritten.skip(rewritten.length - 64).toList(),
    original.skip(original.length - 64).toList(),
  );
  await file.writeAsBytes(rewritten, flush: true);
  // Make the stat change explicit even on filesystems with coarse timestamps.
  await file.setLastModified(DateTime.utc(2042, 6, 7, 8, 9, 10));
  return rewritten;
}

String _row(List<String> parts, {String padding = '', bool newline = true}) =>
    '${jsonEncode({'parts': parts, if (padding.isNotEmpty) 'padding': padding})}${newline ? '\n' : ''}';

class _FixtureReader extends TranscriptLogReader {
  _FixtureReader({required super.rootPath, super.providerId = 'fixture'})
    : super(format: HarnessLogFormat.pi);

  @override
  bool get supportsRecordParsing => true;

  @override
  Future<List<LogSessionRef>> listSessions({int maxSessions = 40}) async => [];

  @override
  Future<List<TranscriptEvent>> read(
    String filePath, {
    int maxEvents = 400,
    int maxBytes = kLogTailBytes,
  }) async =>
      throw StateError('Bounded reader must use parseRecord, not legacy read.');

  @override
  List<TranscriptEvent> parseRecord(String text, String base, int offset) {
    final decoded = decodeJsonLine(text);
    if (decoded is! Map || decoded['parts'] is! List) return [];
    final parts = decoded['parts'] as List;
    return [
      for (var part = 0; part < parts.length; part++)
        if (parts[part] is String)
          TranscriptEvent(
            id: logEventId(base, offset, part),
            role: TranscriptRole.assistant,
            text: parts[part] as String,
            conversationEvent: AgentConversationEvent(
              id: logEventId(base, offset, part),
              kind: AgentEventKind.assistant,
              text: parts[part] as String,
            ),
          ),
    ];
  }
}

class _LeaseReader extends _FixtureReader {
  _LeaseReader(String rootPath, this.page) : super(rootPath: rootPath);

  final LogTranscriptPage page;
  final List<({int limit, String? beforeCursor})> pageCalls = [];
  int deltaCalls = 0;
  Future<LogTranscriptPage> Function(int limit, String? beforeCursor)? onPage;
  Future<LogTranscriptDelta> Function(LogReadCursor cursor)? onDelta;

  @override
  Future<LogTranscriptPage> readPage(
    String filePath, {
    int limit = 80,
    String? beforeCursor,
    int maxBytes = kLogTailBytes,
  }) {
    pageCalls.add((limit: limit, beforeCursor: beforeCursor));
    return onPage?.call(limit, beforeCursor) ?? Future.value(page);
  }

  @override
  Future<LogTranscriptDelta> readDelta(
    String filePath,
    LogReadCursor cursor, {
    int maxBytes = 128 * 1024,
    int maxRecords = 200,
  }) {
    deltaCalls++;
    return onDelta?.call(cursor) ??
        Future.value(LogTranscriptDelta(events: [], cursor: cursor));
  }
}

ExactLocalTranscriptLease _lease(
  TranscriptLogReader reader,
  String path, {
  Duration pollInterval = const Duration(days: 1),
}) {
  final source = _piSource(path);
  return ExactLocalTranscriptLease(
    reader: reader,
    source: source,
    filePath: path,
    info: _info(source),
    pollInterval: pollInterval,
  );
}

Map<String, Object?> _piEntry(
  String id,
  String? parentId,
  String role,
  String text,
) => {..._piMessage(role, text), 'id': id, 'parentId': parentId};

class _DrainResult {
  const _DrainResult(this.events, this.cursor);
  final List<TranscriptEvent> events;
  final LogReadCursor cursor;
}

Future<_DrainResult> _drain(
  TranscriptLogReader reader,
  String path,
  LogReadCursor cursor, {
  int maxBytes = 4096,
  int maxRecords = 2,
}) async {
  final events = <TranscriptEvent>[];
  for (var attempt = 0; attempt < 512; attempt++) {
    final delta = await reader.readDelta(
      path,
      cursor,
      maxBytes: maxBytes,
      maxRecords: maxRecords,
    );
    expect(delta.reset, isFalse);
    expect(delta.bytesRead, inInclusiveRange(0, maxBytes));
    expect(delta.recordsRead, inInclusiveRange(0, maxRecords));
    events.addAll(delta.events);
    cursor = delta.cursor;
    if (!delta.hasMore) return _DrainResult(events, cursor);
  }
  fail('Bounded delta continuation did not reach current EOF.');
}

HarnessSessionSource _codexSource(String id) => HarnessSessionSource(
  agent: 'codex',
  kind: 'id',
  source: 'herdr:codex',
  value: id,
);

HarnessSessionSource _piSource(String path) => HarnessSessionSource(
  agent: 'pi',
  kind: 'path',
  source: 'herdr:pi',
  value: path,
);

HarnessSessionInfo _info(HarnessSessionSource source) => HarnessSessionInfo(
  id: 'opaque-pane-id',
  hostId: 'herdr',
  providerId: source.agent,
  title: 'Same title is not identity',
  cwd: '/same/cwd',
  status: HarnessSessionStatus.done,
  capabilities: const {HarnessCapability.transcript},
  source: source,
);

Map<String, Object?> _piMessage(String role, String text) => {
  'type': 'message',
  'message': {
    'role': role,
    'content': [
      {'type': 'text', 'text': text},
    ],
  },
};

Future<File> _codexFixture(
  Directory home,
  String filenameId,
  String metadataId,
  String text, {
  String day = '01',
}) async {
  final file = File(
    p.join(
      home.path,
      '.codex',
      'sessions',
      '2026',
      '12',
      day,
      'rollout-2026-12-${day}T10-00-00-$filenameId.jsonl',
    ),
  );
  await file.parent.create(recursive: true);
  await file.writeAsString(
    '${jsonEncode({
      'type': 'session_meta',
      'payload': {'id': metadataId, 'cwd': '/same/cwd'},
    })}\n${jsonEncode({
      'type': 'event_msg',
      'payload': {'type': 'agent_message', 'message': text},
    })}\n',
  );
  return file;
}
