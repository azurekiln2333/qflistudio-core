import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/chat/agent_message_event.dart';
import 'package:qfli_studio_core/chat/chat_transcript.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/session/agent_session.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_agent_facade.dart';

import '../support/ai_relay_fixture.dart';

// These tests exercise the real facade and file store. The relay alone is
// scripted, using the same completed-turn fixture as existing facade suites.
void main() {
  late Directory root;
  late Directory project;
  late Directory sessionRoot;
  late _CountingStore store;
  late _ScriptedRelay relay;
  late ApiClient api;
  final stores = <_CountingStore>[];
  final facades = <VibeAgentFacade>[];

  setUp(() async {
    StudioProfile.current = null;
    root = await Directory.systemTemp.createTemp('local-facade-regression-');
    project = await Directory(p.join(root.path, 'project')).create();
    sessionRoot = Directory(p.join(root.path, 'sessions'));
    store = _CountingStore(root: sessionRoot);
    stores.add(store);
    await store.load();
    relay = _ScriptedRelay();
    api = ApiClient(transport: relay.client);
  });

  tearDown(() async {
    for (final current in stores) {
      current.releaseHistory();
    }
    for (final facade in facades.reversed) {
      await facade.cancel();
      await facade.flush();
      facade.dispose();
    }
    facades.clear();
    for (final current in stores.reversed) {
      await current.flush();
      current.dispose();
    }
    stores.clear();
    api.close();
    await root.delete(recursive: true);
    StudioProfile.current = null;
  });

  Future<VibeAgentFacade> openFacade(
    String sessionId, {
    _CountingStore? source,
    int limit = 12,
  }) async {
    final current = source ?? store;
    final page = await current.readTail(sessionId, limit: limit);
    final facade = VibeAgentFacade(
      api: api,
      tokenProvider: () => 'fixture-token',
      store: current,
      meta: current.metaOf(sessionId)!,
      projectRoot: project.path,
      projectName: 'fixture-project',
      language: 'python',
      restoredMessages: page.messages,
      hasEarlier: page.hasEarlier,
    );
    facades.add(facade);
    return facade;
  }

  Future<void> settle(VibeAgentFacade facade) async {
    await _waitFor(
      () =>
          facade.state != AgentRunState.running &&
          facade.state != AgentRunState.cancelling &&
          facade.state != AgentRunState.awaitingApproval,
    );
    expect(facade.lastError, isNull);
    expect(facade.state, AgentRunState.idle);
    await facade.flush();
    expect(facade.persistError, isNull);
  }

  test(
    'immutable message snapshots survive phase and permission updates',
    () async {
      final meta = await store.create('project', title: 'Snapshot fixture');
      await store.appendMessage(meta.id, {
        'id': 'm0',
        'role': 'assistant',
        'text': 'Restored answer',
      });
      final facade = await openFacade(meta.id);
      final restored = facade.messages;
      expect(facade.messages, same(restored));
      expect(() => restored.clear(), throwsUnsupportedError);

      facade.permission = AgentPermissionMode.readOnly;
      expect(facade.messages, same(restored));

      List<AgentMessageView>? previousMessages;
      AgentRunState? previousState;
      var reusedAtCompletion = false;
      facade.addListener(() {
        final messages = facade.messages;
        final state = facade.state;
        if (previousState == AgentRunState.running &&
            state == AgentRunState.idle &&
            identical(messages, previousMessages)) {
          reusedAtCompletion = true;
        }
        previousState = state;
        previousMessages = messages;
      });
      relay.replies.addAll([
        _textReply('First answer'),
        _textReply('Second answer'),
      ]);
      final sending = facade.send(
        'First prompt',
        permission: AgentPermissionMode.autoAcceptEdits,
      );
      final optimistic = facade.messages;
      expect(optimistic.last.pending, isTrue);
      expect(facade.messages, same(optimistic));
      await sending;
      await settle(facade);
      final firstTurn = facade.messages;
      expect(firstTurn, isNot(same(restored)));
      expect(firstTurn.first, same(restored.first));
      expect(reusedAtCompletion, isTrue);
      facade.permission = AgentPermissionMode.askEveryWrite;
      expect(facade.messages, same(firstTurn));

      await facade.send(
        'Second prompt',
        permission: AgentPermissionMode.autoAcceptEdits,
      );
      await settle(facade);
      final secondTurn = facade.messages;
      expect(firstTurn, hasLength(3));
      expect(secondTurn, hasLength(5));
      for (var index = 0; index < firstTurn.length; index++) {
        expect(secondTurn[index], same(firstTurn[index]));
      }
      expect(() => secondTurn.add(restored.first), throwsUnsupportedError);
    },
  );

  test(
    'generated IDs remain unique through tail paging and a fresh store reopen',
    () async {
      final meta = await store.create('project', title: 'ID fixture');
      final legacy = <Map<String, Object?>>[
        for (var index = 0; index < 140; index++)
          {'id': 'm$index', 'role': 'user', 'text': 'Legacy $index'},
      ];
      final legacyIds = {
        for (final message in legacy) message['id']! as String,
      };
      await store.write(meta.id, AgentTranscript(messages: legacy));
      final facade = await openFacade(meta.id);
      expect(facade.messages, hasLength(12));
      expect(facade.messages.first.id, 'm128');
      expect(facade.hasEarlier, isTrue);
      expect(store.historyReads, 0);

      relay.replies.add(_textReply('First answer'));
      await facade.send(
        'First new prompt',
        permission: AgentPermissionMode.autoAcceptEdits,
      );
      await settle(facade);
      final firstGenerated = facade.messages
          .skip(12)
          .map((view) => view.id)
          .toSet();
      expect(firstGenerated, hasLength(2));
      expect(firstGenerated.intersection(legacyIds), isEmpty);
      for (var page = 0; facade.hasEarlier && page < 4; page++) {
        await facade.loadEarlier();
      }
      expect(facade.hasEarlier, isFalse);
      expect(facade.messages, hasLength(142));
      final firstIds = facade.messages.map((view) => view.id).toList();
      expect(firstIds.toSet(), hasLength(firstIds.length));
      expect(firstIds.take(140), orderedEquals(legacyIds));
      await store.flush();

      final reopenedStore = _CountingStore(root: sessionRoot);
      stores.add(reopenedStore);
      await reopenedStore.load();
      final reopened = await openFacade(meta.id, source: reopenedStore);
      expect(reopened.messages, hasLength(12));
      expect(
        reopened.messages.map((view) => view.id),
        containsAll(firstGenerated),
      );
      expect(reopenedStore.historyReads, 0);
      relay.replies.add(_textReply('Second answer'));
      await reopened.send(
        'Second new prompt',
        permission: AgentPermissionMode.autoAcceptEdits,
      );
      await settle(reopened);
      final secondGenerated = reopened.messages
          .where((view) => !firstIds.contains(view.id))
          .map((view) => view.id)
          .toSet();
      expect(secondGenerated, hasLength(2));
      expect(secondGenerated.intersection(firstGenerated), isEmpty);
      await reopenedStore.flush();
      final saved = await reopenedStore.readTail(meta.id, limit: 200);
      final savedIds = saved.messages.map((row) => row['id']).toList();
      expect(savedIds, hasLength(144));
      expect(savedIds.toSet(), hasLength(144));
      expect(savedIds.take(142), orderedEquals(firstIds));
      expect(savedIds.skip(142), unorderedEquals(secondGenerated));
    },
  );

  test(
    'raw prompts, attachments, tool identity and recorded plans survive disk',
    () async {
      final meta = await store.create('project', title: 'Metadata fixture');
      await store.appendMessage(meta.id, {
        'id': 'legacy-user',
        'role': 'user',
        'text': 'Displayed attachment-only message',
        'sourceText': '',
        'attachedPaths': ['old-context.txt'],
      });
      await File(
        p.join(project.path, 'context.txt'),
      ).writeAsString('Read-only context');
      relay.replies.addAll([
        _toolReply([
          _call('write-1', 'write_file', {
            'path': 'result.txt',
            'content': 'Recorded output\n',
          }),
          _call('plan-1', 'todo', {
            'items': [
              {'id': 'a', 'title': 'Read source', 'status': 'done'},
              {'id': 'b', 'title': 'Review result', 'status': 'doing'},
              {'id': 'c', 'title': 'Report outcome', 'status': 'pending'},
            ],
          }),
        ]),
        _textReply('Recorded answer'),
      ]);
      final facade = await openFacade(meta.id);
      await facade.send(
        'Use the attached context',
        attachedPaths: ['context.txt'],
        permission: AgentPermissionMode.autoAcceptEdits,
      );
      await settle(facade);
      final users = facade.messages
          .where((view) => view.role == 'user')
          .toList();
      expect(AgentUserMessage.of(users.first).text, '');
      expect(AgentUserMessage.of(users.first).attachedPaths, [
        'old-context.txt',
      ]);
      expect(AgentUserMessage.of(users.last).text, 'Use the attached context');
      expect(AgentUserMessage.of(users.last).attachedPaths, ['context.txt']);
      expect(users.last.text, contains('context.txt'));

      final write = facade.messages.firstWhere(
        (view) => view.toolName == 'write_file',
      );
      final writeEvent = agentMessageEvent(write);
      expect(writeEvent.id, write.id);
      expect(writeEvent.toolCallId, 'write-1');
      expect(writeEvent.kind, AgentEventKind.toolResult);
      expect(writeEvent.status, AgentEventStatus.completed);
      expect(writeEvent.files.single.path, 'result.txt');
      expect(writeEvent.files.single.additions, isNull);
      expect(writeEvent.files.single.deletions, isNull);
      expect(writeEvent.durationMs, isNull);
      expect(write.changedPaths, ['result.txt']);
      expect(
        await File(p.join(project.path, 'result.txt')).readAsString(),
        'Recorded output\n',
      );

      final plan = facade.messages.firstWhere(
        (view) => view.toolName == 'todo',
      );
      final planEvent = agentMessageEvent(plan);
      expect(planEvent.kind, AgentEventKind.plan);
      expect(planEvent.toolCallId, 'plan-1');
      expect(planEvent.plan.map((step) => step.text), [
        'Read source',
        'Review result',
        'Report outcome',
      ]);
      expect(planEvent.plan.map((step) => step.status), [
        AgentEventStatus.completed,
        AgentEventStatus.running,
        AgentEventStatus.queued,
      ]);
      expect(planEvent.detailsAvailable, isTrue);
      await store.flush();
      final reopened = await openFacade(meta.id);
      for (final original in [users.first, users.last, write, plan]) {
        final restored = reopened.messages.firstWhere(
          (view) => view.id == original.id,
        );
        expect(restored.sourceText, original.sourceText);
        expect(restored.attachedPaths, original.attachedPaths);
        expect(restored.changedPaths, original.changedPaths);
        expect(restored.toolName, original.toolName);
        expect(
          restored.conversationEvent?.toJson(),
          original.conversationEvent?.toJson(),
        );
        expect(restored.pending, isFalse);
      }
      final savedHistory = await store.readHistory(meta.id);
      final callIds = savedHistory
          .where((entry) => entry['role'] == 'tool')
          .map((entry) => entry['tool_call_id']);
      expect(callIds, containsAll(['write-1', 'plan-1']));
    },
  );

  test('cancel and resend coalesce the same deferred history read', () async {
    final meta = await store.create('project', title: 'History fixture');
    await store.write(
      meta.id,
      const AgentTranscript(
        history: [
          {'role': 'user', 'content': 'Saved history prompt'},
          {'role': 'assistant', 'content': 'Saved history answer'},
        ],
      ),
    );
    store.historyGate = Completer<void>();
    final facade = await openFacade(meta.id);
    expect(store.historyReads, 0);
    final cancelledSend = facade.send(
      'Cancelled prompt',
      permission: AgentPermissionMode.autoAcceptEdits,
    );
    await _waitFor(() => store.historyReads == 1);
    expect(facade.messages.single.pending, isTrue);
    await facade.cancel();
    expect(facade.messages, isEmpty);
    relay.replies.add(_textReply('Current answer'));
    final currentSend = facade.send(
      'Current prompt',
      attachedPaths: ['current.txt'],
      permission: AgentPermissionMode.autoAcceptEdits,
    );
    expect(facade.messages.single.sourceText, 'Current prompt');
    expect(store.historyReads, 1);
    expect(relay.requests, isEmpty);
    await facade.send(
      'Ignored duplicate',
      permission: AgentPermissionMode.readOnly,
    );
    expect(store.historyReads, 1);
    store.releaseHistory();
    await Future.wait([cancelledSend, currentSend]);
    await settle(facade);
    expect(store.historyReads, 1);
    expect(relay.requests, hasLength(1));
    final sent = relay.requests.single['messages']! as List<dynamic>;
    expect(
      sent.where((dynamic row) => row['content'] == 'Saved history prompt'),
      hasLength(1),
    );
    expect(
      sent.where((dynamic row) => row['content'] == 'Cancelled prompt'),
      isEmpty,
    );
    expect(
      sent.where((dynamic row) => row['content'] == 'Ignored duplicate'),
      isEmpty,
    );
    final user = facade.messages.singleWhere((view) => view.role == 'user');
    expect(AgentUserMessage.of(user).text, 'Current prompt');
    expect(AgentUserMessage.of(user).attachedPaths, ['current.txt']);
    final saved = await store.readTail(meta.id, limit: 200);
    expect(saved.messages.where((row) => row['role'] == 'user'), hasLength(1));
    expect(
      saved.messages.any((row) => row['sourceText'] == 'Cancelled prompt'),
      isFalse,
    );
  });
}

