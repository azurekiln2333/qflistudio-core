import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/widgets/agent_conversation_event_tile.dart';
import 'package:qfli_studio_core/agent_ui/widgets/agent_conversation_text.dart';
import 'package:qfli_studio_core/agent_ui/widgets/agent_conversation_timeline.dart';

void main() {
  testWidgets('ordinary user and assistant text stays visible', (tester) async {
    await tester.pumpWidget(
      _timelineHost(const [
        AgentConversationEvent(
          id: 'user',
          kind: AgentEventKind.user,
          text: 'Keep this exact user input.',
        ),
        AgentConversationEvent(
          id: 'assistant',
          kind: AgentEventKind.assistant,
          text: 'Keep this exact assistant answer.',
        ),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('Keep this exact user input.'), findsOneWidget);
    expect(find.text('Keep this exact assistant answer.'), findsOneWidget);
    expect(_details('user'), findsOneWidget);
    expect(_details('assistant'), findsOneWidget);
    expect(_toggle('user'), findsNothing);
    expect(_toggle('assistant'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('collapsed rich rows build neither detail nor live listeners', (
    tester,
  ) async {
    final live = _TrackingText('Hidden live reasoning.');
    addTearDown(live.dispose);
    const events = [
      AgentConversationEvent(
        id: 'reasoning',
        kind: AgentEventKind.reasoning,
        text: 'Hidden recorded reasoning.',
      ),
      AgentConversationEvent(
        id: 'plan',
        kind: AgentEventKind.plan,
        plan: [AgentPlanStep(text: 'Hidden plan step.')],
      ),
      AgentConversationEvent(
        id: 'call',
        kind: AgentEventKind.toolCall,
        toolName: 'read_file',
        text: 'Hidden tool arguments.',
      ),
      AgentConversationEvent(
        id: 'result',
        kind: AgentEventKind.toolResult,
        text: 'Hidden tool output.',
      ),
      AgentConversationEvent(
        id: 'file',
        kind: AgentEventKind.fileChange,
        files: [
          AgentFileChange(
            path: 'lib/hidden.dart',
            diff: 'Hidden diff body.',
          ),
        ],
      ),
    ];
    await tester.pumpWidget(
      _timelineHost(
        events,
        liveTextOf: (id) => id == 'reasoning' ? live : null,
      ),
    );
    await tester.pumpAndSettle();

    // Positive header assertions prevent an offscreen-row false positive.
    for (final event in events) {
      expect(_toggle(event.id), findsOneWidget);
      expect(_details(event.id), findsNothing);
    }
    expect(find.text('Hidden recorded reasoning.'), findsNothing);
    expect(find.text('Hidden live reasoning.'), findsNothing);
    expect(find.text('Hidden plan step.'), findsNothing);
    expect(find.text('Hidden tool arguments.'), findsNothing);
    expect(find.text('Hidden tool output.'), findsNothing);
    expect(find.text('lib/hidden.dart'), findsNothing);
    expect(find.text('Hidden diff body.'), findsNothing);
    expect(live.listenerCount, 0);
    expect(live.readCount, 0);

    live.replace('Still hidden after a delta.');
    await tester.pump();
    expect(live.listenerCount, 0);
    expect(live.readCount, 0);

    await tester.tap(_toggle('reasoning'));
    await tester.pumpAndSettle();
    expect(_details('reasoning'), findsOneWidget);
    expect(find.text('Still hidden after a delta.'), findsOneWidget);
    expect(live.listenerCount, 1);
    expect(live.readCount, greaterThan(0));

    await tester.tap(_toggle('reasoning'));
    await tester.pumpAndSettle();
    expect(_details('reasoning'), findsNothing);
    expect(live.listenerCount, 0);
    final readsWhileClosed = live.readCount;
    live.replace('Another hidden delta.');
    await tester.pump();
    expect(live.readCount, readsWhileClosed);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pending trailing controls act without expanding history', (
    tester,
  ) async {
    var approvals = 0;
    await tester.pumpWidget(
      _timelineHost(
        const [
          AgentConversationEvent(
            id: 'approval',
            kind: AgentEventKind.approval,
            text: 'Historical approval payload.',
          ),
        ],
        trailingBuilder: (context, event) => TextButton(
          key: const ValueKey('allow-write'),
          onPressed: () => approvals++,
          child: const Text('允许写入'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(_toggle('approval'), findsOneWidget);
    expect(_details('approval'), findsNothing);
    expect(find.text('Historical approval payload.'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('allow-write')));
    await tester.pumpAndSettle();
    expect(approvals, 1);
    expect(_details('approval'), findsNothing);
  });

  testWidgets('expansion survives replacement but resets across sessions', (
    tester,
  ) async {
    const original = AgentConversationEvent(
      id: 'shared-id',
      kind: AgentEventKind.reasoning,
      text: 'Session A recorded detail.',
      status: AgentEventStatus.running,
    );
    await tester.pumpWidget(_timelineHost(const [original]));
    await tester.pumpAndSettle();
    await tester.tap(_toggle(original.id));
    await tester.pumpAndSettle();
    expect(find.text(original.text), findsOneWidget);

    final replacement = original.copyWith(
      text: 'Session A updated detail.',
      status: AgentEventStatus.completed,
      durationMs: 900,
    );
    await tester.pumpWidget(_timelineHost([replacement]));
    await tester.pumpAndSettle();
    expect(_details(original.id), findsOneWidget);
    expect(find.text('Session A updated detail.'), findsOneWidget);
    expect(find.text(original.text), findsNothing);

    final otherSession = original.copyWith(text: 'Session B private detail.');
    await tester.pumpWidget(_timelineHost([otherSession], sessionKey: 'B'));
    await tester.pumpAndSettle();
    expect(_toggle(original.id), findsOneWidget);
    expect(_details(original.id), findsNothing);
    expect(find.text('Session A updated detail.'), findsNothing);
    expect(find.text(otherSession.text), findsNothing);

    await tester.tap(_toggle(original.id));
    await tester.pumpAndSettle();
    expect(find.text(otherSession.text), findsOneWidget);
    await tester.pumpWidget(_timelineHost([replacement]));
    await tester.pumpAndSettle();
    expect(_details(original.id), findsNothing);
    expect(find.text(otherSession.text), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expansion returns after an actually disposed lazy row', (
    tester,
  ) async {
    final events = [
      for (var index = 0; index < 80; index++)
        AgentConversationEvent(
          id: 'reason-$index',
          kind: AgentEventKind.reasoning,
          text: 'Recorded reasoning $index.',
        ),
    ];
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();
    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(_toggle('reason-0'));
    await tester.pumpAndSettle();
    expect(find.text('Recorded reasoning 0.'), findsOneWidget);
    final originalElement = tester.element(_tile('reason-0'));

    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(_tile('reason-0'), findsNothing);
    expect(originalElement.mounted, isFalse);

    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_tile('reason-0'), findsOneWidget);
    expect(_details('reason-0'), findsOneWidget);
    expect(find.text('Recorded reasoning 0.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('44 pixel header supports Enter, Space and touch activation', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const AgentConversationEventTile(
          event: AgentConversationEvent(
            id: 'keyboard',
            kind: AgentEventKind.toolResult,
            text: 'Keyboard-accessible result.',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final header = _toggle('keyboard');
    expect(tester.getSize(header).height, greaterThanOrEqualTo(44));
    expect(tester.getSize(header).width, greaterThanOrEqualTo(44));
    expect(_details('keyboard'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Keyboard-accessible result.'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(_details('keyboard'), findsNothing);

    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(_details('keyboard'), findsOneWidget);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(_details('keyboard'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('variable-height prepend and append retain the reading anchor', (
    tester,
  ) async {
    var events = _page(40, 100);
    await tester.pumpWidget(_timelineHost(events, hasEarlier: true));
    await tester.pumpAndSettle();
    expect(_tile('message-99'), findsOneWidget);
    expect(_position(tester).extentAfter, lessThan(1));

    // Move away from the live tail before loading a variable-height page.
    _position(tester).jumpTo(120);
    await tester.pumpAndSettle();
    final original = _visibleTile(tester);
    final originalY = tester.getTopLeft(original).dy;
    events = [..._page(10, 40), ...events];
    await tester.pumpWidget(_timelineHost(events, hasEarlier: true));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(original).dy, closeTo(originalY, 1));

    // Read inside the first prepended page before prepending another page.
    _position(tester).jumpTo(-600);
    await tester.pumpAndSettle();
    final earlier = _visibleTile(tester);
    final earlierY = tester.getTopLeft(earlier).dy;
    events = [..._page(0, 10), ...events];
    await tester.pumpWidget(_timelineHost(events, hasEarlier: true));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(earlier).dy, closeTo(earlierY, 1));

    events = [...events, ..._page(100, 103)];
    await tester.pumpWidget(_timelineHost(events, hasEarlier: true));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(earlier).dy, closeTo(earlierY, 1));
    expect(_position(tester).extentAfter, greaterThan(32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('live-only growth follows the tail but never steals reading', (
    tester,
  ) async {
    final live = _TrackingText('Initial live answer.');
    addTearDown(live.dispose);
    final events = [
      ..._page(0, 18),
      const AgentConversationEvent(
        id: 'live',
        kind: AgentEventKind.assistant,
        status: AgentEventStatus.running,
      ),
    ];
    await tester.pumpWidget(
      _timelineHost(events, liveTextOf: (id) => id == 'live' ? live : null),
    );
    await tester.pumpAndSettle();
    expect(_tile('live'), findsOneWidget);
    expect(live.listenerCount, 1);
    expect(_position(tester).extentAfter, lessThan(1));
    final beforeGrowth = _position(tester).pixels;

    // Only the notifier changes: a parent rebuild cannot rescue bottom-follow.
    live.replace(List.generate(9, (line) => 'Live line $line.').join('\n'));
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, greaterThan(beforeGrowth));
    expect(_position(tester).extentAfter, lessThan(1));

    // Keep the streaming row mounted while the reader moves above the tail.
    final position = _position(tester);
    position.jumpTo(position.maxScrollExtent - 100);
    await tester.pumpAndSettle();
    expect(live.listenerCount, 1);
    final readingOffset = _position(tester).pixels;
    final anchor = _visibleTile(tester);
    final anchorY = tester.getTopLeft(anchor).dy;
    live.replace(List.generate(16, (line) => 'Live line $line.').join('\n'));
    await tester.pumpAndSettle();
    expect(_position(tester).pixels, closeTo(readingOffset, 1));
    expect(tester.getTopLeft(anchor).dy, closeTo(anchorY, 1));
    expect(_position(tester).extentAfter, greaterThan(32));

    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    live.replace(List.generate(20, (line) => 'Live line $line.').join('\n'));
    await tester.pumpAndSettle();
    expect(_position(tester).extentAfter, lessThan(1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(live.listenerCount, 0);
  });

  testWidgets('live deltas reuse settled chunks without rebuilding actions', (
    tester,
  ) async {
    final prefix = List.filled(2100, 'a').join();
    final live = _TrackingText('$prefix\nInitial tail.');
    addTearDown(live.dispose);
    var actionBuilds = 0;
    await tester.pumpWidget(
      _timelineHost(
        const [
          AgentConversationEvent(
            id: 'chunked',
            kind: AgentEventKind.assistant,
            status: AgentEventStatus.running,
          ),
        ],
        liveTextOf: (id) => live,
        trailingBuilder: (context, event) {
          actionBuilds++;
          return const Text('Stable message actions.');
        },
      ),
    );
    await tester.pumpAndSettle();
    final renderer = find.descendant(
      of: _tile('chunked'),
      matching: find.byType(AgentConversationText),
    );
    expect(renderer, findsOneWidget);
    final settled = find.byKey(
      const ValueKey('agent-event-chunked-chunk-0'),
    );
    final settledWidget = tester.widget(settled);
    final buildsBeforeDelta = actionBuilds;
    expect(
      find.descendant(of: renderer, matching: find.byType(Text)),
      findsWidgets,
    );
    expect(
      find.descendant(of: renderer, matching: find.byType(SelectableText)),
      findsNothing,
    );

    live.replace('$prefix\nInitial tail. More output.');
    await tester.pumpAndSettle();
    expect(identical(tester.widget(settled), settledWidget), isTrue);
    expect(find.text('Initial tail. More output.'), findsOneWidget);
    expect(actionBuilds, buildsBeforeDelta);

    live.replace('Source replaced the answer instead of appending.');
    await tester.pumpAndSettle();
    expect(
      find.text('Source replaced the answer instead of appending.'),
      findsOneWidget,
    );
    expect(find.text('$prefix\n'), findsNothing);
    expect(actionBuilds, buildsBeforeDelta);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(live.listenerCount, 0);
  });
}

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 400, height: 480, child: child),
    ),
  ),
);

Widget _timelineHost(
  List<AgentConversationEvent> events, {
  String sessionKey = 'A',
  bool hasEarlier = false,
  bool loadingEarlier = false,
  VoidCallback? onLoadEarlier,
  ValueListenable<String>? Function(String)? liveTextOf,
  Widget? Function(BuildContext, AgentConversationEvent)? trailingBuilder,
}) => _host(
  AgentConversationTimeline(
    events: events,
    sessionKey: sessionKey,
    hasEarlier: hasEarlier,
    loadingEarlier: loadingEarlier,
    onLoadEarlier: onLoadEarlier,
    liveTextOf: liveTextOf,
    trailingBuilder: trailingBuilder,
  ),
);

Finder _details(String id) => find.byKey(ValueKey('agent-event-details-$id'));

Finder _toggle(String id) => find.byKey(ValueKey('agent-event-toggle-$id'));

Finder _tile(String id, {String sessionKey = 'A'}) =>
    find.byKey(ValueKey((sessionKey, id)));

ScrollPosition _position(WidgetTester tester) => tester
    .widget<CustomScrollView>(find.byType(CustomScrollView))
    .controller!
    .position;

Finder _visibleTile(WidgetTester tester) {
  final viewport = tester.getRect(find.byType(CustomScrollView));
  for (final element in find.byType(AgentConversationEventTile).evaluate()) {
    final tile = find.byKey(element.widget.key!);
    final rect = tester.getRect(tile);
    if (rect.top >= viewport.top && rect.top < viewport.bottom - 24) return tile;
  }
  throw StateError('Expected a keyed event tile inside the viewport.');
}

List<AgentConversationEvent> _page(int start, int end) => [
  for (var index = start; index < end; index++)
    AgentConversationEvent(
      id: 'message-$index',
      kind: AgentEventKind.assistant,
      text: List.generate(
        1 + index % 5,
        (line) => 'Message $index, line $line.',
      ).join('\n'),
    ),
];

class _TrackingText extends ChangeNotifier implements ValueListenable<String> {
  _TrackingText(this._text);

  String _text;
  int listenerCount = 0;
  int readCount = 0;

  @override
  String get value {
    readCount++;
    return _text;
  }

  void replace(String text) {
    if (_text == text) return;
    _text = text;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    listenerCount++;
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    listenerCount--;
  }
}
