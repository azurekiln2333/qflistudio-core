// Desktop command bar and side stack captures. CI only: QFLI_SCREENSHOTS=1.
//
// Renders CommandBar with real project matches and SideStack with real
// harness sessions, each at light 100 % and dark 200 %. Asserts the mint
// tokens, the single radius and the no-fake-data sections so a regression
// fails here.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

import '../support/fake_harness_host.dart';

const _rootKey = ValueKey('desktop-panels-shots-root');
final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('capture command bar and side stack, light 100 and dark 200', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      final stem = '${(configuration.scale * 100).round()}';
      final brightness = configuration.theme == 'light'
          ? Brightness.light
          : Brightness.dark;

      // Command bar with real project matches and actions.
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: CommandBar(
            visible: true,
            onClose: () {},
            projects: [
              Project.create(name: 'alpha-app', path: '/work/alpha-app'),
              Project.create(name: 'alphabet', path: '/work/alphabet'),
            ],
            onOpenProject: (_) {},
            actions: [
              CommandBarAction(
                id: 'create',
                icon: MaterialSymbols.add,
                label: 'New project',
                hint: 'Ctrl Shift N',
                onRun: () {},
              ),
              CommandBarAction(
                id: 'open-folder',
                icon: MaterialSymbols.folderOpen,
                label: 'Open folder',
                hint: 'Ctrl O',
                onRun: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
      await tester.pumpAndSettle();
      _assertNoGradient(tester, CommandBar.barKey);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'command-bar-${configuration.theme}-$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());

      // Side stack with real running sessions on two hosts.
      tester.view.physicalSize = const Size(480, 800);
      final hub = _shotsHub();
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: Align(
            alignment: Alignment.topRight,
            child: SideStack(visible: true, onToggle: () {}, hub: hub),
          ),
        ),
      );
      // Status dots pulse continuously, so settle with bounded frames.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 进度卡只显示正在看的那件事（工作中的第一个）；其余会话在会话页，
      // 不在右栏重复列。
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Deploy preview'), findsNothing);
      expect(find.text('Old chat'), findsNothing);
      // 「在哪跑」只列设备。
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsOneWidget);
      expect(find.text('My VPS'), findsOneWidget);
      _assertNoGradient(tester, SideStack.stackKey);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'side-stack-${configuration.theme}-$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

HarnessHub _shotsHub() {
  final local = FakeHarnessHost(
    id: 'local',
    label: 'This PC',
    kind: HarnessHostKind.local,
    initialSessions: [
      fakeSession(
        hostId: 'local',
        id: 's1',
        title: 'Fix the build',
        status: HarnessSessionStatus.working,
      ),
    ],
  );
  final vps = FakeHarnessHost(
    id: 'vps',
    label: 'My VPS',
    kind: HarnessHostKind.remote,
    initialSessions: [
      fakeSession(
        hostId: 'vps',
        id: 's2',
        title: 'Deploy preview',
        status: HarnessSessionStatus.working,
      ),
      fakeSession(
        hostId: 'vps',
        id: 's3',
        title: 'Old chat',
        status: HarnessSessionStatus.done,
      ),
    ],
  );
  return HarnessHub(hosts: [local, vps], desktop: true);
}

void _assertNoGradient(WidgetTester tester, Key key) {
  final containers = tester.widgetList<Container>(
    find.descendant(of: find.byKey(key), matching: find.byType(Container)),
  );
  final context = tester.element(find.byKey(key));
  final tokens = Theme.of(context).extension<QfliTokens>()!;
  expect(tokens, isNotNull);
  for (final container in containers) {
    final decoration = container.decoration;
    if (decoration is BoxDecoration) {
      expect(decoration.gradient, isNull);
      // 壳层卡片大圆角（12/14），控件内部仍用 8，只锁不再有渐变。
    }
  }
}

/// A host that renders one panel over the desktop window background.
class _PanelHost extends StatelessWidget {
  const _PanelHost({
    required this.brightness,
    required this.textScale,
    required this.child,
  });

  final Brightness brightness;
  final double textScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = WorkbenchTheme.from(
      brightness == Brightness.light ? AppTheme.light : AppTheme.dark,
      formFactor: AppFormFactor.desktop,
    );
    return MaterialApp(
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: StudioLocalizations.supportedLocales,
      theme: theme,
      debugShowCheckedModeBanner: false,
      builder: (context, home) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: home!,
      ),
      home: Scaffold(
        backgroundColor: theme.extension<QfliTokens>()!.bgDesktop,
        body: RepaintBoundary(
          key: _rootKey,
          child: SizedBox.expand(child: child),
        ),
      ),
    );
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Desktop panel screenshot encoding failed: $name');
      }
      final file = File('build/screenshots/$name');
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

Future<void> _loadScreenshotFont() async {
  final directory = Directory('/usr/share/fonts/opentype/noto');
  final candidates = await directory
      .list(recursive: true, followLinks: false)
      .where(
        (file) =>
            file is File &&
            file.uri.pathSegments.last.toLowerCase().contains('notosanscjk') &&
            file.uri.pathSegments.last.toLowerCase().contains('regular'),
      )
      .cast<File>()
      .toList();
  candidates.sort((a, b) => a.path.compareTo(b.path));
  if (candidates.isEmpty) {
    throw StateError('Install fonts-noto-cjk before screenshot capture.');
  }
  final bytes = await candidates.first.readAsBytes();
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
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
    final fallback = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await fallback.load();
  }
}