Future<void> _waitFor(bool Function() condition) async {
  for (var attempt = 0; attempt < 600; attempt++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Facade did not reach the expected state.');
}

class _CountingStore extends FileAgentSessionStore {
  _CountingStore({required super.root});

  int historyReads = 0;
  Completer<void>? historyGate;

  @override
  Future<List<Map<String, Object?>>> readHistory(String sessionId) async {
    historyReads++;
    final gate = historyGate;
    if (gate != null) await gate.future;
    return super.readHistory(sessionId);
  }

  void releaseHistory() {
    final gate = historyGate;
    if (gate != null && !gate.isCompleted) gate.complete();
  }
}

Map<String, dynamic> _textReply(String text) => {
  'model': 'fixture-model',
  'message': {'role': 'assistant', 'content': text},
  'aiGenerated': true,
};

Map<String, dynamic> _call(
  String id,
  String name,
  Map<String, Object?> arguments,
) => {
  'id': id,
  'type': 'function',
  'function': {'name': name, 'arguments': jsonEncode(arguments)},
};

Map<String, dynamic> _toolReply(List<Map<String, dynamic>> calls) => {
  'model': 'fixture-model',
  'message': {'role': 'assistant', 'content': null, 'tool_calls': calls},
  'aiGenerated': true,
};

class _ScriptedRelay {
  _ScriptedRelay() {
    client = MockClient.streaming((request, bodyStream) async {
      expect(request.url.path, '/api/ai/chat/stream');
      final body = await utf8.decoder.bind(bodyStream).join();
      requests.add(jsonDecode(body) as Map<String, dynamic>);
      if (replies.isEmpty) throw StateError('Unexpected extra model request');
      return relayTurnResponse(replies.removeAt(0));
    });
  }

  late final http.Client client;
  final replies = <Map<String, dynamic>>[];
  final requests = <Map<String, dynamic>>[];
}
