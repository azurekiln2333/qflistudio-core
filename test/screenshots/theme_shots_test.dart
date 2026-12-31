// Theme token and glass-effect captures. CI only: QFLI_SCREENSHOTS=1.
//
// Renders a minimal MD3 control sample under AppTheme.light / AppTheme.dark,
// plus QfliGlass in enabled and disabled states, at 100 % and 200 % text
// scale. Asserts every visible colour, radius and opacity against QfliTokens
// so a regression in the mint palette or the single-radius rule fails here.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_glass.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

const _rootKey = ValueKey('theme-shots-root');
final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('capture theme samples at 100 % and 200 % text scale', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'light', scale: 2.0),
      (theme: 'dark', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      tester.view.physicalSize = const Size(800, 1200);
      final stem =
          'theme-${configuration.theme}-${(configuration.scale * 100).round()}';

      await tester.pumpWidget(
        _ThemeSample(
          brightness: configuration.theme == 'light'
              ? Brightness.light
              : Brightness.dark,
          textScale: configuration.scale,
        ),
      );
      await tester.pumpAndSettle();

      _assertTheme(
        tester,
        brightness: configuration.theme == 'light'
            ? Brightness.light
            : Brightness.dark,
      );

      expect(tester.takeException(), isNull);
      await _capture(tester, '$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

/// A compact MD3 control sample that fits inside 800x1200 at 200 %.
///
/// Shows: AppBar, primary / tonal / outlined buttons, FilterChip, Switch,
/// Card, search field, NavigationBar, and QfliGlass in both states.
class _ThemeSample extends StatelessWidget {
  const _ThemeSample({required this.brightness, required this.textScale});

  final Brightness brightness;
  final double textScale;

  @override
  Widget build(BuildContext context) {
    final theme = brightness == Brightness.light
        ? AppTheme.light
        : AppTheme.dark;
    return MaterialApp(
      theme: theme,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        appBar: AppBar(title: const Text('Theme')),
        body: RepaintBoundary(
          key: _rootKey,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Brand row: one primary button, one tonal, one outlined.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: () {},
                      child: const Text('Primary'),
                    ),
                    FilledButton.tonal(
                      onPressed: () {},
                      child: const Text('Tonal'),
                    ),
                    OutlinedButton(
                      onPressed: () {},
                      child: const Text('Outline'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Selection and state.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Selected'),
                      selected: true,
                      onSelected: (_) {},
                    ),
                    FilterChip(
                      label: const Text('Idle'),
                      selected: false,
                      onSelected: (_) {},
                    ),
                    Switch(value: true, onChanged: (_) {}),
                    Switch(value: false, onChanged: (_) {}),
                  ],
                ),
                const SizedBox(height: 16),
                // Card with text and search field.
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Card title',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Body text at 100 % or 200 % scale.',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 12),
                        const TextField(
                          decoration: InputDecoration(
                            labelText: 'Search',
                            prefixIcon: Icon(Icons.search),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Glass bar enabled and disabled side by side.
                Text(
                  'Glass bar',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                const Row(
                  children: [
                    Expanded(
                      child: QfliGlass(
                        role: QfliGlassRole.bar,
                        enabled: true,
                        child: SizedBox(
                          height: 48,
                          child: Center(child: Text('Enabled')),
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: QfliGlass(
                        role: QfliGlassRole.bar,
                        enabled: false,
                        child: SizedBox(
                          height: 48,
                          child: Center(child: Text('Disabled')),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // Glass overlay enabled and disabled.
                Text(
                  'Glass overlay',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                const Row(
                  children: [
                    Expanded(
                      child: QfliGlass(
                        role: QfliGlassRole.overlay,
                        enabled: true,
                        borderRadius: QfliTokens.radiusAll,
                        showTopBorder: false,
                        child: SizedBox(
                          height: 64,
                          child: Center(child: Text('Enabled')),
                        ),
                      ),
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: QfliGlass(
                        role: QfliGlassRole.overlay,
                        enabled: false,
                        borderRadius: QfliTokens.radiusAll,
                        showTopBorder: false,
                        child: SizedBox(
                          height: 64,
                          child: Center(child: Text('Disabled')),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: NavigationBar(
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.folder_outlined),
              label: 'Projects',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}

void _assertTheme(WidgetTester tester, {required Brightness brightness}) {
  final context = tester.element(find.byKey(_rootKey));
  final theme = Theme.of(context);
  final tokens = theme.extension<QfliTokens>()!;
  final expected = brightness == Brightness.light
      ? const QfliTokens.light()
      : const QfliTokens.dark();

  // Colour roles.
  // Primary is the readable green for text and icons; fills take the brand,
  // with white on it.
  expect(theme.colorScheme.primary, expected.runningText);
  expect(
    theme.colorScheme.onPrimary,
    brightness == Brightness.light ? expected.card : expected.bg,
  );
  expect(theme.colorScheme.secondaryContainer, expected.tonal);
  expect(theme.colorScheme.onSecondaryContainer, expected.onTonal);
  expect(theme.colorScheme.surface, expected.bg);
  expect(theme.colorScheme.onSurface, expected.ink);
  expect(theme.colorScheme.onSurfaceVariant, expected.mute);
  expect(theme.colorScheme.error, expected.errorText);

  // Single radius: every rounded widget uses QfliTokens.shape / radiusAll.
  expect(theme.cardTheme.shape, QfliTokens.shape);
  expect(theme.dialogTheme.shape, QfliTokens.shape);
  expect(theme.bottomSheetTheme.shape, QfliTokens.shapeTop);
  expect(theme.inputDecorationTheme.border, isA<OutlineInputBorder>());
  expect(
    (theme.inputDecorationTheme.border! as OutlineInputBorder).borderRadius,
    QfliTokens.radiusAll,
  );
  expect(theme.filledButtonTheme.style?.shape?.resolve({}), QfliTokens.shape);
  expect(theme.outlinedButtonTheme.style?.shape?.resolve({}), QfliTokens.shape);
  expect(theme.iconButtonTheme.style?.shape?.resolve({}), QfliTokens.shape);
  expect(theme.chipTheme.shape, QfliTokens.shape);

  // Glass parameters.
  expect(tokens.glassNavOpacity, expected.glassNavOpacity);
  expect(tokens.glassSheetOpacity, expected.glassSheetOpacity);
  expect(tokens.glassSigma, expected.glassSigma);

  // Glass widgets are present and reflect the requested enabled state.
  expect(find.byType(QfliGlass), findsNWidgets(4));
  final glassBars = tester
      .widgetList<QfliGlass>(
        find.byWidgetPredicate(
          (widget) => widget is QfliGlass && widget.role == QfliGlassRole.bar,
        ),
      )
      .toList();
  expect(glassBars.map((bar) => bar.enabled), [true, false]);
  final glassOverlays = tester
      .widgetList<QfliGlass>(
        find.byWidgetPredicate(
          (widget) =>
              widget is QfliGlass && widget.role == QfliGlassRole.overlay,
        ),
      )
      .toList();
  expect(glassOverlays.map((overlay) => overlay.enabled), [true, false]);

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
        throw StateError('Theme screenshot encoding failed: $name');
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
