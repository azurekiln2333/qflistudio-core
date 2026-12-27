// Opt-in real-widget captures. CI only: QFLI_SCREENSHOTS=1.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _rootKey = ValueKey('settings-screenshot-root');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Directory? root;
  PathProviderPlatform? previousPaths;
  StudioProfile? previousProfile;

  setUpAll(() async {
    if (!_enabled) return;
    root = await Directory.systemTemp.createTemp('qfli-settings-shots-');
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
    await AppPaths.storageDirectory();
    await _loadFonts();
  });

  tearDownAll(() async {
    if (!_enabled) return;
    StudioProfile.current = previousProfile;
    PathProviderPlatform.instance = previousPaths!;
    if (root != null && root!.existsSync()) {
      await root!.delete(recursive: true);
    }
  });

  testWidgets('capture settings page in light, dark, and 200% font', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);

    const viewports = <({String name, Size size})>[
      (name: 'phone-390x844', size: Size(390, 844)),
      (name: 'desktop-1440x900', size: Size(1440, 900)),
    ];

    for (final viewport in viewports) {
      for (final brightness in ['light', 'dark']) {
        for (final fontScale in [1.0, 2.0]) {
          final stem =
              '${viewport.name}-$brightness'
              '${fontScale == 2.0 ? '-font200' : ''}';
          await _captureScene(
            tester,
            viewport: viewport,
            brightness: brightness,
            fontScale: fontScale,
            stem: stem,
          );
        }
      }
    }
  }, skip: !_enabled);
}

Future<void> _captureScene(
  WidgetTester tester, {
  required ({String name, Size size}) viewport,
  required String brightness,
  required double fontScale,
  required String stem,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport.size;
  tester.platformDispatcher.textScaleFactorTestValue = fontScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final isDesktop = viewport.size.width >= 720;
  final settings = SettingsStore();
  final shell = isDesktop ? LargeScreenController() : null;
  addTearDown(() {
    settings.dispose();
    shell?.dispose();
  });

  final theme = brightness == 'dark' ? AppTheme.dark : AppTheme.light;

  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      locale: const Locale('zh', 'CN'),
      home: RepaintBoundary(
        key: _rootKey,
        child: isDesktop
            ? LargeScreenScope(
                controller: shell!,
                child: SettingsPage(settings: settings, showAi: false),
              )
            : SettingsPage(settings: settings, showAi: false),
      ),
    ),
  );
  await _boundedSettle(tester);

  // Verify the settings page rendered.
  expect(find.byType(SettingsPage), findsOneWidget);
  expect(find.text('外观与体验'), findsOneWidget);
  expect(tester.takeException(), isNull);

  await _capture(tester, 'settings-$stem.png');
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _boundedSettle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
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

Future<void> _loadFonts() async {
  final directory = Directory('/usr/share/fonts/opentype/noto');
  if (!directory.existsSync()) return;
  final candidates = await directory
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
  if (candidates.isEmpty) return;
  final bytes = await candidates.first.readAsBytes();
  for (final family in ['NotoSansCJK', 'Roboto']) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => p.join(root, 'tmp');
}
