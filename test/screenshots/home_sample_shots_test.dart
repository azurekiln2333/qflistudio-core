// Home screens captured with a full, lived-in set of sample data, light and
// dark, so the real UI can be checked against the approved design side by
// side. CI only: QFLI_SCREENSHOTS=1.
//
// The widgets are the real ones, mounted through QfliApp. Only the data is a
// fixture: project folders on disk with real Git repositories (branches,
// unpushed and missing commits), and deterministic harness hosts.
//
//   sample-desktop-{light,dark}-{900x560,1100x700,1200x860,1360x860,1920x1080}
//   sample-phone-{light,dark}[-running|-scrolled]   390x844
//   sample-settings-{light,dark}   1360x860, editor switches on and off
//   sample-{tutorial,examples,tools}-{desktop,phone}-{light,dark}
//
// QFLI_APP_CONTENT may name the main app's assets/content directory, so the
// tutorial captures show the real lessons instead of the short fixture.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/painting.dart' show debugDisableShadows;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/content/content_repository.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_credential_store.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hosts.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/pages/tools_grid.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/desktop_home_view.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/widgets/tools_browser.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

import '../support/content_catalog_fixture.dart';
import '../support/fake_harness_host.dart';

final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _rootKey = ValueKey('home-sample-root');

/// One sample project. [git] is null for a plain folder.
typedef _Sample = ({
  String name,
  Duration ago,
  bool favorite,
  _Git? git,
  int kilobytes,
});

/// How the sample repository relates to its `origin/main`.
enum _Git { synced, unpushed, behind, noRemote, missing }

