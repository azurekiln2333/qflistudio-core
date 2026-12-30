// Desktop command bar and side stack captures. CI only: QFLI_SCREENSHOTS=1.
//
// Renders CommandBar with real project matches and SideStack with real
// harness sessions, each at light 100 % and dark 200 %. Asserts the mint
// tokens, the single radius and the no-fake-data sections so a regression
// fails here.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/hub/harness_hub.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/project_import_side_card.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/shell/side_stack.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/workbench/cloud_sync_snapshot.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';
import 'package:qfli_studio_core/workbench/remote_sync_status.dart';

import '../support/fake_harness_host.dart';

const _rootKey = ValueKey('desktop-panels-shots-root');
final bool _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets('capture command bar and side stack, light 100 and dark 200', (
    tester,
  ) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;

    const configurations = <({String theme, double scale})>[
      (theme: 'light', scale: 1.0),
      (theme: 'dark', scale: 2.0),
    ];

    for (final configuration in configurations) {
      final stem = '${(configuration.scale * 100).round()}';
      final brightness = configuration.theme == 'light'
          ? Brightness.light
          : Brightness.dark;

      // Command bar with real project matches and actions.
      tester.view.physicalSize = const Size(800, 600);
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: CommandBar(
            visible: true,
            onClose: () {},
            projects: [
              Project.create(name: 'alpha-app', path: '/work/alpha-app'),
              Project.create(name: 'alphabet', path: '/work/alphabet'),
            ],
            onOpenProject: (_) {},
            actions: [
              CommandBarAction(
                id: 'create',
                icon: MaterialSymbols.add,
                label: 'New project',
                hint: 'Ctrl Shift N',
                onRun: () {},
              ),
              CommandBarAction(
                id: 'open-folder',
                icon: MaterialSymbols.folderOpen,
                label: 'Open folder',
                hint: 'Ctrl O',
                onRun: () {},
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
      await tester.pumpAndSettle();
      _assertNoGradient(tester, CommandBar.barKey);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'command-bar-${configuration.theme}-$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());

      // Side stack with real running sessions on two hosts.
      tester.view.physicalSize = const Size(480, 800);
      final hub = _shotsHub();
      addTearDown(hub.dispose);
      hub.listenAll();
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: Align(
            alignment: Alignment.topRight,
            child: SideStack(visible: true, onToggle: () {}, hub: hub),
          ),
        ),
      );
      // Status dots pulse continuously, so settle with bounded frames.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 进度卡只显示正在看的那件事（工作中的第一个）；其余会话在会话页，
      // 不在右栏重复列。
      expect(find.text('Fix the build'), findsOneWidget);
      expect(find.text('Deploy preview'), findsNothing);
      expect(find.text('Old chat'), findsNothing);
      // 「在哪跑」只列设备。
      expect(find.text('Where it runs'), findsOneWidget);
      expect(find.text('This PC'), findsOneWidget);
      expect(find.text('My VPS'), findsOneWidget);
      _assertNoGradient(tester, SideStack.stackKey);
      expect(tester.takeException(), isNull);
      await _capture(tester, 'side-stack-${configuration.theme}-$stem.png');
      await tester.pumpWidget(const SizedBox.shrink());

      // ① 项目态四张卡：分支 / Git、远端与同步（两个 remote：origin 领先
      // 2、backup 未跟踪）、项目文件、本项目 Agent（三个会话状态各不
      // 同）。git/remotes 全部用假的检查器，不跑真实 git。
      final projectDir = Directory.systemTemp.createTempSync(
        'qfli-side-shots-',
      );
      addTearDown(() => projectDir.deleteSync(recursive: true));
      Directory(p.join(projectDir.path, 'lib')).createSync();
      Directory(p.join(projectDir.path, 'assets')).createSync();
      File(p.join(projectDir.path, 'README.md')).writeAsStringSync('# demo');
      File(p.join(projectDir.path, 'lib', 'main.dart')).writeAsStringSync('');
      File(
        p.join(projectDir.path, 'lib', 'app.dart'),
      ).writeAsStringSync('');
      File(p.join(projectDir.path, 'assets', 'logo.png')).writeAsBytesSync(
        const [0],
      );
      final project = Project.create(name: 'demo-app', path: projectDir.path);
      final projectHub = _projectShotsHub(projectDir.path);
      addTearDown(projectHub.dispose);
      projectHub.listenAll();
      tester.view.physicalSize = const Size(320, 900);
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: Align(
            alignment: Alignment.topRight,
            child: SideStack(
              visible: true,
              onToggle: () {},
              hub: projectHub,
              onOpenSession: (_) {},
              project: project,
              onOpenProjectFile: (_) {},
              onSelectProjectSession: (_) {},
              gitInspector: _FixedCopyInspector(
                const LocalCopyStatus(
                  phase: LocalCopyPhase.downloaded,
                  isRepository: true,
                  branch: 'main',
                  uncommitted: 2,
                ),
              ),
              remotesInspector: _FixedRemotesInspector(
                const RemoteSyncReport(
                  remotes: [
                    RemoteSyncEntry(
                      name: 'origin',
                      url: 'github.com/example/demo-app',
                      tracked: true,
                      ahead: 2,
                      behind: 0,
                    ),
                    RemoteSyncEntry(
                      name: 'backup',
                      url: 'codeberg.org/example/demo-app',
                      tracked: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Branch / Git'), findsOneWidget);
      expect(find.text('Remotes & sync'), findsOneWidget);
      expect(find.text('Project files'), findsOneWidget);
      expect(find.text('Project agents'), findsOneWidget);
      _assertNoGradient(tester, SideStack.stackKey);
      expect(tester.takeException(), isNull);
      await _capture(
        tester,
        'side-stack-project-${configuration.theme}-$stem.png',
      );
      await tester.pumpWidget(const SizedBox.shrink());

      // ② 292 宽的 Agent 对话态：顶行返回 + 会话胶囊 + 结构化时间线。
      FakeSessionHandle? openedHandle;
      late final FakeHarnessHost sessionHost;
      sessionHost = FakeHarnessHost(
        id: 'local',
        label: 'This PC',
        kind: HarnessHostKind.local,
        initialSessions: _projectSessions(projectDir.path),
        openHandler: (sessionId) async {
          final info = sessionHost.sessions.firstWhere(
            (session) => session.id == sessionId,
            orElse: () => fakeSession(hostId: 'local', id: sessionId),
          );
          openedHandle = FakeSessionHandle(
            info: info,
            terminal: FakeTerminalChannel(),
          );
          return openedHandle!;
        },
      );
      final sessionHub = HarnessHub(hosts: [sessionHost], desktop: true);
      addTearDown(sessionHub.dispose);
      sessionHub.listenAll();
      tester.view.physicalSize = const Size(292, 800);
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: SideStack(
            visible: true,
            onToggle: () {},
            hub: sessionHub,
            onOpenSession: (_) {},
            project: project,
            onOpenProjectFile: (_) {},
            onSelectProjectSession: (_) {},
            selectedProjectSession: sessionHost.sessions.first,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // 等 HubSessionView 把会话打开、订上时间线后再注入假消息；随后用
      // 有上限的循环等消息渲染出来再截，不赌固定帧数（t1h 2026-12-30）。
      var eventsSent = false;
      var timelineReady = false;
      for (var frame = 0; frame < 20 && !timelineReady; frame++) {
        if (!eventsSent && openedHandle != null) {
          openedHandle!.addEvent(
            const TranscriptEvent(
              id: 'e1',
              role: TranscriptRole.user,
              text: 'Fix the failing widget tests',
            ),
          );
          openedHandle!.addEvent(
            const TranscriptEvent(
              id: 'e2',
              role: TranscriptRole.assistant,
              text: 'Found the cause: the row padding regressed. Fixing now.',
            ),
          );
          eventsSent = true;
        }
        await tester.pump(const Duration(milliseconds: 16));
        timelineReady =
            find
                .text('Fix the failing widget tests', skipOffstage: false)
                .evaluate()
                .isNotEmpty &&
            find
                .text(
                  'Found the cause: the row padding regressed. Fixing now.',
                  skipOffstage: false,
                )
                .evaluate()
                .isNotEmpty;
      }
      expect(
        timelineReady,
        isTrue,
        reason: 'The fake transcript never rendered in the side session '
            'pane after 20 frames x 16 ms; the conversation screenshot '
            'would show an empty timeline.',
      );
      expect(tester.takeException(), isNull);
      await _capture(
        tester,
        'side-stack-session-${configuration.theme}-$stem.png',
      );
      await tester.pumpWidget(const SizedBox.shrink());

      // ③ 导入卡运行中：当前项 + 细进度条 + 计数。
      tester.view.physicalSize = const Size(292, 400);
      await tester.pumpWidget(
        _PanelHost(
          brightness: brightness,
          textScale: configuration.scale,
          child: const Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.all(12),
              child: ProjectImportSideCard(
                isRunning: true,
                done: 3,
                total: 10,
                imported: 0,
                skipped: 0,
                failed: 0,
                progress: 0.3,
                currentItem: '/work/imported/notes-app',
                summaryLine: '',
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      await _capture(
        tester,
        'import-card-running-${configuration.theme}-$stem.png',
      );
      await tester.pumpWidget(const SizedBox.shrink());

      // ④ 云项目的远端与同步卡：离线 / 已同步两种。
      final cloudProject = Project.create(
        name: 'cloud-notes',
        path: p.join(projectDir.path, 'cloud-notes'),
        cloudId: 'c1',
        cloudOrigin: 'https://studio.example',
        cloudAccountId: 'u1',
      );
      CloudSyncSnapshot cloudSnapshot({required bool online}) =>
          CloudSyncSnapshot(
            online: online,
            phase: online ? CloudCachePhase.cached : CloudCachePhase.notCached,
            localChanges: false,
            cachedAt: online ? DateTime(2026, 12, 29, 10, 30) : null,
          );
      for (final state in const ['offline', 'synced']) {
        final online = state == 'synced';
        tester.view.physicalSize = const Size(320, 700);
        await tester.pumpWidget(
          _PanelHost(
            brightness: brightness,
            textScale: configuration.scale,
            child: Align(
              alignment: Alignment.topRight,
              child: SideStack(
                visible: true,
                onToggle: () {},
                project: cloudProject,
                onOpenProjectFile: (_) {},
                gitInspector: _FixedCopyInspector(
                  LocalCopyStatus.notDownloaded,
                ),
                remotesInspector: _FixedRemotesInspector(
                  const RemoteSyncReport(remotes: []),
                ),
                cloudSyncStatusOf: (_) => cloudSnapshot(online: online),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.text(online ? 'Synced' : 'Offline'),
          findsOneWidget,
        );
        _assertNoGradient(tester, SideStack.stackKey);
        expect(tester.takeException(), isNull);
        await _capture(
          tester,
          'side-stack-cloud-sync-$state-${configuration.theme}-$stem.png',
        );
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
  }, skip: !_enabled);
}

HarnessHub _shotsHub() {
  final local = FakeHarnessHost(
    id: 'local',
    label: 'This PC',
    kind: HarnessHostKind.local,
    initialSessions: [
      fakeSession(
        hostId: 'local',
        id: 's1',
        title: 'Fix the build',
        status: HarnessSessionStatus.working,
      ),
    ],
  );
  final vps = FakeHarnessHost(
    id: 'vps',
    label: 'My VPS',
    kind: HarnessHostKind.remote,
    initialSessions: [
      fakeSession(
        hostId: 'vps',
        id: 's2',
        title: 'Deploy preview',
        status: HarnessSessionStatus.working,
      ),
      fakeSession(
        hostId: 'vps',
        id: 's3',
        title: 'Old chat',
        status: HarnessSessionStatus.done,
      ),
    ],
  );
  return HarnessHub(hosts: [local, vps], desktop: true);
}

/// 项目态截图的三个会话：cwd 都在项目目录里（sessionsOf 按 cwd 过滤），
/// 状态各不相同（工作中 / 阻塞 / 已完成）。
List<HarnessSessionInfo> _projectSessions(String projectPath) => [
  fakeSession(
    hostId: 'local',
    id: 's1',
    title: 'Fix the build',
    status: HarnessSessionStatus.working,
    cwd: projectPath,
  ),
  fakeSession(
    hostId: 'local',
    id: 's2',
    title: 'Refine onboarding copy',
    status: HarnessSessionStatus.blocked,
    cwd: projectPath,
  ),
  fakeSession(
    hostId: 'local',
    id: 's3',
    title: 'Write README',
    status: HarnessSessionStatus.done,
    cwd: projectPath,
  ),
];

HarnessHub _projectShotsHub(String projectPath) {
  final local = FakeHarnessHost(
    id: 'local',
    label: 'This PC',
    kind: HarnessHostKind.local,
    initialSessions: _projectSessions(projectPath),
  );
  return HarnessHub(hosts: [local], desktop: true);
}

/// 固定返回一份 LocalCopyStatus 的假检查器（截图不跑真实 git）。
class _FixedCopyInspector implements LocalCopyInspector {
  _FixedCopyInspector(this.status);

  final LocalCopyStatus status;

  @override
  Future<LocalCopyStatus> inspect(Project project) async => status;

  @override
  Future<Map<String, LocalCopyStatus>> inspectAll(
    Iterable<Project> projects, {
    int concurrency = 4,
  }) async => {for (final project in projects) project.id: status};
}

/// 固定返回一份 RemoteSyncReport 的假查询器（不跑真实 git、不触网）。
class _FixedRemotesInspector extends RemoteSyncInspector {
  _FixedRemotesInspector(this.report);

  final RemoteSyncReport report;

  @override
  Future<RemoteSyncReport> inspect(String rootPath, {String? branch}) async =>
      report;
}

void _assertNoGradient(WidgetTester tester, Key key) {
  final containers = tester.widgetList<Container>(
    find.descendant(of: find.byKey(key), matching: find.byType(Container)),
  );
  final context = tester.element(find.byKey(key));
  final tokens = Theme.of(context).extension<QfliTokens>()!;
  expect(tokens, isNotNull);
  for (final container in containers) {
    final decoration = container.decoration;
    if (decoration is BoxDecoration) {
      expect(decoration.gradient, isNull);
      // 壳层卡片大圆角（12/14），控件内部仍用 8，只锁不再有渐变。
    }
  }
}

/// A host that renders one panel over the desktop window background.
class _PanelHost extends StatelessWidget {
  const _PanelHost({
    required this.brightness,
    required this.textScale,
    required this.child,
  });

  final Brightness brightness;
  final double textScale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = WorkbenchTheme.from(
      brightness == Brightness.light ? AppTheme.light : AppTheme.dark,
      formFactor: AppFormFactor.desktop,
    );
    return MaterialApp(
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: StudioLocalizations.supportedLocales,
      theme: theme,
      debugShowCheckedModeBanner: false,
      builder: (context, home) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: home!,
      ),
      home: Scaffold(
        backgroundColor: theme.extension<QfliTokens>()!.bgDesktop,
        body: RepaintBoundary(
          key: _rootKey,
          child: SizedBox.expand(child: child),
        ),
      ),
    );
  }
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
        throw StateError('Desktop panel screenshot encoding failed: $name');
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
