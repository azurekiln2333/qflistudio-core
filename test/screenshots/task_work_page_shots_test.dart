// 一件事工作页（TaskWorkPage）的截图捕获。
//
// 只露有真实数据的页签：对话。试用、改动、构建的契约在
// 12-26-workbench-p1-loop 未定，页面不显示它们，截图里也不出现这些入口或
// 编造的进度。浅色、深色各在字号 100% 和 200% 下捕获手机 390x844 视口，
// 另附 1440x900 宽屏对照。
//
// 沿用仓库现有截图启用契约：环境变量 QFLI_SCREENSHOTS=1 时在 CI 里捕获，
// 否则整组跳过。输出用既有 build/screenshots/ 目录与 PNG 命名习惯。截图
// 只由 GitHub Actions 生成，不在本机运行。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/harness/ui/task_work_page.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

import '../support/fake_harness_host.dart';

final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _screenshotRoot = ValueKey('task-work-screenshot-root');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('captures the conversation tab in both palettes and scales', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    const configurations = <({String palette, double scale})>[
      (palette: 'light', scale: 1.0),
      (palette: 'light', scale: 2.0),
      (palette: 'dark', scale: 1.0),
      (palette: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      tester.view.physicalSize = const Size(390, 844);
      final stem =
          'task-work-390x844-${configuration.palette}-'
          '${(configuration.scale * 100).round()}';

      final host = _buildHost();
      addTearDown(host.dispose);
      final hub = HarnessHub(
        hosts: [host],
        desktop: false,
        initialHostId: 'local',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(
        _wrap(
          const SizedBox.shrink(),
          palette: configuration.palette,
          scale: configuration.scale,
        ),
      );
      await tester.pump();
      final handle = await hub.openSession(hub.sessionsOf('local').first);
      await tester.pumpWidget(
        _wrap(
          _scene(hub, handle.info),
          palette: configuration.palette,
          scale: configuration.scale,
        ),
      );
      await _settle(tester);

      // 唯一有真实数据的页签是对话；试用/改动/构建不露入口，不画页签栏。
      expect(find.byType(TabBar), findsNothing);
      for (final tab in ['试用', '改动', '构建']) {
        expect(find.text(tab), findsNothing, reason: '$tab 页签不露入口');
      }
      expect(find.byKey(const ValueKey('task-work-open-terminal')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _capture(tester, '$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);

  testWidgets('captures the wide-screen comparison layout', (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    // 宽屏对照：对话占主区。
    tester.view.physicalSize = const Size(1440, 900);

    final host = _buildHost();
    addTearDown(host.dispose);
    final hub = HarnessHub(
      hosts: [host],
      desktop: false,
      initialHostId: 'local',
    );
    addTearDown(hub.dispose);

    await tester.pumpWidget(_wrap(const SizedBox.shrink(), palette: 'light'));
    await tester.pump();
    final handle = await hub.openSession(hub.sessionsOf('local').first);
    await tester.pumpWidget(
      _wrap(_scene(hub, handle.info), palette: 'light'),
    );
    await _settle(tester);

    expect(find.byType(TabBar), findsNothing);
    expect(tester.takeException(), isNull);
    await _capture(tester, 'task-work-1440x900-light-100.png');
  }, skip: !_enabled);
}

FakeHarnessHost _buildHost() => FakeHarnessHost(
  id: 'local',
  label: '本机',
  kind: HarnessHostKind.local,
  initialSessions: [
    fakeSession(
      hostId: 'local',
      id: 'l1',
      providerId: 'claude',
      title: '改首页配色',
      status: HarnessSessionStatus.working,
      cwd: 'D:/proj/alpha',
    ),
  ],
);

Widget _scene(HarnessHub hub, HarnessSessionInfo session) => RepaintBoundary(
  key: _screenshotRoot,
  child: SafeArea(child: TaskWorkPage(hub: hub, session: session)),
);

Widget _wrap(Widget child, {String palette = 'light', double scale = 1.0}) =>
    MaterialApp(
      theme: palette == 'light' ? AppTheme.light : AppTheme.dark,
      locale: const Locale('zh', 'CN'),
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, home) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: home!,
      ),
      home: Scaffold(body: child),
    );

/// 推进固定帧数，代替会一直转圈的 `pumpAndSettle()`。
Future<void> _settle(WidgetTester tester) async {
  for (var frame = 0; frame < 10; frame++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  expect(tester.takeException(), isNull, reason: 'Before capture: $name');
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_screenshotRoot),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Task-work screenshot encoding failed: $name');
      }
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

Future<void> _loadScreenshotFont() async {
  final candidates = await Directory('/usr/share/fonts/opentype/noto')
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
  if (candidates.isEmpty) {
    throw StateError('Install fonts-noto-cjk before screenshot capture.');
  }
  // Material typography defaults to Roboto on Linux. Supply real CJK glyphs
  // under that family, matching the other screenshot suites.
  for (final family in ['NotoSansCJK', 'Roboto']) {
    final loader = FontLoader(family)
      ..addFont(
        candidates.first.readAsBytes().then(
          (bytes) => ByteData.sublistView(bytes),
        ),
      );
    await loader.load();
  }
}
