// Desktop home captures for the new shell (d190d69): WindowTitleBar +
// CommandField on top, WorkbenchSidebar on the left, DesktopHomeView in the
// main area, SideStack on the right, DesktopPaneLayout driving the
// resizable panes. CI only: QFLI_SCREENSHOTS=1.
//
// Mounts the real LargeScreenWorkbench through QfliApp at the desktop form
// factor (the same wiring the app uses at runtime; no preview shell). Each
// scene captures one light screenshot whose PNG pixel size matches a frame
// the core-compare workflow picks by pixel size:
//   desktop-home-900x560.png   900x560   minimum window
//   desktop-home-1100x700.png  1100x700  icons rail tier
//   desktop-home-1200x860.png  1200x860  rail-collapsed tier (overlay)
//   desktop-home-1360x860.png  1360x860  mock comparison size
//   desktop-home-1920x1080.png 1920x1080 full size
//   desktop-rails-widest-1920x1080.png 1920x1080, left 320 + right 420
//
// Fixtures are real: projects are real on-disk folders registered through
// ProjectStore.addExisting, a real saved workspace is written through
// WorkspaceStore against a redirected PathProvider storage root, and the
// harness hosts are the deterministic fakes used by the other suites
// (HarnessHosts.overrideForTesting). Nothing is mocked with fabricated
// waiting/running data.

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
import 'package:qfli_studio_core/harness/hub/harness_hosts.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/command_field.dart';
import 'package:qfli_studio_core/shell/desktop_home_view.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/window_title_bar.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _rootKey = ValueKey('formal-desktop-home-root');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? root;
  PathProviderPlatform? previousPaths;
  StudioProfile? previousProfile;
  setUpAll(() async {
    if (!_enabled) return;
    root = await Directory.systemTemp.createTemp('qfli-desktop-home-shots-');
    previousPaths = PathProviderPlatform.instance;
    previousProfile = StudioProfile.current;
    PathProviderPlatform.instance = _Paths(root!.path);
    StudioProfile.current = const StudioProfile(
      id: 'screenshots',
      appTitle: 'QFLI Studio',
      templates: [],
      supportedFileExtensions: ['.dart'],
      entryFileNames: ['main.dart'],
      productKey: StudioProductCatalog.qfliStudioKey,
    );
    // Deterministic hosts, no PTY discovery.
    HarnessHosts.overrideForTesting((_) => []);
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

  testWidgets('capture desktop home at every compare breakpoint', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    const scenes = <({Size size, String name})>[
      (size: Size(900, 560), name: 'desktop-home-900x560'),
      (size: Size(1100, 700), name: 'desktop-home-1100x700'),
      (size: Size(1200, 860), name: 'desktop-home-1200x860'),
      (size: Size(1360, 860), name: 'desktop-home-1360x860'),
      (size: Size(1920, 1080), name: 'desktop-home-1920x1080'),
    ];
    for (final scene in scenes) {
      await _homeScene(tester, root!, scene.size, scene.name);
    }
    await _widestRailsScene(
      tester,
      root!,
      const Size(1920, 1080),
      'desktop-rails-widest-1920x1080',
    );
  }, skip: !_enabled);
}

/// Mounts the workbench at [size] and captures the desktop home. The PNG is
/// written as `$name.png`; its pixel size is exactly [size] because the
/// device pixel ratio is pinned to 1.
Future<void> _homeScene(
  WidgetTester tester,
  Directory root,
  Size size,
  String name,
) async {
  tester.view.physicalSize = size;
  final fixture = (await tester.runAsync(() => _Fixture.create(root)))!;
  try {
    await _pumpWorkbench(tester, fixture, size);
    await _assertDesktopHome(tester, size, name);
    await _capture(tester, '$name.png');
  } finally {
    await _teardown(tester, fixture);
  }
}

/// Drags both rails to their maximum through the real pane widths, then
/// captures the 1920x1080 home with left 320 + right 420.
Future<void> _widestRailsScene(
  WidgetTester tester,
  Directory root,
  Size size,
  String name,
) async {
  tester.view.physicalSize = size;
  final fixture = (await tester.runAsync(
    () => _Fixture.create(
      root,
      paneSidebarWidth: Breakpoints.railMax,
      paneSideStackWidth: Breakpoints.sideMax,
    ),
  ))!;
  try {
    await _pumpWorkbench(tester, fixture, size);
    await _assertDesktopHome(tester, size, name);
    // Pin the real dragged widths before capturing: the workbench reads the
    // stored user widths through DesktopPaneLayout.attachStore.
    expect(
      fixture.settings.paneSidebarWidth,
      Breakpoints.railMax,
      reason: '$name left rail dragged widest',
    );
    expect(
      fixture.settings.paneSideStackWidth,
      Breakpoints.sideMax,
      reason: '$name right rail dragged widest',
    );
    await _capture(tester, '$name.png');
  } finally {
    await _teardown(tester, fixture);
  }
}

Future<void> _pumpWorkbench(
  WidgetTester tester,
  _Fixture fixture,
  Size size,
) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: _rootKey,
      child: QfliApp(
        store: fixture.store,
        auth: fixture.auth,
        settings: fixture.settings,
        formFactor: AppFormFactor.desktop,
        githubController: fixture.github,
        workspaceStore: fixture.workspaces,
      ),
    ),
  );
  await _wait(
    tester,
    () =>
        find.byType(LargeScreenWorkbench).evaluate().length == 1 &&
        find.byType(DesktopHomeView).evaluate().length == 1,
    'desktop home at ${size.width}x${size.height}',
  );
}