const _samples = <_Sample>[
  (
    name: '旅行清单',
    ago: Duration(seconds: 20),
    favorite: true,
    git: _Git.synced,
    kilobytes: 19000,
  ),
  (
    name: '小博客',
    ago: Duration(seconds: 40),
    favorite: false,
    git: _Git.synced,
    kilobytes: 12000,
  ),
  (
    name: '背单词',
    ago: Duration(seconds: 50),
    favorite: false,
    git: _Git.synced,
    kilobytes: 3000,
  ),
  (
    name: '菜谱盒子',
    ago: Duration(days: 1),
    favorite: true,
    git: _Git.unpushed,
    kilobytes: 7400,
  ),
  (
    name: '颜色卡片',
    ago: Duration(days: 1, minutes: 5),
    favorite: false,
    git: _Git.synced,
    kilobytes: 2600,
  ),
  (
    name: '算法练习',
    ago: Duration(days: 1, minutes: 10),
    favorite: false,
    git: _Git.noRemote,
    kilobytes: 40,
  ),
  (
    name: '习惯打卡',
    ago: Duration(days: 1, minutes: 15),
    favorite: false,
    git: _Git.behind,
    kilobytes: 4000,
  ),
  (
    name: '图片压缩',
    ago: Duration(days: 2),
    favorite: false,
    git: _Git.missing,
    kilobytes: 0,
  ),
  (
    name: '电子书架',
    ago: Duration(days: 3),
    favorite: false,
    git: _Git.synced,
    kilobytes: 9600,
  ),
  (
    name: '课程表',
    ago: Duration(days: 3, minutes: 5),
    favorite: false,
    git: _Git.missing,
    kilobytes: 0,
  ),
  (
    name: '备忘录',
    ago: Duration(days: 4),
    favorite: false,
    git: null,
    kilobytes: 30,
  ),
  (
    name: '记账小本',
    ago: Duration(days: 5),
    favorite: true,
    git: _Git.synced,
    kilobytes: 6100,
  ),
  (
    name: '天气墙',
    ago: Duration(days: 5, minutes: 5),
    favorite: true,
    git: _Git.synced,
    kilobytes: 3800,
  ),
  (
    name: '番茄钟',
    ago: Duration(days: 5, minutes: 10),
    favorite: false,
    git: _Git.synced,
    kilobytes: 2200,
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? root;
  PathProviderPlatform? previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    if (!_enabled) return;
    root = await Directory.systemTemp.createTemp('qfli-home-samples-');
    previousPaths = PathProviderPlatform.instance;
    previousProfile = StudioProfile.current;
    PathProviderPlatform.instance = _Paths(root!.path);
    final content = FixtureContentRepository(await _content());
    StudioProfile.current = StudioProfile(
      id: StudioProductCatalog.qfliStudioKey,
      appTitle: 'QFLIStudioN',
      templates: const [],
      supportedFileExtensions: const ['.dart'],
      entryFileNames: const ['main.dart'],
      productKey: StudioProductCatalog.qfliStudioKey,
      contentRepositoryFactory: () => content,
      // The main app adds one card of its own above the shared tools.
      toolsTabBuilder: (_, onOpenTerminal) => ToolsGrid(
        onOpenTerminal: onOpenTerminal,
        sections: [
          ToolSection(
            title: 'Agents',
            icon: Icons.smart_toy_outlined,
            tools: [
              ToolDefinition(
                icon: Icons.smart_toy_outlined,
                title: 'Agents 会话',
                description: '本机、Herdr 和已绑定电脑的 AI 会话都在编辑器的 Agents 面板里',
                onTap: () {},
              ),
            ],
          ),
        ],
      ),
    );
    await AppPaths.storageDirectory();
    await _loadRealFonts();
  });
  tearDownAll(() async {
    if (!_enabled) return;
    HarnessHosts.overrideForTesting(null);
    StudioProfile.current = previousProfile;
    PathProviderPlatform.instance = previousPaths!;
    if (root != null && root!.existsSync()) {
      await root!.delete(recursive: true);
    }
  });

  void useView(WidgetTester tester) {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
  }

  for (final theme in ['light', 'dark']) {
    testWidgets('desktop home samples, $theme', (tester) async {
      useView(tester);
      for (final size in const [
        Size(1360, 860),
        Size(1200, 860),
        Size(900, 560),
        Size(1100, 700),
        Size(1920, 1080),
      ]) {
        tester.view.physicalSize = size;
        final fixture = (await tester.runAsync(
          () => _Fixture.create(root!, theme),
        ))!;
        final name =
            'sample-desktop-$theme-${size.width.round()}x${size.height.round()}';
        try {
          await tester.pumpWidget(fixture.app(AppFormFactor.desktop));
          await _wait(
            tester,
            () =>
                find.byType(DesktopHomeView).evaluate().length == 1 &&
                find.text('推送 2 个提交').evaluate().isNotEmpty &&
                find.text('去处理').evaluate().length == 3,
            name,
          );
          // Let the size column finish measuring the sample folders.
          await _settle(tester);
          await _capture(tester, '$name.png');
        } finally {
          await fixture.close(tester);
        }
      }
    }, skip: !_enabled);

    testWidgets('phone home samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(390, 844);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      final name = 'sample-phone-$theme';
      try {
        await tester.pumpWidget(fixture.app(AppFormFactor.phone));
        await _wait(
          tester,
          () =>
              find.byType(HomePage).evaluate().length == 1 &&
              find.text('旅行清单').evaluate().isNotEmpty,
          name,
        );
        // Sessions show once a host is connected, which opening Agents does.
        await _tapScope(tester, 'agents');
        await _settle(tester);
        await _tapScope(tester, 'history');
        await _wait(
          tester,
          () =>
              find.text('去处理').evaluate().isNotEmpty &&
              find.textContaining('没推送').evaluate().isNotEmpty,
          name,
        );
        await _settle(tester);
        await _capture(tester, '$name.png');
        await tester.dragFrom(const Offset(195, 600), const Offset(0, -560));
        await _settle(tester);
        await _capture(tester, '$name-running.png');
        await tester.dragFrom(const Offset(195, 600), const Offset(0, -420));
        await _settle(tester);
        await _capture(tester, '$name-scrolled.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);

    testWidgets('settings samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(1360, 860);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      final name = 'sample-settings-$theme';
      try {
        await tester.pumpWidget(fixture.app(AppFormFactor.desktop));
        final entry = find.byKey(
          WorkbenchSidebar.itemKey(WorkbenchActivity.settings),
        );
        // Leave the home screen only after its Git reads are done.
        await _wait(
          tester,
          () =>
              entry.evaluate().isNotEmpty &&
              find.text('推送 2 个提交').evaluate().isNotEmpty,
          name,
        );
        await _settle(tester);
        await tester.tap(entry.first);
        await tester.pump();
        final editor = find.byKey(const ValueKey('settings-category-1'));
        await _wait(tester, () => editor.evaluate().isNotEmpty, name);
        await tester.tap(editor);
        await _settle(tester);
        // Both states have to be in the picture.
        final values = tester
            .widgetList<Switch>(find.byType(Switch))
            .map((control) => control.value)
            .toSet();
        expect(values, {true, false});
        await _capture(tester, '$name.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);

    testWidgets('desktop tutorial and tools samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(1360, 860);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      try {
        await _openDesktopHome(tester, fixture, 'pages-$theme');
        await _tapFirst(tester, _activity(WorkbenchActivity.tutorial));
        await _captureTutorial(tester, 'desktop-$theme');
        await _tapFirst(tester, _activity(WorkbenchActivity.tools));
        await _wait(
          tester,
          () => find.byType(ToolsBrowser).evaluate().isNotEmpty,
          'tools-desktop-$theme',
        );
        await _settle(tester);
        await _capture(tester, 'sample-tools-desktop-$theme.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);

    testWidgets('phone tutorial and tools samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(390, 844);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      Finder tab(String label) => find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );
      try {
        await tester.pumpWidget(fixture.app(AppFormFactor.phone));
        await _wait(
          tester,
          () =>
              find.byType(HomePage).evaluate().length == 1 &&
              find.textContaining('没推送').evaluate().isNotEmpty,
          'pages-phone-$theme',
        );
        await _settle(tester);
        await _tapFirst(tester, tab('教程'));
        await _captureTutorial(tester, 'phone-$theme');
        await _tapFirst(tester, tab('工具'));
        await _wait(
          tester,
          () => find.byType(ToolsBrowser).evaluate().isNotEmpty,
          'tools-phone-$theme',
        );
        await _settle(tester);
        await _capture(tester, 'sample-tools-phone-$theme.png');
        await _tapFirst(tester, find.text('紧凑'));
        await _settle(tester);
        await _capture(tester, 'sample-tools-phone-$theme-rows.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);

    testWidgets('desktop project samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(1360, 860);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      final name = 'sample-project-desktop-$theme';
      try {
        await tester.runAsync(() => fixture.writeSources('小博客'));
        await _openDesktopHome(tester, fixture, name);
        await _tapFirst(
          tester,
          find.byKey(const ValueKey('desktop-project-row-sample-2')),
        );
        await _wait(
          tester,
          () => find.byType(ProjectWorkbenchView).evaluate().isNotEmpty,
          name,
        );
        await _settle(tester);
        await _settle(tester);
        await _capture(tester, '$name-open.png');
        // The editor covers the project page; its conversation opens from the
        // project's agent card on the right.
        await _tapFirst(tester, find.text('文章页加目录'));
        await _settle(tester);
        await _tapFirst(tester, find.byTooltip('放大到中间'));
        await _settle(tester);
        fixture.addTranscript();
        await _settle(tester);
        await _capture(tester, '$name-things.png');
        await _tapFirst(
          tester,
          find.byKey(ProjectWorkbenchView.modeKey(ProjectWorkbenchMode.split)),
        );
        await _settle(tester);
        await _capture(tester, '$name-split.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);

    testWidgets('phone project samples, $theme', (tester) async {
      useView(tester);
      tester.view.physicalSize = const Size(390, 844);
      final fixture = (await tester.runAsync(
        () => _Fixture.create(root!, theme),
      ))!;
      final name = 'sample-project-phone-$theme';
      try {
        await tester.runAsync(() => fixture.writeSources('颜色卡片'));
        await tester.pumpWidget(fixture.app(AppFormFactor.phone));
        await _wait(
          tester,
          () =>
              find.byType(HomePage).evaluate().length == 1 &&
              find.textContaining('没推送').evaluate().isNotEmpty,
          name,
        );
        await _settle(tester);
        final project = find.text('颜色卡片');
        for (var i = 0; i < 12 && project.hitTestable().evaluate().isEmpty; i++) {
          await tester.dragFrom(const Offset(195, 600), const Offset(0, -160));
          await _settle(tester);
        }
        await _tapFirst(tester, project);
        await _wait(
          tester,
          () => find.byType(EditorPage).evaluate().isNotEmpty,
          name,
        );
        await _settle(tester);
        await _settle(tester);
        await _capture(tester, '$name-open.png');
      } finally {
        await fixture.close(tester);
      }
    }, skip: !_enabled);
  }
}

/// The main app's lessons when the caller points at them, else the fixture.
Future<ContentCatalog> _content() async {
  final path = Platform.environment['QFLI_APP_CONTENT'];
  if (path == null || path.isEmpty) return fixtureCatalog();
  return ContentCatalog.fromJson(
    tutorialsSource: await File(p.join(path, 'tutorials.json')).readAsString(),
    examplesSource: await File(p.join(path, 'examples.json')).readAsString(),
  );
}

Finder _activity(WorkbenchActivity activity) =>
    find.byKey(WorkbenchSidebar.itemKey(activity));

Future<void> _tapFirst(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pump();
  await tester.tap(finder.first);
  await tester.pump();
}

/// Mounts the desktop home and waits until its Git reads are done.
Future<void> _openDesktopHome(
  WidgetTester tester,
  _Fixture fixture,
  String scene,
) async {
  await tester.pumpWidget(fixture.app(AppFormFactor.desktop));
  await _wait(
    tester,
    () =>
        find.byType(DesktopHomeView).evaluate().length == 1 &&
        find.text('推送 2 个提交').evaluate().isNotEmpty,
    scene,
  );
  await _settle(tester);
}

/// Both sections of the tutorial page, once their lists are up.
Future<void> _captureTutorial(WidgetTester tester, String suffix) async {
  final filters = find.byKey(const ValueKey('content-level-all'));
  await _wait(tester, () => filters.evaluate().isNotEmpty, 'tutorial-$suffix');
  await _settle(tester);
  await _capture(tester, 'sample-tutorial-$suffix.png');
  await _tapFirst(tester, find.byKey(TutorialCenterPage.examplesSectionKey));
  await _wait(
    tester,
    () => filters.hitTestable().evaluate().isNotEmpty,
    'examples-$suffix',
  );
  await _settle(tester);
  await _capture(tester, 'sample-examples-$suffix.png');
}

Future<void> _tapScope(WidgetTester tester, String scope) async {
  final tab = find.byKey(ValueKey('home-scope-tab-$scope'));
  await tester.ensureVisible(tab);
  await tester.pump();
  await tester.tap(tab);
  await tester.pump();
}

/// Bounded pump loop: the breathing ring keeps the tree alive, so settle with
/// real delays rather than pumpAndSettle.
Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String scene,
) async {
  for (var i = 0; i < 400; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    expect(tester.takeException(), isNull, reason: 'Waiting for $scene');
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  final texts = find
      .byType(Text)
      .evaluate()
      .map((element) => (element.widget as Text).data)
      .whereType<String>()
      .toSet()
      .join(' | ');
  throw StateError('QFLI_SCREENSHOTS: $scene did not become ready: $texts');
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 60; i++) {
    await tester.pump(const Duration(milliseconds: 32));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: 'Before capture: $name');
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) throw StateError('Screenshot encoding failed: $name');
      final file = File(p.join('build', 'screenshots', name));
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

class _Fixture {
  _Fixture._(
    this.directory,
    this.store,
    this.settings,
    this.auth,
    this.github,
    this.workspaces,
    this.opened,
  );

  final Directory directory;
  final ProjectStore store;
  final SettingsStore settings;
  final AuthStore auth;
  final GitHubAuthController github;
  final WorkspaceStore workspaces;

  /// Session views the app opened, to feed them a sample conversation.
  final List<FakeSessionHandle> opened;

  /// Small, readable sources behind the project page captures.
  Future<void> writeSources(String project) async {
    final path = p.join(directory.path, project);
    await Directory(p.join(path, 'lib')).create(recursive: true);
    await File(p.join(path, 'main.dart')).writeAsString('''
import 'lib/article.dart';

void main() {
  final article = Article(
    title: '第一篇',
    body: '# 开头\\n正文\\n## 目录\\n更多',
  );
  for (final heading in article.outline) {
    print(heading);
  }
}
''');
    await File(p.join(path, 'lib', 'article.dart')).writeAsString('''
class Article {
  const Article({required this.title, required this.body});

  final String title;
  final String body;

  /// 文章目录：每个标题一行。
  List<String> get outline => [
    for (final line in body.split('\\n'))
      if (line.startsWith('#')) line.replaceAll('#', '').trim(),
  ];
}
''');
  }

  void addTranscript() {
    const lines = [
      (TranscriptRole.user, '给文章页加一个目录，点标题能跳过去。'),
      (TranscriptRole.assistant, '好。我先把标题解析成目录，再在文章页右侧画出来。'),
      (TranscriptRole.assistant, '目录已经能列出标题了，正在做点击跳转。'),
    ];
    for (final handle in opened) {
      for (final (index, line) in lines.indexed) {
        handle.addEvent(
          TranscriptEvent(id: 'sample-$index', role: line.$1, text: line.$2),
        );
      }
    }
  }

  static Future<_Fixture> create(Directory root, String theme) async {
    final directory = await root.createTemp('scene-');
    final now = DateTime.now();
    final projects = <Project>[];
    for (final (index, sample) in _samples.indexed) {
      final path = p.join(directory.path, sample.name);
      await _createFolder(path, sample);
      projects.add(
        Project(
          id: 'sample-${index + 1}',
          name: sample.name,
          path: path,
          createdAt: now.subtract(const Duration(days: 60)),
          lastOpenedAt: now.subtract(sample.ago),
          favorite: sample.favorite,
          language: 'Dart',
        ),
      );
    }
    final registry = File(p.join(directory.path, 'projects.json'));
    await registry.writeAsString(
      jsonEncode({
        'projects': [for (final project in projects) project.toJson()],
      }),
    );

    HarnessSessionInfo session(
      String id,
      String project,
      String title,
      HarnessSessionStatus status,
      Duration ago,
    ) => fakeSession(
      hostId: 'local',
      id: id,
      title: title,
      status: status,
      cwd: p.join(directory.path, project),
      updatedAt: now.subtract(ago),
    );
    final opened = <FakeSessionHandle>[];
    const blocked = HarnessSessionStatus.blocked;
    const working = HarnessSessionStatus.working;
    final sessions = [
      session('w1', '记账小本', '首页加上「本月还能花」', blocked, _seconds(30)),
      session('w2', '天气墙', '加一套深色外观', blocked, _seconds(480)),
      session('w3', '番茄钟', '锁屏后计时不准', blocked, _seconds(1200)),
      session('r1', '旅行清单', '行李可以按天分组', working, _seconds(100)),
      session('r2', '小博客', '文章页加目录', working, _seconds(132)),
      session('r3', '背单词', '错词自动进复习', working, _seconds(365)),
    ];
    HarnessHosts.overrideForTesting(
      (_) => [
        FakeHarnessHost(
          id: 'local',
          label: '家里的电脑',
          kind: HarnessHostKind.local,
          initialSessions: sessions,
          openHandler: (id) async {
            final handle = FakeSessionHandle(
              info: sessions.firstWhere((session) => session.id == id),
            );
            opened.add(handle);
            return handle;
          },
        ),
        FakeHarnessHost(
          id: 'vps',
          label: '我的 VPS',
          kind: HarnessHostKind.remote,
        ),
        FakeHarnessHost(
          id: 'office',
          label: '公司的电脑',
          kind: HarnessHostKind.remote,
          initialState: HarnessHostState.offline,
        ),
      ],
    );

    final store = ProjectStore(storageFile: registry);
    final settings = SettingsStore(
      storageFile: File(p.join(directory.path, 'settings.json')),
    );
    final auth = AuthStore(
      storageFile: File(p.join(directory.path, 'auth.json')),
    );
    await store.load();
    await settings.load();
    await auth.load();
    await settings.setThemeMode(theme);
    return _Fixture._(
      directory,
      store,
      settings,
      auth,
      GitHubAuthController(credentialStore: _EmptyCredentialStore()),
      WorkspaceStore(root: Directory(p.join(directory.path, 'workspaces'))),
      opened,
    );
  }

  static Duration _seconds(int value) => Duration(seconds: value);

  static Future<void> _createFolder(String path, _Sample sample) async {
    if (sample.git == _Git.missing) return;
    await Directory(path).create(recursive: true);
    await File(
      p.join(path, 'main.dart'),
    ).writeAsString("void main() => print('${sample.name}');\n");
    await File(
      p.join(path, 'assets.bin'),
    ).writeAsBytes(List.filled(sample.kilobytes * 1024, 7));
    final git = sample.git;
    if (git == null) return;

    Future<void> run(List<String> arguments) async {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: path,
        environment: const {
          'GIT_AUTHOR_NAME': 'Sample',
          'GIT_AUTHOR_EMAIL': 'sample@example.invalid',
          'GIT_COMMITTER_NAME': 'Sample',
          'GIT_COMMITTER_EMAIL': 'sample@example.invalid',
        },
      );
      if (result.exitCode != 0) {
        throw StateError('git ${arguments.join(' ')}: ${result.stderr}');
      }
    }

    Future<void> commits(int count) async {
      for (var i = 0; i < count; i++) {
        await run(['commit', '-q', '--allow-empty', '-m', 'Step ${i + 1}']);
      }
    }

    await run(['init', '-q', '-b', 'main']);
    await run(['add', 'main.dart']);
    await run(['commit', '-q', '-m', 'Start']);
    if (git == _Git.noRemote) return;
    await run([
      'remote',
      'add',
      'origin',
      'https://example.invalid/sample/${sample.name.hashCode.abs()}.git',
    ]);
    // A tracking branch without a network: write the remote ref directly.
    if (git == _Git.behind) await commits(3);
    await run(['update-ref', 'refs/remotes/origin/main', 'HEAD']);
    await run(['branch', '-q', '--set-upstream-to=origin/main', 'main']);
    if (git == _Git.behind) await run(['reset', '-q', '--soft', 'HEAD~3']);
    if (git == _Git.unpushed) await commits(2);
  }

  Widget app(AppFormFactor formFactor) {
    // Paint real shadows: the test default draws an outline in their place.
    // [close] puts the default back, which the binding checks after each test.
    debugDisableShadows = false;
    return RepaintBoundary(
      key: _rootKey,
      child: QfliApp(
        store: store,
        auth: auth,
        settings: settings,
        formFactor: formFactor,
        githubController: github,
        workspaceStore: workspaces,
      ),
    );
  }

  Future<void> close(WidgetTester tester) async {
    debugDisableShadows = true;
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    var settled = false;
    workspaces.settle().then((_) => settled = true);
    for (var i = 0; i < 400 && !settled; i++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.runAsync(() async {
      settings.dispose();
      auth.dispose();
      store.dispose();
      github.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (directory.existsSync()) await directory.delete(recursive: true);
    });
  }
}

class _EmptyCredentialStore implements GitHubCredentialStore {
  @override
  bool get isAvailable => true;
  @override
  Future<String?> readAccessToken() async => null;
  @override
  Future<void> writeAccessToken(String token) async {}
  @override
  Future<void> deleteAccessToken() async {}
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => root;
}

Future<void> _loadRealFonts() async {
  final mono = FontLoader('packages/qfli_studio_core/RobotoMono');
  for (final face in ['Regular', 'Bold', 'Italic', 'BoldItalic']) {
    mono.addFont(
      rootBundle.load('assets/fonts/roboto_mono/static/RobotoMono-$face.ttf'),
    );
  }
  await mono.load();
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  await (FontLoader('packages/qfli_studio_core/GoogleSansFlex')..addFont(
        rootBundle.load('assets/fonts/google_sans_flex/GoogleSansFlex.ttf'),
      ))
      .load();
  // Regular and Bold, like the system fonts the app falls back to.
  final faces = [
    for (final weight in ['Regular', 'Bold'])
      File('/usr/share/fonts/opentype/noto/NotoSansCJK-$weight.ttc'),
  ];
  for (final face in faces) {
    if (!face.existsSync()) {
      throw StateError('Install fonts-noto-cjk before screenshot capture');
    }
  }
  for (final family in [
    'Roboto',
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ]) {
    final loader = FontLoader(family);
    for (final face in faces) {
      loader.addFont(
        face.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await loader.load();
  }
}
