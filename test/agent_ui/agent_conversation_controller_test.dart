import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/controllers/agent_conversation_controller.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_page.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';

// Source-only regression candidate. Run exclusively on GitHub-hosted runners.
// Controlled futures expose request ordering without files, timers or processes.
void main() {
  group('AgentConversationController generation and replay', () {
    late _ControlledLoader loader;
    late AgentConversationController controller;

    setUp(() {
      loader = _ControlledLoader();
      controller = AgentConversationController(
        loadPage: loader.call,
        pageSize: 3,
        maxPageSize: 4,
      );
    });

    tearDown(() => controller.dispose());

    test('open advances generation before invoking the loader', () async {
      final initialGeneration = controller.generation;
      int? generationAtRead;
      AgentSessionIdentity? sessionAtRead;
      loader.onRequest = (_) {
        generationAtRead = controller.generation;
        sessionAtRead = controller.session;
      };

      final opening = controller.open(_sessionA);
      expect(controller.generation, greaterThan(initialGeneration));
      expect(generationAtRead, controller.generation);
      expect(sessionAtRead, _sessionA);
      expect(controller.loading, isTrue);
      expect(controller.events, isEmpty);
      expect(loader.requests.single.beforeCursor, isNull);
      expect(loader.requests.single.limit, 3);
      loader.requests.single.complete(_page(['a']));
      await opening;

      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(_ids(controller), ['a']);
    });

    test(
      'A-B-A rejects stale reads and same-session old live delivery',
      () async {
        final firstA = controller.open(_sessionA);
        final firstGeneration = controller.generation;
        expect(
          controller.applyLive(_sessionA, [
            _event('old-visible'),
          ], generation: firstGeneration),
          isTrue,
        );

        final openingB = controller.open(_sessionB);
        final generationB = controller.generation;
        expect(controller.events, isEmpty);
        final newestA = controller.open(_sessionA);
        final newestGeneration = controller.generation;
        expect(newestGeneration, greaterThan(generationB));
        expect(generationB, greaterThan(firstGeneration));
        expect(controller.events, isEmpty);
        expect(loader.requests.map((request) => request.session), [
          _sessionA,
          _sessionB,
          _sessionA,
        ]);

        loader.requests[2].complete(_page(['current']));
        await newestA;
        expect(
          controller.applyLive(_sessionA, [
            _event('current', text: 'new live content'),
          ], generation: newestGeneration),
          isTrue,
        );
        expect(
          controller.applyLive(_sessionA, [
            _event('stale-live'),
          ], generation: firstGeneration),
          isFalse,
        );
        expect(
          controller.applyLive(_sessionB, [
            _event('stale-b-live'),
          ], generation: newestGeneration),
          isFalse,
        );

        // An old successful A and an old failed B must both be inert.
        loader.requests[0].complete(_page(['old-a']));
        loader.requests[1].fail(StateError('old B failed'));
        await Future.wait([firstA, openingB]);
        expect(controller.session, _sessionA);
        expect(controller.generation, newestGeneration);
        expect(_ids(controller), ['current']);
        expect(controller.events.single.text, 'new live content');
        expect(controller.error, isNull);
        expect(controller.earlierError, isNull);
        expect(controller.loading, isFalse);
      },
    );

    test(
      'coalesces opens, retains active session and never auto-drains',
      () async {
        final opening = controller.open(_sessionA);
        final generation = controller.generation;
        expect(controller.open(_sessionA), same(opening));
        expect(controller.loadEarlier(), same(opening));
        expect(controller.retry(), same(opening));
        expect(loader.requests, hasLength(1));
        loader.requests.single.complete(
          _page(['a', 'b', 'c'], cursor: 'older-1', hasEarlier: true),
        );
        await opening;
        await controller.open(_sessionA);
        await controller.retry();

        expect(loader.requests, hasLength(1));
        expect(controller.generation, generation);
        expect(controller.hasEarlier, isTrue);
        expect(controller.beforeCursor, 'older-1');
        expect(_ids(controller), ['a', 'b', 'c']);
      },
    );

    test(
      'force reopen fences the old generation of the same identity',
      () async {
        final first = controller.open(_sessionA);
        final oldGeneration = controller.generation;
        final replacement = controller.open(_sessionA, force: true);
        expect(controller.generation, greaterThan(oldGeneration));
        expect(loader.requests, hasLength(2));
        expect(
          controller.applyLive(_sessionA, [
            _event('old'),
          ], generation: oldGeneration),
          isFalse,
        );
        loader.requests[1].complete(_page(['replacement']));
        await replacement;
        loader.requests[0].fail(StateError('superseded open'));
        await first;
        expect(_ids(controller), ['replacement']);
        expect(controller.error, isNull);
      },
    );

    test('initial page orders IDs while newer live snapshots win', () async {
      final opening = controller.open(_sessionA);
      final generation = controller.generation;
      controller.applyLive(_sessionA, [
        _event('b', text: 'live b'),
        _event('d', text: 'live-only d'),
      ], generation: generation);
      expect(_ids(controller), ['b', 'd']);
      loader.requests.single.complete(
        AgentConversationPage(
          events: [
            _event('a'),
            _event('b', text: 'older page b'),
            _event('c'),
          ],
        ),
      );
      await opening;

      expect(_ids(controller), ['a', 'b', 'c', 'd']);
      expect(controller.events[1].text, 'live b');
      expect(controller.events.last.text, 'live-only d');
      controller.applyLive(_sessionA, [
        _event('c', text: 'replacement c'),
        _event('a', text: 'replacement a'),
      ], generation: generation);
      expect(_ids(controller), ['a', 'b', 'c', 'd']);
      expect(controller.events[0].text, 'replacement a');
      expect(controller.events[2].text, 'replacement c');
      expect(() => controller.events.clear(), throwsUnsupportedError);
    });

    test(
      'stable-ID replay replaces content without moving or duplicating rows',
      () async {
        final opening = controller.open(_sessionA);
        loader.requests.single.complete(
          AgentConversationPage(
            events: [
              _event('a', text: 'old a'),
              _event('b'),
              _event('a', text: 'page replay a'),
            ],
          ),
        );
        await opening;
        expect(_ids(controller), ['a', 'b']);
        expect(controller.events.first.text, 'page replay a');
        final replay = _event('a', text: 'live replay a');
        controller.applyLive(_sessionA, [
          replay,
          _event('c'),
          replay,
        ], generation: controller.generation);
        expect(_ids(controller), ['a', 'b', 'c']);
        expect(controller.events.first, same(replay));
        var notifications = 0;
        controller.addListener(() => notifications++);
        final unchanged = controller.events;
        controller.applyLive(_sessionA, [
          replay,
        ], generation: controller.generation);
        expect(controller.events, same(unchanged));
        expect(notifications, 0);
      },
    );

    test(
      'stale completion cannot clear a newer pending loading state',
      () async {
        final firstA = controller.open(_sessionA);
        final openingB = controller.open(_sessionB);
        final newestA = controller.open(_sessionA);
        final generation = controller.generation;
        loader.requests[0].complete(_page(['stale-a']));
        loader.requests[1].fail(StateError('stale-b'));
        await Future.wait([firstA, openingB]);
        expect(controller.loading, isTrue);
        expect(controller.error, isNull);
        expect(controller.events, isEmpty);
        expect(controller.generation, generation);
        expect(controller.open(_sessionA), same(newestA));
        loader.requests[2].complete(_page(['newest-a']));
        await newestA;
        expect(controller.loading, isFalse);
        expect(_ids(controller), ['newest-a']);
      },
    );

    test(
      'rejects a different source binding despite identical session ID',
      () async {
        final opening = controller.open(_sessionA);
        final generation = controller.generation;
        const otherLeaf = AgentSessionIdentity(
          hostId: 'local',
          providerId: 'pi',
          sessionId: 'session-a',
          sourceKind: 'leaf',
          sourceRef: 'different-leaf',
        );
        expect(
          controller.applyLive(otherLeaf, [
            _event('wrong-leaf'),
          ], generation: generation),
          isFalse,
        );
        expect(controller.events, isEmpty);
        loader.requests.single.complete(_page(['correct-leaf']));
        await opening;
        expect(_ids(controller), ['correct-leaf']);
      },
    );

    test(
      'clear fences pending open and resets visible state synchronously',
      () async {
        final opening = controller.open(_sessionA);
        final oldGeneration = controller.generation;
        controller.applyLive(_sessionA, [
          _event('pending-live'),
        ], generation: oldGeneration);
        controller.clear();
        expect(controller.generation, greaterThan(oldGeneration));
        expect(controller.session, isNull);
        expect(controller.events, isEmpty);
        expect(controller.loading, isFalse);
        expect(controller.loadingEarlier, isFalse);
        expect(controller.hasEarlier, isFalse);
        expect(controller.beforeCursor, isNull);
        expect(controller.error, isNull);
        expect(controller.earlierError, isNull);
        expect(
          controller.applyLive(_sessionA, [
            _event('late-live'),
          ], generation: oldGeneration),
          isFalse,
        );
        loader.requests.single.complete(
          _page(['late-page'], cursor: 'unused', hasEarlier: true),
        );
        await opening;
        await controller.retry();
        await controller.loadEarlier();
        expect(controller.events, isEmpty);
        expect(controller.session, isNull);
        expect(loader.requests, hasLength(1));
      },
    );
  });

  group('AgentConversationController bounded earlier pages', () {
    late _ControlledLoader loader;
    late AgentConversationController controller;

    setUp(() {
      loader = _ControlledLoader();
      controller = AgentConversationController(
        loadPage: loader.call,
        pageSize: 3,
        maxPageSize: 4,
      );
    });

    tearDown(() => controller.dispose());

    Future<void> openTail() async {
      final opening = controller.open(_sessionA);
      loader.requests.single.complete(
        _page(['a', 'b', 'c'], cursor: 'cursor-1', hasEarlier: true),
      );
      await opening;
    }

    test(
      'coalesces earlier requests and keeps all explicitly loaded rows',
      () async {
        await openTail();
        final generation = controller.generation;
        final earlier = controller.loadEarlier();
        expect(controller.loadEarlier(), same(earlier));
        expect(controller.retry(), same(earlier));
        expect(controller.loadingEarlier, isTrue);
        expect(loader.requests, hasLength(2));
        expect(loader.requests.last.session, _sessionA);
        expect(loader.requests.last.beforeCursor, 'cursor-1');
        expect(loader.requests.last.limit, 3);
        loader.requests.last.complete(
          _page(['x', 'y', 'z'], cursor: 'cursor-2', hasEarlier: true),
        );
        await earlier;

        expect(controller.generation, generation);
        expect(controller.loadingEarlier, isFalse);
        expect(_ids(controller), ['x', 'y', 'z', 'a', 'b', 'c']);
        // maxPageSize caps a request, not already-loaded source content.
        expect(controller.events.length, greaterThan(controller.maxPageSize));
        expect(loader.requests, hasLength(2));
        final oldest = controller.loadEarlier();
        expect(loader.requests.last.beforeCursor, 'cursor-2');
        loader.requests.last.complete(_page(['oldest']));
        await oldest;
        await controller.loadEarlier();
        expect(_ids(controller), ['oldest', 'x', 'y', 'z', 'a', 'b', 'c']);
        expect(controller.hasEarlier, isFalse);
        expect(loader.requests, hasLength(3));
      },
    );

    test(
      'earlier overlap preserves visible order and newer live content',
      () async {
        await openTail();
        final earlier = controller.loadEarlier();
        controller.applyLive(_sessionA, [
          _event('c', text: 'newest c'),
          _event('live-only'),
        ], generation: controller.generation);
        loader.requests.last.complete(
          AgentConversationPage(
            events: [
              _event('old'),
              _event('c', text: 'stale c'),
            ],
            beforeCursor: 'cursor-2',
            hasEarlier: true,
          ),
        );
        await earlier;

        // The overlapping c must not move ahead of unrelated a/b rows.
        expect(_ids(controller), ['old', 'a', 'b', 'c', 'live-only']);
        expect(controller.events[3].text, 'newest c');
        expect(controller.error, isNull);
        expect(controller.earlierError, isNull);
      },
    );

    test(
      'rejects oversized initial page instead of silently truncating',
      () async {
        final opening = controller.open(_sessionA);
        loader.requests.single.complete(
          _page(
            ['a', 'b', 'c', 'must-not-be-lost'],
            cursor: 'skipped-content',
            hasEarlier: true,
          ),
        );
        await opening;
        expect(controller.error, isA<AgentConversationPageException>());
        expect(controller.errorStackTrace, isNotNull);
        expect(controller.events, isEmpty);
        expect(controller.beforeCursor, isNull);
        expect(controller.hasEarlier, isFalse);
        expect(controller.loading, isFalse);

        final retry = controller.retry();
        expect(loader.requests, hasLength(2));
        expect(loader.requests.last.beforeCursor, isNull);
        expect(loader.requests.last.limit, 3);
        loader.requests.last.complete(_page(['a', 'b', 'c']));
        await retry;
        expect(controller.error, isNull);
        expect(_ids(controller), ['a', 'b', 'c']);
      },
    );

    test(
      'oversized earlier page keeps its cursor and all existing events',
      () async {
        await openTail();
        final previousEvents = controller.events;
        final earlier = controller.loadEarlier();
        loader.requests.last.complete(
          _page(
            ['old-1', 'old-2', 'old-3', 'old-4'],
            cursor: 'must-not-advance',
            hasEarlier: true,
          ),
        );
        await earlier;
        expect(controller.error, isNull);
        expect(controller.earlierError, isA<AgentConversationPageException>());
        expect(controller.events, same(previousEvents));
        expect(controller.beforeCursor, 'cursor-1');
        expect(controller.hasEarlier, isTrue);
        expect(controller.loadingEarlier, isFalse);
        final retry = controller.retry();
        expect(loader.requests.last.beforeCursor, 'cursor-1');
        loader.requests.last.complete(_page(['old-1']));
        await retry;
        expect(controller.earlierError, isNull);
        expect(_ids(controller), ['old-1', 'a', 'b', 'c']);
      },
    );

    test(
      'rejects repeated and cyclic cursors without merging rejected rows',
      () async {
        await openTail();
        final repeated = controller.loadEarlier();
        loader.requests.last.complete(
          _page(['rejected-repeat'], cursor: 'cursor-1', hasEarlier: true),
        );
        await repeated;
        expect(controller.earlierError, isA<AgentConversationPageException>());
        expect(controller.beforeCursor, 'cursor-1');
        expect(_ids(controller), ['a', 'b', 'c']);

        final retry = controller.retry();
        expect(loader.requests.last.beforeCursor, 'cursor-1');
        loader.requests.last.complete(
          _page(['old'], cursor: 'cursor-2', hasEarlier: true),
        );
        await retry;
        expect(controller.earlierError, isNull);
        expect(controller.beforeCursor, 'cursor-2');
        final cyclic = controller.loadEarlier();
        loader.requests.last.complete(
          _page(['rejected-cycle'], cursor: 'cursor-1', hasEarlier: true),
        );
        await cyclic;
        expect(controller.earlierError, isA<AgentConversationPageException>());
        expect(controller.beforeCursor, 'cursor-2');
        expect(_ids(controller), ['old', 'a', 'b', 'c']);
      },
    );

    test(
      'requires an earlier cursor and permits explicitly advancing empty page',
      () async {
        final opening = controller.open(_sessionA);
        loader.requests.single.complete(_page(['invalid'], hasEarlier: true));
        await opening;
        expect(controller.error, isA<AgentConversationPageException>());
        expect(controller.events, isEmpty);

        final retry = controller.retry();
        loader.requests.last.complete(
          _page(['tail'], cursor: 'records-200', hasEarlier: true),
        );
        await retry;
        final earlier = controller.loadEarlier();
        loader.requests.last.complete(
          _page([], cursor: 'records-100', hasEarlier: true),
        );
        await earlier;
        expect(_ids(controller), ['tail']);
        expect(controller.beforeCursor, 'records-100');
        expect(controller.earlierError, isNull);
        expect(loader.requests, hasLength(3));
        // Opaque cursors need not sort lexically; their source owns monotonicity.
        final finalPage = controller.loadEarlier();
        loader.requests.last.complete(_page(['oldest']));
        await finalPage;
        expect(_ids(controller), ['oldest', 'tail']);
        expect(controller.hasEarlier, isFalse);
      },
    );

    test(
      'clear while earlier read is pending invalidates cursor history',
      () async {
        await openTail();
        final earlier = controller.loadEarlier();
        final oldGeneration = controller.generation;
        controller.clear();
        expect(controller.generation, greaterThan(oldGeneration));
        expect(controller.loadingEarlier, isFalse);
        expect(controller.beforeCursor, isNull);
        expect(controller.events, isEmpty);
        final reopening = controller.open(_sessionA);
        // Reusing a source cursor in a new generation is valid.
        loader.requests.last.complete(
          _page(['new-tail'], cursor: 'cursor-1', hasEarlier: true),
        );
        await reopening;
        loader.requests[1].fail(StateError('late earlier failure'));
        await earlier;
        expect(_ids(controller), ['new-tail']);
        expect(controller.beforeCursor, 'cursor-1');
        expect(controller.error, isNull);
        expect(controller.earlierError, isNull);
        expect(controller.loadingEarlier, isFalse);
      },
    );

    test(
      'session switch discards an earlier result while new open is pending',
      () async {
        await openTail();
        final earlier = controller.loadEarlier();
        final openingB = controller.open(_sessionB);
        final generation = controller.generation;
        loader.requests[1].complete(
          _page(['late-old-a'], cursor: 'late-old-cursor', hasEarlier: true),
        );
        await earlier;
        expect(controller.session, _sessionB);
        expect(controller.generation, generation);
        expect(controller.loading, isTrue);
        expect(controller.loadingEarlier, isFalse);
        expect(controller.events, isEmpty);
        expect(controller.beforeCursor, isNull);
        expect(controller.earlierError, isNull);
        loader.requests[2].complete(_page(['b-tail']));
        await openingB;
        expect(_ids(controller), ['b-tail']);
        expect(controller.error, isNull);
      },
    );

    test(
      'rejects empty stable IDs atomically for pages and live batches',
      () async {
        await openTail();
        final previous = controller.events;
        final earlier = controller.loadEarlier();
        loader.requests.last.complete(
          AgentConversationPage(
            events: [_event('valid-but-rejected'), _event('')],
          ),
        );
        await earlier;
        expect(controller.earlierError, isA<AgentConversationPageException>());
        expect(controller.events, same(previous));
        expect(controller.beforeCursor, 'cursor-1');
        expect(
          () => controller.applyLive(_sessionA, [
            _event('live-but-rejected'),
            _event(''),
          ], generation: controller.generation),
          throwsA(isA<AgentConversationPageException>()),
        );
        expect(controller.events, same(previous));
        expect(_ids(controller), ['a', 'b', 'c']);
      },
    );
  });

  group('AgentConversationController error retry and lifecycle', () {
    for (final synchronous in [true, false]) {
      final failureMode = synchronous ? 'synchronous' : 'asynchronous';
      test(
        '$failureMode initial failure retries in a fresh generation',
        () async {
          final failure = StateError('$failureMode initial source failure');
          final retriedPage = Completer<AgentConversationPage>();
          var calls = 0;
          final controller = AgentConversationController(
            loadPage:
                ({
                  required AgentSessionIdentity session,
                  required int limit,
                  String? beforeCursor,
                }) {
                  expect(session, _sessionA);
                  expect(limit, 80);
                  expect(beforeCursor, isNull);
                  calls++;
                  if (calls == 1) {
                    if (synchronous) throw failure;
                    return Future<AgentConversationPage>.error(failure);
                  }
                  return retriedPage.future;
                },
          );
          addTearDown(controller.dispose);

          final failedOpen = controller.open(_sessionA);
          final failedGeneration = controller.generation;
          await failedOpen;
          expect(calls, 1);
          expect(controller.error, same(failure));
          expect(controller.errorStackTrace, isNotNull);
          expect(controller.earlierError, isNull);
          expect(controller.loading, isFalse);
          expect(controller.hasEarlier, isFalse);
          expect(controller.events, isEmpty);

          final retry = controller.retry();
          expect(controller.generation, greaterThan(failedGeneration));
          expect(controller.loading, isTrue);
          expect(controller.error, isNull);
          expect(controller.errorStackTrace, isNull);
          expect(controller.open(_sessionA), same(retry));
          expect(controller.retry(), same(retry));
          expect(calls, 2);
          expect(
            controller.applyLive(_sessionA, [
              _event('stale-failed-generation'),
            ], generation: failedGeneration),
            isFalse,
          );
          retriedPage.complete(_page(['recovered']));
          await retry;
          expect(_ids(controller), ['recovered']);
          expect(controller.error, isNull);
          expect(controller.loading, isFalse);
        },
      );

      test(
        '$failureMode earlier failure retains cursor for coalesced retry',
        () async {
          final failure = StateError('$failureMode earlier source failure');
          final retriedPage = Completer<AgentConversationPage>();
          final cursors = <String?>[];
          final limits = <int>[];
          final controller = AgentConversationController(
            loadPage:
                ({
                  required AgentSessionIdentity session,
                  required int limit,
                  String? beforeCursor,
                }) {
                  expect(session, _sessionA);
                  cursors.add(beforeCursor);
                  limits.add(limit);
                  if (cursors.length == 1) {
                    return Future.value(
                      _page(
                        ['tail'],
                        cursor: 'retry-this-cursor',
                        hasEarlier: true,
                      ),
                    );
                  }
                  if (cursors.length == 2) {
                    if (synchronous) throw failure;
                    return Future<AgentConversationPage>.error(failure);
                  }
                  return retriedPage.future;
                },
          );
          addTearDown(controller.dispose);
          await controller.open(_sessionA);
          final generation = controller.generation;
          final visibleBeforeFailure = controller.events;
          await controller.loadEarlier();
          expect(controller.error, isNull);
          expect(controller.earlierError, same(failure));
          expect(controller.earlierErrorStackTrace, isNotNull);
          expect(controller.events, same(visibleBeforeFailure));
          expect(controller.beforeCursor, 'retry-this-cursor');
          expect(controller.hasEarlier, isTrue);
          expect(controller.loadingEarlier, isFalse);

          final retry = controller.retry();
          expect(controller.loadingEarlier, isTrue);
          expect(controller.earlierError, isNull);
          expect(controller.earlierErrorStackTrace, isNull);
          expect(controller.loadEarlier(), same(retry));
          expect(controller.retry(), same(retry));
          expect(controller.generation, generation);
          expect(cursors, [null, 'retry-this-cursor', 'retry-this-cursor']);
          expect(limits, [80, 80, 80]);
          retriedPage.complete(_page(['recovered-earlier']));
          await retry;
          expect(_ids(controller), ['recovered-earlier', 'tail']);
          expect(controller.error, isNull);
          expect(controller.earlierError, isNull);
          expect(controller.loadingEarlier, isFalse);
        },
      );
    }

    test(
      'clear removes failure state and allows a fresh same-session read',
      () async {
        final loader = _ControlledLoader();
        final controller = AgentConversationController(loadPage: loader.call);
        addTearDown(controller.dispose);
        final failed = controller.open(_sessionA);
        loader.requests.single.fail(StateError('clear this error'));
        await failed;
        expect(controller.error, isNotNull);
        expect(controller.errorStackTrace, isNotNull);
        final generation = controller.generation;
        controller.clear();
        expect(controller.generation, greaterThan(generation));
        expect(controller.error, isNull);
        expect(controller.errorStackTrace, isNull);
        expect(controller.earlierError, isNull);
        expect(controller.earlierErrorStackTrace, isNull);
        final reopened = controller.open(_sessionA);
        expect(loader.requests, hasLength(2));
        loader.requests.last.complete(_page(['fresh']));
        await reopened;
        expect(_ids(controller), ['fresh']);
      },
    );

    test(
      'dispose invalidates pending results without notifying dead listeners',
      () async {
        final loader = _ControlledLoader();
        final controller = AgentConversationController(loadPage: loader.call);
        var notifications = 0;
        controller.addListener(() => notifications++);
        final opening = controller.open(_sessionA);
        final generation = controller.generation;
        expect(notifications, 1);
        controller.dispose();
        expect(controller.generation, greaterThan(generation));
        expect(
          controller.applyLive(_sessionA, [
            _event('after-dispose'),
          ], generation: generation),
          isFalse,
        );
        loader.requests.single.fail(StateError('late disposed source'));
        await opening;
        expect(notifications, 1);
        expect(controller.events, isEmpty);
        expect(controller.session, isNull);
        expect(() => controller.open(_sessionA), throwsStateError);
        expect(controller.loadEarlier, throwsStateError);
        expect(controller.retry, throwsStateError);
        expect(controller.clear, throwsStateError);
      },
    );

    test(
      'a synchronous selection listener prevents superseded source work',
      () async {
        final loader = _ControlledLoader();
        final controller = AgentConversationController(loadPage: loader.call);
        addTearDown(controller.dispose);
        Future<void>? openingB;
        var switched = false;
        controller.addListener(() {
          if (!switched && controller.session == _sessionA) {
            switched = true;
            openingB = controller.open(_sessionB);
          }
        });
        final superseded = controller.open(_sessionA);
        expect(loader.requests, hasLength(1));
        expect(loader.requests.single.session, _sessionB);
        expect(controller.session, _sessionB);
        loader.requests.single.complete(_page(['only-b']));
        await superseded;
        await openingB!;
        expect(_ids(controller), ['only-b']);
        expect(controller.error, isNull);
      },
    );

    test('invalid page configuration fails before any source invocation', () {
      final loader = _ControlledLoader();
      for (final sizes in [(0, 200), (-1, 200), (1, 0), (4, 3)]) {
        expect(
          () => AgentConversationController(
            loadPage: loader.call,
            pageSize: sizes.$1,
            maxPageSize: sizes.$2,
          ),
          throwsArgumentError,
        );
      }
      expect(loader.requests, isEmpty);
    });
  });

  group('neutral conversation JSON and exact session identity', () {
    test(
      'preserves future event/status names and nested extension content',
      () {
        final json = <String, Object?>{
          'id': 'source-event',
          'kind': 'future-source-event',
          'status': 'future-source-status',
          'text': 'Recorded content stays intact',
          'summary': 'Source summary',
          'at': '2026-12-01T08:30:00.000Z',
          'durationMs': 0,
          'turnId': 'turn-1',
          'parentId': 'parent-1',
          'toolCallId': 'tool-1',
          'toolName': 'source-tool',
          'detailsAvailable': true,
          'plan': [
            <String, Object?>{
              'text': 'Recorded step',
              'status': 'future-step-state',
              'sourceStep': 7,
            },
          ],
          'files': [
            <String, Object?>{
              'path': 'lib/example.dart',
              'additions': 0,
              'deletions': 2,
              'diff': '@@ source diff @@',
              'sourceFile': true,
            },
          ],
          'sourceExtension': <String, Object?>{
            'branch': 'leaf-7',
            'records': [
              1,
              null,
              <String, Object?>{'future': 'kept'},
            ],
          },
        };
        final event = AgentConversationEvent.fromJson(json);
        expect(event.kind, AgentEventKind.unknown);
        expect(event.rawKind, 'future-source-event');
        expect(event.status, AgentEventStatus.unknown);
        expect(event.rawStatus, 'future-source-status');
        expect(event.durationMs, 0);
        expect(event.plan.single.status, AgentEventStatus.unknown);
        expect(event.plan.single.rawStatus, 'future-step-state');
        expect(event.files.single.additions, 0);
        expect(event.toJson(), equals(json));
        expect(
          event.copyWith(text: 'updated').toJson(),
          equals({...json, 'text': 'updated'}),
        );
        final throughText = AgentConversationEvent.fromJson(
          (jsonDecode(jsonEncode(event.toJson())) as Map<String, dynamic>),
        );
        expect(throughText.toJson(), equals(json));
        expect(() => event.plan.clear(), throwsUnsupportedError);
        expect(() => event.files.clear(), throwsUnsupportedError);
        expect(() => event.extra.clear(), throwsUnsupportedError);
        final extension =
            event.extra['sourceExtension'] as Map<String, Object?>;
        expect(() => extension.clear(), throwsUnsupportedError);
        final records = extension['records'] as List<Object?>;
        expect(() => records.clear(), throwsUnsupportedError);
      },
    );

    test('unknown facts stay null while explicit zero survives round trip', () {
      final unknown = AgentConversationEvent.fromJson({
        'id': 'unknown-facts',
        'kind': 'fileChange',
        'files': [
          <String, Object?>{'path': 'unknown.dart'},
        ],
      });
      expect(unknown.at, isNull);
      expect(unknown.durationMs, isNull);
      expect(unknown.files.single.additions, isNull);
      expect(unknown.files.single.deletions, isNull);
      expect(unknown.toJson().containsKey('durationMs'), isFalse);
      expect(unknown.files.single.toJson().containsKey('additions'), isFalse);
      final known = unknown.copyWith(
        durationMs: 0,
        files: [unknown.files.single.copyWith(additions: 0, deletions: 0)],
      );
      final decoded = AgentConversationEvent.fromJson(known.toJson());
      expect(decoded.durationMs, 0);
      expect(decoded.files.single.additions, 0);
      expect(decoded.files.single.deletions, 0);
      expect(decoded.copyWith(durationMs: null).durationMs, isNull);
      expect(decoded.files.single.copyWith(additions: null).additions, isNull);
    });

    test(
      'copyWith distinguishes omitted optional values from explicit null',
      () {
        final event = AgentConversationEvent(
          id: 'copy',
          kind: AgentEventKind.toolCall,
          summary: 'summary',
          at: DateTime.utc(2026, 12, 1),
          durationMs: 12,
          turnId: 'turn',
          parentId: 'parent',
          toolCallId: 'call',
          toolName: 'tool',
        );
        expect(event.copyWith().toJson(), equals(event.toJson()));
        final cleared = event.copyWith(
          summary: null,
          at: null,
          durationMs: null,
          turnId: null,
          parentId: null,
          toolCallId: null,
          toolName: null,
        );
        expect(cleared.summary, isNull);
        expect(cleared.at, isNull);
        expect(cleared.durationMs, isNull);
        expect(cleared.turnId, isNull);
        expect(cleared.parentId, isNull);
        expect(cleared.toolCallId, isNull);
        expect(cleared.toolName, isNull);
        expect(cleared.id, event.id);
        expect(cleared.kind, event.kind);
      },
    );

    test(
      'malformed known JSON fails explicitly rather than losing content',
      () {
        final base = <String, Object?>{'id': 'source', 'kind': 'assistant'};
        for (final patch in <Map<String, Object?>>[
          {'id': ''},
          {'text': 12},
          {'at': 'not-an-iso-date'},
          {'durationMs': -1},
          {'durationMs': 1.5},
          {'detailsAvailable': 'true'},
          {
            'plan': [
              <String, Object?>{'text': 7},
            ],
          },
          {
            'files': [
              <String, Object?>{'path': 'a', 'deletions': -1},
            ],
          },
        ]) {
          expect(
            () => AgentConversationEvent.fromJson({...base, ...patch}),
            throwsFormatException,
            reason: 'Malformed patch: $patch',
          );
        }
      },
    );

    test('page round trip keeps source order and exact opaque cursor', () {
      const cursor = 'opaque:{host/provider/session}:200:leaf-a';
      final page = _page(['z', 'a', 'm'], cursor: cursor, hasEarlier: true);
      final decoded = AgentConversationPage.fromJson(
        jsonDecode(jsonEncode(page.toJson())) as Map<String, dynamic>,
      );
      expect(decoded.events.map((event) => event.id), ['z', 'a', 'm']);
      expect(decoded.beforeCursor, cursor);
      expect(decoded.hasEarlier, isTrue);
      expect(decoded.toJson(), equals(page.toJson()));
      expect(() => decoded.events.clear(), throwsUnsupportedError);
    });

    test(
      'identity keys resist delimiter collisions and retain source binding',
      () {
        const first = AgentSessionIdentity(
          hostId: 'host:provider',
          providerId: 'pi',
          sessionId: 'session',
        );
        const delimiterCollision = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'provider:pi',
          sessionId: 'session',
        );
        const nullBinding = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'pi',
          sessionId: 'session',
        );
        const emptyBinding = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'pi',
          sessionId: 'session',
          sourceRef: '',
        );
        const sourceA = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'pi',
          sessionId: 'session',
          sourceKind: 'leaf',
          sourceRef: 'a',
        );
        const sourceB = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'pi',
          sessionId: 'session',
          sourceKind: 'leaf',
          sourceRef: 'b',
        );
        const otherKind = AgentSessionIdentity(
          hostId: 'host',
          providerId: 'pi',
          sessionId: 'session',
          sourceKind: 'branch',
          sourceRef: 'a',
        );
        final identities = [
          first,
          delimiterCollision,
          nullBinding,
          emptyBinding,
          sourceA,
          sourceB,
          otherKind,
        ];
        expect(identities.toSet(), hasLength(identities.length));
        expect(
          identities.map((identity) => identity.key).toSet(),
          hasLength(identities.length),
        );
        for (final identity in identities) {
          final decoded = AgentSessionIdentity.fromJson(identity.toJson());
          expect(decoded, identity);
          expect(decoded.hashCode, identity.hashCode);
          expect(decoded.key, identity.key);
        }
        expect(jsonDecode(sourceA.key), ['host', 'pi', 'session', 'leaf', 'a']);
        expect(
          () => AgentSessionIdentity.fromJson({
            'hostId': 'host',
            'providerId': 'pi',
            'sessionId': '',
          }),
          throwsFormatException,
        );
      },
    );
  });
}

