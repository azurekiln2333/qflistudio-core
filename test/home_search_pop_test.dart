import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

/// The system back gesture closes an open search before it leaves the page.
///
/// Contract: the first back while search is open (with or without a query)
/// closes search, clears the input and keeps the page; the page's ordinary
/// back behaviour is unchanged once search is closed, so a second back pops.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_home_search_pop_');
    originalPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await AppPaths.projectsRoot(create: true);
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

  final searchField = find.byKey(const ValueKey('home-project-search-field'));

  testWidgets('back on an open empty search closes it and keeps the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(searchField, findsNothing);
    expect(find.text('QFLIJVMX'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back on a typed search clears the query and keeps the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    // Search is gone, the unfiltered list is back and the page never popped.
    expect(searchField, findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);

    // Reopening starts empty: the cleared query was not retained.
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second back after closing search pops the page', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(HomeTab), findsOneWidget);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(find.byType(HomeTab), findsNothing);
    expect(find.byKey(const ValueKey('search-pop-under')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back with search closed pops the page immediately', (
    tester,
  ) async {
    await _mount(tester, root);
    expect(searchField, findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);

    expect(find.byType(HomeTab), findsNothing);
    expect(find.byKey(const ValueKey('search-pop-under')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Close-button path: the same _closeSearch the back gesture now calls, but
  // reached through the AppBar's leading arrow. The trailing close key
  // `home-search-close` (design.md §1 顶栏搜索键后右侧有关闭键) is a
  // separate entry covered below; the leading arrow stays a valid close.

  testWidgets(
    'leading arrow on an empty search closes it and restores the title',
    (tester) async {
      await _mount(tester, root);
      await tester.tap(find.byIcon(Icons.search));
      await _settle(tester);
      expect(searchField, findsOneWidget);

      // The empty field offers no in-field clear button, only the close entries.
      expect(find.byIcon(Icons.clear), findsNothing);
      await tester.tap(find.byIcon(Icons.arrow_back));
      await _settle(tester);

      expect(searchField, findsNothing);
      expect(find.text('QFLIJVMX'), findsOneWidget);
      expect(find.byType(HomeTab), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'leading arrow on a typed search clears the filter and keeps the page',
    (tester) async {
      await _mount(tester, root);
      await tester.tap(find.byIcon(Icons.search));
      await _settle(tester);
      await tester.enterText(searchField, 'zzz-no-match');
      await _settle(tester);
      expect(find.text('Alpha'), findsNothing);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await _settle(tester);

      expect(searchField, findsNothing);
      // The filter went with the search: the unfiltered list is back on screen.
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.byType(HomeTab), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  // 新契约: 顶栏搜索键后右侧有关闭键 `home-search-close` (Icons.close),
  // 输入框内清空用 Icons.clear。home_page 给 CollapsedSearchField 传
  // clearIcon: Icons.clear, 让「清空输入」与「关闭搜索」用不同图标。
  // 左箭头仍走 _closeSearch, 系统返回仍先关闭。
  testWidgets('trailing home-search-close entry closes the open search', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);
    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    // design.md §1: 顶栏搜索键后右侧有关闭键, key `home-search-close`.
    final closeButton = find.byKey(const ValueKey('home-search-close'));
    expect(closeButton, findsOneWidget);

    await tester.tap(closeButton);
    await _settle(tester);

    expect(searchField, findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('in-field clear button uses the configured clear icon', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'alpha');
    await _settle(tester);

    // Home 传 clearIcon: Icons.clear, so the in-field clear button is the
    // clear glyph (not the close glyph). The trailing close key is a
    // separate entry.
    final inFieldClear = find.descendant(
      of: searchField,
      matching: find.byIcon(Icons.clear),
    );
    expect(inFieldClear, findsOneWidget);

    // Tap clears the query but keeps the search open.
    await tester.tap(inFieldClear);
    await _settle(tester);

    expect(searchField, findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.controller.text, isEmpty);
    // The unfiltered list is back under the still-open, still-empty search.
    expect(find.text('Alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the project/workspace segment switcher is on the bar', (
    tester,
  ) async {
    await _mount(tester, root);
    // design.md §1: 首页是项目/工作区两个独立分段, key `home-segment-switcher`.
    expect(find.byKey(const ValueKey('home-segment-switcher')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reopening after a close starts empty and focused', (
    tester,
  ) async {
    await _mount(tester, root);
    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    await tester.enterText(searchField, 'alpha');
    await _settle(tester);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await _settle(tester);

    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);

    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    // The cleared query is not retained across a close…
    expect(editable.controller.text, isEmpty);
    // …and reopening keeps the collapsed-search contract: autofocus requests
    // the keyboard, so the field is focused right away.
    expect(editable.autofocus, isTrue);
    expect(editable.focusNode.hasFocus, isTrue);
    // The full list is back under the reopened, still-empty search.
    expect(find.text('Alpha'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // 200% text-scale regression: the AppBar's toolbar height must grow with
  // collapsedSearchToolbarHeight so the outlined field never clips, and the
  // open / type / clear / close flow must keep working end-to-end.
  // screens.md §1 「放不下时」: 行右边的按钮掉到第二行下面; the AppBar
  // itself stays one row, only the field grows taller.
  testWidgets('search opens, filters and closes at 200% text scale', (
    tester,
  ) async {
    await _mount(tester, root, textScale: 2);

    await tester.tap(find.byIcon(Icons.search));
    await _settle(tester);
    expect(searchField, findsOneWidget);
    // The toolbar grew with the text scale so the outlined field never clips.
    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(
      appBar.toolbarHeight,
      greaterThan(kToolbarHeight),
      reason: 'At 200% the AppBar must grow with collapsedSearchToolbarHeight.',
    );
    final editable = tester.widget<EditableText>(
      find.descendant(of: searchField, matching: find.byType(EditableText)),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(searchField, 'zzz-no-match');
    await _settle(tester);
    expect(find.text('Alpha'), findsNothing);

    await tester.binding.handlePopRoute();
    await _settle(tester);
    expect(searchField, findsNothing);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(HomeTab), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _mount(
  WidgetTester tester,
  Directory root, {
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(600, 900);
  tester.view.devicePixelRatio = 1;
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
  }
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    if (textScale != 1) {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    }
  });
  final directory = root.createTempSync('pop_');
  final projectDirectory = Directory(p.join(directory.path, 'Alpha'))
    ..createSync();
  File(
    p.join(projectDirectory.path, 'Main.java'),
  ).writeAsStringSync('class Main {}');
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
  final projects = ProjectStore(storageFile: registry);
  final auth = AuthStore();
  final settings = SettingsStore();
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    projects.dispose();
    auth.dispose();
    settings.dispose();
  });
  await tester.runAsync(projects.load);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              key: const ValueKey('search-pop-under'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => HomeTab(
                    store: projects,
                    auth: auth,
                    settings: settings,
                    tabOrderStore: HomeTabOrderStore(
                      backend: LocalMemoryBackend(),
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('search-pop-under')));
  await _settle(tester);
  expect(find.byType(HomeTab), findsOneWidget);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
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
