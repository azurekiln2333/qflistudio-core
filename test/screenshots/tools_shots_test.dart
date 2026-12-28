// 工具页薄荷正式样式的截图捕获，给所有者过目后再合并。环境变量
// QFLI_SCREENSHOTS=1 时在 CI 里捕获，否则整组跳过。
//
// 渲染真实入口 [FunctionsTab]，不是手搓的占位场景。三个尺寸浅色各一张：
//   - 手机 390×844：手机顶栏（标题 + 搜索按钮）+ 工具网格。
//   - 电脑 1360×860 与 1200×860：大屏布局（顶部标题 + 宽屏网格），右栏收起
//     的窗口宽度 1200 也在内，对齐所有者平时看到的样子。
//
// 动画只 pump 固定帧，不用 pumpAndSettle。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/pages/quick_tools_page.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/tools/tool_audience.dart';

const _rootKey = ValueKey('tools-screenshot-root');
final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('captures the tools page in light on phone and desktop sizes', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    // 每个尺寸：宽、高、是否电脑布局、文件名主干。
    const scenes = <(double, double, bool, String)>[
      (390, 844, false, 'tools-mobile-390x844'),
      (1360, 860, true, 'tools-desktop-1360x860'),
      (1200, 860, true, 'tools-desktop-1200x860'),
    ];
    for (final (width, height, desktop, stem) in scenes) {
      tester.view.physicalSize = Size(width, height);
      await tester.pumpWidget(_frame(desktop: desktop, width: width));
      // 固定两帧：首帧布局 + 一帧绘制。不 pumpAndSettle。
      await tester.pump();
      expect(tester.takeException(), isNull);
      await _capture(tester, stem);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

/// 单场景捕获帧：浅色主题下的真实工具页 [FunctionsTab]。
///
/// 手机直接渲染（无 LargeScreenScope → 手机顶栏布局）。电脑包一个
/// [LargeScreenScope] 让 FunctionsTab 走大屏布局（顶部标题 + 宽屏网格）。
/// 包一个主程序的 [ToolScope]，让页面显示主程序才有的移植工具和分类筛选，
/// 和所有者打开工具页看到的同一套入口。
Widget _frame({required bool desktop, required double width}) {
  const tokens = QfliTokens.light();
  final theme = AppTheme.light.copyWith(extensions: [tokens]);
  const tab = ToolScope(
    isMainApp: true,
    child: FunctionsTab(onOpenTerminal: _noop),
  );
  final Widget body = desktop
      ? LargeScreenScope(
          controller: LargeScreenController(),
          formFactor: AppFormFactor.desktop,
          child: tab,
        )
      : tab;
  return MaterialApp(
    theme: theme,
    home: RepaintBoundary(
      key: _rootKey,
      child: SafeArea(child: body),
    ),
  );
}

void _noop() {}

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
        throw StateError('Tools screenshot encoding failed: $name');
      }
      final file = File('build/screenshots/$name.png');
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
