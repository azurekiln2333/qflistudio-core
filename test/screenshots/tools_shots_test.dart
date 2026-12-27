// 工具页薄荷样式的截图捕获。环境变量 QFLI_SCREENSHOTS=1 时在 CI 里捕获，
// 否则整组跳过。
//
// 每个场景独立一张 PNG：单 RepaintBoundary，注入一个完整工具页场景，
// 维度为 亮 × 100、亮 × 200、暗 × 100、暗 × 200 四组合，命名
// tools-<scene>-{light,dark}-{100,200}.png。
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
import 'package:qfli_studio_core/widgets/tool_widgets.dart';
import 'package:qfli_studio_core/widgets/tools_browser.dart';

const _rootKey = ValueKey('tools-screenshot-root');
final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets(
    'captures the tools page states in light/dark at 100% and 200% text',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;

      for (final brightness in [Brightness.light, Brightness.dark]) {
        for (final scale in [1.0, 2.0]) {
          final combo =
              '${brightness.name}-${(scale * 100).toStringAsFixed(0)}';
          for (final scene in _scenes) {
            tester.view.physicalSize = Size(
              360,
              scale >= 2.0 ? 640 : 560,
            );
            await scene.mount(tester, brightness, scale);
            // 固定两帧：首帧布局 + 一帧绘制。不 pumpAndSettle。
            await tester.pump();
            expect(tester.takeException(), isNull);
            await _capture(tester, '${scene.name}-$combo');
            await scene.dispose(tester);
          }
        }
      }
    },
    skip: !_enabled,
  );
}

/// 一个被捕获的工具页场景。
class _Scene {
  const _Scene(this.name, this._mount);

  /// 场景名：用于文件名 <scene> 段。
  final String name;

  final Future<void> Function(WidgetTester, Brightness, double) _mount;

  Future<void> mount(WidgetTester tester, Brightness brightness, double scale) =>
      _mount(tester, brightness, scale);

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
  }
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

/// 完整工具页：搜索框、最近使用、两个分组、卡片网格。
///
/// CustomScrollView 需要固定高度：截图帧的 RepaintBoundary 高度无界时
/// SliverFillRemaining 会触发 unbounded-height 断言。包一个固定高度盒子。
Widget _browserScene(ToolStateStore store) {
  return SizedBox(
    height: 520,
    child: ToolsBrowser(state: store, isMainApp: false, sections: _sections()),
  );
}

/// 单卡大字号场景：验证 200% 字号下卡片仍然完整。
///
/// ToolCard 内部用 Spacer，需要固定高度。两张卡各给一个高度盒子。
Widget _cardScene() {
  return const Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SizedBox(
        height: 176,
        child: ToolCard(
          icon: Icons.terminal,
          title: '终端',
          description: '在本机沙盒中运行命令',
          onTap: _noop,
        ),
      ),
      SizedBox(height: 14),
      SizedBox(
        height: 176,
        child: ToolCard(
          icon: Icons.palette_outlined,
          title: '颜色转换',
          description: '#AARRGGBB / RGB / HSL 互转',
          onTap: _noop,
          isFavorite: true,
          onToggleFavorite: _noop,
        ),
      ),
    ],
  );
}

void _noop() {}

final List<_Scene> _scenes = [
  // 标准卡片网格：搜索框 + 最近使用 + 两个分组。
  _Scene('grid', (tester, brightness, scale) async {
    final store = _store();
    await store.load();
    await store.toggleFavorite('builtin:Base64');
    await store.recordRecent('builtin:Base64');
    await store.recordRecent('builtin:终端');
    await tester.pumpWidget(
      _frame(brightness, scale, _browserScene(store)),
    );
  }),
  // 紧凑行显示。
  _Scene('compact', (tester, brightness, scale) async {
    final store = _store();
    await store.load();
    await store.setDensity(ToolCardDensity.compact);
    await tester.pumpWidget(
      _frame(brightness, scale, _browserScene(store)),
    );
  }),
  // 大字号单卡：标题、描述、收藏按钮齐全。
  _Scene('card', (tester, brightness, scale) async {
    await tester.pumpWidget(_frame(brightness, scale, _cardScene()));
  }),
];

/// 单场景捕获帧：一个 RepaintBoundary，铺满手机宽度的页面。
Widget _frame(Brightness brightness, double scale, Widget child) {
  final light = brightness == Brightness.light;
  final theme = (light ? AppTheme.light : AppTheme.dark).copyWith(
    extensions: [light ? const QfliTokens.light() : const QfliTokens.dark()],
  );
  return MaterialApp(
    theme: theme,
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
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
      final file = File('build/screenshots/tools-$name.png');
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
