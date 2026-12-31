import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/widgets/project_avatar.dart';
import 'package:qfli_studio_core/widgets/project_icon_resolver.dart';
import 'package:qfli_studio_core/widgets/workbench_tokens.dart';

/// Minimal valid 1x1 transparent PNG for testing file-backed project icons.
final Uint8List _kTinyPng = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

/// 项目头像、同心圆角方环、迷你圆环与语言吉祥物贴纸（design.md 2026-12-31 定案）。
void main() {
  tearDown(clearProjectIconCache);

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.light,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        themeMode: brightness == Brightness.light
            ? ThemeMode.light
            : ThemeMode.dark,
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  testWidgets('无文字头像：默认显示实心文件夹与色相底，不放首字也不弹提示', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'alpha', name: 'Alpha', size: 44),
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final decoration = face.decoration! as BoxDecoration;
    // 44 * 0.9 = 39.6 >= 36，保持统一圆角 8。
    expect(decoration.borderRadius, QfliTokens.radiusAll);
    expect(
      decoration.color,
      avatarHueFor(const QfliTokens.light(), 'alpha').bg,
    );
    // 绝不渲染中英文首字或「未设置图标」提示。
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byType(Text),
      ),
      findsNothing,
    );
    expect(find.text('A'), findsNothing);
    expect(find.textContaining('未设置'), findsNothing);
    final folder = tester.widget<SymbolIcon>(
      find.byKey(const ValueKey('project-avatar-folder')),
    );
    expect(folder.symbol, MaterialSymbols.folderFill);
    expect(folder.color, avatarHueFor(const QfliTokens.light(), 'alpha').ink);
  });

  testWidgets('图标优先级：用户选的 iconPath > 项目内应用图标 > 文件夹占位', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('qfli_avatar_test_');
    addTearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    final appIconFile = File(p.join(tempDir.path, 'assets', 'app_icon.png'));
    appIconFile.parent.createSync(recursive: true);
    appIconFile.writeAsBytesSync(_kTinyPng);

    final customIconFile = File(p.join(tempDir.path, 'custom.png'));
    customIconFile.writeAsBytesSync(_kTinyPng);

    // 1) 同时存在 iconPath 与项目内图标时，优先用 iconPath。
    expect(
      resolveProjectIconPath(
        iconPath: customIconFile.path,
        projectPath: tempDir.path,
      ),
      customIconFile.path,
    );
    await pump(
      tester,
      ProjectAvatar(
        projectId: 'p1',
        name: 'Custom',
        size: 44,
        iconPath: customIconFile.path,
        projectPath: tempDir.path,
      ),
    );
    expect(find.byKey(const ValueKey('project-avatar-image')), findsOneWidget);
    expect(find.byKey(const ValueKey('project-avatar-folder')), findsNothing);

    // 2) 未设 iconPath 时，自动探测项目内应用图标。
    clearProjectIconCache();
    expect(resolveProjectIconPath(projectPath: tempDir.path), appIconFile.path);
    await pump(
      tester,
      ProjectAvatar(
        projectId: 'p2',
        name: 'AppIcon',
        size: 44,
        projectPath: tempDir.path,
      ),
    );
    expect(find.byKey(const ValueKey('project-avatar-image')), findsOneWidget);

    // 3) 两者都不存在时，回退实心文件夹占位。
    clearProjectIconCache();
    await pump(
      tester,
      ProjectAvatar(
        projectId: 'p3',
        name: 'Missing',
        size: 44,
        iconPath: p.join(tempDir.path, 'missing.png'),
        projectPath: p.join(tempDir.path, 'empty_dir'),
      ),
    );
    expect(find.byKey(const ValueKey('project-avatar-image')), findsNothing);
    expect(find.byKey(const ValueKey('project-avatar-folder')), findsOneWidget);
  });

  testWidgets('色相按项目编号散列，同编号在任何主题下取同一档', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'beta', name: 'B', size: 44),
    );
    final first =
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('project-avatar-face')),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    await pump(
      tester,
      const ProjectAvatar(projectId: 'beta', name: 'B', size: 44),
    );
    final second =
        (tester
                    .widget<Container>(
                      find.byKey(const ValueKey('project-avatar-face')),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    expect(first, second);
    expect(
      avatarHueFor(const QfliTokens.light(), 'beta'),
      avatarHueFor(const QfliTokens.light(), 'beta'),
    );
  });

  testWidgets('纯静态项目（全 pending 或全 done）不画环', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'static',
        name: 'S',
        size: 56,
        steps: [
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );

    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'done',
        name: 'D',
        size: 56,
        steps: [
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
          StepStatus.done,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );
  });

  testWidgets('有 running / waiting / failed 时画同心圆角方环，内嵌方形为外径 66%', (
    tester,
  ) async {
    const size = 56.0;
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'run',
        name: 'R',
        size: size,
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsOneWidget,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final stroke = ProjectAvatar.strokeFor(size);
    final expected = (size - stroke) * RingGeometry.innerRatio;
    expect(face.constraints!.maxWidth, closeTo(expected, 0.01));
    expect(
      (face.decoration! as BoxDecoration).borderRadius,
      QfliTokens.avatarBorderRadius(expected),
    );
  });

  testWidgets('小于 36 的小方块按比例缩放圆角，保持圆角方形不变成圆形', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'smallstatic', name: 'S', size: 24),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsNothing,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    const faceSide = 24 * 0.9;
    expect(face.constraints!.maxWidth, closeTo(faceSide, 0.01));
    expect(
      (face.decoration! as BoxDecoration).borderRadius,
      QfliTokens.avatarBorderRadius(faceSide),
    );
    expect(QfliTokens.avatarRadius(faceSide), closeTo(faceSide * 2 / 9, 0.001));
    expect(QfliTokens.avatarRadius(36), QfliTokens.radius);
    expect(QfliTokens.avatarRadius(48), QfliTokens.radius);
  });

  testWidgets('下载进度复用「构建」槽位，其余段正常着色', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'dl',
        name: 'D',
        size: 56,
        downloadProgress: 0.4,
      ),
    );
    expect(
      find.descendant(
        of: find.byType(ProjectAvatar),
        matching: find.byKey(const ValueKey('project-avatar-ring')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('带环线宽：小于 30 取 5，其余随尺寸缩放且不小于 3', (tester) async {
    expect(ProjectAvatar.strokeFor(56), closeTo(RingGeometry.stroke, 0.01));
    expect(ProjectAvatar.strokeFor(24), RingGeometry.smallStroke);
    expect(
      ProjectAvatar.strokeFor(30),
      greaterThanOrEqualTo(RingGeometry.minStroke),
    );
    expect(ProjectAvatar.strokeFor(120), greaterThan(RingGeometry.stroke));
  });

  testWidgets('语言吉祥物贴纸：8 种语言（含 C 共用 C++）显示贴纸，Lua 与未传语言不显示', (tester) async {
    const supported = <String, String>{
      'c': 'assets/language_mascots/cpp.png',
      'cpp': 'assets/language_mascots/cpp.png',
      'dart': 'assets/language_mascots/dart.png',
      'go': 'assets/language_mascots/go.png',
      'java': 'assets/language_mascots/java.png',
      'python': 'assets/language_mascots/python.png',
      'rust': 'assets/language_mascots/rust.png',
      'sql': 'assets/language_mascots/sql.png',
      'web': 'assets/language_mascots/web.png',
    };
    for (final entry in supported.entries) {
      expect(languageMascotAsset(entry.key), entry.value);
    }
    expect(languageMascotAsset('lua'), isNull);
    expect(languageMascotAsset(''), isNull);
    expect(languageMascotAsset(null), isNull);

    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'rust-proj',
        name: 'Rust App',
        size: 56,
        language: 'rust',
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(find.byKey(const ValueKey('project-avatar-mascot')), findsOneWidget);
    // 吉祥物贴纸直接贴透明图并沿透明轮廓勾边，不套方形底板 Container / DecoratedBox。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('project-avatar-mascot')),
        matching: find.byType(DecoratedBox),
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);

    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'lua-proj',
        name: 'Lua App',
        size: 56,
        language: 'lua',
      ),
    );
    expect(find.byKey(const ValueKey('project-avatar-mascot')), findsNothing);
  });

  testWidgets('MiniProgressRing：安静态不渲染，运行/等待/失败/下载态画小圆环', (tester) async {
    await pump(tester, const MiniProgressRing());
    expect(
      find.descendant(
        of: find.byType(MiniProgressRing),
        matching: find.byType(CustomPaint),
      ),
      findsNothing,
    );

    await pump(
      tester,
      const MiniProgressRing(
        steps: [
          StepStatus.done,
          StepStatus.running,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
    );
    expect(
      find.descendant(
        of: find.byType(MiniProgressRing),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
    expect(tester.getSize(find.byType(MiniProgressRing)), const Size(16, 16));

    await pump(tester, const MiniProgressRing(downloadProgress: 0.65));
    expect(
      find.descendant(
        of: find.byType(MiniProgressRing),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );
  });

  testWidgets('头像暴露项目名给读屏，而不是单个字母', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(projectId: 'alpha', name: 'Alpha', size: 44),
    );
    final semantics = tester.getSemantics(
      find.byKey(const ValueKey('project-avatar')),
    );
    expect(semantics.label, 'Alpha');
  });

  testWidgets('深色模式用深色色相与深色状态色', (tester) async {
    await pump(
      tester,
      const ProjectAvatar(
        projectId: 'dark',
        name: 'D',
        size: 56,
        steps: [
          StepStatus.waiting,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
          StepStatus.pending,
        ],
      ),
      brightness: Brightness.dark,
    );
    final face = tester.widget<Container>(
      find.byKey(const ValueKey('project-avatar-face')),
    );
    final decoration = face.decoration! as BoxDecoration;
    expect(decoration.color, avatarHueFor(const QfliTokens.dark(), 'dark').bg);
    expect(tester.takeException(), isNull);
  });
}
