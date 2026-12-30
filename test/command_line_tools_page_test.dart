import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_controller.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_store.dart';
import 'package:qfli_studio_core/pages/command_line_tools_page.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory pathRoot;
  late PathProviderPlatform previousPaths;
  late _MemoryCliToolStore store;
  late _FakeCliToolResolver resolver;
  late _RecordingCliToolController controller;
  late SettingsStore settings;

  setUpAll(() async {
    pathRoot = await Directory.systemTemp.createTemp('cli-tools-settings-');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TemporaryPaths(pathRoot.path);
    // Resolve outside the widget fake clock, using only the temporary provider.
    await AppPaths.storageDirectory();
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    await pathRoot.delete(recursive: true);
  });

  setUp(() {
    store = _MemoryCliToolStore()..snapshot = _savedSnapshot();
    resolver = _FakeCliToolResolver();
    controller = _RecordingCliToolController(resolver: resolver, store: store);
    settings = SettingsStore();
  });

  tearDown(() {
    settings.dispose();
    controller.dispose();
  });

  testWidgets('settings route renders persisted results without probing', (
    tester,
  ) async {
    final persisted = CliToolController(
      resolver: LocalCliToolResolver(),
      store: JsonCliToolStore(),
    );
    addTearDown(persisted.dispose);
    for (final tool in kCliToolCatalog) {
      await persisted.store.saveResult(_savedResult(tool.id));
    }
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          settings: settings,
          cliTools: persisted,
          showAi: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(const ValueKey('settings-command-line-tools'));
    expect(entry, findsOneWidget);
    expect(find.text('个人 AI 接口'), findsNothing);
    expect(find.text('账户与隐私'), findsNothing);

    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    final page = tester.widget<CommandLineToolsPage>(
      find.byType(CommandLineToolsPage),
    );
    expect(page.controller.resolver, isA<LocalCliToolResolver>());
    expect(page.controller.store, isA<JsonCliToolStore>());
    expect(page.controller.isLoaded, isTrue);
    expect(page.controller.results, hasLength(14));
    expect(page.controller.overrides, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('导出全部数据'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('历史备份目录'), findsOneWidget);
    expect(find.text('导入全部数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings route shares the injected controller without probing', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(
          settings: settings,
          cliTools: controller,
          showAi: false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final entry = find.byKey(const ValueKey('settings-command-line-tools'));
    expect(entry, findsOneWidget);
    expect(find.text('个人 AI 接口'), findsNothing);
    expect(find.text('账户与隐私'), findsNothing);
    expect(controller.loadCalls, 0);
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    final page = tester.widget<CommandLineToolsPage>(
      find.byType(CommandLineToolsPage),
    );
    expect(page.controller, same(controller));
    expect(controller.loadCalls, 1);
    expect(store.loadCalls, 1);
    expect(resolver.resolveCalls, isEmpty);
    expect(resolver.resolveInvocationCalls, 0);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(controller.hasAttachedListeners, isFalse);
    await tester.scrollUntilVisible(
      find.text('导出全部数据'),
      240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('历史备份目录'), findsOneWidget);
    expect(find.text('导入全部数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(controller.wasDisposed, isFalse);
  });

  testWidgets('wide settings retain Editor and data category routing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shell = LargeScreenController();
    addTearDown(shell.dispose);
    await tester.pumpWidget(
      LargeScreenScope(
        controller: shell,
        child: MaterialApp(
          home: SettingsPage(
            settings: settings,
            cliTools: controller,
            showAi: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('settings-command-line-tools')),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('settings-category-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-command-line-tools')));
    await tester.pumpAndSettle();
    expect(find.byType(CommandLineToolsPage), findsOneWidget);
    expect(resolver.resolveCalls, isEmpty);
    expect(resolver.resolveInvocationCalls, 0);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-category-6')));
    await tester.pumpAndSettle();
    expect(find.text('历史备份目录'), findsOneWidget);
    expect(find.text('导出全部数据'), findsOneWidget);
    expect(find.text('导入全部数据'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'all 14 saved rows show path, version, source and status in order',
    (tester) async {
      store.snapshot = CliToolSettingsSnapshot(
        overrides: const <CliToolId, String>{
          CliToolId.herdr: r'C:\saved\herdr.exe',
        },
        results: <CliToolId, CliToolResult>{
          for (final tool in kCliToolCatalog) tool.id: _savedResult(tool.id),
        },
      );
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();

      const expectedIds = <CliToolId>[
        CliToolId.herdr,
        CliToolId.codex,
        CliToolId.claude,
        CliToolId.pi,
        CliToolId.gemini,
        CliToolId.opencode,
        CliToolId.agy,
        CliToolId.qwen,
        CliToolId.kimi,
        CliToolId.cursorAgent,
        CliToolId.copilot,
        CliToolId.git,
        CliToolId.gh,
        CliToolId.node,
      ];
      expect(
        kCliToolCatalog.map((tool) => tool.id),
        orderedEquals(expectedIds),
      );
      final list = tester.widget<ListView>(find.byType(ListView));
      final children =
          (list.childrenDelegate as SliverChildListDelegate).children;
      expect(
        children.whereType<Column>().map((row) => row.key),
        orderedEquals(expectedIds.map((id) => ValueKey('cli-tool-${id.name}'))),
      );
      for (final tool in kCliToolCatalog) {
        final row = find.byKey(ValueKey('cli-tool-${tool.id.name}'));
        await tester.scrollUntilVisible(
          row,
          240,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.descendant(of: row, matching: find.text(tool.label)),
          findsOneWidget,
        );
        for (final detail in <String>[
          '路径：C:\\saved\\${tool.id.id}.exe',
          '版本：${tool.id.id} 1.2.3',
          '状态：可用',
          '来源：系统路径',
        ]) {
          expect(
            find.descendant(of: row, matching: find.text(detail)),
            findsOneWidget,
            reason: '${tool.id.id}: $detail',
          );
        }
        final checked = DateTime.utc(
          2026,
          12,
          2,
        ).toLocal().toIso8601String().replaceFirst('T', ' ');
        expect(
          find.descendant(of: row, matching: find.text('最近检测：$checked')),
          findsOneWidget,
        );
      }
      expect(controller.loadCalls, 1);
      expect(resolver.resolveCalls, isEmpty);
      expect(resolver.resolveInvocationCalls, 0);
      expect(store.savedResults, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('page waits for storage before automatic discovery', (
    tester,
  ) async {
    final pending = Completer<CliToolSettingsSnapshot>();
    store.pendingLoad = pending;
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('cli-tools-loading')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('cli-tools-recheck-all')),
          )
          .onPressed,
      isNull,
    );
    expect(resolver.resolveCalls, isEmpty);
    expect(resolver.resolveInvocationCalls, 0);
    pending.complete(CliToolSettingsSnapshot.empty);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cli-tools-loading')), findsNothing);
    expect(controller.isLoaded, isTrue);
    expect(store.loadCalls, 1);
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty storage detects all tools once without session launch', (
    tester,
  ) async {
    store.snapshot = CliToolSettingsSnapshot.empty;
    final pending = Completer<CliToolResult>();
    resolver.pendingResult = pending;
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pump();
    expect(resolver.resolveCalls, <CliToolId>[CliToolId.herdr]);
    final recheckAll = find.byKey(const ValueKey('cli-tools-recheck-all'));
    expect(tester.widget<FilledButton>(recheckAll).onPressed, isNull);
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    expect(resolver.resolveCalls, <CliToolId>[CliToolId.herdr]);

    pending.complete(_savedResult(CliToolId.herdr));
    await tester.pumpAndSettle();
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(controller.results, hasLength(14));
    expect(store.savedResults, hasLength(14));
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.widget<FilledButton>(recheckAll).onPressed, isNotNull);
    expect(find.text('路径：C:\\saved\\herdr.exe'), findsOneWidget);
    expect(find.text('版本：herdr 1.2.3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(tester.takeException(), isNull);
  });

  testWidgets('partial storage probes only missing detection records', (
    tester,
  ) async {
    final saved = _savedResult(CliToolId.herdr);
    store.snapshot = CliToolSettingsSnapshot(
      overrides: const <CliToolId, String>{CliToolId.pi: r'D:\custom\pi.exe'},
      results: <CliToolId, CliToolResult>{
        ..._savedSnapshot().results,
        CliToolId.herdr: saved,
      }..remove(CliToolId.pi),
    );
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(resolver.resolveCalls, <CliToolId>[CliToolId.pi]);
    expect(resolver.overridePaths, <String?>[r'D:\custom\pi.exe']);
    expect(controller.resultFor(CliToolId.herdr), same(saved));
    expect(store.savedResults.keys, <CliToolId>[CliToolId.pi]);
    expect(controller.loadCalls, 1);
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('automatic queue skips a still-pending manual check', (
    tester,
  ) async {
    store.snapshot = CliToolSettingsSnapshot.empty;
    final pending = Completer<CliToolResult>();
    resolver.pendingResult = pending;
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pump();
    final codex = Completer<CliToolResult>();
    resolver.pendingResult = codex;
    final manual = controller.redetect(CliToolId.codex);
    expect(resolver.resolveCalls, <CliToolId>[
      CliToolId.herdr,
      CliToolId.codex,
    ]);
    pending.complete(_savedResult(CliToolId.herdr));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(controller.isChecking(CliToolId.codex), isTrue);
    expect(controller.resultFor(CliToolId.codex), isNull);
    expect(store.savedResults.containsKey(CliToolId.codex), isFalse);
    final result = _savedResult(CliToolId.codex);
    codex.complete(result);
    await manual;
    await tester.pumpAndSettle();
    expect(controller.resultFor(CliToolId.codex), same(result));
    expect(store.savedResults[CliToolId.codex], same(result));
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing before storage completes starts no automatic check', (
    tester,
  ) async {
    final pending = Completer<CliToolSettingsSnapshot>();
    store.pendingLoad = pending;
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpWidget(const SizedBox());
    pending.complete(CliToolSettingsSnapshot.empty);
    await tester.pumpAndSettle();
    expect(resolver.resolveCalls, isEmpty);
    expect(controller.hasAttachedListeners, isFalse);
    expect(controller.wasDisposed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('closing during automatic detection stops the remaining queue', (
    tester,
  ) async {
    store.snapshot = CliToolSettingsSnapshot.empty;
    final pending = Completer<CliToolResult>();
    resolver.pendingResult = pending;
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pump();
    expect(resolver.resolveCalls, <CliToolId>[CliToolId.herdr]);
    await tester.pumpWidget(const SizedBox());
    pending.complete(_savedResult(CliToolId.herdr));
    await tester.pumpAndSettle();
    expect(resolver.resolveCalls, <CliToolId>[CliToolId.herdr]);
    expect(store.savedResults.keys, <CliToolId>[CliToolId.herdr]);
    expect(controller.hasAttachedListeners, isFalse);
    expect(controller.wasDisposed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('page observes an already pending shared storage load', (
    tester,
  ) async {
    final pending = Completer<CliToolSettingsSnapshot>();
    store.pendingLoad = pending;
    final loading = controller.load();
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    expect(resolver.resolveCalls, isEmpty);
    pending.complete(CliToolSettingsSnapshot.empty);
    await loading;
    await tester.pumpAndSettle();
    expect(store.loadCalls, 1);
    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(tester.takeException(), isNull);
  });

  testWidgets('cached discovery failures remain distinct inline', (
    tester,
  ) async {
    const statuses = <CliDiscoveryStatus, String>{
      CliDiscoveryStatus.notFound: '未找到',
      CliDiscoveryStatus.invalidOverride: '手动路径无效',
      CliDiscoveryStatus.versionUnavailable: '无法读取版本',
      CliDiscoveryStatus.probeFailed: '检测失败',
      CliDiscoveryStatus.unsupportedPlatform: '当前平台不支持',
    };
    final entries = statuses.entries.toList();
    store.snapshot = CliToolSettingsSnapshot(
      overrides: const <CliToolId, String>{},
      results: <CliToolId, CliToolResult>{
        ..._savedSnapshot().results,
        for (var index = 0; index < entries.length; index++)
          kCliToolCatalog[index].id: CliToolResult(
            id: kCliToolCatalog[index].id,
            status: entries[index].key,
            pathSource: CliPathSource.legacyProviderConfig,
            diagnosticCode: 'saved_diagnostic',
          ),
      },
    );
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    for (var index = 0; index < entries.length; index++) {
      final id = kCliToolCatalog[index].id;
      final row = find.byKey(ValueKey('cli-tool-${id.name}'));
      await tester.scrollUntilVisible(
        row,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      for (final detail in <String>[
        '状态：${entries[index].value}',
        '路径：未解析到路径',
        '版本：未读取到版本',
        '来源：原提供方配置',
        '诊断：saved_diagnostic',
      ]) {
        expect(
          find.descendant(of: row, matching: find.text(detail)),
          findsOneWidget,
        );
      }
    }
    expect(resolver.resolveCalls, isEmpty);
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recheck all is explicit and checks every catalog entry once', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.text('版本：herdr 1.2.3'), findsOneWidget);
    expect(resolver.resolveCalls, isEmpty);
    await tester.tap(find.byKey(const ValueKey('cli-tools-recheck-all')));
    await tester.pumpAndSettle();

    expect(resolver.resolveCalls, orderedEquals(kCliToolOrder));
    expect(resolver.resolveInvocationCalls, 0);
    expect(controller.results, hasLength(14));
    expect(store.savedResults, hasLength(14));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'save retains invalid overrides and clear returns to system paths',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      resolver.nextStatus = CliDiscoveryStatus.invalidOverride;
      final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
      await tester.ensureVisible(field);
      await tester.enterText(field, r'  D:\missing\herdr.exe  ');
      await tester.ensureVisible(
        find.byKey(const ValueKey('cli-tool-save-herdr')),
      );
      await tester.tap(find.byKey(const ValueKey('cli-tool-save-herdr')));
      await tester.pumpAndSettle();

      expect(
        store.snapshot.overrides[CliToolId.herdr],
        r'D:\missing\herdr.exe',
      );
      expect(controller.overrideFor(CliToolId.herdr), r'D:\missing\herdr.exe');
      expect(resolver.overridePaths, <String?>[r'D:\missing\herdr.exe']);
      expect(find.text('状态：手动路径无效'), findsOneWidget);
      expect(find.text('来源：手动路径'), findsOneWidget);
      expect(find.text('版本：未读取到版本'), findsOneWidget);
      expect(
        tester.widget<TextField>(field).controller!.text,
        r'D:\missing\herdr.exe',
      );

      resolver.nextStatus = CliDiscoveryStatus.available;
      await tester.tap(find.byKey(const ValueKey('cli-tool-clear-herdr')));
      await tester.pumpAndSettle();
      expect(store.snapshot.overrides, isEmpty);
      expect(controller.overrideFor(CliToolId.herdr), isNull);
      expect(resolver.overridePaths, <String?>[r'D:\missing\herdr.exe', null]);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.text('路径：C:\\resolved\\herdr.exe'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cli-tool-herdr')),
          matching: find.text('来源：系统路径'),
        ),
        findsOneWidget,
      );
      expect(resolver.resolveInvocationCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('blank save does not clear a stored override or run discovery', (
    tester,
  ) async {
    store.snapshot = CliToolSettingsSnapshot(
      overrides: const <CliToolId, String>{
        CliToolId.herdr: r'C:\manual\herdr.exe',
      },
      results: _savedSnapshot().results,
    );
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
    await tester.ensureVisible(field);
    await tester.enterText(field, '   ');
    await tester.ensureVisible(
      find.byKey(const ValueKey('cli-tool-save-herdr')),
    );
    await tester.tap(find.byKey(const ValueKey('cli-tool-save-herdr')));
    await tester.pumpAndSettle();
    expect(find.text('请输入可执行文件路径，或清除手动路径'), findsOneWidget);
    expect(controller.overrideFor(CliToolId.herdr), r'C:\manual\herdr.exe');
    expect(store.overrideWriteCalls, 0);
    expect(resolver.resolveCalls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unfocused draft survives a recheck and is never probed unsaved',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
      await tester.ensureVisible(field);
      await tester.enterText(field, r'D:\draft\herdr.exe');
      tester.widget<TextField>(field).focusNode!.unfocus();
      await tester.pump();
      await tester.ensureVisible(
        find.byKey(const ValueKey('cli-tool-recheck-herdr')),
      );
      await tester.tap(find.byKey(const ValueKey('cli-tool-recheck-herdr')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextField>(field).controller!.text,
        r'D:\draft\herdr.exe',
      );
      expect(resolver.overridePaths, <String?>[null]);
      expect(store.overrideWriteCalls, 0);
      expect(controller.overrideFor(CliToolId.herdr), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'pending recheck keeps cached details and prevents duplicate actions',
    (tester) async {
      store.snapshot = CliToolSettingsSnapshot(
        overrides: const <CliToolId, String>{},
        results: <CliToolId, CliToolResult>{
          ..._savedSnapshot().results,
          CliToolId.herdr: _savedResult(CliToolId.herdr),
        },
      );
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      final pending = Completer<CliToolResult>();
      resolver.pendingResult = pending;
      final recheck = find.byKey(const ValueKey('cli-tool-recheck-herdr'));
      await tester.ensureVisible(recheck);
      await tester.tap(recheck);
      await tester.pump();

      expect(find.text('路径：C:\\saved\\herdr.exe'), findsOneWidget);
      expect(find.text('版本：herdr 1.2.3'), findsOneWidget);
      expect(find.text('状态：检测中'), findsOneWidget);
      expect(tester.widget<TextButton>(recheck).onPressed, isNull);
      expect(
        tester
            .widget<TextButton>(
              find.byKey(const ValueKey('cli-tool-save-herdr')),
            )
            .onPressed,
        isNull,
      );
      final recheckAll = find.byKey(const ValueKey('cli-tools-recheck-all'));
      await tester.scrollUntilVisible(
        recheckAll,
        -240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<FilledButton>(recheckAll).onPressed, isNull);
      expect(resolver.resolveCalls, <CliToolId>[CliToolId.herdr]);
      pending.complete(_savedResult(CliToolId.herdr));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        recheck,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cli-tool-herdr')),
          matching: find.text('状态：可用'),
        ),
        findsOneWidget,
      );
      expect(tester.widget<TextButton>(recheck).onPressed, isNotNull);
      expect(resolver.resolveInvocationCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('result write failure is visible inline, not reported as saved', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    store.failResultWrite = true;
    final recheck = find.byKey(const ValueKey('cli-tool-recheck-herdr'));
    await tester.ensureVisible(recheck);
    await tester.tap(recheck);
    await tester.pumpAndSettle();

    final error = find.byKey(const ValueKey('cli-tools-action-error'));
    await tester.scrollUntilVisible(
      error,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(error, findsOneWidget);
    expect(find.textContaining('test result write failed'), findsOneWidget);
    expect(find.text('未保存：检测结果只在本次会话生效'), findsOneWidget);
    expect(controller.hasUnsavedOverride, isFalse);
    expect(controller.hasUnsavedResult, isTrue);
    expect(
      controller.resultFor(CliToolId.herdr)?.status,
      CliDiscoveryStatus.available,
    );
    expect(store.savedResults, isEmpty);
    expect(resolver.resolveInvocationCalls, 0);
    store.failResultWrite = false;
    final pending = Completer<CliToolResult>();
    resolver.pendingResult = pending;
    await tester.scrollUntilVisible(
      recheck,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(recheck);
    await tester.pump();
    await tester.scrollUntilVisible(
      error,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('test result write failed'), findsOneWidget);
    expect(controller.hasUnsavedResult, isTrue);
    expect(store.savedResults, isEmpty);
    pending.complete(_savedResult(CliToolId.herdr));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cli-tools-action-error')), findsNothing);
    expect(find.byKey(const ValueKey('cli-tools-unsaved-state')), findsNothing);
    expect(controller.persistenceError, isNull);
    expect(controller.hasUnsavedResult, isFalse);
    expect(store.savedResults, contains(CliToolId.herdr));
    expect(resolver.resolveCalls, <CliToolId>[
      CliToolId.herdr,
      CliToolId.herdr,
    ]);
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'override write failure stays visible after a successful result write',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      store.failOverrideWrite = true;
      final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
      await tester.ensureVisible(field);
      await tester.enterText(field, r'D:\manual\herdr.exe');
      await tester.ensureVisible(
        find.byKey(const ValueKey('cli-tool-save-herdr')),
      );
      await tester.tap(find.byKey(const ValueKey('cli-tool-save-herdr')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('cli-tools-action-error')),
        -240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('test override write failed'), findsOneWidget);
      expect(controller.overrideFor(CliToolId.herdr), r'D:\manual\herdr.exe');
      expect(store.snapshot.overrides, isEmpty);
      expect(store.savedResults, contains(CliToolId.herdr));
      expect(resolver.overridePaths, <String?>[r'D:\manual\herdr.exe']);
      expect(controller.hasUnsavedOverride, isTrue);
      expect(controller.hasUnsavedResult, isFalse);

      store.failOverrideWrite = false;
      final save = find.byKey(const ValueKey('cli-tool-save-herdr'));
      await tester.scrollUntilVisible(
        save,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('cli-tools-recheck-all')),
        -240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.byKey(const ValueKey('cli-tools-action-error')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cli-tools-unsaved-state')),
        findsNothing,
      );
      expect(controller.persistenceError, isNull);
      expect(controller.hasUnsavedOverride, isFalse);
      expect(controller.hasUnsavedResult, isFalse);
      expect(store.snapshot.overrides[CliToolId.herdr], r'D:\manual\herdr.exe');
      expect(store.overrideWriteCalls, 2);
      expect(resolver.overridePaths, <String?>[
        r'D:\manual\herdr.exe',
        r'D:\manual\herdr.exe',
      ]);
      expect(resolver.resolveInvocationCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'an unsaved override is named separately from an unsaved result',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: CommandLineToolsPage(controller: controller)),
      );
      await tester.pumpAndSettle();
      store.failOverrideWrite = true;
      final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
      await tester.ensureVisible(field);
      await tester.enterText(field, r'D:\manual\herdr.exe');
      await tester.ensureVisible(
        find.byKey(const ValueKey('cli-tool-save-herdr')),
      );
      await tester.tap(find.byKey(const ValueKey('cli-tool-save-herdr')));
      await tester.pumpAndSettle();

      final unsaved = find.byKey(const ValueKey('cli-tools-unsaved-state'));
      await tester.scrollUntilVisible(
        unsaved,
        -240,
        scrollable: find.byType(Scrollable).first,
      );
      // 本次只有覆写失败：结果写回成功，提示只说路径。
      expect(find.text('未保存：手动路径只在本次会话生效'), findsOneWidget);
      expect(store.savedResults, contains(CliToolId.herdr));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('retries clear only recovered override and result errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    store.failOverrideWrite = true;
    store.failResultWrite = true;
    final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
    final save = find.byKey(const ValueKey('cli-tool-save-herdr'));
    final recheck = find.byKey(const ValueKey('cli-tool-recheck-herdr'));
    final error = find.byKey(const ValueKey('cli-tools-action-error'));
    final unsaved = find.byKey(const ValueKey('cli-tools-unsaved-state'));
    await tester.ensureVisible(field);
    await tester.enterText(field, r'D:\retry\herdr.exe');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      unsaved,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('未保存：手动路径和检测结果都只在本次会话生效'), findsOneWidget);
    expect(find.textContaining('test override write failed'), findsOneWidget);
    expect(controller.hasUnsavedOverride, isTrue);
    expect(controller.hasUnsavedResult, isTrue);
    expect(store.snapshot.overrides, isEmpty);
    expect(store.savedResults, isEmpty);

    // A result retry cannot claim that the override has been saved.
    store.failResultWrite = false;
    await tester.scrollUntilVisible(
      recheck,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(recheck);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      unsaved,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('未保存：手动路径只在本次会话生效'), findsOneWidget);
    expect(find.textContaining('test override write failed'), findsOneWidget);
    expect(controller.hasUnsavedOverride, isTrue);
    expect(controller.hasUnsavedResult, isFalse);
    expect(store.snapshot.overrides, isEmpty);
    expect(store.savedResults, contains(CliToolId.herdr));

    // Recover the override, but retain a newly failed result write.
    store.failOverrideWrite = false;
    store.failResultWrite = true;
    await tester.scrollUntilVisible(
      save,
      240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      unsaved,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('未保存：检测结果只在本次会话生效'), findsOneWidget);
    expect(find.textContaining('test result write failed'), findsOneWidget);
    expect(find.textContaining('test override write failed'), findsNothing);
    expect(controller.hasUnsavedOverride, isFalse);
    expect(controller.hasUnsavedResult, isTrue);
    expect(store.snapshot.overrides[CliToolId.herdr], r'D:\retry\herdr.exe');
    expect(store.overrideWriteCalls, 2);

    // Recheck-all uses the same live error state and clears the final failure.
    store.failResultWrite = false;
    final recheckAll = find.byKey(const ValueKey('cli-tools-recheck-all'));
    await tester.scrollUntilVisible(
      recheckAll,
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(recheckAll);
    await tester.pumpAndSettle();
    expect(error, findsNothing);
    expect(unsaved, findsNothing);
    expect(controller.persistenceError, isNull);
    expect(controller.hasUnsavedOverride, isFalse);
    expect(controller.hasUnsavedResult, isFalse);
    expect(store.savedResults, hasLength(kCliToolCatalog.length));
    expect(resolver.resolveCalls, <CliToolId>[
      CliToolId.herdr,
      CliToolId.herdr,
      CliToolId.herdr,
      ...kCliToolOrder,
    ]);
    expect(resolver.resolveInvocationCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unsupported platform keeps rows and never invokes a version probe',
    (tester) async {
      store.snapshot = CliToolSettingsSnapshot.empty;
      final probe = _ForbiddenVersionProbe();
      final unsupportedController = CliToolController(
        resolver: LocalCliToolResolver(isDesktop: false, versionProbe: probe),
        store: store,
      );
      addTearDown(unsupportedController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: CommandLineToolsPage(controller: unsupportedController),
        ),
      );
      await tester.pumpAndSettle();
      expect(probe.calls, 0);
      await tester.tap(find.byKey(const ValueKey('cli-tools-recheck-all')));
      await tester.pumpAndSettle();

      expect(unsupportedController.results, hasLength(14));
      for (final tool in kCliToolCatalog) {
        expect(
          unsupportedController.resultFor(tool.id)?.status,
          CliDiscoveryStatus.unsupportedPlatform,
        );
      }
      expect(find.text('状态：当前平台不支持'), findsWidgets);
      expect(probe.calls, 0);
      final lastRow = find.byKey(const ValueKey('cli-tool-node'));
      await tester.scrollUntilVisible(
        lastRow,
        240,
        scrollable: find.byType(Scrollable).first,
      );
      expect(lastRow, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('replacing the injected controller detaches the old listener', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    final replacementStore = _MemoryCliToolStore()
      ..snapshot = CliToolSettingsSnapshot(
        overrides: const <CliToolId, String>{
          CliToolId.herdr: r'E:\other\herdr.exe',
        },
        results: _savedSnapshot().results,
      );
    final replacement = _RecordingCliToolController(
      resolver: resolver,
      store: replacementStore,
    );
    addTearDown(replacement.dispose);
    await tester.pumpWidget(
      MaterialApp(home: CommandLineToolsPage(controller: replacement)),
    );
    await tester.pumpAndSettle();
    expect(controller.hasAttachedListeners, isFalse);
    final field = find.byKey(const ValueKey('cli-tool-override-herdr'));
    expect(
      tester.widget<TextField>(field).controller!.text,
      r'E:\other\herdr.exe',
    );
    expect(replacement.loadCalls, 1);
    expect(resolver.resolveCalls, isEmpty);
    await tester.pumpWidget(const SizedBox());
    expect(replacement.hasAttachedListeners, isFalse);
    // The page owns neither controller and must not dispose either one.
    expect(controller.wasDisposed, isFalse);
    expect(replacement.wasDisposed, isFalse);
    await controller.load();
    await replacement.load();
    expect(controller.loadCalls, 2);
    expect(replacement.loadCalls, 2);
    expect(tester.takeException(), isNull);
  });
}

CliToolSettingsSnapshot _savedSnapshot() => CliToolSettingsSnapshot(
  overrides: const <CliToolId, String>{},
  results: <CliToolId, CliToolResult>{
    for (final tool in kCliToolCatalog) tool.id: _savedResult(tool.id),
  },
);

CliToolResult _savedResult(CliToolId id) => CliToolResult(
  id: id,
  status: CliDiscoveryStatus.available,
  checkedAt: DateTime.utc(2026, 12, 2),
  resolvedPath: 'C:\\saved\\${id.id}.exe',
  version: '${id.id} 1.2.3',
  pathSource: CliPathSource.system,
);

/// Demonstrates controller injection while exercising the saved p2 API.
class _RecordingCliToolController extends CliToolController {
  _RecordingCliToolController({required super.resolver, required super.store});

  int loadCalls = 0;
  bool wasDisposed = false;
  bool get hasAttachedListeners => hasListeners;

  @override
  Future<void> load() async {
    loadCalls++;
    await super.load();
  }

  @override
  void dispose() {
    wasDisposed = true;
    super.dispose();
  }
}

class _FakeCliToolResolver implements CliToolResolver {
  final List<CliToolId> resolveCalls = <CliToolId>[];
  final List<String?> overridePaths = <String?>[];
  int resolveInvocationCalls = 0;
  CliDiscoveryStatus nextStatus = CliDiscoveryStatus.available;
  Completer<CliToolResult>? pendingResult;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    resolveCalls.add(tool.id);
    overridePaths.add(overridePath);
    final pending = pendingResult;
    if (pending != null) {
      pendingResult = null;
      return pending.future;
    }
    return CliToolResult(
      id: tool.id,
      status: nextStatus,
      checkedAt: DateTime.utc(2026, 12, 2, 12),
      resolvedPath: overridePath ?? 'C:\\resolved\\${tool.id.id}.exe',
      version: nextStatus == CliDiscoveryStatus.available
          ? '${tool.id.id} 9.8.7'
          : null,
      pathSource: overridePath == null
          ? CliPathSource.system
          : CliPathSource.manualOverride,
      diagnosticCode: nextStatus == CliDiscoveryStatus.invalidOverride
          ? 'override_missing'
          : null,
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) {
    resolveInvocationCalls++;
    throw StateError('The settings page must never launch a tool');
  }
}

class _MemoryCliToolStore implements CliToolStore {
  CliToolSettingsSnapshot snapshot = CliToolSettingsSnapshot.empty;
  final Map<CliToolId, CliToolResult> savedResults =
      <CliToolId, CliToolResult>{};
  int loadCalls = 0;
  int overrideWriteCalls = 0;
  Completer<CliToolSettingsSnapshot>? pendingLoad;
  bool failOverrideWrite = false;
  bool failResultWrite = false;

  @override
  Future<CliToolSettingsSnapshot> load() async {
    loadCalls++;
    final pending = pendingLoad;
    if (pending != null) return pending.future;
    return snapshot;
  }

  @override
  Future<void> saveOverride(CliToolId id, String? path) async {
    overrideWriteCalls++;
    if (failOverrideWrite) {
      throw const CliToolPersistenceException('test override write failed');
    }
    final overrides = Map<CliToolId, String>.from(snapshot.overrides);
    if (path == null) {
      overrides.remove(id);
    } else {
      overrides[id] = path;
    }
    snapshot = CliToolSettingsSnapshot(
      overrides: overrides,
      results: snapshot.results,
    );
  }

  @override
  Future<void> saveResult(CliToolResult result) async {
    if (failResultWrite) {
      throw const CliToolPersistenceException('test result write failed');
    }
    savedResults[result.id] = result;
    snapshot = CliToolSettingsSnapshot(
      overrides: snapshot.overrides,
      results: <CliToolId, CliToolResult>{
        ...snapshot.results,
        result.id: result,
      },
    );
  }

  @override
  Future<void> settled() async {}
}

class _ForbiddenVersionProbe implements CliVersionProbe {
  int calls = 0;

  @override
  Future<CliProbeOutput> run({
    required String executable,
    required List<String> arguments,
    required String workingDirectory,
    required Map<String, String> environment,
    required bool runInShell,
  }) async {
    calls++;
    throw StateError('Unsupported platforms must never start a version probe');
  }
}

class _TemporaryPaths extends PathProviderPlatform {
  _TemporaryPaths(this.root);

  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
}
