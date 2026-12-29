// 新工作台共用件的截图捕获。环境变量 QFLI_SCREENSHOTS=1 时在 CI 里
// 捕获，否则整组跳过。
//
// 每个组件状态独立一张 PNG：单 RepaintBoundary，每轮只注入一个状态的
// Widget，避免一张长可滚动场景把别的状态藏进视口外。维度严格为
// 亮 × 100、亮 × 200、暗 × 100、暗 × 200 四组合，命名
// workbench-components-<state>-{light,dark}-{100,200}.png。
//
// 动画只 pump 固定帧，不用 pumpAndSettle，避免呼吸动画永不 settle
// 导致超时。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/loop_steps.dart';
import 'package:qfli_studio_core/widgets/plan_card.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/project_row.dart';
import 'package:qfli_studio_core/widgets/running_row.dart';
import 'package:qfli_studio_core/widgets/waiting_card.dart';

const _rootKey = ValueKey('workbench-components-screenshot-root');
final _enabled = Platform.environment['QFLI_SCREENSHOTS'] == '1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets(
    'captures each component state in light/dark at 100% and 200% text',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('zh', 'CN');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;

      for (final brightness in [Brightness.light, Brightness.dark]) {
        for (final scale in [1.0, 2.0]) {
          final combo =
              '${brightness.name}-${(scale * 100).toStringAsFixed(0)}';
          for (final state in _states) {
            tester.view.physicalSize = Size(360, scale >= 2.0 ? 480 : 320);
            await tester.pumpWidget(_frame(brightness, scale, state.builder()));
            // 固定两帧：首帧布局 + 一帧绘制。不 pumpAndSettle，呼吸动画
            // 会永不 settle。
            await tester.pump();
            expect(tester.takeException(), isNull);
            await _capture(tester, '${state.name}-$combo');
            await tester.pumpWidget(const SizedBox.shrink());
          }
        }
      }
    },
    skip: !_enabled,
  );
}

/// 一个被捕获的状态。
class _State {
  const _State(this.name, this.builder);

  /// 状态名：用于文件名 <state> 段。
  final String name;

  /// 构造该状态的单个 Widget。
  final Widget Function() builder;
}

