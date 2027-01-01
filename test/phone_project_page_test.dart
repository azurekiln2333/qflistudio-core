import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/chat/composer_draft.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/harness_session_target.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/project_open_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

import 'support/fake_harness_host.dart';

/// The phone's project page (screens.md §4): list → project page → editor, and
/// Back takes the same steps in reverse.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_phone_project_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
    await WorkspaceStore.instance.load(force: true);
  });
  tearDownAll(() async {
    PathProviderPlatform.instance = originalPaths;
    if (await root.exists()) await root.delete(recursive: true);
  });
  setUp(() => originalProfile = StudioProfile.current);
  tearDown(() => StudioProfile.current = originalProfile);

  testWidgets('a conversation takes the page and Back leaves it first', (
    tester,
  ) async {
    final page = await _PageFixture.mount(
      tester,
      root,
      sessions: (path) => [
        fakeSession(
          hostId: 'pc',
          id: 's-run',
          title: '行李可以按天分组',
          status: HarnessSessionStatus.working,
          cwd: path,
          updatedAt: DateTime.utc(2027, 1, 1),
        ),
      ],
    );

    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(
      find.byKey(ProjectWorkbenchView.splitToggleKey),
      findsNothing,
      reason: 'a phone has no second pane',
    );
    expect(
      tester.getSize(find.byKey(ProjectWorkbenchView.backKey)).shortestSide,
      greaterThanOrEqualTo(48),
    );

    await tester.tap(find.byKey(ProjectWorkbenchView.sessionItemKey('s-run')));
    await _frames(tester);
    expect(
      find.byKey(ProjectWorkbenchView.conversationBackKey),
      findsOneWidget,
    );
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsNothing);

    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.conversationBackKey), findsNothing);

    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsNothing);
    expect(page.opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saying a thing opens the Agent pane and returns to the list', (
    tester,
  ) async {
    final page = await _PageFixture.mount(tester, root);

    await tester.tap(find.text('说件事'));
    await _frames(tester);
    await tester.enterText(
      find.byKey(ProjectWorkbenchView.sayInputKey),
      ' 加一个深色主题 ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await _frames(tester);

    final call = page.opened.single;
    expect(call.revealAgentPane, isTrue);
    expect(call.prefill?.text, '加一个深色主题');
    expect(call.session, isNull);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('built-in sessions of this project open in the editor', (
    tester,
  ) async {
    final page = await _PageFixture.mount(
      tester,
      root,
      studioSessions: [
        (id: 'mine', projectId: 'alpha', title: '修好登录按钮'),
        (id: 'other', projectId: 'beta', title: '别的项目的对话'),
      ],
    );
    await _drainIo(tester, () => find.text('1').evaluate().isNotEmpty);

    await tester.tap(find.byKey(ProjectWorkbenchView.completedToggleKey));
    await _frames(tester);
    expect(find.text('修好登录按钮'), findsOneWidget);
    expect(find.text('别的项目的对话'), findsNothing);

    await tester.tap(find.text('修好登录按钮'));
    await _frames(tester);
    final call = page.opened.single;
    expect(call.revealAgentPane, isTrue);
    expect(
      call.session,
      const HarnessSessionTarget(hostId: 'studio', sessionId: 'mine'),
    );
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sessions of the paired computer match its own folder', (
    tester,
  ) async {
    await _PageFixture.mount(
      tester,
      root,
      deviceRoot: r'D:\code\alpha',
      sessions: (_) => [
        fakeSession(
          hostId: 'pc',
          id: 's-pc',
          title: '电脑上的对话',
          status: HarnessSessionStatus.working,
          cwd: r'D:\code\alpha\lib',
        ),
        fakeSession(
          hostId: 'pc',
          id: 's-else',
          title: '另一个文件夹',
          status: HarnessSessionStatus.working,
          cwd: r'D:\code\beta',
        ),
      ],
    );
    expect(find.text('电脑上的对话'), findsOneWidget);
    expect(find.text('另一个文件夹'), findsNothing);
  });

  testWidgets('every tab fits a narrow phone at 200% text', (tester) async {
    await _PageFixture.mount(
      tester,
      root,
      size: const Size(320, 640),
      textScale: 2,
      name: '一个名字特别特别长的旅行清单项目',
    );
    expect(tester.takeException(), isNull);
    for (final key in [
      ProjectWorkbenchView.backupTabKey,
      ProjectWorkbenchView.runtimeTabKey,
      ProjectWorkbenchView.thingsTabKey,
    ]) {
      await tester.ensureVisible(find.byKey(key));
      await tester.pump();
      await tester.tap(find.byKey(key));
      await _frames(tester);
      if (key == ProjectWorkbenchView.backupTabKey) {
        // It asks Git for the remotes; let that process end.
        await _drainIo(
          tester,
          () => find.textContaining('暂无备份仓库配置').evaluate().isNotEmpty,
        );
      }
      expect(tester.takeException(), isNull, reason: '$key');
    }
  });

  testWidgets('the phone app embeds one kept editor inside the project page', (
    tester,
  ) async {
    final editors = await _mountPhoneApp(tester, root);

    await tester.tap(
      find
          .descendant(of: find.byType(HomeTab), matching: find.text('Alpha'))
          .first,
    );
    await _drainIo(
      tester,
      () => find.byType(ProjectOpenPage).evaluate().isNotEmpty,
    );
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(editors.isVisible, isFalse);
    expect(find.byType(EditorPage, skipOffstage: false), findsNothing);

    await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
    await _drainIo(tester, () => find.byType(EditorPage).evaluate().isNotEmpty);
    await _frames(tester);
    expect(editors.isVisible, isTrue);
    expect(editors.activeProject?.name, 'Alpha');
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(find.byKey(ProjectWorkbenchView.mobileTabBarKey), findsOneWidget);
    expect(
      find.byKey(ProjectWorkbenchView.embeddedEditorSlotKey),
      findsOneWidget,
    );
    final editor = tester.state(find.byType(EditorPage));

    // Switch to 「事情」 and back to 「代码」: the same EditorPage stays alive.
    await tester.tap(find.byKey(ProjectWorkbenchView.thingsTabKey));
    await _frames(tester);
    expect(editors.isVisible, isFalse);
    expect(find.byType(ProjectOpenPage), findsOneWidget);

    await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
    await _frames(tester);
    expect(editors.isVisible, isTrue);
    expect(tester.state(find.byType(EditorPage)), same(editor));

    // Back from embedded editor leaves ProjectOpenPage cleanly to HomePage.
    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(editors.isVisible, isFalse);
    expect(find.byType(ProjectOpenPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(editors.sessionInfos, hasLength(1));
    expect(editor.mounted, isTrue);

    // Reopening Alpha shows the same live editor again.
    await tester.tap(
      find
          .descendant(of: find.byType(HomeTab), matching: find.text('Alpha'))
          .first,
    );
    await _drainIo(
      tester,
      () => find.byType(ProjectOpenPage).evaluate().isNotEmpty,
    );
    await _frames(tester);
    await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
    await _drainIo(tester, () => find.byType(EditorPage).evaluate().isNotEmpty);
    await _frames(tester);
    expect(editors.sessionInfos, hasLength(1));
    expect(tester.state(find.byType(EditorPage)), same(editor));
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('the floating button returns to the editor in the project page', (
    tester,
  ) async {
    final editors = await _mountPhoneApp(tester, root);
    await tester.tap(
      find
          .descendant(of: find.byType(HomeTab), matching: find.text('Alpha'))
          .first,
    );
    await _drainIo(
      tester,
      () => find.byType(ProjectOpenPage).evaluate().isNotEmpty,
    );
    await _frames(tester);
    await tester.tap(find.byKey(ProjectWorkbenchView.codeTabKey));
    await _drainIo(tester, () => find.byType(EditorPage).evaluate().isNotEmpty);
    await _frames(tester);
    final editor = tester.state(find.byType(EditorPage));

    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsNothing);

    await tester.tap(find.textContaining('返回编辑器 ·'));
    await _frames(tester);
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(editors.isVisible, isTrue);
    expect(tester.state(find.byType(EditorPage)), same(editor));
    expect(tester.widget<EditorPage>(find.byType(EditorPage)).embedded, isTrue);
    expect(
      find.descendant(
        of: find.byType(ProjectOpenPage),
        matching: find.byType(EditorPage),
      ),
      findsOneWidget,
    );

    // Back leads to the list again, and the button is there once more.
    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsNothing);
    expect(editors.isVisible, isFalse);
    expect(find.textContaining('返回编辑器 ·'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets('a conversation opened from outside lands on the project page', (
    tester,
  ) async {
    final editors = await _mountPhoneApp(tester, root);
    final home = tester.widget<HomePage>(find.byType(HomePage));
    unawaited(
      openEditorPage(
        tester.element(find.byType(HomeTab)),
        project: home.store.projects.single,
        auth: home.auth,
        store: home.store,
        settings: home.settings,
        revealAgentPane: true,
      ),
    );
    await _drainIo(tester, () => find.byType(EditorPage).evaluate().isNotEmpty);
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    expect(editors.isVisible, isTrue);
    final page = tester.widget<EditorPage>(find.byType(EditorPage));
    expect(page.embedded, isTrue);
    expect(page.agentPaneRequest, 1);

    await tester.binding.handlePopRoute();
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsNothing);
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });
}

typedef _OpenCall = ({
  Project project,
  String? file,
  bool revealAgentPane,
  HarnessSessionTarget? session,
  ComposerDraft? prefill,
});

/// [ProjectOpenPage] pushed above a stand-in list, with a fake computer.
class _PageFixture {
  final opened = <_OpenCall>[];

  static Future<_PageFixture> mount(
    WidgetTester tester,
    Directory root, {
    List<HarnessSessionInfo> Function(String path)? sessions,
    List<({String id, String projectId, String title})> studioSessions =
        const [],
    String? deviceRoot,
    Size size = const Size(390, 844),
    double textScale = 1,
    String name = 'Alpha',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final directory = root.createTempSync('page_');
    final path = p.join(directory.path, 'alpha');
    Directory(path).createSync();
    final sessionRoot = Directory(p.join(directory.path, 'agent_sessions'))
      ..createSync();
    File(p.join(sessionRoot.path, 'index.json')).writeAsStringSync(
      jsonEncode({
        'version': 1,
        'sessions': [
          for (final session in studioSessions)
            {
              'id': session.id,
              'projectId': session.projectId,
              'title': session.title,
              'updatedAt': '2027-01-01T00:00:00.000Z',
            },
        ],
      }),
    );
    final now = DateTime.utc(2027, 1, 1);
    final project = Project(
      id: 'alpha',
      name: name,
      path: path,
      createdAt: now,
      lastOpenedAt: now,
      deviceHostId: deviceRoot == null ? null : 'pc',
      deviceRoot: deviceRoot,
    );
    final store = ProjectStore(
      storageFile: File(p.join(directory.path, 'projects.json')),
    );
    final hub = HarnessHub(
      hosts: [
        FakeHarnessHost(
          id: 'pc',
          label: '家里的电脑',
          kind: HarnessHostKind.remote,
          initialSessions: sessions?.call(path) ?? const [],
        ),
      ],
      desktop: false,
    );
    final fixture = _PageFixture();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      hub.dispose();
      store.dispose();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('zh', 'CN'),
        supportedLocales: StudioLocalizations.supportedLocales,
        localizationsDelegates: const [
          StudioLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => ProjectOpenPage(
                  project: project,
                  store: store,
                  hub: hub,
                  sessionRoot: sessionRoot,
                  remoteHostOpener: () async => null,
                  openEditor:
                      (
                        context,
                        project, {
                        initialOpenFile,
                        revealAgentPane = false,
                        session,
                        composerPrefill,
                      }) async => fixture.opened.add((
                        project: project,
                        file: initialOpenFile,
                        revealAgentPane: revealAgentPane,
                        session: session,
                        prefill: composerPrefill,
                      )),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    // The localizations load on the first frames.
    await _frames(tester);
    await tester.tap(find.text('open'));
    await _frames(tester);
    expect(find.byType(ProjectOpenPage), findsOneWidget);
    return fixture;
  }
}

/// The real phone app with one project, in a product that has the Agent.
Future<RetainedEditorController> _mountPhoneApp(
  WidgetTester tester,
  Directory root,
) async {
  StudioProfile.current = const StudioProfile(
    id: 'java',
    appTitle: 'Phone project page',
    productKey: StudioProductCatalog.jvmxKey,
    templates: [ProjectTemplate.java],
    isOffline: true,
    offlineOnly: false,
    entryFileNames: ['Main.java'],
    supportedFileExtensions: ['.java'],
  );
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearLocaleTestValue);

  final directory = root.createTempSync('app_');
  final path = p.join(directory.path, 'Alpha');
  Directory(path).createSync();
  File(p.join(path, 'Main.java')).writeAsStringSync('class Main {}');
  final project = Project.create(
    name: 'Alpha',
    path: path,
    language: 'Java',
    type: 'java',
  );
  final registry = File(p.join(directory.path, 'projects.json'))
    ..writeAsStringSync(
      jsonEncode({
        'version': 1,
        'projects': [project.toJson()],
      }),
    );
  final store = ProjectStore(storageFile: registry);
  final auth = AuthStore(
    storageFile: File(p.join(directory.path, 'auth.json')),
  );
  final settings = SettingsStore(
    storageFile: File(p.join(directory.path, 'settings.json')),
  );
  addTearDown(() async {
    await _unmount(tester);
    store.dispose();
    auth.dispose();
    settings.dispose();
  });
  await tester.runAsync(store.load);
  await tester.pumpWidget(
    QfliApp(
      formFactor: AppFormFactor.phone,
      store: store,
      auth: auth,
      settings: settings,
    ),
  );
  await _drainIo(tester, () => find.text('Alpha').evaluate().isNotEmpty);
  await _frames(tester);
  return tester
      .widget<RetainedEditorHost>(find.byType(RetainedEditorHost))
      .controller;
}

/// Takes the app down and lets its last file and Git work end.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// Enough frames for a route or the editor to finish moving.
Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Pumps while real file reads finish, until [done].
Future<void> _drainIo(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue);
}

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'tmp');
}
