import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_session_identity.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/agents_index.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/agents_entry.dart';
import 'package:qfli_studio_core/harness/ui/hub_chat_view.dart';
import 'package:qfli_studio_core/harness/ui/hub_session_view.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_session_view.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

import '../support/fake_harness_host.dart';

Future<void> _pumpFrames(WidgetTester tester, {int count = 6}) async {
  for (var frame = 0; frame < count; frame++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

HarnessSessionInfo _session({
  required String id,
  required String title,
  String hostId = 'local',
  String providerId = 'claude',
  String? sourceRef,
}) => HarnessSessionInfo(
  id: id,
  hostId: hostId,
  providerId: providerId,
  title: title,
  status: HarnessSessionStatus.working,
  capabilities: const {
    HarnessCapability.transcript,
    HarnessCapability.prompt,
    HarnessCapability.stop,
  },
  sourceRef: sourceRef,
);

AgentsIndexRow _row(HarnessSessionInfo session) => AgentsIndexRow(
  session: session,
  hostLabel: 'Local test host',
  hostKind: HarnessHostKind.local,
);

class _LeasedHandle extends FakeSessionHandle
    implements HarnessBoundSessionHandle, HarnessSessionActivityHandle {
  _LeasedHandle({required super.info, required this.identity});

  final AgentSessionIdentity identity;

  @override
  AgentSessionIdentity get sessionIdentity => identity;

  final List<bool> activity = <bool>[];

  @override
  void setViewActive(bool active) => activity.add(active);
}

class _ViewHost extends FakeHarnessHost implements HarnessSessionViewHost {
  _ViewHost({
    required List<HarnessSessionInfo> initialSessions,
    required this.views,
  }) : super(
         id: 'local',
         label: 'Local test host',
         kind: HarnessHostKind.local,
         initialSessions: initialSessions,
       );

  final Map<String, HarnessSessionHandle> views;
  final List<String> viewOpens = <String>[];

  @override
  Future<HarnessSessionHandle> openView(String sessionId) async {
    viewOpens.add(sessionId);
    final handle = views[sessionId];
    if (handle == null) throw StateError('No view for $sessionId');
    return handle;
  }
}

Widget _harness(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: Scaffold(body: child),
);

void main() {
  testWidgets(
    'independent view accepts the exact source lease and detaches it',
    (tester) async {
      final session = _session(
        id: 'a',
        title: 'Session A',
        sourceRef: 'log-a',
      );
      final handle = _LeasedHandle(
        info: session,
        identity: const AgentSessionIdentity(
          hostId: 'local',
          providerId: 'claude',
          sessionId: 'a',
          sourceRef: 'log-a',
        ),
      );
      final host = _ViewHost(initialSessions: [session], views: {'a': handle});
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.shutdown);

      await tester.pumpWidget(
        _harness(
          HubSessionView(hub: hub, session: session, independent: true),
        ),
      );
      await _pumpFrames(tester);
      expect(host.viewOpens, ['a']);
      expect(find.byType(HubChatView), findsOneWidget);
      expect(find.text('Session A'), findsOneWidget);
      expect(handle.sessionIdentity.sourceRef, 'log-a');
      expect(handle.activity, contains(true));

      handle.addEvent(
        const TranscriptEvent(
          id: 'a-live',
          role: TranscriptRole.assistant,
          text: 'Bound source transcript',
        ),
      );
      await _pumpFrames(tester, count: 3);
      expect(find.text('Bound source transcript'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);
      expect(handle.detachCount, 1);
      expect(handle.stopCount, 0);
      expect(handle.activity.last, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'independent view rejects a handle with changed source metadata',
    (tester) async {
      final selected = _session(
        id: 'a',
        title: 'Expected session',
        sourceRef: 'expected-log',
      );
      final substituted = _session(
        id: 'a',
        title: 'Substituted session',
        sourceRef: 'different-log',
      );
      final handle = _LeasedHandle(
        info: substituted,
        identity: const AgentSessionIdentity(
          hostId: 'local',
          providerId: 'claude',
          sessionId: 'a',
          sourceRef: 'different-log',
        ),
      );
      final host = _ViewHost(
        initialSessions: [selected],
        views: {'a': handle},
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.shutdown);

      await tester.pumpWidget(
        _harness(
          HubSessionView(hub: hub, session: selected, independent: true),
        ),
      );
      await _pumpFrames(tester);

      expect(find.textContaining('会话来源已改变'), findsOneWidget);
      expect(find.byType(HubChatView), findsNothing);
      expect(handle.detachCount, 1);
      expect(handle.stopCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'retained local A-B-A keeps drafts, hidden output and leases',
    (tester) async {
      final sessionA = _session(id: 'a', title: 'Session A');
      final sessionB = _session(id: 'b', title: 'Session B');
      final handleA = _LeasedHandle(
        info: sessionA,
        identity: const AgentSessionIdentity(
          hostId: 'local',
          providerId: 'claude',
          sessionId: 'a',
        ),
      );
      final handleB = _LeasedHandle(
        info: sessionB,
        identity: const AgentSessionIdentity(
          hostId: 'local',
          providerId: 'claude',
          sessionId: 'b',
        ),
      );
      final host = _ViewHost(
        initialSessions: [sessionA, sessionB],
        views: {'a': handleA, 'b': handleB},
      );
      final hub = HarnessHub(hosts: [host], desktop: true);
      addTearDown(hub.shutdown);

      Future<void> show(AgentsIndexRow row) async {
        await tester.pumpWidget(
          _harness(
            WorkbenchSessionView(
              row: row,
              hub: hub,
              onClose: () {},
              independent: true,
            ),
          ),
        );
        await _pumpFrames(tester);
      }

      await show(_row(sessionA));
      expect(host.viewOpens, ['a']);
      expect(find.byType(HubChatView), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('hub-composer-input')).hitTestable(),
        'Draft for A',
      );
      await tester.pump();

      await show(_row(sessionB));
      expect(host.viewOpens, ['a', 'b']);
      expect(handleA.detachCount, 0, reason: 'A remains retained, not released.');
      expect(handleA.activity.last, isFalse);
      expect(handleB.activity.last, isTrue);
      await tester.enterText(
        find.byKey(const ValueKey('hub-composer-input')).hitTestable(),
        'Draft for B',
      );
      await tester.pump();

      handleA.addEvent(
        const TranscriptEvent(
          id: 'a-final',
          role: TranscriptRole.assistant,
          text: 'Final output received while A is hidden',
        ),
      );
      await _pumpFrames(tester, count: 3);
      expect(find.text('Final output received while A is hidden'), findsNothing);

      await show(_row(sessionA));
      expect(host.viewOpens, ['a', 'b']);
      expect(handleA.activity.last, isTrue);
      expect(handleB.activity.last, isFalse);
      expect(find.text('Final output received while A is hidden'), findsOneWidget);
      expect(
        tester.widget<TextField>(
          find.byKey(const ValueKey('hub-composer-input')).hitTestable(),
        ).controller!.text,
        'Draft for A',
      );

      await show(_row(sessionB));
      expect(
        tester.widget<TextField>(
          find.byKey(const ValueKey('hub-composer-input')).hitTestable(),
        ).controller!.text,
        'Draft for B',
      );

      // Removing the owner unmounts children before disposing its caller-owned
      // draft notifiers; each retained view releases only its own lease.
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, count: 2);
      expect(handleA.detachCount, 1);
      expect(handleB.detachCount, 1);
      expect(handleA.stopCount, 0);
      expect(handleB.stopCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  for (final factor in [AppFormFactor.desktop, AppFormFactor.tablet]) {
    testWidgets(
      '$factor opens a local Agent without creating an editor',
      (tester) async {
        final session = _session(
          id: 'standalone',
          title: 'Standalone local',
        );
        final handle = _LeasedHandle(
          info: session,
          identity: const AgentSessionIdentity(
            hostId: 'local',
            providerId: 'claude',
            sessionId: 'standalone',
          ),
        );
        final host = _ViewHost(
          initialSessions: [session],
          views: {'standalone': handle},
        );
        final hub = HarnessHub(hosts: [host], desktop: true);
        final layout = LargeScreenController();
        final editors = RetainedEditorController();
        final auth = AuthStore();
        final store = ProjectStore();
        final settings = SettingsStore();
        Future<void>? pendingOpen;
        addTearDown(() async {
          await hub.shutdown();
          layout.dispose();
          editors.dispose();
          auth.dispose();
          store.dispose();
          settings.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: LargeScreenScope(
              controller: layout,
              formFactor: factor,
              child: RetainedEditorScope(
                controller: editors,
                child: Scaffold(
                  body: Builder(
                    builder: (context) => Column(
                      children: [
                        TextButton(
                          key: const ValueKey('open-agents-home'),
                          onPressed: () => openAgentsSurface(
                            context,
                            auth: auth,
                            store: store,
                            settings: settings,
                          ),
                          child: const Text('Open Agents home'),
                        ),
                        TextButton(
                          key: const ValueKey('open-local-agent'),
                          onPressed: () {
                            pendingOpen = openAgentSession(
                              context,
                              row: _row(session),
                              auth: auth,
                              store: store,
                              settings: settings,
                              harnessHub: hub,
                            );
                          },
                          child: const Text('Open local Agent'),
                        ),
                        Expanded(
                          child: ListenableBuilder(
                            listenable: layout,
                            builder: (context, _) {
                              final overlay = layout.centerOverlay;
                              return overlay == null
                                  ? const Text('Workbench center')
                                  : Builder(builder: overlay);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open-agents-home')));
        await tester.pump();
        expect(layout.activity, WorkbenchActivity.agents);
        expect(layout.centerOverlay, isNull);
        expect(editors.activeProject, isNull);
        expect(editors.sessionInfos, isEmpty);

        await tester.tap(find.byKey(const ValueKey('open-local-agent')));
        await pendingOpen;
        await _pumpFrames(tester);

        expect(find.byType(WorkbenchSessionView), findsOneWidget);
        expect(find.byType(HubChatView), findsOneWidget);
        expect(find.text('Standalone local'), findsOneWidget);
        expect(editors.activeProject, isNull);
        expect(editors.sessionInfos, isEmpty);
        expect(host.viewOpens, ['standalone']);

        await tester.pumpWidget(const SizedBox.shrink());
        await _pumpFrames(tester, count: 2);
        expect(handle.detachCount, 1);
        expect(handle.stopCount, 0);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
