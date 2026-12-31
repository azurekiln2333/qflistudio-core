import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/project_workbench_view.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/trellis/trellis_project.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';

import '../support/fake_harness_host.dart';

final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';
const _screenshotRoot = ValueKey('project-open-page-screenshot-root');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets(
    'captures Project Open Page on desktop and mobile in light and dark',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;

      const captures =
          <({String name, Size size, bool dark, ProjectWorkbenchTab tab})>[
            (
              name: 'project-open-desktop-light',
              size: Size(1200, 760),
              dark: false,
              tab: ProjectWorkbenchTab.things,
            ),
            (
              name: 'project-open-desktop-dark',
              size: Size(1200, 760),
              dark: true,
              tab: ProjectWorkbenchTab.things,
            ),
            (
              name: 'project-open-code-desktop-light',
              size: Size(1200, 760),
              dark: false,
              tab: ProjectWorkbenchTab.code,
            ),
            (
              name: 'project-open-code-desktop-dark',
              size: Size(1200, 760),
              dark: true,
              tab: ProjectWorkbenchTab.code,
            ),
            (
              name: 'project-open-mobile-light',
              size: Size(390, 844),
              dark: false,
              tab: ProjectWorkbenchTab.things,
            ),
            (
              name: 'project-open-mobile-dark',
              size: Size(390, 844),
              dark: true,
              tab: ProjectWorkbenchTab.things,
            ),
          ];

      final root = p.normalize(p.absolute('work/mint-studio'));
      final project = Project(
        id: 'p-shot',
        name: '记账小本',
        path: root,
        createdAt: DateTime.utc(2026, 1, 1),
        lastOpenedAt: DateTime.utc(2026, 1, 2),
        language: 'dart',
        type: 'dart',
      );
      const trellis = TrellisProject(
        root: 'work/mint-studio',
        developer: 'alice',
        tasks: [
          TrellisTask(
            dirName: '12-26-open-page',
            id: '12-26-open-page',
            title: '确认导出报表样式',
            description: '需要确认 CSV 和 PDF 两种导出选项的默认排序',
            status: 'planning',
            docs: [
              TrellisTaskDoc(
                name: 'prd.md',
                relativePath: '.trellis/tasks/12-26-open-page/prd.md',
                exists: true,
              ),
              TrellisTaskDoc(
                name: 'design.md',
                relativePath: '.trellis/tasks/12-26-open-page/design.md',
                exists: true,
              ),
            ],
          ),
          TrellisTask(
            dirName: '12-27-sync-backup',
            id: '12-27-sync-backup',
            title: '补齐备份镜像列表',
            description: '读取主仓库和 Gitee 镜像配置',
            status: 'in_progress',
            docs: [],
          ),
          TrellisTask(
            dirName: '12-20-init',
            id: '12-20-init',
            title: '初始化项目模板',
            description: '',
            status: 'completed',
            docs: [],
          ),
        ],
        currentTask: null,
        specIndexes: [],
      );

      for (final cap in captures) {
        tester.view.physicalSize = cap.size;
        final host = FakeHarnessHost(
          id: 'local',
          label: '我的电脑',
          kind: HarnessHostKind.local,
          initialSessions: [
            fakeSession(
              hostId: 'local',
              id: 's1',
              title: '修复暗色主题对比度',
              status: HarnessSessionStatus.blocked,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 5),
            ),
            fakeSession(
              hostId: 'local',
              id: 's2',
              title: '实现项目打开页四页签',
              status: HarnessSessionStatus.working,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 4),
            ),
            fakeSession(
              hostId: 'local',
              id: 's3',
              title: '整理路由参数',
              status: HarnessSessionStatus.done,
              cwd: root,
              updatedAt: DateTime.utc(2026, 1, 3),
            ),
          ],
        );
        addTearDown(host.dispose);
        final hub = HarnessHub(hosts: [host], desktop: cap.size.width >= 720);
        addTearDown(hub.dispose);

        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('zh', 'CN'),
            supportedLocales: StudioLocalizations.supportedLocales,
            localizationsDelegates: const [
              StudioLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: cap.dark ? AppTheme.dark : AppTheme.light,
            home: RepaintBoundary(
              key: _screenshotRoot,
              child: Scaffold(
                body: ProjectWorkbenchView(
                  project: project,
                  hub: hub,
                  branch: 'main',
                  initialTab: cap.tab,
                  embeddedEditorHost: cap.size.width >= 720
                      ? const _EmbeddedEditorPreview()
                      : null,
                  trellisProject: trellis,
                  accountProject: const AccountProjectContent(
                    name: '记账小本',
                    primary: AccountRemote(
                      provider: 'github',
                      url: 'https://github.com/azurekiln2333/ledger.git',
                    ),
                  ),
                  onBackProjects: () {},
                  onOpenFile: (_) {},
                  onModeChanged: (_) {},
                  onStartConversation: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('构建'), findsNothing);
        expect(find.text('上线'), findsNothing);
        expect(tester.takeException(), isNull);
        await _capture(tester, '${cap.name}.png');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    skip: !_enabled,
  );
}

Future<void> _capture(WidgetTester tester, String fileName) async {
  final boundary =
      tester.renderObject(find.byKey(_screenshotRoot)) as RenderRepaintBoundary;
  final image = await tester.runAsync(() => boundary.toImage());
  final byteData = await tester.runAsync(
    () => image!.toByteData(format: ui.ImageByteFormat.png),
  );
  image?.dispose();
  final dir = Directory(p.join('build', 'screenshots'));
  await tester.runAsync(() async {
    await dir.create(recursive: true);
    await File(
      p.join(dir.path, fileName),
    ).writeAsBytes(byteData!.buffer.asUint8List());
  });
}

Future<void> _loadScreenshotFont() async {
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  await (FontLoader('packages/qfli_studio_core/GoogleSansFlex')..addFont(
        rootBundle.load('assets/fonts/google_sans_flex/GoogleSansFlex.ttf'),
      ))
      .load();
  // Every family the app falls back to, so Chinese text never renders as
  // boxes. Regular and Bold, like the system fonts.
  final faces = [
    for (final weight in ['Regular', 'Bold'])
      File('/usr/share/fonts/opentype/noto/NotoSansCJK-$weight.ttc'),
  ];
  for (final face in faces) {
    if (!face.existsSync()) {
      throw StateError('Install fonts-noto-cjk before screenshot capture');
    }
  }
  for (final family in [
    'Roboto',
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ]) {
    final loader = FontLoader(family);
    for (final face in faces) {
      loader.addFont(
        face.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await loader.load();
  }
}

class _EmbeddedEditorPreview extends StatelessWidget {
  const _EmbeddedEditorPreview();

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final textTheme = Theme.of(context).textTheme;
    const lines = <String>[
      'import \'package:flutter/material.dart\';',
      '',
      'class LedgerSummary extends StatelessWidget {',
      '  const LedgerSummary({super.key, required this.total});',
      '  final double total;',
      '',
      '  @override',
      '  Widget build(BuildContext context) {',
      '    return Text(\'本月结余: ¥\${total.toStringAsFixed(2)}\');',
      '  }',
      '}',
    ];
    return ColoredBox(
      color: tokens.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 38,
            decoration: BoxDecoration(
              color: tokens.panel,
              border: Border(bottom: BorderSide(color: tokens.line)),
            ),
            child: Row(
              children: [
                Container(
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: tokens.card,
                    border: Border(
                      bottom: BorderSide(color: tokens.brand, width: 2),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'main.dart',
                    style: textTheme.labelLarge?.copyWith(color: tokens.ink),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'ledger_summary.dart',
                    style: textTheme.labelLarge?.copyWith(color: tokens.mute),
                  ),
                ),
                const Spacer(),
                Icon(Icons.play_arrow, size: 18, color: tokens.ink),
                const SizedBox(width: 10),
                Icon(Icons.more_vert, size: 18, color: tokens.mute),
                const SizedBox(width: 10),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              itemCount: lines.length,
              itemBuilder: (context, index) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${index + 1}',
                        style: textTheme.bodySmall?.copyWith(
                          color: tokens.mute,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        lines[index],
                        style: textTheme.bodyMedium?.copyWith(
                          color: tokens.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            height: 24,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: tokens.panel,
              border: Border(top: BorderSide(color: tokens.line)),
            ),
            child: Row(
              children: [
                Text(
                  'main',
                  style: textTheme.labelSmall?.copyWith(color: tokens.mute),
                ),
                const Spacer(),
                Text(
                  'Dart · UTF-8 · Ln 9, Col 12',
                  style: textTheme.labelSmall?.copyWith(color: tokens.mute),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
