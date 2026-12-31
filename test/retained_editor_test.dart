import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/app.dart';
import 'package:qfli_studio_core/content/content_repository.dart';
import 'package:qfli_studio_core/editor/editor_controller.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/editor/editor_selection_toolbar.dart';
import 'package:qfli_studio_core/editor/retained_editor_host.dart';
import 'package:qfli_studio_core/editor/terminal_pane.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/pages/home_page.dart';
import 'package:qfli_studio_core/pages/profile_page.dart';
import 'package:qfli_studio_core/pages/content_tools_pages.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/project_templates.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/services/task_activity_service.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/shell/desktop_home_view.dart';
import 'package:qfli_studio_core/shell/large_screen_workbench.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/editor/file_explorer.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:re_editor/re_editor.dart';

const _sample =
    'public class Sample { '
    'public static void main(String[] args) {} }';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late PathProviderPlatform previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('qfli_retained_editor_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(root.path);
    await AppPaths.storageDirectory();
    await TaskActivityService.instance.initialize();
  });

  setUp(() => previousProfile = StudioProfile.current);
  tearDown(() => StudioProfile.current = previousProfile);
  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    await root.delete(recursive: true);
  });

  for (final family in [AppFormFactor.desktop, AppFormFactor.tablet]) {
    testWidgets('$family uses one workbench and preserves live project state', (
      tester,
    ) async {
      // R5/V9: the prompt assertions below use Simplified Chinese. QfliApp
      // otherwise resolves the host locale (English on the Linux CI runner).
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      final fixture = _Fixture(root);
      await fixture.mount(tester, formFactor: family);
      expect(find.byType(LargeScreenWorkbench), findsOneWidget);
      expect(find.byType(HomePage), findsNothing);
      // Desktop home renders the project table directly in the main area.
      expect(find.byType(WorkbenchWelcome), findsNothing);
      expect(find.byType(DesktopHomeView), findsOneWidget);
      expect(find.byType(FileExplorer, skipOffstage: false), findsNothing);
      final shell = tester.widget<LargeScreenWorkbench>(
        find.byType(LargeScreenWorkbench),
      );
      // R21/V1: injected tablet family must exercise touch density in CI.
      final scope = tester.widget<LargeScreenScope>(
        find.byType(LargeScreenScope),
      );
      expect(scope.formFactor, family);
      expect(
        Theme.of(tester.element(find.byType(HomeTab))).visualDensity,
        family == AppFormFactor.desktop
            ? VisualDensity.compact
            : VisualDensity.standard,
      );
      // The desktop shell's left column is the new 208-wide WorkbenchSidebar,
      // which replaces the retired 80dp WorkbenchActivityRail (dispatch #5).
      final rail = find.byType(WorkbenchSidebar);
      final rootNavigator = Navigator.of(tester.element(rail));
      await fixture.open(tester, 'Alpha');
      expect(rootNavigator.canPop(), isFalse);
      expect(rail, findsOneWidget);
      final alphaState = tester.state(find.byType(EditorPage));
      final alpha = _editor(tester);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('workbench-editor-title-bar')))
            .height,
        family == AppFormFactor.desktop ? 40 : 48,
      );
      final open = alpha.current!;
      open.controller.text = '// kept edit\nclass Main {}';
      const selection = CodeLineSelection(
        baseIndex: 0,
        baseOffset: 3,
        extentIndex: 0,
        extentOffset: 7,
      );
      open.controller.selection = selection;
      await tester.pump();
      expect(open.dirty, isTrue);

      // R8/R9: use the large-screen terminal command instead of QuickBar.
      await _workbenchTerminal(tester);
      final terminalFinder = find.byType(TerminalPane);
      final terminal = tester.state<TerminalPaneState>(terminalFinder);
      final inputFinder = find.descendant(
        of: terminalFinder,
        matching: find.byType(TextField),
      );
      await tester.enterText(inputFinder, 'unfinished local command');
      final input = tester.widget<TextField>(inputFinder);
      // Mobile re_editor collapses a selection when the terminal takes focus.
      // Seed the navigation snapshot after that existing focus transition.
      open.controller.selection = selection;
      await tester.pump();
      expect(open.controller.selection, selection);

      Future<void> select(WorkbenchActivity activity) async {
        final item = find.byKey(WorkbenchSidebar.itemKey(activity));
        // In the compact (<720) drawer band the sidebar lives inside a closed
        // Drawer; open it from the center's Scaffold before tapping (dispatch
        // #5: below 720 the rail becomes a drawer, not an always-on column).
        if (item.evaluate().isEmpty) {
          final center = tester.element(
            find.byKey(const ValueKey('workbench-center')),
          );
          Scaffold.of(center).openDrawer();
          await _pumpFrames(tester);
        }
        await tester.tap(item);
        await _pumpFrames(tester);
        // Close the drawer again so the next assertion reads the center.
        if (find.byType(Drawer).evaluate().isNotEmpty) {
          await tester.tapAt(const Offset(600, 400));
          await _pumpFrames(tester);
        }
      }

      // R10–R14/V2: the formal desktop shell keeps one retained editor per
      // project. Switching activities parks the editor offstage; it is not
      // disposed. (The retired sidebar Files page is gone; the retained
      // editor state below is the surviving surface.)
      expect(find.byType(EditorPage), findsOneWidget);
      await select(WorkbenchActivity.agents);
      expect(find.byType(EditorPage), findsNothing);
      expect(alphaState.mounted, isTrue);
      await select(WorkbenchActivity.explorer);
      await fixture.open(tester, 'Beta');
      expect(rootNavigator.canPop(), isFalse);
      expect(shell.editors.sessionInfos, hasLength(2));
      expect(_editor(tester), isNot(same(alpha)));
      await fixture.open(tester, 'Alpha');
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      expect(_editor(tester), same(alpha));

      await tester.tap(
        find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.profile)),
      );
      await _pumpFrames(tester);
      expect(find.byType(ProfileTab), findsOneWidget);
      expect(find.byType(EditorPage), findsNothing);
      expect(alphaState.mounted, isTrue);
      await _back(tester);
      expect(_editor(tester), same(alpha));
      expect(open.controller.selection, selection);
      expect(open.controller.text, '// kept edit\nclass Main {}');
      expect(open.dirty, isTrue);
      expect(tester.state<TerminalPaneState>(terminalFinder), same(terminal));
      expect(
        tester.widget<TextField>(inputFinder).controller,
        same(input.controller),
      );
      expect(input.controller!.text, 'unfinished local command');

      // R13: returning from Profile restores the exact retained editor.
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      tester.view.physicalSize = const Size(500, 800);
      await _pumpFrames(tester);
      expect(find.byType(LargeScreenWorkbench), findsOneWidget);
      expect(find.byType(HomePage), findsNothing);
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      // Below 720 the sidebar becomes a drawer, so the narrow center stays
      // directly reachable; the retained editor keeps its live state.
      expect(_editor(tester), same(alpha));
      // Return above 1280: in the 1100–1280 tier the tablet shell floats the
      // side-stack overlay button over the editor's top-right corner, where
      // it swallows the 更多 menu tap (shell defect, reported to the owner).
      tester.view.physicalSize = const Size(1440, 850);
      await _pumpFrames(tester);
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      expect(shell.editors.sessionInfos, hasLength(2));
      expect(open.controller.selection, selection);
      expect(tester.state<TerminalPaneState>(terminalFinder), same(terminal));
      expect(input.controller!.text, 'unfinished local command');
      final avatar = tester.getRect(
        find.byKey(WorkbenchSidebar.itemKey(WorkbenchActivity.profile)),
      );
      expect(avatar.left, lessThan(WorkbenchActivityRail.expandedWidth));
      expect(avatar.bottom, greaterThan(800));
      await _workbenchClose(tester);
      expect(find.text('有未保存的更改'), findsOneWidget);
      await tester.tap(find.text('丢弃'));
      await _pumpIoUntil(tester, () => !alphaState.mounted);
      await _pumpFrames(tester);
      expect(find.byType(FileExplorer), findsNothing);
      // R5/V9: closing the editor must not duplicate visible project actions.
      expect(find.byType(WorkbenchWelcome), findsNothing);
      expect(find.byType(DesktopHomeView), findsOneWidget);
      expect(shell.editors.sessionInfos, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  for (final layout in [
    (
      size: const Size(390, 844),
      padding: const FakeViewPadding(top: 44, bottom: 34),
      textScale: 1.0,
      multiple: false,
    ),
    (
      size: const Size(320, 844),
      padding: const FakeViewPadding(top: 24, bottom: 24),
      textScale: 2.0,
      multiple: true,
    ),
  ]) {
    testWidgets(
      'phone restore avoids the home action at ${layout.size.width.toInt()}dp '
      'with ${layout.textScale}x text and ${layout.multiple ? "multiple sessions" : "safe areas"}',
      (tester) async {
        // The menu and dialog assertions below use Simplified Chinese; QfliApp
        // otherwise resolves the host locale (English on the Linux CI runner).
        tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
        addTearDown(tester.platformDispatcher.clearLocaleTestValue);
        const longName = '这是一个用于验证窄屏恢复控件的很长很长的工程名称';
        final fixture = _Fixture(root, projectNames: const ['Alpha', longName]);
        await fixture.mount(
          tester,
          size: layout.size,
          padding: layout.padding,
          textScale: layout.textScale,
        );
        await fixture.open(tester, 'Alpha');
        final alphaState = tester.state(find.byType(EditorPage));
        if (layout.multiple) {
          await _minimize(tester);
          await tester.ensureVisible(find.text(longName));
          await fixture.open(tester, longName);
        }
        final state = tester.state(find.byType(EditorPage));
        final controller = _editor(tester);
        final buffer = controller.current!;
        const dirtyText = '// unsaved text survives creating another project';
        buffer.controller.text = dirtyText;
        await tester.pump();
        expect(buffer.dirty, isTrue);
        await _minimize(tester);

        // Measure the whole restore surface, including the session selector,
        // rather than its label: the host and Home FAB are sibling layers.
        final restoreButton = find
            .ancestor(
              of: find.textContaining('返回编辑器 ·'),
              matching: find.byWidgetPredicate(
                (widget) => widget is TextButton,
              ),
            )
            .first;
        final restoreSurface = find
            .ancestor(of: restoreButton, matching: find.byType(Material))
            .first;
        final launchButton = find.byType(FloatingActionButton);
        expect(launchButton, findsOneWidget);
        final restoreRect = tester.getRect(restoreSurface);
        final launchRect = tester.getRect(launchButton);
        expect(
          restoreRect.overlaps(launchRect),
          isFalse,
          reason: 'Restore $restoreRect must leave $launchRect tappable.',
        );
        final safeRect = Rect.fromLTRB(
          layout.padding.left,
          layout.padding.top,
          layout.size.width - layout.padding.right,
          layout.size.height - layout.padding.bottom,
        );
        expect(restoreRect.left, greaterThanOrEqualTo(safeRect.left));
        expect(restoreRect.top, greaterThanOrEqualTo(safeRect.top));
        expect(restoreRect.right, lessThanOrEqualTo(safeRect.right));
        expect(restoreRect.bottom, lessThanOrEqualTo(safeRect.bottom));
        if (layout.multiple) {
          expect(find.byTooltip('切换编辑器'), findsOneWidget);
        }

        // Both root modals must preserve the same editor and its dirty buffer.
        await tester.tap(launchButton);
        await _pumpFrames(tester);
        final launchSheet = find.byKey(const ValueKey('home-say-sheet'));
        expect(launchSheet, findsOneWidget);
        expect(find.textContaining('返回编辑器 ·'), findsNothing);
        expect(find.byTooltip('切换编辑器'), findsNothing);
        await _back(tester);
        expect(launchSheet, findsNothing);
        expect(find.textContaining('返回编辑器 ·'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home-actions-menu')));
        await _pumpFrames(tester);
        await tester.tap(find.text('新建项目').hitTestable());
        await _pumpFrames(tester);
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        expect(
          find.descendant(of: dialog, matching: find.text('新建项目')),
          findsOneWidget,
        );
        expect(find.textContaining('返回编辑器 ·'), findsNothing);
        expect(find.byTooltip('切换编辑器'), findsNothing);
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('取消')),
        );
        await _pumpFrames(tester);
        expect(find.byType(AlertDialog), findsNothing);
        expect(fixture.store.projects, hasLength(2));
        expect(find.textContaining('返回编辑器 ·'), findsOneWidget);
        if (layout.multiple) {
          await tester.tap(find.byTooltip('切换编辑器'));
          await _pumpFrames(tester);
          expect(find.textContaining('返回编辑器 ·'), findsNothing);
          expect(find.byTooltip('切换编辑器'), findsNothing);
          expect(
            find.widgetWithText(PopupMenuItem<String>, 'Alpha'),
            findsOneWidget,
          );
          expect(
            find.widgetWithText(PopupMenuItem<String>, longName),
            findsOneWidget,
          );
          await _back(tester);
          expect(find.byType(PopupMenuItem<String>), findsNothing);
          expect(find.textContaining('返回编辑器 ·'), findsOneWidget);
          expect(find.byTooltip('切换编辑器'), findsOneWidget);
        }
        await _restore(tester);
        expect(tester.state(find.byType(EditorPage)), same(state));
        expect(_editor(tester), same(controller));
        expect(controller.current, same(buffer));
        expect(buffer.controller.text, dirtyText);
        expect(buffer.dirty, isTrue);
        expect(alphaState.mounted, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('live editor survives Home, tools, content and restore', (
    tester,
  ) async {
    final fixture = _Fixture(root);
    await fixture.mount(tester);
    await fixture.open(tester, 'Alpha');
    final state = tester.state(find.byType(EditorPage));
    final controller = _editor(tester);
    final host = RetainedEditorScope.maybeOf(
      tester.element(find.byType(EditorPage)),
    )!;
    final files = List.of(controller.files);

    await tester.tap(find.byTooltip('运行（长按运行当前文件）'));
    await _pumpIoUntil(tester, () => fixture.runner.runs.length == 1);
    final terminal = tester.state<TerminalPaneState>(find.byType(TerminalPane));
    final run = fixture.runner.runs.single;
    run.stdout.add('before minimize');
    await tester.pump();
    expect(terminal.busy, isTrue);

    final open = controller.current!;
    final code = tester.widget<CodeEditor>(find.byType(CodeEditor));
    open.controller.text = List.generate(
      240,
      (i) => '// unsaved line $i',
    ).join('\n');
    const selection = CodeLineSelection(
      baseIndex: 30,
      baseOffset: 3,
      extentIndex: 31,
      extentOffset: 8,
    );
    open.controller.selection = selection;
    open.focusNode.requestFocus();
    await tester.pump();
    open.scrollController.verticalScroller.jumpTo(450);
    await tester.pump();
    final scroll = open.scrollController.verticalScroller.offset;
    final text = open.controller.text;
    expect(scroll, greaterThan(0));
    expect(open.dirty, isTrue);

    // Back at the editor root hides it even while the selection toolbar owns
    // the AppBar. No route or controller is disposed.
    await _back(tester);
    expect(host.isVisible, isFalse);
    expect(state.mounted, isTrue);
    expect(find.byType(EditorPage), findsNothing);
    expect(find.byType(EditorPage, skipOffstage: false), findsOneWidget);
    expect(open.focusNode.hasFocus, isFalse);
    open.focusNode.requestFocus();
    await tester.pump();
    expect(open.focusNode.hasFocus, isFalse);
    expect(run.cancelCount, 0);
    run.stdout.add('output while hidden');
    await tester.pump();

    await _tab(tester, WorkbenchActivity.tools);
    final jsonCard = find.text('JSON 格式化');
    // The browser builds cards lazily and defaults to one column, so the JSON
    // card stays outside the build cache extent until the list is scrolled.
    await tester.scrollUntilVisible(
      jsonCard,
      220,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey<String>('tools-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    // 工具卡片按 netrix 的密度长高（176 dp），滚动后要等一帧再点。
    await tester.pump();
    await tester.tap(jsonCard);
    await _pumpFrames(tester);
    expect(find.byType(JsonToolPage), findsOneWidget);
    await tester.enterText(find.byType(TextField), '{"kept":true}');
    final l10n = StudioLocalizations.of(
      tester.element(find.byType(JsonToolPage)),
    );
    await tester.tap(find.text(l10n.jsonFormat));
    await tester.pump();
    final formatted = tester
        .widget<TextField>(find.byType(TextField))
        .controller!
        .text;
    expect(formatted, contains('\n'));

    // Restore is available above pushed tool routes as well as on Home.
    await _restore(tester);
    expect(tester.state(find.byType(EditorPage)), same(state));
    expect(_editor(tester), same(controller));
    expect(
      tester.widget<CodeEditor>(find.byType(CodeEditor)).controller,
      same(code.controller),
    );
    expect(
      tester.state<TerminalPaneState>(find.byType(TerminalPane)),
      same(terminal),
    );
    expect(controller.files, orderedEquals(files));
    expect(open.controller.text, text);
    expect(open.controller.selection, selection);
    expect(open.scrollController.verticalScroller.offset, scroll);
    expect(open.dirty, isTrue);
    expect(find.text('before minimize'), findsOneWidget);
    expect(find.text('output while hidden'), findsOneWidget);
    expect(terminal.busy, isTrue);
    expect(fixture.runner.runs.single, same(run));

    await _back(tester);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      formatted,
    );
    await _back(tester);
    await _tab(tester, WorkbenchActivity.tutorial);
    await _pumpIoUntil(
      tester,
      () => find.text('Retained lesson').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Retained lesson'));
    await _pumpFrames(tester);
    expect(find.text('Read while the editor is hidden.'), findsOneWidget);
    await _back(tester);
    await _examplesSection(tester);
    await _pumpIoUntil(
      tester,
      () => find.text('Retained example').evaluate().isNotEmpty,
    );
    await tester.tap(find.text('Retained example'));
    await _pumpFrames(tester);
    await tester.enterText(
      find.byType(TextField),
      _sample.replaceFirst('Sample', 'Edited'),
    );
    await _restore(tester);
    expect(_editor(tester), same(controller));
    expect(open.controller.text, text);
    expect(open.controller.selection, selection);
    expect(open.scrollController.verticalScroller.offset, scroll);
    expect(open.dirty, isTrue);
    expect(run.cancelCount, 0);
    await run.finish();
    await _pumpIoUntil(tester, () => !terminal.busy);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'same-project imports finish and open new files without replacing dirty tabs',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester);
      await fixture.open(tester, 'Alpha');
      final state = tester.state(find.byType(EditorPage));
      final controller = _editor(tester);
      final original = controller.current!;
      original.controller.text = '// keep original dirty text';
      await tester.pump();
      await _minimize(tester);
      await _examplesSection(tester);
      await _pumpIoUntil(
        tester,
        () => find.text('Retained example').evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Retained example'));
      await _pumpFrames(tester);
      final l10n = StudioLocalizations.of(
        tester.element(find.byType(TextField)),
      );

      Future<void> importCode(String name, {bool replace = false}) async {
        final action = find.byTooltip(l10n.importCodeProject);
        final button = find.ancestor(
          of: action,
          matching: find.byType(IconButton),
        );
        expect(tester.widget<IconButton>(button.first).onPressed, isNotNull);
        await tester.tap(action);
        await _pumpFrames(tester);
        await tester.tap(find.byKey(const ValueKey('import-target-project')));
        await _pumpFrames(tester);
        await tester.tap(find.text('Alpha').last);
        await _pumpFrames(tester);
        await tester.enterText(
          find.byKey(const ValueKey('import-file-name')),
          name,
        );
        await tester.tap(find.byKey(const ValueKey('import-code-confirm')));
        if (replace) {
          await _pumpIoUntil(
            tester,
            () => find.text(l10n.replaceResource).evaluate().isNotEmpty,
          );
          await tester.tap(find.text(l10n.replaceResource));
        }
        await _pumpIoUntil(
          tester,
          () => find.byType(EditorPage).evaluate().isNotEmpty,
        );
        await _pumpIoUntil(
          tester,
          () => controller.current?.name == '$name.java',
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.state(find.byType(EditorPage)), same(state));
        expect(_editor(tester), same(controller));
        expect(original.controller.text, '// keep original dirty text');
        expect(original.dirty, isTrue);
      }

      await importCode('FirstImported');
      final first = controller.current!;
      first.controller.text = '// keep imported dirty text';
      await tester.pump();
      await _minimize(tester);
      await importCode('SecondImported');
      expect(controller.files, hasLength(4));
      await _minimize(tester);
      await importCode('FirstImported', replace: true);
      expect(controller.current, same(first));
      expect(first.controller.text, '// keep imported dirty text');
      expect(first.dirty, isTrue);
      expect(controller.files, hasLength(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'multiple projects switch via selector; explicit close confirms and disposes only one',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester);
      await fixture.open(tester, 'Alpha');
      final alphaState = tester.state(find.byType(EditorPage));
      final alpha = _editor(tester);
      final alphaMessenger = ScaffoldMessenger.of(
        tester.element(find.byType(EditorPage)),
      );
      final homeMessenger = ScaffoldMessenger.of(
        tester.element(find.byType(NavigationRail, skipOffstage: false)),
      );
      expect(alphaMessenger, isNot(same(homeMessenger)));
      await tester.tap(find.byTooltip('运行（长按运行当前文件）'));
      await _pumpIoUntil(tester, () => fixture.runner.runs.length == 1);
      final run = fixture.runner.runs.single;
      alpha.current!.controller.text = '// alpha unsaved';
      await tester.pump();
      await _minimize(tester);
      await fixture.open(tester, 'Beta');
      final betaState = tester.state(find.byType(EditorPage));
      final beta = _editor(tester);
      final betaMessenger = ScaffoldMessenger.of(
        tester.element(find.byType(EditorPage)),
      );
      expect(betaMessenger, isNot(same(alphaMessenger)));
      expect(betaMessenger, isNot(same(homeMessenger)));
      alphaMessenger.showSnackBar(
        const SnackBar(content: Text('Alpha-only message')),
      );
      betaMessenger.showSnackBar(
        const SnackBar(content: Text('Beta-only message')),
      );
      await tester.pump();
      expect(find.text('Alpha-only message'), findsNothing);
      expect(find.text('Beta-only message'), findsOneWidget);
      beta.current!.controller.text = '// beta unsaved';
      await tester.pump();
      expect(beta, isNot(same(alpha)));
      expect(find.byType(EditorPage, skipOffstage: false), findsNWidgets(2));
      await _minimize(tester);

      // The restore selector lives above the root Navigator. Its popup must use
      // that Navigator's overlay context and resume the chosen live session.
      await tester.tap(find.byTooltip('切换编辑器'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final alphaItem = find.widgetWithText(PopupMenuItem<String>, 'Alpha');
      expect(alphaItem, findsOneWidget);
      await tester.tap(alphaItem);
      await tester.pump();
      await _pumpFrames(tester);
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      expect(_editor(tester), same(alpha));
      expect(alpha.current!.controller.text, '// alpha unsaved');
      expect(betaState.mounted, isTrue);
      expect(beta.current!.controller.text, '// beta unsaved');
      expect(tester.takeException(), isNull);
      await _minimize(tester);

      // Opening the same Home card reuses the same live instance.
      await fixture.open(tester, 'Alpha');
      expect(tester.state(find.byType(EditorPage)), same(alphaState));
      expect(_editor(tester), same(alpha));
      expect(alpha.current!.controller.text, '// alpha unsaved');
      expect(run.cancelCount, 0);

      await _menu(tester, 'close_editor');
      expect(find.text('有未保存的更改'), findsOneWidget);
      expect(find.text('1 个文件未保存，丢弃并继续吗？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await _pumpFrames(tester);
      expect(alphaState.mounted, isTrue);
      expect(run.cancelCount, 0);
      await _menu(tester, 'close_editor');
      await tester.tap(find.text('丢弃'));
      await tester.pump();
      await _pumpIoUntil(tester, () => run.cancelCount == 1);
      expect(alphaState.mounted, isFalse);
      expect(betaState.mounted, isTrue);
      expect(find.byType(EditorPage, skipOffstage: false), findsOneWidget);
      await _restore(tester);
      expect(tester.state(find.byType(EditorPage)), same(betaState));
      expect(_editor(tester), same(beta));
      expect(beta.current!.controller.text, '// beta unsaved');
      // App teardown owns the remaining retained editor and its resources.
      await tester.pumpWidget(const SizedBox.shrink());
      expect(betaState.mounted, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancelling Explorer new file keeps the live editor and dirty buffer',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester);
      await fixture.open(tester, 'Alpha');
      final state = tester.state(find.byType(EditorPage));
      final controller = _editor(tester);
      final host = RetainedEditorScope.maybeOf(
        tester.element(find.byType(EditorPage)),
      )!;
      final buffer = controller.current!;
      const dirtyText = '// keep this unsaved buffer after cancelling';
      buffer.controller.text = dirtyText;
      await tester.pump();
      expect(buffer.dirty, isTrue);

      await tester.tap(find.byTooltip('打开文件树'));
      await _pumpFrames(tester);
      final projectDirectory = Directory(
        p.join(fixture.directory.path, 'Alpha'),
      );
      final filesBefore = projectDirectory
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => p.relative(file.path, from: projectDirectory.path))
          .toSet();

      for (var attempt = 0; attempt < 2; attempt++) {
        await tester.tap(find.byTooltip('新建文件'));
        await _pumpFrames(tester);
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(TextField)),
          'CancelledDraft$attempt',
        );
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('取消')),
        );
        // Pop completes before the route's reverse animation. Keep pumping
        // the outgoing TextField so an early controller disposal is observed.
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);

        expect(find.byType(AlertDialog), findsNothing);
        expect(tester.state(find.byType(EditorPage)), same(state));
        expect(_editor(tester), same(controller));
        expect(host.isVisible, isTrue);
        expect(controller.current, same(buffer));
        expect(buffer.controller.text, dirtyText);
        expect(buffer.dirty, isTrue);
        expect(
          projectDirectory
              .listSync(recursive: true)
              .whereType<File>()
              .map(
                (file) => p.relative(file.path, from: projectDirectory.path),
              ),
          unorderedEquals(filesBefore),
        );
      }
    },
  );

  testWidgets(
    'editor dialogs and child routes consume Back before the editor hides',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester);
      await fixture.open(tester, 'Alpha');
      final state = tester.state(find.byType(EditorPage));
      await _menu(tester, 'goto');
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(EditorPage), findsOneWidget);
      await _back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(EditorPage), findsOneWidget);
      await _menu(tester, 'settings');
      expect(find.byType(SettingsPage), findsOneWidget);
      await _back(tester);
      expect(find.byType(SettingsPage), findsNothing);
      expect(tester.state(find.byType(EditorPage)), same(state));
      await _back(tester);
      expect(find.byType(EditorPage), findsNothing);
      expect(state.mounted, isTrue);
      await _restore(tester);
      expect(tester.state(find.byType(EditorPage)), same(state));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'terminal sessions retain drafts, controllers and output and cannot focus while hidden',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester);
      await fixture.open(tester, 'Alpha');
      await _menu(tester, 'terminal');
      final terminal = tester.state<TerminalPaneState>(
        find.byType(TerminalPane),
      );
      await tester.enterText(find.byType(TextField), 'echo first-output');
      await tester.testTextInput.receiveAction(TextInputAction.unspecified);
      await _pumpIoUntil(
        tester,
        () => find.text('first-output').evaluate().isNotEmpty,
      );
      final firstInput = tester.widget<TextField>(find.byType(TextField));
      await _menu(tester, 'new', tooltip: '终端操作');
      expect(terminal.sessionCount, 2);
      await tester.enterText(find.byType(TextField), 'second session draft');
      final secondInput = tester.widget<TextField>(find.byType(TextField));
      expect(secondInput.controller, isNot(same(firstInput.controller)));
      expect(secondInput.focusNode!.hasFocus, isTrue);
      await _minimize(tester);
      expect(secondInput.focusNode!.hasFocus, isFalse);
      terminal.requestInputFocus();
      await tester.pump();
      expect(secondInput.focusNode!.hasFocus, isFalse);
      await _restore(tester);
      expect(
        tester.state<TerminalPaneState>(find.byType(TerminalPane)),
        same(terminal),
      );
      expect(terminal.sessionCount, 2);
      final restored = tester.widget<TextField>(find.byType(TextField));
      expect(restored.controller, same(secondInput.controller));
      expect(restored.focusNode, same(secondInput.focusNode));
      expect(restored.controller!.text, 'second session draft');
      final firstTab = find.descendant(
        of: find.byType(TerminalPane),
        matching: find.text('1'),
      );
      await tester.tap(firstTab);
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller,
        same(firstInput.controller),
      );
      expect(find.text('first-output'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opening without a host retains standalone EditorPage navigation',
    (tester) async {
      final fixture = _Fixture(root);
      await fixture.mount(tester, standalone: true);
      await tester.tap(find.text('Open standalone'));
      await _pumpIoUntil(
        tester,
        () => find.byType(CodeEditor).evaluate().isNotEmpty,
      );
      final state = tester.state(find.byType(EditorPage));
      expect(find.byTooltip('暂时收起编辑器'), findsNothing);
      await _back(tester);
      expect(state.mounted, isFalse);
      expect(find.text('Open standalone'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

EditorController _editor(WidgetTester tester) {
  if (find.byType(LargeScreenWorkbench).evaluate().isNotEmpty) {
    // R21/V5, design §11.2: the workbench title observes the real controller,
    // while SelectionToolbarScope belongs to the unchanged phone AppBar.
    final headerOwner = find.ancestor(
      of: find.byKey(const ValueKey('workbench-editor-title-bar')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is ListenableBuilder &&
            widget.listenable is EditorController,
      ),
    );
    return tester.widget<ListenableBuilder>(headerOwner).listenable
        as EditorController;
  }
  return tester
          .widget<SelectionToolbarScope>(find.byType(SelectionToolbarScope))
          .editor
      as EditorController;
}

Future<void> _workbenchTerminal(WidgetTester tester) async {
  final editor = find.byType(EditorPage);
  final panel = find.descendant(
    of: editor,
    matching: find.byKey(const ValueKey('workbench-panel-terminal')),
  );
  // R8/R9, design §11.2: the integrated editor has one status command.
  await tester.tap(panel);
  await _pumpFrames(tester);
}

Future<void> _workbenchClose(WidgetTester tester) async {
  // R8/R9/V6, design §11.2: use the integrated MenuAnchor command.
  await tester.tap(find.byKey(const ValueKey('workbench-editor-more')));
  await _pumpFrames(tester);
  await tester.tap(find.byKey(const ValueKey('workbench-menu-close_editor')));
  await _pumpFrames(tester);
}

/// 点一个页签切到某页（工具/教程）。
///
/// 图标都是 Material Symbols 自绘 [SymbolIcon]，不能按内置 [Icons] 找：
/// 桌面工作台用 [WorkbenchSidebar.itemKey] 定位；手机布局按导航里的符号找，
/// 窗口窄时是 [NavigationBar]，宽时是 [NavigationRail]。
Future<void> _tab(WidgetTester tester, WorkbenchActivity activity) async {
  if (find.byType(LargeScreenWorkbench).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(WorkbenchSidebar.itemKey(activity)).first);
    await _pumpFrames(tester);
    return;
  }
  final symbol = switch (activity) {
    WorkbenchActivity.tools => MaterialSymbols.construction,
    WorkbenchActivity.tutorial => MaterialSymbols.menuBook,
    _ => throw ArgumentError('phone 布局不支持的页签: $activity'),
  };
  await tester.tap(
    find.descendant(
      of: find.byWidgetPredicate(
        (widget) => widget is NavigationBar || widget is NavigationRail,
      ),
      matching: find.byWidgetPredicate(
        (widget) => widget is SymbolIcon && widget.symbol == symbol,
      ),
    ),
  );
  await _pumpFrames(tester);
}

/// Opens the example-code section of the shared tutorial page.
///
/// Tutorials and example code are one page (R6): the shell no longer offers an
/// example destination, so the section switch inside the page is the entry.
Future<void> _examplesSection(WidgetTester tester) async {
  if (find.byType(TutorialCenterPage).evaluate().isEmpty) {
    await _tab(tester, WorkbenchActivity.tutorial);
  }
  await tester.tap(find.byKey(TutorialCenterPage.examplesSectionKey));
  await _pumpFrames(tester);
}

Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pump();
  // A live process has an animated progress indicator; avoid pumpAndSettle.
  await _pumpFrames(tester);
}

Future<void> _minimize(WidgetTester tester) async {
  await tester.tap(find.byTooltip('暂时收起编辑器'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _restore(WidgetTester tester) async {
  await tester.tap(find.textContaining('返回编辑器 ·'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _menu(
  WidgetTester tester,
  String value, {
  String tooltip = '更多',
}) async {
  // 部分动作已从「更多」菜单搬到顶栏下的快捷功能栏：先找栏上的按钮。
  final quick = find.byKey(ValueKey('quick-$value'));
  if (quick.evaluate().isNotEmpty) {
    await tester.tap(quick);
    await tester.pump();
    await _pumpFrames(tester);
    return;
  }
  await tester.tap(find.byTooltip(tooltip));
  await tester.pump();
  await _pumpFrames(tester);
  final item = find.byWidgetPredicate(
    (widget) => widget is PopupMenuItem<String> && widget.value == value,
  );
  await tester.ensureVisible(item);
  await _pumpFrames(tester);
  await tester.tap(item);
  await tester.pump();
  await _pumpFrames(tester);
}

Future<void> _pumpFrames(WidgetTester tester) async {
  // Advance bounded frames: running processes and real-I/O loaders may keep
  // scheduling frames, so global pumpAndSettle is not a completion signal.
  for (var frame = 0; frame < 20; frame++) {
    await tester.pump(const Duration(milliseconds: 30));
  }
}

Future<void> _pumpIoUntil(WidgetTester tester, bool Function() done) async {
  for (var attempt = 0; attempt < 200; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (done()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  expect(
    done(),
    isTrue,
    reason: 'The retained editor operation did not finish.',
  );
}

class _Fixture {
  _Fixture(Directory root, {this.projectNames = const ['Alpha', 'Beta']})
    : directory = root.createTempSync('case_') {
    store = ProjectStore(
      storageFile: File(p.join(directory.path, 'projects.json')),
    );
    for (final name in projectNames) {
      final path = Directory(p.join(directory.path, name))..createSync();
      File(p.join(path.path, 'Main.java')).writeAsStringSync('class Main {}\n');
      File(
        p.join(path.path, 'Other.java'),
      ).writeAsStringSync('class Other {}\n');
      final config = File(p.join(path.path, '.qfli', 'project.json'));
      config.parent.createSync();
      config.writeAsStringSync(
        jsonEncode({'version': 1, 'entryFile': 'Main.java'}),
      );
      File(p.join(path.path, 'history.json')).writeAsStringSync(
        jsonEncode({
          'openFiles': ['Other.java', 'Main.java'],
          'activeFile': 'Main.java',
          'files': <String, Object>{},
        }),
      );
    }
  }

  final Directory directory;
  final List<String> projectNames;
  final auth = AuthStore();
  // Keep the solid-bar layout: with the branch's glass bar the phone home
  // extends its body under the translucent NavigationBar, which slides the
  // HomeTab FAB under the bar (reported to the shell owner). The restore
  // control contract is exercised against the solid bar, matching main.
  final settings = SettingsStore()..glassPreference = 'off';
  final runner = _LiveRunner();
  late final ProjectStore store;

  Future<void> mount(
    WidgetTester tester, {
    bool standalone = false,
    AppFormFactor formFactor = AppFormFactor.phone,
    Size size = const Size(1100, 850),
    FakeViewPadding padding = const FakeViewPadding(),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await runner.finish();
      // Drain FakeAsync continuations and real history.json I/O before deleting
      // this fixture. A wall-clock deletion retry cannot drain editor writes.
      for (var round = 0; round < 4; round++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      auth.dispose();
      settings.dispose();
      store.dispose();
      FileSystemException? lastError;
      for (var round = 0; round < 50; round++) {
        final error = await tester.runAsync<FileSystemException?>(() async {
          try {
            if (directory.existsSync()) await directory.delete(recursive: true);
            return null;
          } on FileSystemException catch (error) {
            return error;
          }
        });
        if (error == null) return;
        lastError = error;
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      throw lastError!;
    });
    await tester.runAsync(() async {
      await store.load();
      for (final name in projectNames) {
        await store.addExisting(p.join(directory.path, name));
      }
    });
    StudioProfile.current = StudioProfile(
      id: 'java',
      appTitle: 'Retained editor test',
      templates: const [ProjectTemplate.java],
      isOffline: true,
      entryFileNames: const ['Main.java'],
      supportedFileExtensions: const ['.java'],
      runner: runner,
      contentRepositoryFactory: () => const _Content(),
    );
    if (standalone) {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openEditorPage(
                  context,
                  project: store.projects.first,
                  auth: auth,
                  store: store,
                  settings: settings,
                ),
                child: const Text('Open standalone'),
              ),
            ),
          ),
        ),
      );
    } else {
      await tester.pumpWidget(
        QfliApp(
          formFactor: formFactor,
          store: store,
          auth: auth,
          settings: settings,
        ),
      );
    }
    await _pumpFrames(tester);
  }

  Future<void> open(WidgetTester tester, String name) async {
    if (find.byType(LargeScreenWorkbench).evaluate().isNotEmpty) {
      // R12/R14: the formal desktop shell lists projects in the desktop home
      // table. When a live editor or a parked session covers the table, the
      // sidebar 项目 entry returns to it (minimizing the live editor); the
      // retired Explorer back button is gone.
      var label = find.descendant(
        of: find.byType(HomeTab),
        matching: find.text(name),
      );
      for (var i = 0; i < 2 && label.evaluate().isEmpty; i++) {
        final item = find.byKey(
          WorkbenchSidebar.itemKey(WorkbenchActivity.explorer),
        );
        if (item.evaluate().isEmpty) break;
        await tester.tap(item);
        await _pumpFrames(tester);
        label = find.descendant(
          of: find.byType(HomeTab),
          matching: find.text(name),
        );
      }
      await tester.ensureVisible(label);
      await tester.tap(label);
      final codeTab = find.byKey(ProjectWorkbenchView.codeTabKey);
      await _pumpIoUntil(
        tester,
        () =>
            codeTab.evaluate().isNotEmpty ||
            find.byType(EditorPage).evaluate().isNotEmpty,
      );
      if (codeTab.evaluate().isNotEmpty) {
        await tester.tap(codeTab);
        await _pumpFrames(tester);
        final openEditor = find.byKey(ProjectWorkbenchView.openEditorKey);
        if (openEditor.evaluate().isNotEmpty) {
          await tester.tap(openEditor);
          await _pumpFrames(tester);
        }
      }
    } else {
      await tester.tap(find.text(name));
    }
    final editors = find.byType(EditorPage);
    await _pumpIoUntil(
      tester,
      () =>
          // Both outgoing and incoming editors remain onstage during the fade.
          editors.evaluate().length == 1 &&
          tester.widget<EditorPage>(editors).project.name == name &&
          _editor(tester).files.length >= 2,
    );
    await tester.pump(const Duration(milliseconds: 250));
  }
}

class _LiveRunner implements ProgramRunner {
  final runs = <_LiveRun>[];

  @override
  Future<ProgramRunResult?> run({
    required String projectPath,
    required String entryFile,
  }) async {
    final run = _LiveRun();
    runs.add(run);
    return ProgramRunResult(
      title: 'java Main',
      stdout: run.stdout.stream,
      stderr: const Stream.empty(),
      exitCode: run.exit.future,
      cancel: run.cancel,
    );
  }

  Future<void> finish() async {
    for (final run in runs) {
      await run.finish();
    }
  }
}

class _LiveRun {
  final stdout = StreamController<String>();
  final exit = Completer<int>();
  int cancelCount = 0;
  bool _finished = false;

  Future<void> cancel() async {
    cancelCount++;
    await finish();
  }

  Future<void> finish() async {
    if (_finished) return;
    _finished = true;
    if (!exit.isCompleted) exit.complete(0);
    unawaited(stdout.close());
  }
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

class _Content implements ContentRepository {
  const _Content();

  static const _catalog = ContentCatalog(
    schemaVersion: 1,
    tutorials: [
      TutorialContent(
        id: 'retained-tutorial',
        language: 'java',
        type: 'java',
        locale: 'zh-CN',
        level: 'beginner',
        title: 'Retained chapter',
        summary: '',
        concepts: [],
        source: 'test',
        license: 'test',
        updatedAt: '2026-10-15',
        lessons: [
          TutorialLessonContent(
            id: 'retained-lesson',
            title: 'Retained lesson',
            summary: '',
            concepts: [],
            explain: 'Read while the editor is hidden.',
            code: _sample,
            output: '',
            exercises: [],
          ),
        ],
      ),
    ],
    examples: [
      ExampleContent(
        id: 'retained-example',
        language: 'java',
        type: 'java',
        locale: 'zh-CN',
        level: 'beginner',
        title: 'Retained example',
        summary: '',
        concepts: [],
        source: 'test',
        license: 'test',
        updatedAt: '2026-10-15',
        code: _sample,
        expectedOutput: '',
        inputFixtures: {},
        templateType: 'java',
      ),
    ],
  );

  @override
  Future<ContentCatalog> load() async => _catalog;
  @override
  Future<List<TutorialContent>> tutorials({
    ContentFilter filter = const ContentFilter(),
  }) async => _catalog.tutorials.where(filter.matches).toList();
  @override
  Future<List<ExampleContent>> examples({
    ContentFilter filter = const ContentFilter(),
  }) async => _catalog.examples.where(filter.matches).toList();
}
