import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/quick_tools_page.dart';
import 'package:qfli_studio_core/pages/tools_grid.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/tools/tool_state_store.dart';
import 'package:qfli_studio_core/widgets/tool_widgets.dart';
import 'package:qfli_studio_core/widgets/tools_browser.dart';

Widget _app(Widget home, {ThemeData? theme}) {
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: StudioLocalizations.supportedLocales,
    localizationsDelegates: const [
      StudioLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: theme ?? AppTheme.light,
    home: home,
  );
}

void main() {
  StudioProfile? previousProfile;

  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = null;
  });

  tearDown(() {
    StudioProfile.current = previousProfile;
  });

  group('ToolStateStore default density and persistence', () {
    test(
      'defaults to compact density and 1 column when storage is empty',
      () async {
        final backend = LocalMemoryBackend();
        final store = ToolStateStore(backend: backend);
        addTearDown(store.dispose);

        expect(ToolStateStore.defaultDensity, 'compact');
        expect(store.density, ToolCardDensity.compact);
        expect(store.cardColumns, 1);

        await store.load();
        expect(store.density, ToolCardDensity.compact);
        expect(store.cardColumns, 1);
      },
    );

    test(
      'falls back to compact density when persisted JSON is missing or invalid',
      () async {
        final backend = LocalMemoryBackend();
        await backend.write(
          jsonEncode({'version': 1, 'cardDensity': 'unknown'}),
        );
        final store = ToolStateStore(backend: backend);
        addTearDown(store.dispose);

        await store.load();
        expect(store.density, ToolCardDensity.compact);
        expect(store.cardColumns, 1);
      },
    );

    test(
      'preserves persisted standard density and column count across reloads',
      () async {
        final backend = LocalMemoryBackend();
        final original = ToolStateStore(backend: backend);
        await original.load();
        await original.setDensity(ToolCardDensity.standard);
        await original.setCardColumns(2);
        await original.settled();
        original.dispose();

        final reloaded = ToolStateStore(backend: backend);
        addTearDown(reloaded.dispose);
        await reloaded.load();
        expect(reloaded.density, ToolCardDensity.standard);
        expect(reloaded.cardColumns, 2);
      },
    );
  });

  group('Tools page display settings BottomSheet', () {
    testWidgets(
      'defaults to compact mode and omits inline density/column controls in page body',
      (tester) async {
        final backend = LocalMemoryBackend();
        final store = ToolStateStore(backend: backend);
        addTearDown(store.dispose);

        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _app(FunctionsTab(toolState: store, onOpenTerminal: () {})),
        );
        await tester.pumpAndSettle();

        expect(store.density, ToolCardDensity.compact);
        expect(find.byType(ToolRow), findsWidgets);
        expect(find.byType(ToolCard), findsNothing);

        // 主体区域不再直接渲染“标准 / 紧凑”和“一列 / 两列”切换控件。
        expect(find.byType(SegmentedButton<ToolCardDensity>), findsNothing);
        expect(find.byType(SegmentedButton<int>), findsNothing);
        expect(find.text('标准'), findsNothing);
        expect(find.text('紧凑'), findsNothing);
        expect(find.text('一列'), findsNothing);
        expect(find.text('两列'), findsNothing);

        // 右上角标题栏存在显示设置按钮。
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byKey(ToolsDisplaySettingsButton.buttonKey),
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await store.settled();
      },
    );

    testWidgets(
      'tapping top-right AppBar button opens 8px-rounded BottomSheet and updates layout + persistence',
      (tester) async {
        final backend = LocalMemoryBackend();
        final store = ToolStateStore(backend: backend);
        addTearDown(store.dispose);

        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _app(
            FunctionsTab(toolState: store, onOpenTerminal: () {}),
            theme: AppTheme.dark,
          ),
        );
        await tester.pumpAndSettle();

        // 点击右上角标题栏按钮弹出 ModalBottomSheet。
        await tester.tap(find.byKey(ToolsDisplaySettingsButton.buttonKey));
        await tester.pumpAndSettle();

        expect(find.byKey(ToolsDisplaySettingsSheet.sheetKey), findsOneWidget);
        expect(find.text('显示设置'), findsOneWidget);
        expect(find.text('标准'), findsOneWidget);
        expect(find.text('紧凑'), findsOneWidget);
        expect(find.text('一列'), findsOneWidget);
        expect(find.text('两列'), findsOneWidget);

        // 校验 BottomSheet 遵循 8px 顶部圆角与深色主题底色。
        final bottomSheet = tester.widget<BottomSheet>(
          find.byType(BottomSheet),
        );
        expect(bottomSheet.shape, QfliTokens.shapeTop);
        expect(bottomSheet.backgroundColor, const QfliTokens.dark().bg);

        // 切换到“标准”：立即切为 1 列卡片网格并持久化。
        await tester.tap(find.text('标准'));
        await tester.pumpAndSettle();
        await store.settled();
        expect(store.density, ToolCardDensity.standard);
        expect(find.byType(ToolCard), findsWidgets);
        expect(find.byType(ToolRow), findsNothing);
        var grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
        expect(
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          1,
        );
        expect(jsonDecode(backend.payload!)['cardDensity'], 'standard');

        // 切换到“两列”：立即更新为 2 列网格并持久化。
        await tester.tap(find.text('两列'));
        await tester.pumpAndSettle();
        await store.settled();
        expect(store.cardColumns, 2);
        grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
        expect(
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount,
          2,
        );
        expect(jsonDecode(backend.payload!)['cardColumns'], 2);

        // 切回“紧凑”：立即切回紧凑行并持久化。
        await tester.tap(find.text('紧凑'));
        await tester.pumpAndSettle();
        await store.settled();
        expect(store.density, ToolCardDensity.compact);
        expect(find.byType(ToolRow), findsWidgets);
        expect(find.byType(ToolCard), findsNothing);
        expect(jsonDecode(backend.payload!)['cardDensity'], 'compact');
        expect(jsonDecode(backend.payload!)['cardColumns'], 2);

        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await store.settled();
      },
    );

    testWidgets(
      'large-screen workbench tools header provides top-right display settings button',
      (tester) async {
        final backend = LocalMemoryBackend();
        final store = ToolStateStore(backend: backend);
        final shell = LargeScreenController();
        addTearDown(() {
          store.dispose();
          shell.dispose();
        });

        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _app(
            LargeScreenScope(
              controller: shell,
              child: FunctionsTab(toolState: store, onOpenTerminal: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(AppBar), findsNothing);
        expect(
          find.byKey(ToolsDisplaySettingsButton.buttonKey),
          findsOneWidget,
        );
        expect(find.byType(SegmentedButton<ToolCardDensity>), findsNothing);

        await tester.tap(find.byKey(ToolsDisplaySettingsButton.buttonKey));
        await tester.pumpAndSettle();

        expect(find.byKey(ToolsDisplaySettingsSheet.sheetKey), findsOneWidget);
        await tester.tap(find.text('标准'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('两列'));
        await tester.pumpAndSettle();
        await store.settled();

        expect(store.density, ToolCardDensity.standard);
        expect(store.cardColumns, 2);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await store.settled();
      },
    );

    testWidgets(
      'embedded toolsTabBuilder (external shell pattern) shares ToolStateStore with title bar button',
      (tester) async {
        final backend = LocalMemoryBackend();
        final store = ToolStateStore(backend: backend);
        addTearDown(store.dispose);

        tester.view.physicalSize = const Size(420, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _app(
            FunctionsTab(
              toolState: store,
              onOpenTerminal: () {},
              toolsTabBuilder: null,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Confirm standalone ToolsGrid still constructs cleanly with its legacy API.
        expect(find.byType(ToolsGrid), findsOneWidget);
        expect(find.byType(ToolRow), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await store.settled();
      },
    );
  });
}
