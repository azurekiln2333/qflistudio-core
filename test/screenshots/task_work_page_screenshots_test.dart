// 手机一件事工作页（TaskWorkPage）的截图捕获。
//
// 补整界面截图的手机竖屏缺口：workbench_screenshots_test 三视口全是
// desktop / tablet，没有手机形态整页；conversation_timeline_screenshots_test
// 有手机视口但只覆盖会话时间线一个界面。本文件用真实 TaskWorkPage 接
// FakeHarnessHost，捕获 390x844 手机视口的对话页签与四个页签的诚实空态，
// 并附 1440x900 宽屏对照。
//
// 沿用仓库现有截图启用契约：环境变量 QFLI_SCREENSHOTS=1 时在 CI 里捕获，
// 否则整组跳过（与 workbench_screenshots_test / conversation_timeline 一致）。
// 输出用既有 build/screenshots/ 目录与 PNG 命名习惯。只新增本文件，不改
// TaskWorkPage 实现、p12 功能测试、p13 桌面截图文件或 workflow。截图仅由
// GitHub Actions 生成，不在本机运行。
//
// 本地不执行测试（cloud-only 约定），这些用例交给云端 CI。全文件不用
// `pumpAndSettle()`（界面有不确定转圈），统一用 [_settle] 推进固定帧数。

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

  testWidgets(
    'captures the phone conversation tab and the four tabs',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      // 手机竖屏：本次补的核心视口。
      tester.view.physicalSize = const Size(390, 844);

      final host = _buildHost();
      addTearDown(host.dispose);
      final hub = HarnessHub(
        hosts: [host],
        desktop: false,
        initialHostId: 'local',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pump();
      final handle = await hub.openSession(hub.sessionsOf('local').first);
      await tester.pumpWidget(_wrap(_scene(hub, handle.info)));
      await _settle(tester);

      // 对话页签默认选中，四个页签都在。
      for (final label in ['对话', '试用', '改动', '构建']) {
        expect(find.text(label), findsOneWidget, reason: '$label 页签要在');
      }
      expect(tester.takeException(), isNull);
      await _capture(tester, 'task-work-390x844-conversation.png');

      // 逐个点开试用 / 改动 / 构建，捕获诚实空态。
      for (final tab in ['试用', '改动', '构建']) {
        await tester.tap(find.text(tab));
        await _settle(tester);
        expect(
          find.byKey(ValueKey('task-work-empty-$tab')),
          findsOneWidget,
          reason: '$tab 页签要显示诚实空态',
        );
        expect(tester.takeException(), isNull);
        await _capture(tester, 'task-work-390x844-tab-$tab.png');
      }

      // 回到对话页签，确认四页签状态保留后切回不丢。
      await tester.tap(find.text('对话'));
      await _settle(tester);
      expect(tester.takeException(), isNull);
    },
    skip: !_enabled,
  );

  testWidgets(
    'captures the wide-screen comparison layout',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      // 宽屏对照：对话占主区，四个页签挪到右侧一栏。
      tester.view.physicalSize = const Size(1440, 900);

      final host = _buildHost();
      addTearDown(host.dispose);
      final hub = HarnessHub(
        hosts: [host],
        desktop: false,
        initialHostId: 'local',
      );
      addTearDown(hub.dispose);

      await tester.pumpWidget(_wrap(const SizedBox.shrink()));
      await tester.pump();
      final handle = await hub.openSession(hub.sessionsOf('local').first);
      await tester.pumpWidget(_wrap(_scene(hub, handle.info)));
      await _settle(tester);

      // 宽屏右栏默认落在第一个辅助页签（试用），显示诚实空态。
      expect(
        find.byKey(const ValueKey('task-work-empty-试用')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await _capture(tester, 'task-work-1440x900-wide.png');
    },
    skip: !_enabled,
  );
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
  child: SafeArea(
    child: TaskWorkPage(hub: hub, session: session),
  ),
);

Widget _wrap(Widget child) => MaterialApp(
  theme: AppTheme.light,
  locale: const Locale('zh', 'CN'),
  supportedLocales: StudioLocalizations.supportedLocales,
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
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