/// Asserts the new shell pieces and the expected pane tier, then checks no
/// overflow exception was reported while laying out at this width.
Future<void> _assertDesktopHome(
  WidgetTester tester,
  Size size,
  String name,
) async {
  final width = size.width;
  // New shell: title bar + persistent command field, sidebar, home view.
  expect(find.byType(WindowTitleBar), findsOneWidget, reason: name);
  expect(find.byType(CommandField), findsOneWidget, reason: name);
  expect(find.byType(WorkbenchSidebar), findsOneWidget, reason: name);
  expect(find.byType(DesktopHomeView), findsOneWidget, reason: name);
  // The desktop home table shows the real registered projects.
  expect(
    find.byType(DesktopProjectTable),
    findsOneWidget,
    reason: '$name project table',
  );
  expect(find.text('Alpha Notes'), findsWidgets, reason: name);
  expect(find.text('Beta Tools'), findsWidgets, reason: name);

  final sidebar = tester.getSize(find.byType(WorkbenchSidebar)).width;
  if (width < Breakpoints.sidebarPersistent) {
    // Drawer tier: the sidebar lives in the drawer, offstage width is 0.
    expect(find.byType(SideStack), findsNothing, reason: '$name sidestack');
  } else if (width < Breakpoints.threePane) {
    expect(sidebar, Breakpoints.sidebarCollapsedWidth, reason: '$name rail');
    expect(find.byType(SideStack), findsNothing, reason: '$name sidestack');
  } else if (width < Breakpoints.sidebarExpanded) {
    expect(sidebar, greaterThan(0), reason: '$name rail visible');
    // 1100-1280: the right rail collapses to the top-right overlay button.
    expect(
      find.byKey(SideStackOverlay.buttonKey),
      findsOneWidget,
      reason: '$name side stack overlay',
    );
    expect(
      find.byKey(SideStack.stackKey),
      findsNothing,
      reason: '$name side stack collapsed',
    );
  } else {
    // 1280+: the full right stack is resident.
    expect(find.byType(SideStack), findsOneWidget, reason: '$name sidestack');
  }
  expect(tester.takeException(), isNull, reason: '$name overflow check');
}

Future<void> _teardown(WidgetTester tester, _Fixture fixture) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump();
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  // Drain WorkspaceStore's fake-clock queue before the real-io cleanup so the
  // next scene's runAsync does not inherit a pending serialize step.
  var settled = false;
  fixture.workspaces.settle().then((_) => settled = true);
  for (var i = 0; i < 400 && !settled; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  if (!settled) {
    throw StateError('QFLI_SCREENSHOTS: workspace store did not settle');
  }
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

/// Bounded pump loop: progress indicators may keep the tree alive, so settle
/// with real delays rather than pumpAndSettle.
Future<void> _wait(
  WidgetTester tester,
  bool Function() ready,
  String scene,
) async {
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

/// One isolated fixture per scene: real on-disk project folders, a real
/// ProjectStore / SettingsStore / AuthStore behind injected storage files,
/// and a real saved workspace under the redirected storage root.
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

  /// One store per scene, scoped to this fixture's directory: the shared
  /// singleton would carry its `_pending` queue across scenes (see the phone
  /// home suite for the same reasoning).
  final WorkspaceStore workspaces;

  static Future<_Fixture> create(
    Directory root, {
    double? paneSidebarWidth,
    double? paneSideStackWidth,
  }) async {
    final directory = await root.createTemp('scene-');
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
    await settings.setThemeMode('light');
    if (paneSidebarWidth != null || paneSideStackWidth != null) {
      await settings.setPaneWidths(
        sidebar: paneSidebarWidth,
        sideStack: paneSideStackWidth,
      );
    }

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

    final workspaceName = '样例工作区';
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

  static Future<Directory> _project(
    Directory parent,
    String name,
    String fileName,
  ) async {
    final directory = Directory(p.join(parent.path, name));
    await directory.create(recursive: true);
    final content = fileName.endsWith('.dart')
        ? "void main() {\n  print('QFLI desktop home sample');\n}\n"
        : "def main():\n    print('QFLI desktop home sample')\n";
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
  final mono = FontLoader('packages/qfli_studio_core/RobotoMono');
  for (final face in ['Regular', 'Bold', 'Italic', 'BoldItalic']) {
    mono.addFont(
      _asset('assets/fonts/roboto_mono/static/RobotoMono-$face.ttf'),
    );
  }
  await mono.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(_asset('fonts/MaterialIcons-Regular.otf'));
  await icons.load();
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
  await _font('NotoSansCJK', candidates.first);
  await _font('Roboto', candidates.first);
  // Brand UI font (Latin/digits) plus its CJK fallback names from
  // BrandFonts.fallback, so golden text matches the real app instead of
  // falling through to the Ahem test font.
  final brand = FontLoader('packages/qfli_studio_core/GoogleSansFlex')
    ..addFont(_asset('assets/fonts/google_sans_flex/GoogleSansFlex.ttf'));
  await brand.load();
  for (final family in [
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ]) {
    await _font(family, candidates.first);
  }
}

Future<ByteData> _asset(String path) async {
  try {
    return await rootBundle.load(path);
  } on FlutterError {
    return rootBundle.load('packages/qflistudio_core/$path');
  }
}

Future<void> _font(String family, File file) async {
  final loader = FontLoader(family)
    ..addFont(file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)));
  await loader.load();
}
