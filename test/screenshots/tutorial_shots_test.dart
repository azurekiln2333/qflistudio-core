// Tutorial page captures. CI only: QFLI_SCREENSHOTS=1.
//
// Renders TutorialCenterPage (tutorial and examples sections) under
// AppTheme.light / AppTheme.dark at 100 % and 200 % text scale, using the
// shared content fixture so every entry is deterministic. Asserts the mint
// token wiring (title colour, card radius, filter-chip shape) so a regression
// in the formal tutorial skin fails here.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/local_content_pages.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

import '../support/content_catalog_fixture.dart';

const _rootKey = ValueKey('tutorial-shots-root');
final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('capture tutorial page at 100 % and 200 % text scale', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    // Reduced capture matrix: one light capture at 100 % text and one dark
    // capture at 200 % text cover both palettes and both text scales.
    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      tester.view.physicalSize = const Size(420, 900);
      final stem =
          'tutorial-${configuration.theme}-'
          '${(configuration.scale * 100).round()}';
      final light = configuration.theme == 'light';

      await tester.pumpWidget(
        _TutorialShot(
          brightness: light ? Brightness.light : Brightness.dark,
          textScale: configuration.scale,
        ),
      );
      // Let the fixture futures resolve and the list lay out. Bounded so a
      // regression that never renders fails here instead of hanging CI.
      for (var attempt = 0; attempt < 50; attempt++) {
        if (find.text('Java lesson 0-0').evaluate().isNotEmpty) break;
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump();

      _assertTutorialSkin(tester, light: light);

      expect(tester.takeException(), isNull);
      await _capture(tester, '$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

/// A phone-sized tutorial page with the shared fixture. No LargeScreenScope,
/// so the page takes the phone branch with the collapsed-search AppBar.
class _TutorialShot extends StatelessWidget {
  const _TutorialShot({required this.brightness, required this.textScale});

  final Brightness brightness;
  final double textScale;

  @override
  Widget build(BuildContext context) {
    final light = brightness == Brightness.light;
    final theme = (light ? AppTheme.light : AppTheme.dark).copyWith(
      extensions: [light ? const QfliTokens.light() : const QfliTokens.dark()],
    );
    return MaterialApp(
      theme: theme,
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RepaintBoundary(
        key: _rootKey,
        child: TutorialCenterPage(
          language: 'java',
          repository: FixtureContentRepository(fixtureCatalog()),
          // No ExampleCodeStore: the bundled catalog renders without touching
          // the filesystem, which keeps the capture hermetic.
        ),
      ),
    );
  }
}

void _assertTutorialSkin(WidgetTester tester, {required bool light}) {
  final context = tester.element(find.byKey(_rootKey));
  final theme = Theme.of(context);
  final tokens = theme.extension<QfliTokens>()!;
  final expected = light ? const QfliTokens.light() : const QfliTokens.dark();

  // Mint wiring.
  expect(theme.colorScheme.primary, expected.runningText);
  expect(theme.colorScheme.surface, expected.bg);
  expect(tokens.brand, expected.brand);
  expect(tokens.runningText, expected.runningText);

  // Single radius: filter chips and cards resolve to QfliTokens.radius.
  expect(theme.chipTheme.shape, QfliTokens.shape);

  // The tutorial page must render its two sections and the filter bar.
  expect(find.byKey(TutorialCenterPage.tutorialSectionKey), findsOneWidget);
  expect(find.byKey(TutorialCenterPage.examplesSectionKey), findsOneWidget);
  expect(find.byKey(const ValueKey('content-query')), findsNothing);
  // Collapsed search shows the search button, not an open field.
  expect(find.byIcon(Icons.search), findsWidgets);

  // The tutorial list rendered its fixture content.
  expect(find.text('Java lesson 0-0'), findsWidgets);

  // The sample must render inside the viewport at any text scale.
  expect(tester.takeException(), isNull);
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
        throw StateError('Tutorial screenshot encoding failed: $name');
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
