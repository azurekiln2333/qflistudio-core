// Phone Home captures: project list, workspace list, search, multi-select.
// CI only: QFLI_SCREENSHOTS=1.
//
// Mounts the real HomePage through QfliApp at the phone form factor (the same
// wiring the app uses at runtime; no preview shell). For every light/dark x
// 100%/200% text-scale combination it captures the project list, the saved
// workspaces segment, the multi-select bar, and the expanded search, so a
// regression in the mint palette, the single-radius rule, or 200% overflow
// fails here.
//
// Fixtures are real: projects are real on-disk folders registered through
// ProjectStore.addExisting, workspaces are saved through the real
// WorkspaceStore against a redirected PathProvider storage root. Nothing is
// mocked or seeded with fabricated states (no invented waiting/running data).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/github/github_auth_controller.dart';
import 'package:qfli_studio_core/github/github_credential_store.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/widgets/collapsed_search_field.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_list_view.dart';
import 'package:qfli_studio_core/workspace/saved_workspaces_tab.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _rootKey = ValueKey('formal-phone-home-root');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? root;
  PathProviderPlatform? previousPaths;
  setUpAll(() async {
    if (!_enabled) return;
    root = await Directory.systemTemp.createTemp('qfli-phone-home-shots-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(root!.path);
    // Resolve and cache the isolated storage root before any store reads it.
    await AppPaths.storageDirectory();
    await _loadRealFonts();
  });
  tearDownAll(() async {
    if (!_enabled) return;
    PathProviderPlatform.instance = previousPaths!;
    if (root != null && root!.existsSync()) {
      await root!.delete(recursive: true);
    }
  });

  testWidgets('capture phone home at 100 % and 200 % text scale', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'light', scale: 2.0),
      (theme: 'dark', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      final stem =
          'phone-home-${configuration.theme}-${(configuration.scale * 100).round()}';
      await _scene(tester, root!, configuration, stem);
    }
  }, skip: !_enabled);
}