/// 全部组件状态。每个名字对应 workbench-components-<state>-*.png。
final List<_State> _states = [
  // ProjectAvatar：静态、带环运行、下载、失败、小尺寸。
  _State(
    'avatar-static',
    () => const ProjectAvatar(projectId: 'a', name: 'Alpha', size: 56),
  ),
  _State(
    'avatar-ring',
    () => const ProjectAvatar(
      projectId: 'b',
      name: 'Beta',
      size: 56,
      steps: [
        StepStatus.done,
        StepStatus.running,
        StepStatus.pending,
        StepStatus.waiting,
        StepStatus.failed,
      ],
    ),
  ),
  _State(
    'avatar-download',
    () => const ProjectAvatar(
      projectId: 'd',
      name: 'Dl',
      size: 56,
      downloadProgress: 0.6,
    ),
  ),
  _State(
    'avatar-failed',
    () => const ProjectAvatar(
      projectId: 'e',
      name: 'Err',
      size: 56,
      steps: [
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
      ],
    ),
  ),
  _State(
    'avatar-small',
    () => const ProjectAvatar(
      projectId: 'c',
      name: '小',
      size: 24,
      steps: [
        StepStatus.running,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
      ],
    ),
  ),
  // ProjectRow：运行（带环选中）、空态。
  _State(
    'row-running',
    () => ProjectRow(
      projectId: 'row1',
      name: '一个非常非常长的项目名字需要被省略掉',
      statusLabel: '在跑 · 构建',
      selected: true,
      steps: const [
        StepStatus.done,
        StepStatus.running,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
      ],
      trailing: IconButton(
        icon: const Icon(Icons.more_horiz),
        onPressed: () {},
      ),
      onTap: () {},
    ),
  ),
  _State(
    'row-empty',
    () => const ProjectRow(projectId: 'row2', name: '静态项目', statusLabel: ''),
  ),
  // LoopSteps：混合、空、失败。
  _State(
    'loopsteps-mixed',
    () => const LoopSteps(
      steps: [
        StepStatus.done,
        StepStatus.running,
        StepStatus.waiting,
        StepStatus.failed,
        StepStatus.pending,
      ],
    ),
  ),
  _State(
    'loopsteps-empty',
    () => const LoopSteps(
      compact: true,
      steps: [
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
      ],
    ),
  ),
  _State(
    'loopsteps-failed',
    () => const LoopSteps(
      compact: true,
      steps: [
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
        StepStatus.failed,
      ],
    ),
  ),
  // PlanCard：运行、完成、失败。
  _State(
    'plancard-running',
    () => PlanCard(
      goal: '把登录页改成薄荷色并适配深色模式',
      steps: const [
        StepStatus.done,
        StepStatus.running,
        StepStatus.pending,
        StepStatus.pending,
        StepStatus.pending,
      ],
      currentStepLabel: '在跑 · 改代码',
      elapsedLabel: '2 分钟',
      onStop: () {},
    ),
  ),
  _State(
    'plancard-done',
    () => PlanCard(
      goal: '已完成的需求',
      running: false,
      steps: const [
        StepStatus.done,
        StepStatus.done,
        StepStatus.done,
        StepStatus.done,
        StepStatus.done,
      ],
      currentStepLabel: '已完成',
      elapsedLabel: '5 分钟',
      onViewResult: () {},
    ),
  ),
  _State(
    'plancard-failed',
    () => PlanCard(
      goal: '一个名字特别特别长需要在一行里被省略掉的需求',
      steps: const [
        StepStatus.done,
        StepStatus.done,
        StepStatus.failed,
        StepStatus.pending,
        StepStatus.pending,
      ],
      currentStepLabel: '构建没过',
      elapsedLabel: '刚刚',
      onStop: () {},
    ),
  ),
  // WaitingCard：等试、没过、等选、处理中、撤销。
  _State(
    'waiting-screenshot',
    () => WaitingCard(
      title: '等你试试',
      kind: WaitingCardContentKind.screenshot,
      screenshot: Container(
        height: 80,
        color: Colors.blueGrey.shade100,
        alignment: Alignment.center,
        child: const Text('画面'),
      ),
      onPrimary: () {},
      onSecondary: () {},
      secondaryLabel: '先看构建',
    ),
  ),
  _State(
    'waiting-failure',
    () => WaitingCard(
      title: '构建没过',
      kind: WaitingCardContentKind.failureLog,
      failureLines: const [
        'error: undefined symbol _main',
        'note: link command failed',
      ],
      onExpandFailure: () {},
      onPrimary: () {},
    ),
  ),
  _State(
    'waiting-options',
    () => WaitingCard(
      title: '有一个名字特别长的问题等你定方向',
      kind: WaitingCardContentKind.options,
      options: [
        WaitingCardOption(label: '先优化首页加载', onTap: () {}),
        WaitingCardOption(label: '先修崩溃', onTap: () {}),
        WaitingCardOption(label: '两个都要', onTap: () {}),
      ],
      onPrimary: () {},
    ),
  ),
  _State(
    'waiting-processing',
    () => WaitingCard(
      title: '正在按你说的改',
      kind: WaitingCardContentKind.options,
      state: WaitingCardState.processing,
      options: [
        WaitingCardOption(label: '方案一', onTap: () {}),
        WaitingCardOption(label: '方案二', onTap: () {}),
      ],
      onPrimary: () {},
      onSecondary: () {},
      secondaryLabel: '再看看',
    ),
  ),
  _State(
    'waiting-undoing',
    () => const WaitingCard(
      title: '合并完成',
      kind: WaitingCardContentKind.screenshot,
      state: WaitingCardState.undoing,
      undoSeconds: 4,
    ),
  ),
  // RunningRow：在改、排队、断线、没过、空态。
  _State(
    'running-working',
    () => RunningRow(
      rowKey: 'rr1',
      title: '改登录页',
      status: HarnessSessionStatus.working,
      detail: '正在改 login_page.dart',
      hostLabel: '这台电脑',
      directoryLabel: 'qflistudio-core',
      onStop: () {},
      onTap: () {},
    ),
  ),
  _State(
    'running-idle',
    () => RunningRow(
      rowKey: 'rr3',
      title: '排队等机器',
      status: HarnessSessionStatus.idle,
      detail: '排队',
    ),
  ),
  _State(
    'running-exited',
    () => RunningRow(
      rowKey: 'rr5',
      title: '断线的事',
      status: HarnessSessionStatus.exited,
      detail: '断线',
      onReconnect: () {},
    ),
  ),
  _State(
    'running-failed',
    () => RunningRow(
      rowKey: 'rr6',
      title: '一个名字特别特别长需要被省略掉的事',
      status: HarnessSessionStatus.blocked,
      detail: '构建没过',
      hostLabel: 'GitHub',
    ),
  ),
  _State(
    'running-empty',
    () => RunningRow(
      rowKey: 'rr7',
      title: '只有名字的事',
      status: HarnessSessionStatus.done,
    ),
  ),
];

/// 单状态捕获帧：一个 RepaintBoundary，内容居中，宽度铺满 360。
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
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Align(alignment: Alignment.topCenter, child: child),
            ),
          ),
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
        throw StateError('Components screenshot encoding failed: $name');
      }
      final file = File('build/screenshots/workbench-components-$name.png');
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
