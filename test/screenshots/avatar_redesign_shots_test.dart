// 项目头像无文字改造、同心圆角五段环、右对齐小圆环与语言吉祥物贴纸的
// 视觉回归截图测试。设置 QFLI_SCREENSHOTS=1 时输出到 build/screenshots/。

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/shell/workbench_chrome.dart';
import 'package:qfli_studio_core/shell/workbench_sidebar.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/project_row.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

const _rootKey = ValueKey('avatar-redesign-shot-root');
final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets(
    'captures avatar, concentric ring, mascot, table, and sidebar screenshots',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 2;

      for (final brightness in [Brightness.light, Brightness.dark]) {
        // 1) Avatars + concentric rounded-square rings + all 8 mascots + Lua.
        tester.view.physicalSize = const Size(1680, 1080);
        await tester.pumpWidget(_frame(brightness, const _AvatarMascotSheet()));
        await _precacheMascots(tester);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _capture(tester, 'avatar-redesign-grid-${brightness.name}');

        // 2) Surfaces: phone ProjectRow, desktop WorkbenchSidebar, DesktopProjectTable.
        tester.view.physicalSize = const Size(2200, 1240);
        await tester.pumpWidget(_frame(brightness, const _SurfacesSheet()));
        await _precacheMascots(tester);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _capture(tester, 'avatar-redesign-surfaces-${brightness.name}');
      }
    },
    skip: !_enabled,
  );
}