Future<void> _scene(
  WidgetTester tester,
  Directory root,
  ({String theme, double scale}) configuration,
  String stem,
) async {
  tester.view.physicalSize = const Size(390, 844);
  final fixture = (await tester.runAsync(
    () => _Fixture.create(root, configuration.theme, stem),
  ))!;
  try {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(configuration.scale),
        ),
        child: RepaintBoundary(
          key: _rootKey,
          child: QfliApp(
            store: fixture.store,
            auth: fixture.auth,
            settings: fixture.settings,
            formFactor: AppFormFactor.phone,
            githubController: fixture.github,
            workspaceStore: fixture.workspaces,
          ),
        ),
      ),
    );
    // The project list is the default phone home page (all-projects scope).
    await _wait(
      tester,
      () =>
          find.byType(HomePage).evaluate().length == 1 &&
          find.byType(ProjectCard).evaluate().length >= 2,
      '$stem project list',
    );
    expect(tester.takeException(), isNull, reason: '$stem project list');
    await _capture(tester, '$stem-projects.png');

    // Multi-select: long-press a real project row enters selection mode and
    // shows the 已选 N 个 / 合成工作区 bar. At 200 % the first row can sit
    // lower on screen, so bring it into view before the gesture.
    await tester.ensureVisible(find.byType(ProjectCard).first);
    await tester.pump();
    await tester.longPress(find.byType(ProjectCard).first);
    await _wait(
      tester,
      () =>
          find
              .byKey(const ValueKey('project-selection-count'))
              .evaluate()
              .length ==
          1,
      '$stem multi-select bar',
    );
    expect(tester.takeException(), isNull, reason: '$stem multi-select');
    await _capture(tester, '$stem-multiselect.png');
    // Leave selection mode before switching segments. The narrow-screen
    // ProjectListView owns this 取消 bar, so scope the tap to it (the wide
    // grid bar carries the same label and must not be hit on a phone).
    await tester.tap(
      find.descendant(
        of: find.byType(ProjectListView),
        matching: find.text('取消'),
      ),
    );
    await _wait(
      tester,
      () => find
          .byKey(const ValueKey('project-selection-count'))
          .evaluate()
          .isEmpty,
      '$stem multi-select cleared',
    );

    // Workspaces segment: switch the 项目 / 工作区 segment button to 工作区,
    // which mounts SavedWorkspacesTab against the real WorkspaceStore. The
    // scope tab bar carries a 工作区 label too, so target the segment button.
    // Located by its workspaces icon, not by text, so the label rename from
    // 全部项目/工作区 to 项目/工作区 does not break this finder.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.byIcon(Icons.workspaces_outlined),
      ),
    );
    await _wait(
      tester,
      () =>
          find.byType(SavedWorkspacesTab).evaluate().length == 1 &&
          find.text(fixture.workspaceName).evaluate().length == 1,
      '$stem workspaces list',
    );
    expect(tester.takeException(), isNull, reason: '$stem workspaces');
    await _capture(tester, '$stem-workspaces.png');
    // Back to the projects segment (its folder icon) before opening search.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('home-segment-switcher')),
        matching: find.byIcon(Icons.folder_outlined),
      ),
    );
    await _wait(
      tester,
      () => find.byType(ProjectCard).evaluate().length >= 2,
      '$stem back to projects',
    );

    // Search: tap the search action (the only CollapsedSearchButton in the
    // bar; every row's menu is a more_vert PopupMenuButton, not this type),
    // type a query that matches one project by name, capture the list.
    await tester.tap(find.byType(CollapsedSearchButton));
    await _wait(
      tester,
      () =>
          find
              .byKey(const ValueKey('home-project-search-field'))
              .evaluate()
              .length ==
          1,
      '$stem search field',
    );
    await tester.enterText(
      find.byKey(const ValueKey('home-project-search-field')),
      'Alpha',
    );
    await _wait(
      tester,
      () => find.byType(ProjectCard).evaluate().length == 1,
      '$stem search results',
    );
    expect(tester.takeException(), isNull, reason: '$stem search');
    await _capture(tester, '$stem-search.png');
  } finally {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    // The page queues WorkspaceStore work inside the test's fake clock. Drain
    // it while pumping so no `_serialize` step is left holding real dart:io
    // I/O that the next scene's `runAsync` block would have to finish.
    await _drainWorkspaces(tester, fixture.workspaces, stem);
    await tester.runAsync(() async {
      fixture.settings.dispose();
      fixture.auth.dispose();
      fixture.store.dispose();
      fixture.github.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (fixture.directory.existsSync()) {
        await fixture.directory.delete(recursive: true);
      }
    });
  }
}

Future<void> _drainWorkspaces(
  WidgetTester tester,
  WorkspaceStore workspaces,
  String stem,
) async {
  var settled = false;
  workspaces.settle().then((_) => settled = true);
  for (var i = 0; i < 400 && !settled; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  if (!settled) {
    throw StateError('QFLI_SCREENSHOTS: $stem workspace store did not settle');
  }
}

/// Bounded pump loop: progress indicators and the breathing ring may keep the
/// tree alive, so settle with real delays rather than pumpAndSettle.
Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String scene,
) async {
  // ignore: avoid_print
  print('QFLI_SCREENSHOTS: waiting for $scene');
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    expect(tester.takeException(), isNull, reason: 'Waiting for $scene');
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  throw StateError('QFLI_SCREENSHOTS: $scene did not become ready');
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: 'Before capture: $name');
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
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

/// One isolated fixture per configuration: real on-disk project folders, a
/// real ProjectStore / SettingsStore / AuthStore behind injected storage
/// files, and a real saved workspace under the redirected storage root.
class _Fixture {
  const _Fixture(
    this.directory,
    this.store,
    this.settings,
    this.auth,
    this.github,
    this.workspaceName,
    this.workspaces,
  );

  final Directory directory;
  final ProjectStore store;
  final SettingsStore settings;
  final AuthStore auth;
  final GitHubAuthController github;
  final String workspaceName;

