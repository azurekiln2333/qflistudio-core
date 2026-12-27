// 工具页薄荷样式的截图捕获。环境变量 QFLI_SCREENSHOTS=1 时在 CI 里捕获，
// 否则整组跳过。
//
// 一个界面两张：浅色 100% 和深色 200%，命名 tools-{light-100,dark-200}.png。
//
// 动画只 pump 固定帧，不用 pumpAndSettle。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/tools/tool_state_store.dart';
import 'package:qfli_studio_core/widgets/tools_browser.dart';

const _rootKey = ValueKey('tools-screenshot-root');
final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('captures the tools page in light at 100% and dark at 200%', (
    tester,
  ) async {
    tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    // 浅色 100% 与深色 200% 两张。
    for (final light in <bool>[true, false]) {
      final brightness = light ? Brightness.light : Brightness.dark;
      final scale = light ? 1.0 : 2.0;
      final stem = 'tools-${light ? 'light' : 'dark'}-${(scale * 100).round()}';
      tester.view.physicalSize = Size(360, light ? 560 : 720);
      final store = _store();
      await store.load();
      await store.toggleFavorite('builtin:Base64');
      await store.recordRecent('builtin:Base64');
      await store.recordRecent('builtin:终端');
      await tester.pumpWidget(_frame(brightness, scale, _browserScene(store)));
      // 固定两帧：首帧布局 + 一帧绘制。不 pumpAndSettle。
      await tester.pump();
      expect(tester.takeException(), isNull);
      await _capture(tester, stem);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, skip: !_enabled);
}

ToolStateStore _store() =>
    ToolStateStore(backend: LocalMemoryBackend(), flushDelay: Duration.zero);

List<ToolsBrowserSection> _sections() => <ToolsBrowserSection>[
  ToolsBrowserSection(
    title: '快捷入口',
    icon: Icons.widgets_outlined,
    entries: <ToolsBrowserEntry>[
      ToolsBrowserEntry(
        id: 'builtin:终端',
        icon: Icons.terminal,
        title: '终端',
        subtitle: '在本机沙盒中运行命令',
        description: '在本机沙盒中运行命令',
        onTap: () {},
      ),
    ],
  ),
  ToolsBrowserSection(
    title: '通用',
    icon: Icons.build_outlined,
    entries: <ToolsBrowserEntry>[
      ToolsBrowserEntry(
        id: 'builtin:Base64',
        icon: Icons.password_outlined,
        title: 'Base64',
        subtitle: 'Base64',
        description: '标准与 URL-safe 字母表编解码',
        builder: (_) => const SizedBox.shrink(),
      ),
      ToolsBrowserEntry(
        id: 'builtin:正则测试',
        icon: Icons.find_replace_outlined,
        title: '正则测试',
        subtitle: '正则测试',
        description: '正则匹配、捕获分组与匹配位置',
        builder: (_) => const SizedBox.shrink(),
      ),
      ToolsBrowserEntry(
        id: 'builtin:颜色转换',
        icon: Icons.palette_outlined,
        title: '颜色转换',
        subtitle: '颜色转换',
        description: '#AARRGGBB / RGB / HSL 互转',
        builder: (_) => const SizedBox.shrink(),
      ),
    ],
  ),
];

/// 完整工具页：手机顶栏（标题 + 搜索按钮）、最近使用、两个分组、卡片网格。
///
/// CustomScrollView 需要固定高度：截图帧的 RepaintBoundary 高度无界时
/// SliverFillRemaining 会触发 unbounded-height 断言。包一个固定高度盒子。
Widget _browserScene(ToolStateStore store) {
  return SizedBox(
    height: 520,
    child: ToolsBrowser(state: store, isMainApp: false, sections: _sections()),
  );
}

/// 单场景捕获帧：手机顶栏 + 一个 RepaintBoundary，铺满手机宽度的页面。
Widget _frame(Brightness brightness, double scale, Widget child) {
  final light = brightness == Brightness.light;
  final tokens = light ? const QfliTokens.light() : const QfliTokens.dark();
  final theme = (light ? AppTheme.light : AppTheme.dark).copyWith(
    extensions: [tokens],
  );
  return MaterialApp(
    theme: theme,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            '工具',
            style: TextStyle(
              color: tokens.runningText,
              fontWeight: FontWeight.w600,
            ),
          ),
          actions: [
            IconButton(onPressed: () {}, icon: const Icon(Icons.search)),
          ],
        ),
        body: RepaintBoundary(
          key: _rootKey,
          child: SafeArea(child: child),
        ),
      ),
    ),
  );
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