Widget _frame(Brightness brightness, Widget child) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: brightness == Brightness.light
        ? ThemeMode.light
        : ThemeMode.dark,
    themeAnimationDuration: Duration.zero,
    home: Scaffold(
      body: RepaintBoundary(
        key: _rootKey,
        child: Builder(
          builder: (context) => Container(
            color: qfliTokens(context).bgDesktop,
            padding: const EdgeInsets.all(24),
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _AvatarMascotSheet extends StatelessWidget {
  const _AvatarMascotSheet();

  static const _langs = [
    ('cpp', 'C / C++'),
    ('dart', 'Dart'),
    ('go', 'Go'),
    ('java', 'Java'),
    ('python', 'Python'),
    ('rust', 'Rust'),
    ('sql', 'SQL'),
    ('web', 'Web'),
    ('lua', 'Lua (无贴纸)'),
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final titleStyle = Theme.of(context).textTheme.titleSmall?.copyWith(
      color: tokens.ink,
      fontWeight: FontWeight.w600,
    );
    final labelStyle = Theme.of(
      context,
    ).textTheme.labelSmall?.copyWith(color: tokens.mute);

    Widget card(String title, Widget content) => Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.card,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: titleStyle),
          const SizedBox(height: 12),
          content,
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        card(
          '无文字头像与同心圆角五段环（安静 / 运行 / 等待 / 失败 / 下载 / 小尺寸）',
          Wrap(
            spacing: 20,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _labeled(
                '安静 56',
                labelStyle,
                const ProjectAvatar(projectId: 'p0', name: 'Quiet', size: 56),
              ),
              _labeled(
                '运行 56',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p1',
                  name: 'Run',
                  size: 56,
                  language: 'dart',
                  steps: [
                    StepStatus.done,
                    StepStatus.running,
                    StepStatus.pending,
                    StepStatus.pending,
                    StepStatus.pending,
                  ],
                ),
              ),
              _labeled(
                '等待 56',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p2',
                  name: 'Wait',
                  size: 56,
                  language: 'rust',
                  steps: [
                    StepStatus.done,
                    StepStatus.done,
                    StepStatus.waiting,
                    StepStatus.pending,
                    StepStatus.pending,
                  ],
                ),
              ),
              _labeled(
                '失败 56',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p3',
                  name: 'Fail',
                  size: 56,
                  language: 'cpp',
                  steps: [
                    StepStatus.done,
                    StepStatus.done,
                    StepStatus.failed,
                    StepStatus.pending,
                    StepStatus.pending,
                  ],
                ),
              ),
              _labeled(
                '下载 60%',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p4',
                  name: 'Download',
                  size: 56,
                  language: 'python',
                  downloadProgress: 0.6,
                ),
              ),
              _labeled(
                '自定义图标',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p5',
                  name: 'Custom',
                  size: 56,
                  iconImage: AssetImage('assets/product_icons/studio.png'),
                  language: 'go',
                  steps: [
                    StepStatus.done,
                    StepStatus.running,
                    StepStatus.pending,
                    StepStatus.pending,
                    StepStatus.pending,
                  ],
                ),
              ),
              _labeled(
                '列表 28',
                labelStyle,
                const ProjectAvatar(
                  projectId: 'p6',
                  name: 'Small',
                  size: 28,
                  language: 'web',
                ),
              ),
              _labeled(
                '侧栏 22',
                labelStyle,
                const ProjectAvatar(projectId: 'p7', name: 'Side', size: 22),
              ),
              _labeled(
                '迷你环 16',
                labelStyle,
                const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MiniProgressRing(
                      steps: [
                        StepStatus.done,
                        StepStatus.running,
                        StepStatus.pending,
                        StepStatus.pending,
                        StepStatus.pending,
                      ],
                    ),
                    SizedBox(width: 8),
                    MiniProgressRing(
                      steps: [
                        StepStatus.done,
                        StepStatus.waiting,
                        StepStatus.pending,
                        StepStatus.pending,
                        StepStatus.pending,
                      ],
                    ),
                    SizedBox(width: 8),
                    MiniProgressRing(
                      steps: [
                        StepStatus.done,
                        StepStatus.failed,
                        StepStatus.pending,
                        StepStatus.pending,
                        StepStatus.pending,
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        card(
          '8 种语言吉祥物贴纸（含 C++ 浅色描边）+ Lua 无贴纸',
          Wrap(
            spacing: 20,
            runSpacing: 16,
            children: [
              for (var i = 0; i < _langs.length; i++)
                _labeled(
                  _langs[i].$2,
                  labelStyle,
                  ProjectAvatar(
                    projectId: 'lang-$i',
                    name: _langs[i].$2,
                    size: 56,
                    language: _langs[i].$1,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _labeled(String text, TextStyle? style, Widget child) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      child,
      const SizedBox(height: 6),
      Text(text, style: style),
    ],
  );
}

class _SurfacesSheet extends StatelessWidget {
  const _SurfacesSheet();

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final projects = [
      Project(
        id: 'rust-core',
        name: 'Rust 引擎',
        path: '/work/rust-core',
        language: 'rust',
        favorite: true,
        createdAt: DateTime(2026, 12, 1),
        lastOpenedAt: DateTime(2026, 12, 31, 9, 30),
      ),
      Project(
        id: 'cpp-sdk',
        name: 'C++ 渲染器',
        path: '/work/cpp-sdk',
        language: 'cpp',
        favorite: true,
        createdAt: DateTime(2026, 12, 1),
        lastOpenedAt: DateTime(2026, 12, 31, 8, 15),
      ),
      Project(
        id: 'py-ml',
        name: 'Python 工具',
        path: '/work/py-ml',
        language: 'python',
        favorite: true,
        createdAt: DateTime(2026, 12, 1),
        lastOpenedAt: DateTime(2026, 12, 30, 18, 0),
      ),
      Project(
        id: 'lua-mod',
        name: 'Lua 脚本包',
        path: '/work/lua-mod',
        language: 'lua',
        favorite: true,
        createdAt: DateTime(2026, 12, 1),
        lastOpenedAt: DateTime(2026, 12, 29, 14, 0),
      ),
    ];

    final sessions = [
      HarnessSessionInfo(
        id: 's1',
        hostId: 'local',
        providerId: 'pi',
        title: '优化调度器锁竞争',
        status: HarnessSessionStatus.working,
        capabilities: const {HarnessCapability.transcript},
        cwd: '/work/rust-core',
        updatedAt: DateTime.now().subtract(const Duration(minutes: 2)),
      ),
      HarnessSessionInfo(
        id: 's2',
        hostId: 'local',
        providerId: 'pi',
        title: '等你确认渲染管线改动',
        status: HarnessSessionStatus.blocked,
        capabilities: const {HarnessCapability.transcript},
        cwd: '/work/cpp-sdk',
        updatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
      ),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1) WorkbenchSidebar
        Container(
          height: 540,
          decoration: BoxDecoration(
            borderRadius: QfliTokens.radiusAll,
            border: Border.all(color: tokens.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: WorkbenchSidebar(
            selected: WorkbenchActivity.explorer,
            onSelected: (_) {},
            favorites: projects,
            onOpenFavorite: (_) {},
            projectCount: 4,
            sessionCount: 2,
            projectSessions: const {
              'rust-core': HarnessSessionStatus.working,
              'cpp-sdk': HarnessSessionStatus.blocked,
            },
            unpushedCounts: const {'rust-core': 3, 'lua-mod': 1},
          ),
        ),
        const SizedBox(width: 20),
        // 2) DesktopProjectTable + Phone ProjectRow preview
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                height: 270,
                decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: QfliTokens.radiusAll,
                  border: Border.all(color: tokens.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: DesktopProjectTable(
                  projects: projects,
                  currentId: 'rust-core',
                  openedIds: const {'rust-core'},
                  onOpen: (_) {},
                  menuBuilder: (_) => const [],
                  sessions: sessions,
                  statuses: const {
                    'rust-core': LocalCopyStatus(
                      phase: LocalCopyPhase.complete,
                      branch: 'main',
                      unpushed: 3,
                    ),
                    'cpp-sdk': LocalCopyStatus(
                      phase: LocalCopyPhase.complete,
                      branch: 'feat/vk',
                    ),
                    'py-ml': LocalCopyStatus(
                      phase: LocalCopyPhase.downloading,
                      progress: 0.62,
                    ),
                    'lua-mod': LocalCopyStatus(
                      phase: LocalCopyPhase.complete,
                      branch: 'main',
                    ),
                  },
                  sizes: const {
                    'rust-core': 48 * 1024 * 1024,
                    'cpp-sdk': 120 * 1024 * 1024,
                    'py-ml': 19 * 1024 * 1024,
                    'lua-mod': 2 * 1024 * 1024,
                  },
                  backupLabels: const {
                    'rust-core': '已备份',
                    'cpp-sdk': '已备份',
                    'py-ml': '云端仓库',
                    'lua-mod': '没备份',
                  },
                  onPush: (_) {},
                ),
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: tokens.card,
                  borderRadius: QfliTokens.radiusAll,
                  border: Border.all(color: tokens.line),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ProjectRow(
                      projectId: 'rust-core',
                      name: 'Rust 引擎（手机行 · 带同心圆角环 + 贴纸）',
                      statusLabel: '正在改 · 优化调度器锁竞争',
                      language: 'rust',
                      steps: const [
                        StepStatus.done,
                        StepStatus.running,
                        StepStatus.pending,
                        StepStatus.pending,
                        StepStatus.pending,
                      ],
                      onTap: () {},
                    ),
                    Divider(height: 1, color: tokens.line),
                    ProjectRow(
                      projectId: 'lua-mod',
                      name: 'Lua 脚本包（手机行 · 安静无环、无贴纸）',
                      statusLabel: '/work/lua-mod',
                      language: 'lua',
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

Future<void> _precacheMascots(WidgetTester tester) async {
  final context = tester.element(find.byKey(_rootKey));
  const assets = [
    'assets/language_mascots/cpp.png',
    'assets/language_mascots/dart.png',
    'assets/language_mascots/go.png',
    'assets/language_mascots/java.png',
    'assets/language_mascots/python.png',
    'assets/language_mascots/rust.png',
    'assets/language_mascots/sql.png',
    'assets/language_mascots/web.png',
    'assets/product_icons/studio.png',
  ];
  await tester.runAsync(() async {
    for (final path in assets) {
      await precacheImage(AssetImage(path), context);
    }
  });
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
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
  File? cjkFile;
  final notoDir = Directory('/usr/share/fonts/opentype/noto');
  if (notoDir.existsSync()) {
    final files =
        notoDir
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((f) {
              final n = f.uri.pathSegments.last.toLowerCase();
              return n.contains('notosanscjk') && n.contains('regular');
            })
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    if (files.isNotEmpty) cjkFile = files.first;
  }
  cjkFile ??= [
    '/usr/share/fonts/truetype/noto/NotoSansCJK-Regular.ttc',
    '/usr/share/fonts/truetype/wqy/wqy-zenhei.ttc',
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
  ].map(File.new).firstWhere((f) => f.existsSync(), orElse: () => File(''));

  if (cjkFile.path.isNotEmpty && cjkFile.existsSync()) {
    final bytes = await cjkFile.readAsBytes();
    for (final family in [
      'Roboto',
      'RobotoMono',
      'PingFang SC',
      'HarmonyOS Sans SC',
      'Microsoft YaHei',
      'Noto Sans CJK SC',
    ]) {
      final loader = FontLoader(family)
        ..addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
  }
  final brandFile = File('assets/fonts/google_sans_flex/GoogleSansFlex.ttf');
  if (brandFile.existsSync()) {
    final brandBytes = await brandFile.readAsBytes();
    final brand = FontLoader('packages/qfli_studio_core/GoogleSansFlex')
      ..addFont(Future<ByteData>.value(ByteData.sublistView(brandBytes)));
    await brand.load();
  }
}
