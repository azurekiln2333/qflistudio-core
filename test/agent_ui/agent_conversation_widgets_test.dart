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
    expect(_details('user'), findsNothing);
    expect(_details('assistant'), findsNothing);
    expect(_toggle('user'), findsNothing);
    expect(_toggle('assistant'), findsNothing);
    expect(
      tester.getTopLeft(_tile('assistant')).dy -
          tester.getBottomLeft(_tile('user')).dy,
      greaterThanOrEqualTo(8),
    );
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
          AgentFileChange(path: 'lib/hidden.dart', diff: 'Hidden diff body.'),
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
    expect(find.text('lib/hidden.dart'), findsOneWidget);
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
    expect(find.text('Historical approval payload.'), findsOneWidget);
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

  testWidgets('adjacent process steps group only at matching turn and parent', (
    tester,
  ) async {
    const events = [
      AgentConversationEvent(
        id: 'reason',
        kind: AgentEventKind.reasoning,
        text: 'Recorded reasoning detail.',
        summary: 'Checking the recorded input.',
        durationMs: 400,
        status: AgentEventStatus.completed,
        turnId: 'turn-1',
        parentId: 'assistant-1',
      ),
      AgentConversationEvent(
        id: 'call',
        kind: AgentEventKind.toolCall,
        text: 'Recorded tool arguments.',
        toolName: 'read_file',
        durationMs: 700,
        status: AgentEventStatus.completed,
        turnId: 'turn-1',
        parentId: 'assistant-1',
      ),
      AgentConversationEvent(
        id: 'output',
        kind: AgentEventKind.toolResult,
        text: 'Recorded command output.',
        summary: 'Read the recorded command output.',
        toolName: 'read_file',
        status: AgentEventStatus.completed,
        turnId: 'turn-1',
        parentId: 'assistant-1',
      ),
      AgentConversationEvent(
        id: 'file-error',
        kind: AgentEventKind.fileChange,
        status: AgentEventStatus.error,
        text: 'Recorded file error.',
        files: [AgentFileChange(path: 'lib/result.dart', additions: 2)],
        turnId: 'turn-1',
        parentId: 'assistant-1',
      ),
      AgentConversationEvent(
        id: 'approval',
        kind: AgentEventKind.approval,
        status: AgentEventStatus.queued,
        text: 'Waiting for approval.',
        turnId: 'turn-1',
        parentId: 'assistant-1',
      ),
    ];
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();

    final group = _groupToggle('reason');
    expect(group, findsOneWidget);
    expect(find.text('Read the recorded command output.'), findsOneWidget);
    expect(find.text('Checking the recorded input.'), findsNothing);
    expect(find.text('Recorded reasoning detail.'), findsNothing);
    expect(find.text('Recorded tool arguments.'), findsNothing);
    expect(_tile('output'), findsNothing);
    expect(_tile('file-error'), findsOneWidget);
    expect(_tile('approval'), findsOneWidget);
    expect(find.text('lib/result.dart'), findsOneWidget);
    expect(find.text('Recorded file error.'), findsOneWidget);
    expect(find.text('Waiting for approval.'), findsOneWidget);
    expect(find.text('过程步骤 · 3 项'), findsOneWidget);
    expect(
      find.textContaining('事件时长范围 400 毫秒–700 毫秒 · 1 项无时长'),
      findsOneWidget,
    );
    expect(find.textContaining('毫秒'), findsOneWidget);
    expect(find.textContaining('700 毫秒'), findsOneWidget);
    expect(
      tester.getTopLeft(_tile('file-error')).dy,
      greaterThan(tester.getTopLeft(group).dy),
    );

    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(find.text('Recorded reasoning detail.'), findsNothing);
    expect(_toggle('reason'), findsOneWidget);
    expect(_toggle('call'), findsOneWidget);
    expect(_toggle('output'), findsOneWidget);
    expect(find.text('Recorded command output.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('running group opens latest step and respects user choice', (
    tester,
  ) async {
    const reasoning = AgentConversationEvent(
      id: 'reason-step',
      kind: AgentEventKind.reasoning,
      text: 'Completed reasoning detail.',
      status: AgentEventStatus.completed,
      turnId: 'turn-live',
      parentId: 'assistant-live',
    );
    const running = AgentConversationEvent(
      id: 'running-step',
      kind: AgentEventKind.plan,
      text: 'Current plan detail.',
      status: AgentEventStatus.running,
      turnId: 'turn-live',
      parentId: 'assistant-live',
    );
    await tester.pumpWidget(_timelineHost(const [reasoning, running]));
    await tester.pumpAndSettle();

    final group = _groupToggle('reason-step');
    expect(_groupDetails('reason-step'), findsOneWidget);
    expect(find.text('Current plan detail.'), findsOneWidget);
    expect(find.text('Completed reasoning detail.'), findsNothing);

    final completed = [
      reasoning,
      running.copyWith(
        status: AgentEventStatus.completed,
        text: 'Finished plan detail.',
      ),
    ];
    await tester.pumpWidget(_timelineHost(completed));
    await tester.pumpAndSettle();
    expect(_groupDetails('reason-step'), findsNothing);

    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(find.text('Finished plan detail.'), findsNothing);
    await tester.tap(_toggle('running-step'));
    await tester.pumpAndSettle();
    expect(find.text('Finished plan detail.'), findsOneWidget);

    final updated = [
      reasoning.copyWith(text: 'Updated recorded reasoning.'),
      completed.last.copyWith(text: 'Updated finished plan.'),
    ];
    await tester.pumpWidget(_timelineHost(updated));
    await tester.pumpAndSettle();
    expect(_groupDetails('reason-step'), findsOneWidget);
    expect(find.text('Updated finished plan.'), findsOneWidget);
    expect(find.text('Updated recorded reasoning.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tool results group only with evidenced same-level neighbors', (
    tester,
  ) async {
    const relationships = [
      (
        turnA: 'turn',
        parentA: null,
        turnB: 'turn',
        parentB: null,
        grouped: true,
      ),
      (turnA: 'turn', parentA: '', turnB: 'turn', parentB: null, grouped: true),
      (
        turnA: 'turn',
        parentA: 'root',
        turnB: 'turn',
        parentB: 'root',
        grouped: true,
      ),
      (
        turnA: 'turn',
        parentA: null,
        turnB: 'other',
        parentB: null,
        grouped: false,
      ),
      (
        turnA: 'turn',
        parentA: null,
        turnB: 'turn',
        parentB: 'root',
        grouped: false,
      ),
      (
        turnA: 'turn',
        parentA: 'root',
        turnB: 'turn',
        parentB: 'call',
        grouped: false,
      ),
      (
        turnA: null,
        parentA: 'root',
        turnB: null,
        parentB: 'root',
        grouped: false,
      ),
      (turnA: '', parentA: null, turnB: '', parentB: null, grouped: false),
    ];
    for (var index = 0; index < relationships.length; index++) {
      final relation = relationships[index];
      final events = [
        AgentConversationEvent(
          id: 'call',
          kind: AgentEventKind.toolCall,
          text: 'Recorded arguments.',
          turnId: relation.turnA,
          parentId: relation.parentA,
          toolCallId: 'same-call',
        ),
        AgentConversationEvent(
          id: 'result',
          kind: AgentEventKind.toolResult,
          text: 'Recorded output.',
          turnId: relation.turnB,
          parentId: relation.parentB,
          toolCallId: 'same-call',
        ),
      ];
      final session = 'relationship-$index';
      await tester.pumpWidget(_timelineHost(events, sessionKey: session));
      await tester.pumpAndSettle();
      if (relation.grouped) {
        expect(_groupToggle('call'), findsOneWidget);
        expect(_tile('result', sessionKey: session), findsNothing);
      } else {
        expect(_groupToggle('call'), findsNothing);
        expect(_tile('call', sessionKey: session), findsOneWidget);
        expect(_tile('result', sessionKey: session), findsOneWidget);
        expect(
          tester.getTopLeft(_tile('result', sessionKey: session)).dy,
          greaterThan(tester.getTopLeft(_tile('call', sessionKey: session)).dy),
        );
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('top-level reasoning and plan use only supplied summaries', (
    tester,
  ) async {
    final events = [
      _process('top-reason').copyWith(
        parentId: null,
        summary: 'Checking the supplied input.',
        durationMs: 500,
      ),
      _process('top-plan', kind: AgentEventKind.plan).copyWith(
        parentId: null,
        summary: 'Prepared the recorded steps.',
        durationMs: 500,
      ),
    ];
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();
    expect(_groupToggle('top-reason'), findsOneWidget);
    expect(find.text('Prepared the recorded steps.'), findsOneWidget);
    expect(find.text('Checking the supplied input.'), findsNothing);
    expect(find.text(events.first.text), findsNothing);
    expect(find.text(events.last.text), findsNothing);
    expect(find.textContaining('事件时长 500 毫秒'), findsOneWidget);

    await tester.pumpWidget(
      _timelineHost([
        for (final event in events)
          event.copyWith(summary: null, status: AgentEventStatus.unknown),
      ]),
    );
    await tester.pumpAndSettle();
    expect(_groupToggle('top-reason'), findsOneWidget);
    expect(find.text('Prepared the recorded steps.'), findsNothing);
    expect(find.text('已完成'), findsNothing);
    expect(find.textContaining('2 项状态未知'), findsOneWidget);
    expect(find.text(events.first.text), findsNothing);
    expect(find.text(events.last.text), findsNothing);

    await tester.pumpWidget(
      _timelineHost([
        events.first.copyWith(summary: null, status: AgentEventStatus.unknown),
        events.last.copyWith(summary: null, status: AgentEventStatus.running),
      ]),
    );
    await tester.pumpAndSettle();
    expect(_groupToggle('top-reason'), findsOneWidget);
    expect(find.textContaining('执行中 · 1 项状态未知'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('groups report event duration ranges and missing timings', (
    tester,
  ) async {
    final events = [
      _process('timing-reason').copyWith(durationMs: 400),
      _process('timing-call', kind: AgentEventKind.toolCall)
          .copyWith(durationMs: 700),
      _process('timing-rest', kind: AgentEventKind.toolResult),
    ];
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();
    expect(_groupToggle('timing-reason'), findsOneWidget);
    expect(
      find.descendant(
        of: _groupToggle('timing-reason'),
        matching: find.text(
          '事件时长范围 400 毫秒–700 毫秒 · 1 项无时长 · 已完成',
        ),
      ),
      findsOneWidget,
    );

    await tester.pumpWidget(
      _timelineHost([
        for (final event in events)
          event.copyWith(durationMs: null, status: AgentEventStatus.unknown),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _groupToggle('timing-reason'),
        matching: find.text('3 项无时长 · 3 项状态未知'),
      ),
      findsOneWidget,
    );
    expect(find.text('已完成'), findsNothing);

    await tester.pumpWidget(
      _timelineHost([
        events.first.copyWith(status: AgentEventStatus.running),
        events.last.copyWith(status: AgentEventStatus.completed),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _groupToggle('timing-reason'),
        matching: find.textContaining('执行中'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('状态未知'), findsNothing);

    await tester.pumpWidget(
      _timelineHost([
        events.first.copyWith(durationMs: 1500),
        events.last.copyWith(durationMs: 2400),
      ]),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: _groupToggle('timing-reason'),
        matching: find.text('事件时长范围 1.5 秒–2.4 秒 · 1 项无时长 · 已完成'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('answers decisions errors and file facts split process groups', (
    tester,
  ) async {
    const visibleEvents = [
      AgentConversationEvent(
        id: 'answer',
        kind: AgentEventKind.assistant,
        text: 'The recorded answer.',
      ),
      AgentConversationEvent(
        id: 'approval',
        kind: AgentEventKind.approval,
        text: 'Allow this command?',
        status: AgentEventStatus.queued,
      ),
      AgentConversationEvent(
        id: 'question',
        kind: AgentEventKind.approval,
        text: 'Which recorded option do you choose?',
      ),
      AgentConversationEvent(
        id: 'error',
        kind: AgentEventKind.toolResult,
        text: 'The recorded command failed.',
        status: AgentEventStatus.error,
      ),
      AgentConversationEvent(
        id: 'files',
        kind: AgentEventKind.fileChange,
        files: [
          AgentFileChange(path: 'lib/changed.dart', additions: 3, deletions: 1),
          AgentFileChange(path: 'lib/unknown.dart'),
        ],
      ),
      AgentConversationEvent(
        id: 'result-files',
        kind: AgentEventKind.toolResult,
        text: 'Hidden tool output with visible file facts.',
        files: [AgentFileChange(path: 'lib/from-tool.dart', additions: 2)],
      ),
    ];
    for (final visible in visibleEvents) {
      final session = 'visible-${visible.id}';
      final event = visible.copyWith(turnId: 'turn', parentId: 'root');
      await tester.pumpWidget(
        _timelineHost([
          _process('before-1'),
          _process('before-2'),
          event,
          _process('after-1'),
          _process('after-2'),
        ], sessionKey: session),
      );
      await tester.pumpAndSettle();
      expect(_groupToggle('before-1'), findsOneWidget);
      expect(_groupToggle('after-1'), findsOneWidget);
      expect(_tile(event.id, sessionKey: session), findsOneWidget);
      expect(_details(event.id), findsNothing);
      if (event.kind != AgentEventKind.toolResult ||
          event.status == AgentEventStatus.error) {
        if (event.text.isNotEmpty) {
          expect(find.text(event.text), findsOneWidget);
        }
      }
      for (final file in event.files) {
        expect(find.text(file.path), findsOneWidget);
      }
      if (event.id == 'files') {
        expect(find.text('+3 -1'), findsOneWidget);
        expect(find.textContaining('2 个文件'), findsOneWidget);
        expect(find.textContaining('+0'), findsNothing);
        expect(find.textContaining('-0'), findsNothing);
      }
      if (event.id == 'result-files') {
        expect(find.text(event.text), findsNothing);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('group actions remain usable without mounting hidden detail', (
    tester,
  ) async {
    final live = _TrackingText('Private live process detail.');
    addTearDown(live.dispose);
    var replies = 0;
    final events = [_process('action-reason'), _process('action-result')];
    await tester.pumpWidget(
      _timelineHost(
        events,
        liveTextOf: (id) => id == 'action-reason' ? live : null,
        trailingBuilder: (context, event) => event.id == 'action-reason'
            ? TextButton(
                key: const ValueKey('answer-question'),
                onPressed: () => replies++,
                child: const Text('Use the recorded option'),
              )
            : null,
      ),
    );
    await tester.pumpAndSettle();
    expect(_groupDetails('action-reason'), findsNothing);
    expect(_tile('action-reason'), findsNothing);
    expect(live.listenerCount, 0);
    expect(live.readCount, 0);
    await tester.tap(find.byKey(const ValueKey('answer-question')));
    await tester.pumpAndSettle();
    expect(replies, 1);

    await tester.tap(_groupToggle('action-reason'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-question')), findsOneWidget);
    expect(live.listenerCount, 0);
    await tester.tap(_toggle('action-reason'));
    await tester.pumpAndSettle();
    expect(live.listenerCount, 1);
    await tester.tap(_groupToggle('action-reason'));
    await tester.pumpAndSettle();
    expect(live.listenerCount, 0);
    expect(find.byKey(const ValueKey('answer-question')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('only the latest running child follows automatic defaults', (
    tester,
  ) async {
    final first = _process('first', status: AgentEventStatus.running);
    final second = _process('second', status: AgentEventStatus.running);
    final result = _process('settled', kind: AgentEventKind.toolResult);
    await tester.pumpWidget(_timelineHost([first, second, result]));
    await tester.pumpAndSettle();
    expect(_groupDetails('first'), findsOneWidget);
    expect(_details('first'), findsNothing);
    expect(_details('second'), findsOneWidget);
    expect(_details('settled'), findsNothing);

    final completedSecond = second.copyWith(status: AgentEventStatus.completed);
    await tester.pumpWidget(_timelineHost([first, completedSecond, result]));
    await tester.pumpAndSettle();
    expect(_details('first'), findsOneWidget);
    expect(_details('second'), findsNothing);
    expect(_details('settled'), findsNothing);

    final newest = _process('newest', status: AgentEventStatus.running);
    await tester.pumpWidget(
      _timelineHost([first, completedSecond, result, newest]),
    );
    await tester.pumpAndSettle();
    expect(_details('first'), findsNothing);
    expect(_details('newest'), findsOneWidget);
    await tester.tap(_toggle('first'));
    await tester.pumpAndSettle();
    expect(_details('first'), findsOneWidget);

    await tester.pumpWidget(
      _timelineHost([
        first.copyWith(status: AgentEventStatus.completed),
        completedSecond,
        result,
        newest.copyWith(status: AgentEventStatus.completed),
      ]),
    );
    await tester.pumpAndSettle();
    expect(_groupDetails('first'), findsNothing);
    await tester.tap(_groupToggle('first'));
    await tester.pumpAndSettle();
    expect(_details('first'), findsOneWidget);
    expect(_details('newest'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('user group and child overrides outlive completion', (
    tester,
  ) async {
    final events = [
      _process('manual-first'),
      _process('manual-running', status: AgentEventStatus.running),
    ];
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();
    await tester.tap(_groupToggle('manual-first'));
    await tester.pumpAndSettle();
    expect(_groupDetails('manual-first'), findsNothing);
    final updated = [
      ...events,
      _process('manual-newest', status: AgentEventStatus.running),
    ];
    await tester.pumpWidget(_timelineHost(updated));
    await tester.pumpAndSettle();
    expect(_groupDetails('manual-first'), findsNothing);

    // Choosing open is also explicit, not a return to an automatic default.
    await tester.tap(_groupToggle('manual-first'));
    await tester.pumpAndSettle();
    await tester.tap(_toggle('manual-newest'));
    await tester.pumpAndSettle();
    await tester.tap(_toggle('manual-newest'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      _timelineHost([
        for (final event in updated)
          event.copyWith(status: AgentEventStatus.completed),
      ]),
    );
    await tester.pumpAndSettle();
    expect(_groupDetails('manual-first'), findsOneWidget);
    expect(_details('manual-newest'), findsOneWidget);
    expect(_details('manual-running'), findsNothing);
    await tester.tap(_toggle('manual-first'));
    await tester.pumpAndSettle();
    expect(_details('manual-first'), findsOneWidget);

    await tester.pumpWidget(_timelineHost(updated, sessionKey: 'other'));
    await tester.pumpAndSettle();
    expect(_groupDetails('manual-first'), findsOneWidget);
    expect(_details('manual-newest'), findsOneWidget);
    expect(_details('manual-first'), findsNothing);
    await tester.tap(_groupToggle('manual-first'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_timelineHost(updated));
    await tester.pumpAndSettle();
    expect(_groupDetails('manual-first'), findsOneWidget);
    expect(_details('manual-newest'), findsOneWidget);
    expect(_details('manual-first'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('choices survive singleton grouping prepend and group eviction', (
    tester,
  ) async {
    final first = _process('single', status: AgentEventStatus.running);
    final result = _process('single-result', kind: AgentEventKind.toolResult);
    await tester.pumpWidget(_timelineHost([first]));
    await tester.pumpAndSettle();
    expect(_details('single'), findsOneWidget);
    await tester.tap(_toggle('single'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_timelineHost([first, result]));
    await tester.pumpAndSettle();
    expect(_groupDetails('single'), findsOneWidget);
    expect(_details('single'), findsNothing);
    await tester.tap(_toggle('single-result'));
    await tester.pumpAndSettle();
    expect(_details('single-result'), findsOneWidget);
    await tester.tap(_groupToggle('single'));
    await tester.pumpAndSettle();

    final prefix = _process('prepended');
    await tester.pumpWidget(_timelineHost([prefix, first, result]));
    await tester.pumpAndSettle();
    expect(_groupToggle('prepended'), findsOneWidget);
    expect(_groupDetails('prepended'), findsNothing);
    final tail = _process('appended', status: AgentEventStatus.running);
    await tester.pumpWidget(_timelineHost([prefix, first, result, tail]));
    await tester.pumpAndSettle();
    expect(_groupDetails('prepended'), findsNothing);

    // Both the former first row and its prepended neighbor leave the window.
    await tester.pumpWidget(_timelineHost([result, tail]));
    await tester.pumpAndSettle();
    expect(_groupToggle('single-result'), findsOneWidget);
    expect(_groupDetails('single-result'), findsNothing);
    await tester.tap(_groupToggle('single-result'));
    await tester.pumpAndSettle();
    expect(_details('single-result'), findsOneWidget);
    expect(_details('appended'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('process groups stay unframed with only an inset detail rule', (
    tester,
  ) async {
    await tester.pumpWidget(
      _timelineHost([_process('plain-1'), _process('plain-2')]),
    );
    await tester.pumpAndSettle();
    final materialFinder = find
        .ancestor(of: _groupToggle('plain-1'), matching: find.byType(Material))
        .first;
    final material = tester.widget<Material>(materialFinder);
    expect(material.type, MaterialType.transparency);
    expect(material.elevation, 0);
    expect(material.borderRadius, isNull);
    expect(material.shape, isNull);
    expect(material.clipBehavior, Clip.none);
    expect(_groupDetails('plain-1'), findsNothing);

    await tester.tap(_groupToggle('plain-1'));
    await tester.pumpAndSettle();
    final rule = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: _groupDetails('plain-1'),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    final decoration = rule.decoration as BoxDecoration;
    final border = decoration.border! as Border;
    expect(decoration.color, isNull);
    expect(decoration.borderRadius, isNull);
    expect(decoration.boxShadow, isNull);
    expect(border.left.width, 1);
    expect(border.top, BorderSide.none);
    expect(border.right, BorderSide.none);
    expect(border.bottom, BorderSide.none);
    expect(tester.takeException(), isNull);
  });

  testWidgets('group disclosure choices return after lazy disposal', (
    tester,
  ) async {
    final group = [_process('kept-1'), _process('kept-2')];
    await tester.pumpWidget(_timelineHost(group));
    await tester.pumpAndSettle();
    await tester.tap(_groupToggle('kept-1'));
    await tester.pumpAndSettle();
    await tester.tap(_toggle('kept-1'));
    await tester.pumpAndSettle();
    final originalElement = tester.element(_tile('kept-1'));

    await tester.pumpWidget(_timelineHost([...group, ..._page(0, 80)]));
    await tester.pumpAndSettle();
    _position(tester).jumpTo(_position(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    expect(_groupToggle('kept-1'), findsNothing);
    expect(originalElement.mounted, isFalse);
    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(_groupDetails('kept-1'), findsOneWidget);
    expect(_details('kept-1'), findsOneWidget);
    expect(_details('kept-2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prepending into an expanded group preserves its visible child', (
    tester,
  ) async {
    final events = [
      for (var index = 0; index < 18; index++) _process('grouped-$index'),
      ..._page(0, 12),
    ];
    await tester.pumpWidget(_timelineHost(events, hasEarlier: true));
    await tester.pumpAndSettle();
    _position(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(_groupToggle('grouped-0'));
    await tester.pumpAndSettle();
    _position(tester).jumpTo(180);
    await tester.pumpAndSettle();
    final anchor = _visibleTile(tester);
    final anchorY = tester.getTopLeft(anchor).dy;
    final anchorKey = tester.widget(anchor).key;
    await tester.pumpWidget(
      _timelineHost([
        for (var index = 0; index < 4; index++)
          _process('older-grouped-$index'),
        ...events,
      ], hasEarlier: true),
    );
    await tester.pumpAndSettle();
    expect(_groupDetails('older-grouped-0'), findsOneWidget);
    expect(find.byKey(anchorKey!), findsOneWidget);
    expect(tester.getTopLeft(anchor).dy, closeTo(anchorY, 1));
    expect(_position(tester).extentAfter, greaterThan(32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('bounded history eviction retains a visible reading anchor', (
    tester,
  ) async {
    final events = _page(0, 80);
    await tester.pumpWidget(_timelineHost(events));
    await tester.pumpAndSettle();
    _position(tester).jumpTo(1000);
    await tester.pumpAndSettle();
    final anchor = _visibleTile(tester);
    final anchorId = tester.widget<AgentConversationEventTile>(anchor).event.id;
    final index = events.indexWhere((event) => event.id == anchorId);
    final anchorY = tester.getTopLeft(anchor).dy;
    expect(index, greaterThan(2));
    await tester.pumpWidget(_timelineHost(events.sublist(index - 2)));
    await tester.pumpAndSettle();
    expect(anchor, findsOneWidget);
    expect(tester.getTopLeft(anchor).dy, closeTo(anchorY, 1));
    expect(_position(tester).extentAfter, greaterThan(32));
    expect(tester.takeException(), isNull);
  });

  testWidgets('transcript centers at 760 and remains padded when narrow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    const event = AgentConversationEvent(
      id: 'width',
      kind: AgentEventKind.assistant,
      text: 'Responsive transcript width.',
    );
    Future<void> pumpAtWidth(double width) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                height: 500,
                child: AgentConversationTimeline(
                  events: const [event],
                  sessionKey: 'width',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpAtWidth(1100);
    expect(tester.getSize(_tile('width', sessionKey: 'width')).width, 760);
    expect(tester.getTopLeft(_tile('width', sessionKey: 'width')).dx, 170);

    await pumpAtWidth(320);
    expect(tester.getSize(_tile('width', sessionKey: 'width')).width, 296);
    expect(tester.getTopLeft(_tile('width', sessionKey: 'width')).dx, 12);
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
    final settled = find.byKey(const ValueKey('agent-event-chunked-chunk-0'));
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

Finder _groupToggle(String id) =>
    find.byKey(ValueKey('agent-process-group-toggle-$id'));

Finder _groupDetails(String id) =>
    find.byKey(ValueKey('agent-process-group-details-$id'));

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
    if (rect.top >= viewport.top && rect.top < viewport.bottom - 24) {
      return tile;
    }
  }
  throw StateError('Expected a keyed event tile inside the viewport.');
}

AgentConversationEvent _process(
  String id, {
  AgentEventKind kind = AgentEventKind.reasoning,
  AgentEventStatus status = AgentEventStatus.completed,
}) => AgentConversationEvent(
  id: id,
  kind: kind,
  text: 'Recorded detail for $id.',
  status: status,
  turnId: 'turn',
  parentId: 'root',
);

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
