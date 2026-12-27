// 我的页（ProfileTab）截图捕获。环境变量 QFLI_SCREENSHOTS=1 时在 CI 里
// 捕获，否则整组跳过。
//
// 按派工单第 6 条，每界面只截两张：浅色 100% 和深色 200%，命名
// profile-{light,dark}-{100,200}.png。
//
// 页面里的 RefreshIndicator 和头像加载 Future 不会 settle，只 pump 固定
// 帧，不用 pumpAndSettle。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/pages/profile_page.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/settings_section.dart';

const _rootKey = ValueKey('profile-screenshot-root');
final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StudioProfile? previousProfile;

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  setUp(() {
    previousProfile = StudioProfile.current;
    StudioProfile.current = const StudioProfile(
      id: 'profile-shots',
      appTitle: 'ProfileStudio',
      productKey: 'profile-shots',
      templates: [],
      isOffline: true,
    );
  });

  tearDown(() {
    StudioProfile.current = previousProfile;
  });

  testWidgets('capture profile tab light 100% and dark 200%', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      tester.view.physicalSize = const Size(480, 960);
      final stem =
          'profile-${configuration.theme}-${(configuration.scale * 100).round()}';

      await tester.pumpWidget(
        _ProfileFrame(
          brightness: configuration.theme == 'light'
              ? Brightness.light
              : Brightness.dark,
          textScale: configuration.scale,
        ),
      );
      // 固定帧：首帧布局 + 两帧绘制。不 pumpAndSettle，RefreshIndicator
      // 的动画会永不 settle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      _assertProfileTheme(tester, configuration.theme == 'light');

      expect(tester.takeException(), isNull);
      await _capture(tester, '$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

/// 我的页捕获帧：真实 ProfileTab，注入离线 StudioProfile。
class _ProfileFrame extends StatelessWidget {
  const _ProfileFrame({required this.brightness, required this.textScale});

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
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      locale: const Locale('zh', 'CN'),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: RepaintBoundary(
          key: _rootKey,
          child: ProfileTab(
            auth: AuthStore(),
            settings: SettingsStore(),
            store: ProjectStore(),
          ),
        ),
      ),
    );
  }
}

void _assertProfileTheme(WidgetTester tester, bool isLight) {
  final context = tester.element(find.byKey(_rootKey));
  final tokens = Theme.of(context).extension<QfliTokens>()!;
  final expected = isLight ? const QfliTokens.light() : const QfliTokens.dark();

  // 主题必须带薄荷 token。
  expect(tokens.brand, expected.brand);
  expect(Theme.of(context).colorScheme.primary, expected.brand);
  expect(Theme.of(context).cardTheme.shape, QfliTokens.shape);

  // 手机顶栏标题用 running 字色，22/28 w600。
  final title = tester.widget<Text>(
    find.descendant(of: find.byType(AppBar), matching: find.text('我的')),
  );
  expect(title.style?.color, tokens.runningText);
  expect(title.style?.fontSize, 22);
  expect(title.style?.fontWeight, FontWeight.w600);

  // 分段列表整块 8 圆角，组标题用 mute。
  final section = tester.widget<SettingsSection>(
    find.widgetWithText(SettingsSection, '本机记录'),
  );
  expect(section.cardShape, isNull); // 默认就是 QfliTokens.shape
  final sectionTitle = tester.widget<Text>(find.text('本机记录'));
  expect(sectionTitle.style?.color, tokens.mute);

  // 本机记录分组一定显示。
  expect(find.text('本机记录'), findsOneWidget);
  expect(find.text('本地统计'), findsOneWidget);
  expect(find.text('本地审计'), findsOneWidget);

  expect(tester.takeException(), isNull);
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_enabled) {
    throw StateError('Set QFLI_SCREENSHOTS=1 to capture screenshots.');
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Profile screenshot encoding failed: $name');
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
}
