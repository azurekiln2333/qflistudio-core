import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/widgets/home_scope_bar.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';

/// The Home search PopScope on the real phone shell, under the retained-editor
/// host that owns the platform Back chain.
///
/// `home_search_pop_test.dart` pushes a bare [HomeTab]; here the tab sits
/// inside the real `QfliApp` phone shell, where [RetainedEditorHost] lives in
/// `MaterialApp.builder` and registers a root pop entry. While no editor is
/// visible the host must not preempt Home's own back handling: the first back
/// closes the open search and the second leaves the page. The host's editor
/// interception (editor visible → minimize) is covered by
/// `retained_editor_test.dart` and is out of this change's scope.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_search_nav_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
    // Preload the singleton workspace store outside FakeAsync zones so earlier
    // tests cannot leave WorkspaceStore.instance._pending stranded across
    // isolates when the complete suite runs without sharding.
    await WorkspaceStore.instance.load(force: true);
  });

  setUp(() {
    originalProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'java',
      appTitle: 'QFLIJVMX',
      productKey: StudioProductCatalog.jvmxKey,
      templates: [ProjectTemplate.java],
      isOffline: true,
      showHomeTabs: false,
    );
  });

  tearDown(() {
    StudioProfile.current = originalProfile;
  });

  tearDownAll(() {
    PathProviderPlatform.instance = originalPaths;
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  final searchField = _searchField();

  testWidgets('back under the host closes search first, then leaves the page', (
    tester,
  ) async {
    final editors = await _mountPhoneShell(tester, root);

    // The retained-editor host is on the tree but has no visible editor, so
    // Home's own back handling stays in charge of the platform Back chain.
    expect(editors.isVisible, isFalse);

    await tester.tap(_searchButton());
    await _settle(tester);
    expect(searchField, findsOneWidget);
    expect(find.byType(HomePage), findsOneWidget);

    // First back: the host does not intercept (no visible editor), so Home's
    // PopScope closes the open search and keeps the page.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(searchField, findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(editors.isVisible, isFalse);

    // Reopen and type, then back: the query is cleared with the search and the
    // unfiltered list returns, still without leaving the shell.
    await tester.tap(_searchButton());
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(searchField, findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second back on the closed search leaves the top-level shell', (
    tester,
  ) async {
    await _mountPhoneShell(tester, root);
    expect(find.byType(HomePage), findsOneWidget);

    await tester.tap(_searchButton());
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    // First back closes the open search and clears the query; the shell stays.
    expect(await tester.binding.handlePopRoute(), isTrue);
    await _settle(tester);
    expect(searchField, findsNothing);
    expect(_projectRowText('Alpha'), findsOneWidget);
    expect(find.byType(HomePage), findsOneWidget);

    // The search is closed now, so the next back is not intercepted by Home
    // and bubbles out of the root route to leave the top-level shell.
    expect(await tester.binding.handlePopRoute(), isFalse);
    await _settle(tester);
    expect(searchField, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opening search focuses the field', (tester) async {
    await _mountPhoneShell(tester, root);

    await tester.tap(_searchButton());
    await _settle(tester);

    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    // The collapsed-search contract keeps autofocus on the expanded field, so
    // opening search raises the keyboard with the field focused right away.
    expect(editable.autofocus, isTrue);
    expect(editable.focusNode.hasFocus, isTrue);
    expect(editable.controller.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search exposes a spoken name and back returns focus to it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await _mountPhoneShell(tester, root);

    // The collapsed search button announces itself to the screen reader.
    // Scope to the Home tab: the retained tutorial/tools pages also host a
    // collapsed search in this shell.
    final home = find.byType(HomeTab);
    final searchButton = find.descendant(
      of: home,
      matching: find.widgetWithIcon(IconButton, Icons.search),
    );
    expect(searchButton, findsOneWidget);
    expect(
      tester.getSemantics(searchButton),
      isSemantics(label: '搜索项目', isButton: true, hasTapAction: true),
    );

    // Opening focuses the expanded field, whose label is its spoken name.
    await tester.tap(searchButton);
    await _settle(tester);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);
    expect(find.text('搜索项目名称或路径'), findsOneWidget);
    // The expanded field's label is exposed to the screen reader, so landing
    // on the focused field announces what it searches. Focus itself is
    // asserted above on the EditableText; here only that the label reaches the
    // semantics tree at least once (the visual Text and the field's own
    // semantics node can both carry it).
    expect(find.bySemanticsLabel('搜索项目名称或路径'), findsWidgets);
    // The close control announces its own action, not the search field's.
    expect(
      tester.getSemantics(
        find.descendant(
          of: home,
          matching: find.widgetWithIcon(IconButton, Icons.arrow_back),
        ),
      ),
      isSemantics(label: '退出搜索', isButton: true, hasTapAction: true),
    );

    // System back closes the search; focus returns to the search button.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(searchField, findsNothing);
    final closedButton = find.descendant(
      of: home,
      matching: find.widgetWithIcon(IconButton, Icons.search),
    );
    expect(closedButton, findsOneWidget);
    expect(
      tester.widget<IconButton>(closedButton).focusNode!.hasFocus,
      isTrue,
      reason: 'After the field unmounts, focus must land back on the button.',
    );

    // Focus on the search button does not block the ordinary overflow menu.
    await tester.tap(
      find.descendant(
        of: home,
        matching: find.byKey(const ValueKey('home-actions-menu')),
      ),
    );
    await _settle(tester);
    expect(find.text('导入项目（.qsz）'), findsOneWidget);
    expect(find.text('移除失效项目'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('导入项目（.qsz）'), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
    handle.dispose();
  });

  testWidgets('closing search restores the chosen filter and the menu actions', (
    tester,
  ) async {
    await _mountPhoneShell(tester, root);

    // offline scopes order: 全部 / 收藏 / 按名称 / Agents.
    // The default selected tab is 全部 (index 0).
    expect(
      tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
      0,
    );

    // Leave the default 全部 tab: choose 按名称 so there is a non-default
    // filter to restore.
    final allTab = find.descendant(
      of: find.byType(HomeScopeBar),
      matching: find.text('按名称'),
    );
    await tester.ensureVisible(allTab);
    await tester.tap(allTab);
    await _settle(tester);
    // 按名称 is index 2, a non-default filter.
    expect(
      tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
      2,
    );

    await tester.tap(_searchButton());
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    // While searching the pager is replaced by the flat result list.
    expect(find.byType(HomeScopeBar), findsNothing);
    expect(find.text('Alpha'), findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    // The pager is back and the previously chosen 按名称 tab is still
    // selected: closing search did not reset the scope filter.
    expect(find.byType(HomeScopeBar), findsOneWidget);
    expect(
      tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
      2,
    );
    expect(find.text('Alpha'), findsOneWidget);

    // The ordinary AppBar actions return with the closed search: the overflow
    // menu opens and still lists its offline entries.
    await tester.tap(
      find.descendant(
        of: find.byType(HomeTab),
        matching: find.byKey(const ValueKey('home-actions-menu')),
      ),
    );
    await _settle(tester);
    expect(find.text('导入项目（.qsz）'), findsOneWidget);
    expect(find.text('移除失效项目'), findsOneWidget);
    // A menu owns Back ahead of search, so this back closes the menu and keeps
    // the page; it does not reach Home's PopScope.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.text('导入项目（.qsz）'), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'toolbar close clears the query and returns focus to the button',
    (tester) async {
      await _mountPhoneShell(tester, root);
      // Choose a non-default tab so the restored filter is observable.
      final allTab = find.descendant(
        of: find.byType(HomeScopeBar),
        matching: find.text('按名称'),
      );
      await tester.ensureVisible(allTab);
      await tester.tap(allTab);
      await _settle(tester);
      expect(
        tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
        2,
      );

      await tester.tap(_searchButton());
      await _settle(tester);
      await tester.enterText(searchField, 'zzz-no-match');
      await _settle(tester);
      expect(find.text('Alpha'), findsNothing);

      // Close through the AppBar leading arrow (still a valid close entry).
      await tester.tap(
        find.descendant(
          of: find.byType(HomeTab),
          matching: find.widgetWithIcon(IconButton, Icons.arrow_back),
        ),
      );
      await _settle(tester);

      await _verifyClosedSearch(tester, scopeIndex: 2);
    },
  );

  testWidgets('Escape clears the query and returns focus to the button', (
    tester,
  ) async {
    await _mountPhoneShell(tester, root);
    final allTab2 = find.descendant(
      of: find.byType(HomeScopeBar),
      matching: find.text('按名称'),
    );
    await tester.ensureVisible(allTab2);
    await tester.tap(allTab2);
    await _settle(tester);
    expect(
      tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
      2,
    );

    await tester.tap(_searchButton());
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);
    // The field still owns focus, so Escape reaches it ahead of any layer back.
    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: searchField,
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await _settle(tester);

    await _verifyClosedSearch(tester, scopeIndex: 2);
  });

  testWidgets('Escape from a switched scope keeps that scope and focus', (
    tester,
  ) async {
    await _closeFromWorkspaceScope(
      tester,
      close: () async {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(tester);
      },
    );
  });

  testWidgets('close button from a switched scope keeps that scope and focus', (
    tester,
  ) async {
    await _closeFromWorkspaceScope(
      tester,
      close: () async {
        await tester.tap(
          find.descendant(
            of: find.byType(HomeTab),
            matching: find.widgetWithIcon(IconButton, Icons.arrow_back),
          ),
        );
        await _settle(tester);
      },
    );
  });

  testWidgets('system back from a switched scope keeps that scope and focus', (
    tester,
  ) async {
    await _closeFromWorkspaceScope(
      tester,
      close: () async {
        await tester.binding.handlePopRoute();
        await _settle(tester);
      },
    );
  });

  // 新契约: 顶栏搜索键后右侧有关闭键 `home-search-close` (Icons.close),
  // 输入框内清空用 Icons.clear。左箭头仍走 _closeSearch。
  testWidgets(
    'trailing home-search-close entry closes search from a switched scope',
    (tester) async {
      await _closeFromWorkspaceScope(
        tester,
        close: () async {
          final closeButton = find.byKey(const ValueKey('home-search-close'));
          expect(closeButton, findsOneWidget);
          await tester.tap(closeButton);
          await _settle(tester);
        },
      );
    },
  );

  testWidgets('in-field clear empties the query but keeps search open', (
    tester,
  ) async {
    await _mountPhoneShell(tester, root);
    await tester.tap(_searchButton());
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    // Home passes clearIcon: Icons.clear, so the in-field clear button is the
    // clear glyph, distinct from the trailing close key.
    final inFieldClear = find.descendant(
      of: searchField,
      matching: find.byIcon(Icons.clear),
    );
    expect(inFieldClear, findsOneWidget);

    await tester.tap(inFieldClear);
    await _settle(tester);

    // Query cleared but the search field stays open; the unfiltered list is
    // back under the now-empty search.
    expect(searchField, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, isEmpty);
    expect(find.text('Alpha'), findsOneWidget);
    // The field keeps focus after the clear.
    expect(editable.focusNode.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search tap opens the retained editor and back returns to Home', (
    tester,
  ) async {
    final editors = await _mountPhoneShell(tester, root);
    expect(editors.isVisible, isFalse);
    expect(find.byType(HomePage), findsOneWidget);

    await tester.tap(_searchButton());
    await _settle(tester);
    expect(searchField, findsOneWidget);

    await tester.enterText(searchField, 'Alpha');
    await tester.pump();
    // One frame renders the filtered list; do not run the 400ms settle here:
    // the tap below triggers ProjectStore.touch, whose notifyListeners re-sorts
    // the list and briefly leaves two "Alpha" Texts in the tree mid-frame.
    expect(_projectRowText('Alpha'), findsOneWidget);

    // Tap the project card: the retained-editor host takes over with the real
    // `openEditorPage` path. No intermediate page is pushed. Scope the tap to
    // the HomeTab and to the row's Text widget, so the search field's own
    // EditableText (which now also holds the query "Alpha") cannot match.
    await tester.tap(_projectRowText('Alpha'));
    await _pumpUntil(
      tester,
      () => editors.isVisible && find.byType(EditorPage).evaluate().isNotEmpty,
      'editor visible after tapping Alpha',
    );
    expect(editors.isVisible, isTrue);
    expect(editors.activeProject?.name, 'Alpha');
    expect(find.byType(EditorPage), findsOneWidget);
    // HomePage is still in the tree (retained), but the editor covers it.
    expect(find.byType(HomePage, skipOffstage: false), findsOneWidget);

    // System back: the editor minimizes first, not the shell.
    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(editors.isVisible, isFalse);
    expect(find.byType(EditorPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    // The search state survived the editor round-trip: the field is still
    // there with the typed query, because HomeTab was kept alive.
    expect(searchField, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, 'Alpha');
    expect(tester.takeException(), isNull);
  });

  testWidgets('search tap opens the retained editor at 200% text scale', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final editors = await _mountPhoneShell(tester, root);
    expect(editors.isVisible, isFalse);

    await tester.tap(_searchButton());
    await _settle(tester);
    expect(searchField, findsOneWidget);

    await tester.enterText(searchField, 'Alpha');
    await tester.pump();
    // See the note above: assert the single row right after one frame so the
    // re-sort from ProjectStore.touch cannot leave a duplicate mid-settle.
    expect(_projectRowText('Alpha'), findsOneWidget);

    await tester.tap(_projectRowText('Alpha'));
    await _pumpUntil(
      tester,
      () => editors.isVisible && find.byType(EditorPage).evaluate().isNotEmpty,
      'editor visible at 200% after tapping Alpha',
    );
    expect(editors.activeProject?.name, 'Alpha');
    expect(find.byType(EditorPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(editors.isVisible, isFalse);
    expect(find.byType(HomePage), findsOneWidget);
    expect(searchField, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

/// The temporary root shared by the whole suite; assigned in `setUpAll`.
/// Top-level so the close-path helpers can reach it outside `main`.
late Directory root;

/// Opens search from the non-default 工作区 scope, types a query, runs [close]
/// and asserts the close left the query cleared, the 工作区 scope selected, its
/// segment restored, and focus back on the search button.
Future<void> _closeFromWorkspaceScope(
  WidgetTester tester, {
  required Future<void> Function() close,
}) async {
  await _mountPhoneShell(tester, root);

  final workspaceTab = find.descendant(
    of: find.byKey(const ValueKey('home-segment-switcher')),
    matching: find.text('工作区'),
  );
  await tester.tap(workspaceTab);
  final empty = find.text('把几个一起改的项目放成一个工作区');
  await _pumpUntil(
    tester,
    () => empty.evaluate().isNotEmpty,
    'workspace segment',
  );
  expect(find.byType(HomeScopeBar), findsNothing);
  expect(empty, findsOneWidget);

  await tester.tap(_searchButton());
  await _settle(tester);
  await tester.enterText(_searchField(), 'zzz-no-match');
  await _settle(tester);
  expect(find.byType(HomeScopeBar), findsNothing);
  expect(empty, findsNothing);
  expect(find.byKey(const ValueKey('workspace-search-empty')), findsOneWidget);

  await close();
  expect(_searchField(), findsNothing);
  await _pumpUntil(
    tester,
    () => empty.evaluate().isNotEmpty,
    'workspace segment restored',
  );
  expect(find.byType(HomeScopeBar), findsNothing);
  expect(empty, findsOneWidget);
  // Focus returned to the search button.
  final button = find.descendant(
    of: find.byType(HomeTab),
    matching: find.widgetWithIcon(IconButton, Icons.search),
  );
  expect(button, findsOneWidget);
  expect(
    tester.widget<IconButton>(button).focusNode!.hasFocus,
    isTrue,
    reason: 'After closing, focus must land back on the search button.',
  );
  // The outer navigation is unchanged: still on the Home page.
  expect(find.byType(HomePage), findsOneWidget);
  expect(tester.takeException(), isNull);
}

/// Shared assertions for every close path: the search is gone, its query is
/// cleared, the chosen scope filter is restored, focus is back on the search
/// button, and the outer navigation still shows the Home page.
Future<void> _verifyClosedSearch(
  WidgetTester tester, {
  required int scopeIndex,
}) async {
  // Search closed: the field is unmounted.
  expect(_searchField(), findsNothing);
  // The query went with the search: the unfiltered list is back.
  expect(find.text('Alpha'), findsOneWidget);
  // The chosen scope filter was not reset.
  expect(
    tester.widget<HomeScopeBar>(find.byType(HomeScopeBar)).controller.index,
    scopeIndex,
  );
  // Focus returned to the search button that opened the field.
  final button = find.descendant(
    of: find.byType(HomeTab),
    matching: find.widgetWithIcon(IconButton, Icons.search),
  );
  expect(button, findsOneWidget);
  expect(
    tester.widget<IconButton>(button).focusNode!.hasFocus,
    isTrue,
    reason: 'After closing, focus must land back on the search button.',
  );
  // The outer navigation is unchanged: still on the Home page, no editor was
  // started and the shell route did not pop.
  expect(find.byType(HomePage), findsOneWidget);
  expect(tester.takeException(), isNull);
}

/// The Home search field's key-based finder.
Finder _searchField() =>
    find.byKey(const ValueKey('home-project-search-field'));

/// The Home tab's collapsed search button. Scoped to the Home tab because the
/// retained tutorial/tools pages in this shell also host a collapsed search.
Finder _searchButton() => find.descendant(
  of: find.byType(HomeTab),
  matching: find.widgetWithIcon(IconButton, Icons.search),
);

/// A project row's name inside the Home tab. Matches only the row's [Text]
/// widget, never the search field's EditableText when the query equals the
/// project name, so the tap lands on the card and not the input.
Finder _projectRowText(String name) => find.descendant(
  of: find.byType(HomeTab),
  matching: find.byWidgetPredicate(
    (widget) => widget is Text && widget.data == name,
  ),
);

/// Mounts the real phone shell and returns its retained-editor controller.
Future<RetainedEditorController> _mountPhoneShell(
  WidgetTester tester,
  Directory root,
) async {
  tester.view.physicalSize = const Size(600, 900);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearLocaleTestValue();
  });
  final directory = root.createTempSync('nav_');
  final projectDirectory = Directory(p.join(directory.path, 'Alpha'))
    ..createSync();
  File(
    p.join(projectDirectory.path, 'Main.java'),
  ).writeAsStringSync('class Main {}');
  // The editor needs the project config to resolve its entry file, matching
  // the real project shape `retained_editor_test.dart` uses.
  final config = File(p.join(projectDirectory.path, '.qfli', 'project.json'));
  config.parent.createSync();
  config.writeAsStringSync(
    jsonEncode({'version': 1, 'entryFile': 'Main.java'}),
  );
  final project = Project.create(
    name: 'Alpha',
    path: projectDirectory.path,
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
  final auth = AuthStore();
  final settings = SettingsStore();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
    auth.dispose();
    settings.dispose();
  });
  await tester.runAsync(store.load);

  final navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    QfliApp(
      formFactor: AppFormFactor.phone,
      store: store,
      auth: auth,
      settings: settings,
      navigatorKey: navigatorKey,
    ),
  );
  await _settle(tester);
  expect(find.byType(HomePage), findsOneWidget);

  // The phone shell wraps its Navigator in a RetainedEditorHost; read its
  // controller back off the mounted widget rather than reaching into QfliApp.
  final host = tester.widget<RetainedEditorHost>(
    find.byType(RetainedEditorHost),
  );
  return host.controller;
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Pumps until [complete] holds, driving real file IO inside `runAsync` and
/// advancing the frame clock between checks. A fixed `_settle` cannot await
/// the workspace store's load, which resolves over real IO.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() complete,
  String operation,
) async {
  for (var attempt = 0; attempt < 100 && !complete(); attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(complete(), isTrue, reason: '$operation did not finish');
  await tester.pump(const Duration(milliseconds: 250));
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
