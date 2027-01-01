@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_controller.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/editor_problems_bar.dart';
import 'package:qfli_studio_core/editor/editor_quick_bar.dart';
import 'package:qfli_studio_core/editor/symbols_bar.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/widgets/retained_page.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late Project project;
  late ProjectStore store;
  late AuthStore auth;
  late SettingsStore settings;
  late String firstFilePath;
  late String secondFilePath;
  StudioProfile? previousProfile;

  setUp(() async {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'mobile-editor-keyboard-chrome-test',
      appTitle: 'QFLIStudioN',
      templates: [],
      productKey: StudioProductCatalog.qfliStudioKey,
      isOffline: true,
    );
    directory = await Directory.systemTemp.createTemp('qfli_mobile_kb_');
    Directory(p.join(directory.path, 'src')).createSync(recursive: true);
    firstFilePath = p.join(directory.path, 'src', 'first.dart');
    secondFilePath = p.join(directory.path, 'src', 'second.dart');
    File(firstFilePath).writeAsStringSync(
      List.generate(60, (i) => 'final firstLine$i = $i;').join('\n'),
    );
    File(secondFilePath).writeAsStringSync(
      List.generate(60, (i) => 'final secondLine$i = $i;').join('\n'),
    );
    project = Project.create(
      name: 'MobileChrome',
      path: directory.path,
      language: 'Dart',
    );
    store = ProjectStore();
    settings = SettingsStore();
    auth = AuthStore();
  });

  tearDown(() async {
    StudioProfile.current = previousProfile;
    store.dispose();
    settings.dispose();
    auth.dispose();
    try {
      directory.deleteSync(recursive: true);
    } on FileSystemException {
      // Queued history writes may still hold a handle.
    }
  });

  EditorController editorControllerOf(WidgetTester tester) {
    final problems = find.byType(EditorProblemsBar);
    if (problems.evaluate().isNotEmpty) {
      return tester.widget<EditorProblemsBar>(problems.first).analysis.editor;
    }
    return tester
        .widgetList<ListenableBuilder>(
          find.descendant(
            of: find.byType(EditorPage),
            matching: find.byType(ListenableBuilder),
          ),
        )
        .map((builder) => builder.listenable)
        .whereType<EditorController>()
        .first;
  }

  Future<void> mountPhoneEditor(
    WidgetTester tester, {
    Size size = const Size(412, 560),
    double keyboardInset = 0,
    bool embedded = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = FakeViewPadding.zero;
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboardInset);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpFrames(tester, 10);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: EditorPage(
          project: project,
          auth: auth,
          store: store,
          settings: settings,
          initialOpenPath: firstFilePath,
          embedded: embedded,
        ),
      ),
    );
    await _pumpUntil(
      tester,
      () => find.byType(CodeEditor).evaluate().isNotEmpty,
    );
    await _pumpFrames(tester);
  }

  testWidgets(
    'phone keeps TabBarView and tab states mounted across keyboard toggle below 220dp',
    (tester) async {
      await mountPhoneEditor(tester, size: const Size(412, 560));

      final controller = editorControllerOf(tester);
      await tester.runAsync(() => controller.openPath(secondFilePath));
      await _pumpFrames(tester);
      await _pumpUntil(
        tester,
        () => find.byType(TabBarView).evaluate().isNotEmpty,
      );

      // Reading mode (keyboard closed): quick bar, tabs, and status bar visible;
      // SymbolsBar hidden.
      expect(find.byType(EditorQuickBar), findsOneWidget);
      expect(find.byType(TabBar), findsOneWidget);
      expect(find.byKey(const ValueKey('editor-status-bar')), findsOneWidget);
      expect(find.byType(SymbolsBar), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);

      // Switch to first file, set a non-trivial cursor position, then switch
      // back to second file so first file becomes an inactive RetainedPage.
      controller.select(0);
      await _pumpFrames(tester);
      final firstOpen = controller.files[0];
      const firstSelection = CodeLineSelection.collapsed(index: 5, offset: 6);
      firstOpen.controller.selection = firstSelection;
      await tester.pump();
      final firstRetainedElement = tester.element(find.byType(RetainedPage));

      controller.select(1);
      await _pumpFrames(tester);
      final secondOpen = controller.files[1];
      const secondSelection = CodeLineSelection.collapsed(index: 3, offset: 4);
      secondOpen.controller.selection = secondSelection;
      secondOpen.focusNode.requestFocus();
      await _pumpFrames(tester);
      expect(secondOpen.focusNode.hasFocus, isTrue);

      final tabBarViewElementBefore = tester.element(find.byType(TabBarView));
      final activeCodeEditorElementBefore = tester.element(
        find.byType(CodeEditor),
      );

      // Raise soft keyboard so available height drops below 220dp (560 - 56 - 320 = 184dp)
      // while remaining >= 160dp.
      tester.view.viewInsets = const FakeViewPadding(bottom: 320);
      await _pumpFrames(tester);

      // TabBar hides below 220dp, but TabBarView and active CodeEditor stay mounted.
      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
      expect(
        tester.element(find.byType(TabBarView)),
        same(tabBarViewElementBefore),
      );
      expect(
        tester.element(find.byType(CodeEditor)),
        same(activeCodeEditorElementBefore),
      );
      expect(secondOpen.focusNode.hasFocus, isTrue);
      expect(secondOpen.controller.selection, secondSelection);

      // Phone editing chrome: quick bar and status bar collapse; SymbolsBar appears.
      expect(find.byType(EditorQuickBar), findsNothing);
      expect(find.byKey(const ValueKey('editor-status-bar')), findsNothing);
      expect(find.byType(SymbolsBar), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Dismiss soft keyboard: SymbolsBar hides; quick bar, tabs, and status bar return.
      tester.view.viewInsets = FakeViewPadding.zero;
      await _pumpFrames(tester);

      expect(find.byType(SymbolsBar), findsNothing);
      expect(find.byType(EditorQuickBar), findsOneWidget);
      expect(find.byType(TabBar), findsOneWidget);
      expect(find.byKey(const ValueKey('editor-status-bar')), findsOneWidget);
      expect(
        tester.element(find.byType(TabBarView)),
        same(tabBarViewElementBefore),
      );

      // Inactive RetainedPage tab state is still preserved when switching back.
      controller.select(0);
      await _pumpFrames(tester);
      expect(firstOpen.controller.selection, firstSelection);
      expect(firstRetainedElement.mounted, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'phone sheds SymbolsBar below 160dp while keeping TabBarView mounted without overflow',
    (tester) async {
      await mountPhoneEditor(tester, size: const Size(412, 560));

      final controller = editorControllerOf(tester);
      await tester.runAsync(() => controller.openPath(secondFilePath));
      await _pumpFrames(tester);
      await _pumpUntil(
        tester,
        () => find.byType(TabBarView).evaluate().isNotEmpty,
      );

      final tabBarViewElementBefore = tester.element(find.byType(TabBarView));

      // 560 - 56 - 380 = 124dp (< 160dp): SymbolsBar must also shed as fallback.
      tester.view.viewInsets = const FakeViewPadding(bottom: 380);
      await _pumpFrames(tester);

      expect(find.byType(TabBar), findsNothing);
      expect(find.byType(EditorQuickBar), findsNothing);
      expect(find.byKey(const ValueKey('editor-status-bar')), findsNothing);
      expect(find.byType(SymbolsBar), findsNothing);
      expect(find.byType(TabBarView), findsOneWidget);
      expect(
        tester.element(find.byType(TabBarView)),
        same(tabBarViewElementBefore),
      );
      expect(tester.getSize(find.byType(CodeEditor)).height, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('embedded editor ignores phone keyboard chrome collapse rules', (
    tester,
  ) async {
    await mountPhoneEditor(tester, size: const Size(412, 600), embedded: true);

    expect(find.byType(EditorQuickBar), findsNothing);
    expect(find.byType(SymbolsBar), findsNothing);
    expect(find.byKey(const ValueKey('editor-status-bar')), findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    await _pumpFrames(tester);

    // Embedded mode keeps status bar visible and does not show phone SymbolsBar.
    expect(find.byType(SymbolsBar), findsNothing);
    expect(find.byKey(const ValueKey('editor-status-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpFrames(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int frames = 300,
}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (condition()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
  }
  expect(condition(), isTrue, reason: 'Expected condition was not met');
}
