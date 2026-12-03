import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfli_studio_core/chat/chat_transcript.dart';
import 'package:qfli_studio_core/chat/composer_card.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/chat/composer_state.dart';
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/login_gate.dart';
import 'package:qfli_studio_core/shell/workbench_agent_pane.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_agent_facade.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_skills.dart';

import 'support/fake_agent.dart';
import 'support/memory_composer_defaults.dart';

Project _project() => Project(
  id: 'p1',
  name: 'Demo',
  path: 'demo',
  createdAt: DateTime(2026, 1, 1),
  lastOpenedAt: DateTime(2026, 1, 1),
);

/// 模拟外层：把 `onSessionOpened` 回传的 id 当成新的 `sessionId` 重建面板。
class _HandoffHost extends StatefulWidget {
  const _HandoffHost({required this.auth, required this.runtime});

  final AuthStore auth;
  final FakeAgentRuntime runtime;

  @override
  State<_HandoffHost> createState() => _HandoffHostState();
}

class _HandoffHostState extends State<_HandoffHost> {
  String? _sessionId;

  @override
  Widget build(BuildContext context) => MaterialApp(
    home: LoginGateScope(
      auth: widget.auth,
      child: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(size: Size(420, 800)),
          child: WorkbenchAgentPane(
            project: _project(),
            runtime: widget.runtime,
            auth: widget.auth,
            settings: SettingsStore(),
            sessionId: _sessionId,
            onSessionOpened: (id) => setState(() => _sessionId = id),
          ),
        ),
      ),
    ),
  );
}

class _ModelRuntime extends FakeAgentRuntime {
  _ModelRuntime({required super.sessions, super.modelOptions});

  Object? modelsError;
  int modelCalls = 0;

  @override
  Future<List<AgentModelOption>> models() async {
    modelCalls++;
    final error = modelsError;
    final result = await super.models();
    if (error != null) throw error;
    return result;
  }
}

class _EmptySkillLibrary extends VibeSkillLibrary {
  _EmptySkillLibrary(String projectRoot) : super(projectRoot: projectRoot);

  @override
  Future<List<VibeSkill>> load() async => const [];
}