const _sessionA = AgentSessionIdentity(
  hostId: 'local',
  providerId: 'pi',
  sessionId: 'session-a',
  sourceKind: 'leaf',
  sourceRef: 'leaf-a',
);
const _sessionB = AgentSessionIdentity(
  hostId: 'local',
  providerId: 'pi',
  sessionId: 'session-b',
  sourceKind: 'leaf',
  sourceRef: 'leaf-b',
);

AgentConversationEvent _event(String id, {String? text}) =>
    AgentConversationEvent(
      id: id,
      kind: AgentEventKind.assistant,
      text: text ?? id,
    );

AgentConversationPage _page(
  List<String> ids, {
  String? cursor,
  bool hasEarlier = false,
}) => AgentConversationPage(
  events: [for (final id in ids) _event(id)],
  beforeCursor: cursor,
  hasEarlier: hasEarlier,
);

List<String> _ids(AgentConversationController controller) => [
  for (final event in controller.events) event.id,
];

class _ControlledLoader {
  final List<_PageRequest> requests = [];
  void Function(_PageRequest request)? onRequest;

  Future<AgentConversationPage> call({
    required AgentSessionIdentity session,
    required int limit,
    String? beforeCursor,
  }) {
    final request = _PageRequest(session, limit, beforeCursor);
    requests.add(request);
    onRequest?.call(request);
    return request.result.future;
  }
}

class _PageRequest {
  _PageRequest(this.session, this.limit, this.beforeCursor);

  final AgentSessionIdentity session;
  final int limit;
  final String? beforeCursor;
  final Completer<AgentConversationPage> result = Completer();

  void complete(AgentConversationPage page) => result.complete(page);
  void fail(Object error) => result.completeError(error, StackTrace.current);
}