  /// One store per scene: the shared `WorkspaceStore.instance` would carry
  /// its `_pending` queue across scenes. When one scene's fake-clock widget
  /// work queues a `_serialize` step whose real dart:io I/O only runs in the
  /// next scene's `runAsync` block, the singleton's chain never drains from
  /// the new fixture's point of view and the next `settle()` hangs forever.
  /// A per-scene root override keeps the queue scoped to this fixture.
  final WorkspaceStore workspaces;

  static Future<_Fixture> create(
    Directory root,
    String theme,
    String stem,
  ) async {
    final directory = await root.createTemp('scene-');
    // A unique workspace name per configuration: save() rejects duplicates.
    final workspaceName = '样例工作区-$stem';
    final alpha = await _project(directory, 'Alpha Notes', 'main.dart');
    final beta = await _project(directory, 'Beta Tools', 'tool.py');

    final store = ProjectStore(
      storageFile: File(p.join(directory.path, 'projects.json')),
    );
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

    final alphaResult = await store.addExisting(alpha.path);
    final betaResult = await store.addExisting(beta.path);
    final alphaProject = alphaResult.project;
    final betaProject = betaResult.project;
    if (alphaProject == null || betaProject == null) {
      throw StateError(
        'Project registration failed: '
                '${alphaResult.error ?? ''} ${betaResult.error ?? ''}'
            .trim(),
      );
    }

    // A real saved workspace over the two real projects. The store is scoped
    // to this fixture's directory, never the shared singleton, so its
    // `_pending` chain and `_rootOperations` lane cannot leak across scenes.
    final workspaces = WorkspaceStore(
      root: Directory(p.join(directory.path, 'workspaces')),
    );
    final saved = await workspaces.save(
      name: workspaceName,
      members: [alphaProject, betaProject],
      primary: alphaProject,
    );
    if (saved.error != null) {
      throw StateError('Workspace save failed: ${saved.error}');
    }
    await workspaces.settle();

    return _Fixture(
      directory,
      store,
      settings,
      auth,
      GitHubAuthController(credentialStore: _EmptyCredentialStore()),
      workspaceName,
      workspaces,
    );
  }

  /// Creates a real project folder with one source file so the language
  /// detection and the project row have real on-disk content to read.
  static Future<Directory> _project(
    Directory parent,
    String name,
    String fileName,
  ) async {
    final directory = Directory(p.join(parent.path, name));
    await directory.create(recursive: true);
    final content = fileName.endsWith('.dart')
        ? "void main() {\n  print('QFLI phone home sample');\n}\n"
        : "def main():\n    print('QFLI phone home sample')\n";
    await File(p.join(directory.path, fileName)).writeAsString(content);
    return directory;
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
  final candidates = await Directory('/usr/share/fonts/opentype/noto')
      .list(recursive: true, followLinks: false)
      .where(
        (file) =>
            file is File &&
            p.basename(file.path).toLowerCase().contains('notosanscjk') &&
            p.basename(file.path).toLowerCase().contains('regular'),
      )
      .cast<File>()
      .toList();
  candidates.sort((a, b) => a.path.compareTo(b.path));
  if (candidates.isEmpty) {
    throw StateError('Install fonts-noto-cjk before screenshot capture');
  }
  final bytes = await candidates.first.readAsBytes();
  Future<ByteData> data() => Future.value(ByteData.sublistView(bytes));
  for (final family in ['NotoSansCJK', 'Roboto']) {
    final loader = FontLoader(family)..addFont(data());
    await loader.load();
  }
  // Brand UI font (Latin/digits) plus its CJK fallback names from
  // BrandFonts.fallback, so golden text matches the real app instead of
  // falling through to the Ahem test font.
  final brandBytes = await File(
    'assets/fonts/google_sans_flex/GoogleSansFlex.ttf',
  ).readAsBytes();
  final brand = FontLoader('packages/qfli_studio_core/GoogleSansFlex')
    ..addFont(Future.value(ByteData.sublistView(brandBytes)));
  await brand.load();
  for (final family in [
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ]) {
    final loader = FontLoader(family)..addFont(data());
    await loader.load();
  }
}