/// Agent 面板的反馈、错误和输入卡片（CHECKLIST 的 C、D、H 与 E2 显示部分）。
void main() {
  Future<AuthStore> loggedIn() async {
    final auth = AuthStore();
    await auth.signIn(
      'token',
      const CommunityUser(
        id: 'u1',
        username: 'demo',
        nickname: 'Demo',
        bio: '',
        avatarColor: '#000000',
        points: 0,
        checkinStreak: 0,
        provider: 'local',
      ),
    );
    return auth;
  }

  Widget host({
    required AuthStore auth,
    required AgentRuntime runtime,
    String? sessionId,
    Size size = const Size(420, 800),
    double bottomInset = 0,
    double textScale = 1,
    ComposerState? composer,
    ComposerDefaultsStore? composerDefaults,
    Locale? locale,
  }) => MaterialApp(
    locale: locale,
    supportedLocales: locale == null
        ? const [Locale('en', 'US')]
        : StudioLocalizations.supportedLocales,
    localizationsDelegates: locale == null
        ? const []
        : const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
    home: LoginGateScope(
      auth: auth,
      child: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(
            size: size,
            viewInsets: EdgeInsets.only(bottom: bottomInset),
            textScaler: TextScaler.linear(textScale),
          ),
          child: WorkbenchAgentPane(
            project: _project(),
            runtime: runtime,
            auth: auth,
            settings: SettingsStore(),
            sessionId: sessionId,
            composer: composer,
            composerDefaults: composerDefaults,
          ),
        ),
      ),
    ),
  );

  /// 首帧渲染，之后 bootstrap 才开始；两次 pump 让会话与模型的状态落地。
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  /// 卸下窗口：取消等待计时器，避免测试结束时残留定时器。
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  }

  String inputText(WidgetTester tester) {
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('composer-input')),
    );
    return field.controller?.text ?? '';
  }

  FakeAgentRuntime runtimeFor(
    MemoryAgentSessionStore store, {
    List<AgentModelOption> models = const [],
    bool loginRequired = false,
  }) => FakeAgentRuntime(
    sessions: store,
    modelOptions: models,
    loginRequired: loginRequired,
  );

  group('C 反馈', () {
    testWidgets('C1 发送后同一帧：输入清空、出现用户消息、发送键变停止键', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..sendGate = Completer<void>();
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '把输出改成大写',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));

      // 只 pump 一帧。
      await tester.pump();

      expect(inputText(tester), isEmpty);
      expect(
        find.descendant(
          of: find.byType(ChatTranscript),
          matching: find.text('把输出改成大写'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('composer-stop')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-send')), findsNothing);

      facade.sendGate!.complete();
      await unmount(tester);
    });

    testWidgets('C2 对话流顶部有进度条', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);
      expect(find.byKey(const ValueKey('chat-progress')), findsNothing);

      facade.state = AgentRunState.running;
      await tester.pump();

      expect(find.byKey(const ValueKey('chat-progress')), findsOneWidget);
      final transcript = tester.widget<ChatTranscript>(
        find.byType(ChatTranscript),
      );
      expect(transcript.state, AgentRunState.running);

      await unmount(tester);
    });

    testWidgets('C3 状态行跟随 activity 与排队状态', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade
        ..state = AgentRunState.running
        ..activity = '正在读取 lib/main.dart';
      await tester.pump();
      expect(find.text('正在读取 lib/main.dart'), findsOneWidget);

      // activity 为空时写「思考中…」。
      facade.activity = null;
      await tester.pump();
      expect(find.text('思考中…'), findsOneWidget);

      // 排队时写「排队中」。
      facade.state = AgentRunState.idle;
      runtime.liveStatuses[meta.id] = AgentLiveStatus.queued;
      runtime.notifyLive();
      await tester.pump();
      expect(find.text('排队中'), findsOneWidget);

      runtime.liveStatuses[meta.id] = AgentLiveStatus.idle;
      runtime.notifyLive();
      await unmount(tester);
    });

    testWidgets('C4 超过 3 秒追加已等待秒数', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade.state = AgentRunState.running;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // 不足 3 秒不显示。
      expect(find.byKey(const ValueKey('chat-waiting')), findsNothing);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('已等待 3 秒'), findsOneWidget);

      // 结束运行后计时器消失，文案随之清空。
      facade.state = AgentRunState.idle;
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-waiting')), findsNothing);

      await unmount(tester);
    });

    testWidgets('C5 工具条目显示运行状态，完成后对勾或叉', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade
        ..state = AgentRunState.running
        ..seed([
          const AgentMessageView(
            id: 't1',
            role: 'tool',
            text: '',
            toolName: 'read_file',
            pending: true,
          ),
          const AgentMessageView(
            id: 't2',
            role: 'tool',
            text: '12 行',
            toolName: 'read_file',
          ),
          const AgentMessageView(
            id: 't3',
            role: 'tool',
            text: '路径超出项目目录',
            toolName: 'write_file',
            isError: true,
          ),
        ]);
      await tester.pump();

      final running = tester.widget<Icon>(
        find.byKey(const ValueKey('tool-spinner-t1')),
      );
      final completed = tester.widget<Icon>(
        find.byKey(const ValueKey('tool-done-t2')),
      );
      final failed = tester.widget<Icon>(
        find.byKey(const ValueKey('tool-done-t3')),
      );
      expect(running.icon, Icons.hourglass_top);
      expect(running.semanticLabel, '执行中');
      expect(completed.icon, Icons.check_circle_outline);
      expect(completed.semanticLabel, '已完成');
      expect(failed.icon, Icons.cancel_outlined);
      expect(failed.semanticLabel, '失败');
      expect(find.text('读取文件'), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('agent-event-toggle-t3')),
          matching: find.text('write_file 结果'),
        ),
        findsOneWidget,
      );
      for (final id in ['t1', 't2', 't3']) {
        expect(find.byKey(ValueKey('agent-event-toggle-$id')), findsOneWidget);
        expect(find.byKey(ValueKey('agent-event-details-$id')), findsNothing);
      }
      expect(find.text('12 行'), findsNothing);
      expect(find.text('路径超出项目目录'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('C6 取消后恢复可输入状态', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade.state = AgentRunState.running;
      await tester.pump();
      expect(find.byKey(const ValueKey('composer-stop')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('composer-stop')));
      await tester.pump();

      expect(facade.cancelCount, 1);
      expect(find.byKey(const ValueKey('composer-send')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-stop')), findsNothing);

      // 输入卡片仍然可用，发送按钮在输入后可用。
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '再来一次',
      );
      await tester.pump();
      final send = tester.widget<IconButton>(
        find.byKey(const ValueKey('composer-send')),
      );
      expect(send.onPressed, isNotNull);

      await unmount(tester);
    });
  });

  group('D 输入卡片', () {
    testWidgets('D1 工具行有加号、权限、模型、推理强度、发送', (tester) async {
      final composer = ComposerState(
        modelId: 'model-a',
        reasoningEffort: 'low',
      );
      addTearDown(composer.dispose);
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'model-a',
            label: 'Model A',
            reasoningEfforts: ['low', 'high'],
          ),
        ],
      );
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          composer: composer,
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('composer-plus')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-permission')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-model')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-reasoning')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-send')), findsOneWidget);
      // 选中的模型支持推理强度，标签是当前档位。
      expect(find.text('low'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('D2 空选择使用默认模型，菜单说明列表为空', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('composer-model')), findsOneWidget);
      expect(find.text('使用默认模型'), findsOneWidget);

      // 点开说明原因并提供重试。
      await tester.tap(find.byKey(const ValueKey('composer-model')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('composer-model-retry')),
        findsOneWidget,
      );
      expect(find.text('模型列表为空'), findsOneWidget);
      expect(
        tester.widget<ComposerCard>(find.byType(ComposerCard)).state.modelId,
        isNull,
      );

      await tester.tap(find.byKey(const ValueKey('composer-model-retry')));
      await tester.pumpAndSettle();
      await unmount(tester);
    });

    testWidgets('D1/D2 切换会话后模型名和推理强度不丢', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final first = await store.create('p1', title: '会话一');
      final second = await store.create('p1', title: '会话二');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'model-a',
            label: 'Model A',
            reasoningEfforts: ['low', 'high'],
          ),
          AgentModelOption(
            id: 'model-b',
            label: 'Model B',
            reasoningEfforts: ['medium', 'max'],
          ),
        ],
      );
      runtime.facades[first.id] = FakeAgentFacade(sessionId: first.id);
      runtime.facades[second.id] = FakeAgentFacade(sessionId: second.id);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: first.id),
      );
      await settle(tester);

      // 会话一：选第二个模型，再把推理强度调到第二档。
      await tester.tap(find.byKey(const ValueKey('composer-model')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Model B').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('composer-reasoning')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('max').last);
      await tester.pumpAndSettle();
      expect(find.text('Model B'), findsOneWidget);
      expect(find.text('max'), findsOneWidget);

      // 切到会话二：模型名和推理强度仍然显示，不退回「默认模型」。
      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: second.id),
      );
      await settle(tester);
      expect(find.text('Model B'), findsOneWidget);
      expect(find.text('max'), findsOneWidget);
      expect(find.text('使用设置中的默认模型'), findsNothing);

      await unmount(tester);
    });

    testWidgets('D1/D2 模型列表晚到且缺少已选 ID 时保留选择与发送参数', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final defaults = MemoryComposerDefaults();
      await defaults.write(
        'p1',
        const ComposerDefaults(
          modelId: 'retained-model',
          reasoningEffort: 'max',
        ),
      );
      final first = await store.create('p1', title: '会话一');
      final second = await store.create('p1', title: '会话二');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'model-a',
            label: 'Model A',
            reasoningEfforts: ['low', 'high'],
          ),
        ],
      )..modelsGate = Completer<void>();
      runtime.facades[first.id] = FakeAgentFacade(sessionId: first.id);
      final facade = FakeAgentFacade(sessionId: second.id);
      runtime.facades[second.id] = facade;

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: first.id,
          composerDefaults: defaults,
        ),
      );
      await settle(tester);
      expect(find.text('retained-model'), findsOneWidget);
      expect(find.byTooltip('推理强度：max'), findsOneWidget);

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: second.id,
          composerDefaults: defaults,
        ),
      );
      await settle(tester);
      expect(find.text('retained-model'), findsOneWidget);

      runtime.modelsGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text('retained-model'), findsOneWidget);
      expect(find.text('Model A'), findsNothing);
      expect(find.byTooltip('推理强度：max'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '保持选择',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await settle(tester);
      expect(facade.sentModels, ['retained-model']);
      expect(facade.sentEfforts, ['max']);
      expect(defaults.valueFor('p1')?.modelId, 'retained-model');
      expect(defaults.valueFor('p1')?.reasoningEffort, 'max');

      await unmount(tester);
    });

    testWidgets('D3 模型加载中显示加载态，且不影响会话与发送', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store)..modelsGate = Completer<void>();
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      // models() 永不返回：会话和发送保留空选择。
      expect(find.byType(ComposerCard), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-model')), findsOneWidget);
      expect(find.text('使用默认模型'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('composer-model')),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      // 仍然能发送。
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '模型列表还没回来也能发',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await tester.pump();
      expect(facade.sentTexts, ['模型列表还没回来也能发']);
      expect(facade.sentModels, [null]);
      expect(facade.sentEfforts, [null]);

      await unmount(tester);
    });

    for (final copy in const [
      (
        locale: Locale('zh', 'CN'),
        settings: '使用默认模型',
        current: '当前模型：retained-model',
        loading: '模型列表加载中',
        empty: '模型列表为空',
        failed: '模型列表读取失败，请重试',
        signIn: '登录后才能读取模型列表。',
      ),
      (
        locale: Locale('zh', 'TW'),
        settings: '使用預設模型',
        current: '目前模型：retained-model',
        loading: '模型清單載入中',
        empty: '模型清單為空',
        failed: '模型清單讀取失敗，請重試',
        signIn: '登入後才能讀取模型清單。',
      ),
      (
        locale: Locale('en'),
        settings: 'Using the default model.',
        current: 'Current model: retained-model',
        loading: 'Loading models.',
        empty: 'The model list is empty.',
        failed: 'Model list loading failed. Try again.',
        signIn: 'Sign in to load the model list.',
      ),
    ]) {
      for (final selected in [false, true]) {
        for (final phase in [
          'loading',
          'empty',
          'failed',
          'sign-in',
          'missing',
        ]) {
          testWidgets(
            'C8 $phase keeps outgoing selection=$selected in ${copy.locale}',
            (tester) async {
              final auth = await loggedIn();
              final store = MemoryAgentSessionStore();
              final meta = await store.create('p1');
              final composer = ComposerState(
                modelId: selected ? 'retained-model' : null,
                reasoningEffort: selected ? 'max' : null,
              );
              addTearDown(composer.dispose);
              final runtime = _ModelRuntime(
                sessions: store,
                modelOptions: phase == 'missing'
                    ? const [AgentModelOption(id: 'other', label: 'Other')]
                    : const [],
              );
              if (phase == 'loading') runtime.modelsGate = Completer<void>();
              runtime.modelsError = switch (phase) {
                'failed' => StateError('raw model failure'),
                'sign-in' => const AgentLoginRequired(),
                _ => null,
              };
              final facade = FakeAgentFacade(sessionId: meta.id);
              runtime.facades[meta.id] = facade;
              await tester.pumpWidget(
                host(
                  auth: auth,
                  runtime: runtime,
                  sessionId: meta.id,
                  composer: composer,
                  locale: copy.locale,
                ),
              );
              await settle(tester);
              expect(
                find.text(selected ? 'retained-model' : copy.settings),
                findsOneWidget,
              );
              await tester.tap(find.byKey(const ValueKey('composer-model')));
              await tester.pump();
              await tester.pump(const Duration(milliseconds: 300));
              expect(
                find.text(selected ? copy.current : copy.settings),
                findsWidgets,
              );
              final reason = switch (phase) {
                'loading' => copy.loading,
                'empty' => copy.empty,
                'failed' => copy.failed,
                'sign-in' => copy.signIn,
                _ => null,
              };
              if (reason != null) expect(find.text(reason), findsOneWidget);
              expect(find.textContaining('raw model failure'), findsNothing);
              if (phase == 'failed' || phase == 'sign-in') {
                await tester.tap(
                  find.byKey(const ValueKey('composer-model-retry')),
                );
                await settle(tester);
                expect(runtime.modelCalls, 2);
              } else {
                await tester.tapAt(const Offset(5, 5));
                await tester.pump();
                await tester.pump(const Duration(milliseconds: 300));
              }
              await tester.enterText(
                find.byKey(const ValueKey('composer-input')),
                'send',
              );
              await tester.pump();
              await tester.tap(find.byKey(const ValueKey('composer-send')));
              await settle(tester);
              expect(facade.sentModels, [selected ? 'retained-model' : null]);
              expect(facade.sentEfforts, [selected ? 'max' : null]);
              expect(composer.modelId, selected ? 'retained-model' : null);
              expect(composer.reasoningEffort, selected ? 'max' : null);
              await unmount(tester);
              runtime.modelsGate?.complete();
              await tester.pump();
            },
          );
        }
      }
    }

    for (final selected in [false, true]) {
      testWidgets(
        'C8 sign-out retains selection=$selected and fences late lists',
        (tester) async {
          final auth = await loggedIn();
          final user = auth.user!;
          final store = MemoryAgentSessionStore();
          final meta = await store.create('p1');
          final composer = ComposerState(
            modelId: selected ? 'retained-model' : null,
            reasoningEffort: selected ? 'max' : null,
          );
          addTearDown(composer.dispose);
          final oldList = Completer<void>();
          final currentList = Completer<void>();
          final runtime = _ModelRuntime(
            sessions: store,
            modelOptions: const [AgentModelOption(id: 'other', label: 'Other')],
          )..modelsGate = oldList;
          final facade = FakeAgentFacade(sessionId: meta.id);
          runtime.facades[meta.id] = facade;
          await tester.pumpWidget(
            host(
              auth: auth,
              runtime: runtime,
              sessionId: meta.id,
              composer: composer,
            ),
          );
          await settle(tester);
          await auth.clearLocalData();
          await tester.pump();
          expect(find.byType(LoginGuideCard), findsOneWidget);
          expect(find.byType(ComposerCard), findsNothing);
          expect(composer.modelId, selected ? 'retained-model' : null);
          expect(composer.reasoningEffort, selected ? 'max' : null);
          runtime.modelsGate = currentList;
          await auth.signIn('restored-token', user);
          await settle(tester);
          expect(runtime.modelCalls, 2);
          oldList.complete();
          await settle(tester);
          final card = tester.widget<ComposerCard>(find.byType(ComposerCard));
          expect(card.modelsLoading, isTrue);
          expect(card.models, isEmpty);
          currentList.complete();
          await settle(tester);
          expect(
            find.text(selected ? 'retained-model' : '使用默认模型'),
            findsOneWidget,
          );
          await tester.enterText(
            find.byKey(const ValueKey('composer-input')),
            'after sign-in',
          );
          await tester.pump();
          await tester.tap(find.byKey(const ValueKey('composer-send')));
          await settle(tester);
          expect(facade.sentModels, [selected ? 'retained-model' : null]);
          expect(facade.sentEfforts, [selected ? 'max' : null]);
          await unmount(tester);
        },
      );
    }

    for (final status in [503, 401]) {
      for (final configured in [false, true]) {
        testWidgets(
          'C8 real runtime HTTP $status, settings choice=$configured',
          (tester) async {
            final previousProfile = StudioProfile.current;
            StudioProfile.current = null;
            addTearDown(() => StudioProfile.current = previousProfile);
            final auth = await loggedIn();
            final store = MemoryAgentSessionStore();
            final composer = ComposerState(
              modelId: 'retained-model',
              reasoningEffort: 'max',
            );
            addTearDown(composer.dispose);
            var modelCalls = 0;
            final transport = MockClient.streaming((request, body) async {
              expect(request.url.path, '/api/ai/models');
              modelCalls++;
              return http.StreamedResponse(
                Stream.value(
                  utf8.encode(jsonEncode({'error': 'private catalog detail'})),
                ),
                status,
                headers: {'content-type': 'application/json'},
              );
            });
            addTearDown(transport.close);
            // Production loader, with only I/O-free skill/session dependencies.
            final AgentRuntime runtime = VibeAgentRuntime(
              api: ApiClient(transport: transport),
              tokenProvider: () => auth.token,
              sessions: store,
              projectRootOf: (_) => 'demo',
              configuredModel: configured ? () => 'configured-model' : null,
              skillLibraryFactory: (root, _) => _EmptySkillLibrary(root),
            );
            await tester.pumpWidget(
              host(auth: auth, runtime: runtime, composer: composer),
            );
            await settle(tester);
            await tester.pump();
            expect(modelCalls, 1);
            expect(find.text('retained-model'), findsOneWidget);
            expect(find.byTooltip('推理强度：max'), findsOneWidget);
            await tester.tap(find.byKey(const ValueKey('composer-model')));
            await tester.pumpAndSettle();
            expect(find.text('当前模型：retained-model'), findsOneWidget);
            expect(
              find.text(status == 401 ? '登录后才能读取模型列表。' : '模型列表读取失败，请重试'),
              findsOneWidget,
            );
            expect(find.textContaining('private catalog detail'), findsNothing);
            expect(find.text('模型列表为空'), findsNothing);
            expect(find.text('使用设置中的默认模型'), findsNothing);
            expect(
              find.text('configured-model'),
              configured ? findsOneWidget : findsNothing,
            );
            await tester.tap(
              find.byKey(const ValueKey('composer-model-retry')),
            );
            await tester.pumpAndSettle();
            expect(modelCalls, 2);
            expect(composer.modelId, 'retained-model');
            expect(composer.reasoningEffort, 'max');
            if (configured) {
              await tester.tap(find.byKey(const ValueKey('composer-model')));
              await tester.pumpAndSettle();
              await tester.tap(find.text('configured-model'));
              await tester.pumpAndSettle();
              expect(composer.modelId, 'configured-model');
              expect(composer.reasoningEffort, isNull);
            }
            await unmount(tester);
            store.dispose();
          },
        );
      }
    }

    for (final direct in [false, true]) {
      testWidgets('C8 real route default with null selection, direct=$direct', (
        tester,
      ) async {
        final previousProfile = StudioProfile.current;
        StudioProfile.current = null;
        addTearDown(() => StudioProfile.current = previousProfile);
        final auth = await loggedIn();
        final store = MemoryAgentSessionStore();
        final composer = ComposerState();
        addTearDown(composer.dispose);
        final transport = MockClient(
          (request) async => http.Response(
            jsonEncode({'object': 'list', 'data': []}),
            200,
            headers: {'content-type': 'application/json'},
          ),
        );
        addTearDown(transport.close);
        final AgentRuntime runtime = VibeAgentRuntime(
          api: ApiClient(transport: transport),
          tokenProvider: () => auth.token,
          sessions: store,
          projectRootOf: (_) => 'demo',
          configuredModel: () => 'configured-model',
          endpointProvider: () => direct
              ? const AiEndpoint.direct(
                  baseUrl: 'https://example.com/v1',
                  apiKey: 'test-key',
                  model: 'configured-model',
                )
              : const AiEndpoint.relay(),
          skillLibraryFactory: (root, _) => _EmptySkillLibrary(root),
        );
        await tester.pumpWidget(
          host(auth: auth, runtime: runtime, composer: composer),
        );
        await settle(tester);
        final label = direct ? '使用设置中的默认模型' : '使用服务端默认模型';
        expect(find.text(label), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('composer-model')));
        await tester.pumpAndSettle();
        expect(find.text(label), findsNWidgets(2));
        expect(find.text('configured-model'), findsOneWidget);
        expect(composer.modelId, isNull);
        expect(composer.reasoningEffort, isNull);
        await unmount(tester);
        store.dispose();
      });
    }

    testWidgets('D4 草稿和附件按会话保留', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final first = await store.create('p1', title: '会话一');
      final second = await store.create('p1', title: '会话二');
      final runtime = runtimeFor(store);
      runtime.facades[first.id] = FakeAgentFacade(sessionId: first.id);
      runtime.facades[second.id] = FakeAgentFacade(sessionId: second.id);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: first.id),
      );
      await settle(tester);
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '会话一的草稿',
      );
      await tester.pump();
      expect(inputText(tester), '会话一的草稿');

      // 切到第二个会话：草稿是空的。
      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: second.id),
      );
      await settle(tester);
      expect(inputText(tester), isEmpty);
      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '会话二的草稿',
      );
      await tester.pump();

      // 切回第一个会话：草稿还在，且不是第二个会话的内容。
      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: first.id),
      );
      await settle(tester);
      expect(inputText(tester), '会话一的草稿');

      await unmount(tester);
    });

    testWidgets('D6 软键盘弹出时输入卡片上移，不被遮挡', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);
      final before = tester.getRect(find.byType(ComposerCard));

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          bottomInset: 300,
        ),
      );
      await settle(tester);
      final after = tester.getRect(find.byType(ComposerCard));

      expect(before.bottom - after.bottom, closeTo(300, 1));

      await unmount(tester);
    });

    testWidgets('空会话：面板里有输入卡片，发送后在原处建会话', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final runtime = runtimeFor(store);

      await tester.pumpWidget(host(auth: auth, runtime: runtime));
      await settle(tester);

      expect(find.byType(ComposerCard), findsOneWidget);
      expect(find.text('开始一个新的会话'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '新建一个会话试试',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      await tester.pump();
      await tester.pump();

      // 会话在原处创建，界面没有跳转：输入卡片和对话流都还在。
      expect(store.sessionsOf('p1'), hasLength(1));
      expect(find.byType(ComposerCard), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ChatTranscript),
          matching: find.text('新建一个会话试试'),
        ),
        findsOneWidget,
      );

      await unmount(tester);
    });

    testWidgets('模型不支持推理强度时隐藏推理强度', (tester) async {
      final composer = ComposerState(modelId: 'plain');
      addTearDown(composer.dispose);
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(
        store,
        models: const [AgentModelOption(id: 'plain', label: 'Plain')],
      );
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          composer: composer,
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('composer-model')), findsOneWidget);
      expect(find.byKey(const ValueKey('composer-reasoning')), findsNothing);

      await unmount(tester);
    });

    testWidgets('390 宽下模型名和权限文案都看得见', (tester) async {
      final composer = ComposerState(
        modelId: 'deepseek-v4.1-flash',
        reasoningEffort: 'low',
      );
      addTearDown(composer.dispose);
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'deepseek-v4.1-flash',
            label: 'deepseek-v4.1-flash',
            reasoningEfforts: ['low', 'high'],
          ),
        ],
      );
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          composer: composer,
          size: const Size(390, 844),
        ),
      );
      await settle(tester);

      // 权限：图标加短文案，不是问号。
      expect(find.text('每次询问'), findsOneWidget);
      expect(find.byIcon(Icons.help_outline), findsNothing);
      expect(find.byIcon(Icons.shield_outlined), findsOneWidget);
      // 模型：显示模型名。
      expect(find.text('deepseek-v4.1-flash'), findsOneWidget);
      // 推理强度先收成图标，带提示，不再截成「l…」。
      expect(find.byTooltip('推理强度：low'), findsOneWidget);
      expect(find.text('l…'), findsNothing);
      expect(tester.takeException(), isNull);

      await unmount(tester);
    });

    testWidgets('窄卡片下工具行不溢出，权限与推理强度只留图标和提示', (tester) async {
      final composer = ComposerState(
        modelId: 'model-a',
        reasoningEffort: 'high',
      );
      addTearDown(composer.dispose);
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'model-a',
            label: '很长的模型名字，长到会把工具行撑开',
            reasoningEfforts: ['high'],
          ),
        ],
      );
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          composer: composer,
          size: const Size(320, 700),
        ),
      );
      await settle(tester);

      expect(tester.takeException(), isNull);
      // 图标按钮仍然齐全，可点区域不小于 44。
      for (final key in const [
        'composer-permission',
        'composer-model',
        'composer-reasoning',
      ]) {
        final size = tester.getSize(find.byKey(ValueKey(key)));
        expect(size.height, greaterThanOrEqualTo(44), reason: key);
        expect(size.width, greaterThanOrEqualTo(44), reason: key);
      }
      // 文字收掉后仍有提示，用户知道每个按钮是什么。
      expect(find.byTooltip('权限模式：每次询问'), findsOneWidget);
      expect(find.byTooltip('推理强度：high'), findsOneWidget);

      await unmount(tester);
    });
  });

  group('E 会话', () {
    testWidgets('切换会话不 dispose 旧 facade，也不停止它', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final first = await store.create('p1', title: '会话一');
      final second = await store.create('p1', title: '会话二');
      final runtime = runtimeFor(store);
      final facadeA = FakeAgentFacade(sessionId: first.id);
      final facadeB = FakeAgentFacade(sessionId: second.id);
      runtime.facades[first.id] = facadeA;
      runtime.facades[second.id] = facadeB;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: first.id),
      );
      await settle(tester);
      facadeA.state = AgentRunState.running;
      await tester.pump();

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: second.id),
      );
      await settle(tester);

      expect(facadeA.disposeCount, 0);
      expect(facadeB.disposeCount, 0);
      expect(facadeA.state, AgentRunState.running);
      // 用户看过这个会话。
      expect(runtime.seenSessions, contains(second.id));

      facadeA.state = AgentRunState.idle;
      await unmount(tester);
    });

    testWidgets('E2 排队状态在面板上显示为「排队中」', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      runtime.facades[meta.id] = FakeAgentFacade(sessionId: meta.id);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      runtime.liveStatuses[meta.id] = AgentLiveStatus.queued;
      runtime.notifyLive();
      await tester.pump();

      expect(find.text('排队中'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-progress')), findsOneWidget);

      runtime.liveStatuses[meta.id] = AgentLiveStatus.idle;
      runtime.notifyLive();
      await unmount(tester);
    });

    testWidgets('快速 A 到 B：只显示 B', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final first = await store.create('p1', title: '会话一');
      final second = await store.create('p1', title: '会话二');
      final runtime = runtimeFor(store);
      final blocker = Completer<void>();
      runtime.openBlockers[first.id] = blocker;
      final facadeA = FakeAgentFacade(sessionId: first.id)
        ..seed(const [
          AgentMessageView(id: 'a1', role: 'assistant', text: '会话一的消息'),
        ]);
      final facadeB = FakeAgentFacade(sessionId: second.id)
        ..seed(const [
          AgentMessageView(id: 'b1', role: 'assistant', text: '会话二的消息'),
        ]);
      runtime.facades[first.id] = facadeA;
      runtime.facades[second.id] = facadeB;

      // 先打开 A，被拦住；还没回来就切到 B。
      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: first.id),
      );
      await settle(tester);

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: second.id),
      );
      await settle(tester);
      expect(find.text('会话二的消息'), findsOneWidget);

      // A 这时才回来，不能把界面切回去。
      blocker.complete();
      await settle(tester);
      expect(find.text('会话一的消息'), findsNothing);
      expect(find.text('会话二的消息'), findsOneWidget);

      await unmount(tester);
    });
  });

  group('H 错误', () {
    Future<FakeAgentFacade> failedPane(
      WidgetTester tester, {
      required AgentErrorKind kind,
      int? statusCode,
      String detail = '',
      String? lastError,
    }) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade.seed(const [
        AgentMessageView(id: 'm0', role: 'user', text: '跑一下'),
      ]);
      facade.lastError = lastError;
      facade
        ..lastErrorInfo = AgentErrorInfo(
          kind: kind,
          statusCode: statusCode,
          detail: detail,
        )
        ..state = AgentRunState.failed;
      await tester.pump();
      return facade;
    }

    testWidgets('H1 未登录时显示登录引导，不显示错误', (tester) async {
      final store = MemoryAgentSessionStore();
      final runtime = runtimeFor(store, loginRequired: true);

      await tester.pumpWidget(host(auth: AuthStore(), runtime: runtime));
      await settle(tester);

      expect(find.byType(LoginGuideCard), findsOneWidget);
      expect(find.byKey(const ValueKey('login-guide-action')), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-error')), findsNothing);
      expect(find.byType(ComposerCard), findsNothing);
      expect(runtime.openedSessions, isEmpty);
    });

    testWidgets('H2 503 未配置的文案正确', (tester) async {
      await failedPane(
        tester,
        kind: AgentErrorKind.notConfigured,
        statusCode: 503,
      );
      expect(find.text('AI 服务暂未开通（服务端未配置），请联系管理员'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('H3 429 的文案正确', (tester) async {
      await failedPane(
        tester,
        kind: AgentErrorKind.rateLimited,
        statusCode: 429,
      );
      expect(find.text('请求太频繁，已自动重试仍失败，请稍后再试'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('H4 断网的文案正确', (tester) async {
      await failedPane(tester, kind: AgentErrorKind.offline);
      expect(find.text('网络不可用，检查网络后重试'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('H5 每个错误都有「重试」，详情可展开', (tester) async {
      for (final entry in const {
        AgentErrorKind.loginExpired: '登录已过期，请重新登录',
        AgentErrorKind.rateLimited: '请求太频繁，已自动重试仍失败，请稍后再试',
        AgentErrorKind.notConfigured: 'AI 服务暂未开通（服务端未配置），请联系管理员',
        AgentErrorKind.offline: '网络不可用，检查网络后重试',
        AgentErrorKind.timeout: '上游响应超时，重试一次',
      }.entries) {
        final facade = await failedPane(
          tester,
          kind: entry.key,
          statusCode: 503,
          detail: '上游返回的原文',
        );
        expect(find.text(entry.value), findsOneWidget, reason: entry.key.name);
        expect(find.byKey(const ValueKey('chat-retry')), findsOneWidget);
        expect(find.text('重试'), findsOneWidget);

        // 详情折叠区显示状态码和原文。
        await tester.tap(find.text('详情'));
        await tester.pumpAndSettle();
        expect(find.text('状态码：503'), findsOneWidget);
        expect(find.text('上游返回的原文'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('chat-retry')));
        await tester.pump();
        expect(facade.retryCount, 1);

        await unmount(tester);
      }
    });

    testWidgets('未知分类回退到 facade 的原文', (tester) async {
      await failedPane(
        tester,
        kind: AgentErrorKind.unknown,
        lastError: '这一轮被中断了',
      );
      expect(find.text('这一轮被中断了'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-retry')), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('H6 带主机的错误写明主机和步骤，可诊断连接', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      runtime.diagnosisText =
          '服务器：qfli.suanxiwanjie.cn\n'
          '① 域名解析：成功，172.67.140.164（0.04 秒）\n'
          '③ TLS 握手：失败，HandshakeException（6.0 秒）';
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      facade.seedError(
        message: '连不上服务器 qfli.suanxiwanjie.cn：TLS 握手失败',
        kind: AgentErrorKind.offline,
        host: 'qfli.suanxiwanjie.cn',
        phase: AgentErrorPhase.tls,
        detail:
            '请求：POST /api/ai/chat\n'
            '服务器：qfli.suanxiwanjie.cn\n'
            '失败步骤：TLS 握手',
      );
      await tester.pump();

      // 标题是门面给的友好文案，带主机和步骤，不是一句固定活。
      expect(find.text('连不上服务器 qfli.suanxiwanjie.cn：TLS 握手失败'), findsOneWidget);

      await tester.tap(find.text('详情'));
      await tester.pumpAndSettle();
      expect(find.textContaining('失败步骤：TLS 握手'), findsOneWidget);

      // 诊断走的是运行时的真实入口。
      await tester.tap(find.byKey(const ValueKey('chat-error-diagnose')));
      await tester.pump();
      await tester.pump();

      expect(runtime.diagnoseCount, 1);
      expect(
        find.byKey(const ValueKey('chat-error-diagnosis')),
        findsOneWidget,
      );
      expect(find.textContaining('TLS 握手：失败'), findsOneWidget);

      await unmount(tester);
    });
  });

  group('对话流性能与分页', () {
    testWidgets('只有 hasEarlier 为真时才显示「载入更早的消息」', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..seed(const [AgentMessageView(id: 'm0', role: 'user', text: '最后一条')]);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey('chat-load-earlier')), findsNothing);

      facade.seedEarlier(const [
        AgentMessageView(id: 'e0', role: 'assistant', text: '更早的一条'),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('chat-load-earlier')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('chat-load-earlier')));
      await tester.pump();
      expect(facade.loadEarlierCount, 1);
      expect(find.text('更早的一条'), findsOneWidget);
      expect(find.byKey(const ValueKey('chat-load-earlier')), findsNothing);

      await unmount(tester);
    });

    testWidgets('对话流按需构建，长对话只建可见条目', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..seed([
          for (var index = 0; index < 200; index++)
            AgentMessageView(
              id: 'm$index',
              role: index.isEven ? 'user' : 'assistant',
              text: '第 $index 条消息',
            ),
        ]);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      expect(find.byType(CustomScrollView), findsOneWidget);
      final built = tester.widgetList(find.byType(ChatMessageTile)).length;
      expect(built, lessThan(200));
      // 末尾一条在可视区内。
      expect(find.text('第 199 条消息'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('流式更新只重建末尾条目', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..seed(const [
          AgentMessageView(id: 'm0', role: 'user', text: '把输出改成大写'),
          AgentMessageView(id: 'm1', role: 'assistant', text: '先读一下文件。'),
          AgentMessageView(
            id: 'm2',
            role: 'assistant',
            text: '正在',
            pending: true,
          ),
        ]);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);

      // 末尾那条在流式增长：只有它重建，前面两条复用同一个 widget 实例。
      ChatMessageTile.debugBuildCount = 0;
      facade.seed(const [
        AgentMessageView(id: 'm0', role: 'user', text: '把输出改成大写'),
        AgentMessageView(id: 'm1', role: 'assistant', text: '先读一下文件。'),
        AgentMessageView(
          id: 'm2',
          role: 'assistant',
          text: '正在读取文件…',
          pending: true,
        ),
      ]);
      await tester.pump();

      expect(ChatMessageTile.debugBuildCount, 1);
      expect(find.text('正在读取文件…'), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('滚到顶部时自动载入更早的消息', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..seed([
          for (var index = 0; index < 40; index++)
            AgentMessageView(
              id: 'm$index',
              role: index.isEven ? 'user' : 'assistant',
              text: '第 $index 条消息',
            ),
        ])
        ..seedEarlier(const [
          AgentMessageView(id: 'e0', role: 'assistant', text: '更早的一条'),
        ]);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(auth: auth, runtime: runtime, sessionId: meta.id),
      );
      await settle(tester);
      expect(facade.loadEarlierCount, 0);

      // Shared rows are variable-height. Reach the real scroll minimum rather
      // than assuming a fixed drag covers the entire lazy transcript.
      ScrollPosition position() => tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!
          .position;
      for (
        var attempt = 0;
        attempt < 8 && facade.loadEarlierCount == 0;
        attempt++
      ) {
        position().jumpTo(position().minScrollExtent);
        await tester.pump();
      }
      expect(facade.loadEarlierCount, 1);

      // The inserted page grows above the center and deliberately preserves
      // the reading offset. Reveal its actual new minimum before asserting it.
      for (var attempt = 0; attempt < 4; attempt++) {
        position().jumpTo(position().minScrollExtent);
        await tester.pump();
      }
      expect(position().extentBefore, lessThan(1));
      expect(find.text('更早的一条'), findsOneWidget);
      expect(facade.loadEarlierCount, 1);

      await unmount(tester);
    });
  });

  group('回归', () {
    testWidgets('新会话建好后回传 id 不会清掉刚发出的消息和停止键', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final runtime = runtimeFor(store);
      // 内存存储的第一个会话 id 是 session-0；先给它一个停在门里的门面，
      // 好在「回传 id 之后」那一帧观察界面。
      final facade = FakeAgentFacade(sessionId: 'session-0')
        ..sendGate = Completer<void>();
      runtime.facades['session-0'] = facade;

      await tester.pumpWidget(_HandoffHost(auth: auth, runtime: runtime));
      await settle(tester);

      await tester.enterText(
        find.byKey(const ValueKey('composer-input')),
        '第一句',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('composer-send')));
      // 建会话 → onSessionOpened 回传 id → 外层重建面板。
      await tester.pump();
      await tester.pump();

      expect(store.sessionsOf('p1'), hasLength(1));
      expect(
        find.descendant(
          of: find.byType(ChatTranscript),
          matching: find.text('第一句'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('composer-stop')), findsOneWidget);

      facade.sendGate!.complete();
      await unmount(tester);
    });

    testWidgets('文字缩放 1.3 时工具行与对话流不溢出', (tester) async {
      final composer = ComposerState(
        modelId: 'model-a',
        reasoningEffort: 'low',
      );
      addTearDown(composer.dispose);
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(
        store,
        models: const [
          AgentModelOption(
            id: 'model-a',
            label: '一个比较长的模型名字',
            reasoningEfforts: ['low', 'high'],
          ),
        ],
      );
      final facade = FakeAgentFacade(sessionId: meta.id)
        ..seed(const [
          AgentMessageView(id: 'm0', role: 'user', text: '把输出改成大写，并补一个测试。'),
          AgentMessageView(
            id: 'm1',
            role: 'tool',
            text: '12 行',
            toolName: 'read_file',
            changedPaths: ['lib/main.dart'],
          ),
        ]);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        host(
          auth: auth,
          runtime: runtime,
          sessionId: meta.id,
          composer: composer,
          size: const Size(390, 780),
          textScale: 1.3,
        ),
      );
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('composer-model')), findsOneWidget);

      await unmount(tester);
    });

    testWidgets('可见面板里的当前会话失败时立刻标为已读，隐藏在后台时保留未读', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      Widget wrap({required bool active}) => MaterialApp(
        home: LoginGateScope(
          auth: auth,
          child: Scaffold(
            body: WorkbenchAgentPane(
              project: _project(),
              runtime: runtime,
              auth: auth,
              settings: SettingsStore(),
              sessionId: meta.id,
              active: active,
            ),
          ),
        ),
      );

      // 隐藏在后台时失败：不能提前清未读。
      await tester.pumpWidget(wrap(active: false));
      await settle(tester);
      runtime.seenSessions.clear();
      facade.seedError(message: '网络不可用', kind: AgentErrorKind.offline);
      await tester.pump();
      expect(runtime.seenSessions, isNot(contains(meta.id)));

      // 切回可见时立刻标为已读。
      await tester.pumpWidget(wrap(active: true));
      await tester.pump();
      expect(runtime.seenSessions, contains(meta.id));

      // 在可见态下再次失败也会标为已读。
      runtime.seenSessions.clear();
      facade.state = AgentRunState.running;
      await tester.pump();
      facade.seedError(message: '超时', kind: AgentErrorKind.timeout);
      await tester.pump();
      expect(runtime.seenSessions, contains(meta.id));

      await unmount(tester);
    });
  });

  group('分享预填', () {
    testWidgets('draft 默认自动发送', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginGateScope(
            auth: auth,
            child: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(size: Size(420, 800)),
                child: WorkbenchAgentPane(
                  project: _project(),
                  runtime: runtime,
                  auth: auth,
                  settings: SettingsStore(),
                  sessionId: meta.id,
                  draft: const ComposerDraft(text: '跑一下测试'),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.pump();

      expect(facade.sentTexts, contains('跑一下测试'));

      await unmount(tester);
    });

    testWidgets('autoSend 为假时只预填附件，不替用户发送', (tester) async {
      final auth = await loggedIn();
      final store = MemoryAgentSessionStore();
      final meta = await store.create('p1');
      final runtime = runtimeFor(store);
      final facade = FakeAgentFacade(sessionId: meta.id);
      runtime.facades[meta.id] = facade;

      await tester.pumpWidget(
        MaterialApp(
          home: LoginGateScope(
            auth: auth,
            child: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(size: Size(420, 800)),
                child: WorkbenchAgentPane(
                  project: _project(),
                  runtime: runtime,
                  auth: auth,
                  settings: SettingsStore(),
                  sessionId: meta.id,
                  draft: const ComposerDraft(
                    attachments: <String>['inbox/a.txt'],
                    autoSend: false,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await settle(tester);
      await tester.pump();

      expect(facade.sentTexts, isEmpty);
      expect(facade.sentAttachments, isEmpty);

      await unmount(tester);
    });
  });
}
