// 项目头像与五段状态环。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md（2026-12-31 最终定案）：
//
// 结构：
// - 项目头像一律不放中英文首字。优先级：
//   1. 用户给该项目选的图标（[iconPath] / [iconImage]）；
//   2. 项目目录里自带的应用图标（[projectPath] 下探测）；
//   3. 都没有时显示实心文件夹占位，用项目编号散列的 8 档色相底 + 同色系深色图标，
//      不弹任何「未设置图标」提示。
// - 圆角方形：边长 >= 36 取统一圆角 8；边长 < 36 按比例缩圆角（side * 2 / 9）。
// - 带环：五段进度环沿内嵌图标的「同心圆角方形」轮廓绘制，与内框保持等距留白，
//   转角同心。只在项目运行中、等待、失败或下载时显示；安静项目不画环。
// - 语言吉祥物贴纸：传了 [language] 且该语言有对应贴纸时，透明贴纸直接贴在
//   图标右下角，沿透明轮廓勾细边分隔，不画方形底板，不盖住五段环；没有独立
//   吉祥物的语言（如 Lua）不显示；侧栏不传。
// - 侧栏与桌面项目表不把环套在图标外，而是在项目名右侧放紧凑的圆形五段进度
//   指示器 [MiniProgressRing]。

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import 'material_symbols.dart';
import 'project_icon_resolver.dart';
import 'workbench_tokens.dart';

/// 环的五个工步，顺时针从十二点钟方向开始。
enum LoopStep {
  /// 写需求（对齐）。
  plan,

  /// 改代码。
  code,

  /// 构建。
  build,

  /// 试用（验收）。
  tryout,

  /// 合并。
  merge,
}

/// 环一段的状态。下载的项目复用「构建」槽位画连续进度条，见
/// [ProjectAvatar.downloadProgress]。
enum StepStatus {
  /// 完成：图形主色（#1FCBA1）。
  done,

  /// 进行中：图形主色，呼吸。
  running,

  /// 等待：waitFill。
  waiting,

  /// 没过：errorFill。
  failed,

  /// 未到达：track。
  pending,
}

/// 环的静态几何（单位即逻辑像素，画布 56 时还原设计值）。
abstract final class RingGeometry {
  /// 设计基准画布边长。
  static const double canvas = 56;

  /// 弧中心半径（圆形小环参考）。
  static const double radius = 26;

  /// 线宽。
  static const double stroke = 3.6;

  /// 线头形状：圆头。
  static const StrokeCap cap = StrokeCap.round;

  /// 每段弧长占整圈比例。
  static const double segment = 0.135;

  /// 两段间隙占整圈比例。
  static const double gap = 0.065;

  /// 段数。
  static const int count = 5;

  /// 带环时内嵌方形边长占外径比例。
  static const double innerRatio = 0.66;

  /// 带环头像的线宽下限。「环超细时不要小于 3」。
  static const double minStroke = 3;

  /// 小尺寸头像（小于 30）的线宽。
  static const double smallStroke = 5;

  /// 呼吸周期。
  static const Duration pulsePeriod = QfliMotion.pulse;

  static double opacityAt(double phase) =>
      0.625 + 0.375 * math.cos(phase * math.pi * 2);
}

/// 项目头像（无文字、圆角方形、可选同心圆角方环与右下角语言吉祥物贴纸）。
class ProjectAvatar extends StatelessWidget {
  const ProjectAvatar({
    super.key,
    required this.projectId,
    required this.name,
    this.size = RingGeometry.canvas,
    this.steps,
    this.downloadProgress,
    this.repaint,
    this.hueOverride,
    this.iconPath,
    this.projectPath,
    this.iconImage,
    this.language,
    this.badgeGapColor,
  });

  /// 项目编号：散列取 8 档色相。
  final String projectId;

  /// 项目名：仅用于无障碍读屏标签，不在图标内绘制文字。
  final String name;

  /// 头像边长。带环时是环的外接画布边长。
  final double size;

  /// 五个工步的状态，按 [LoopStep] 顺序。为 null 且不下载时不画环。
  final List<StepStatus>? steps;

  /// 下载进度（0..1）。非空时复用「构建」槽位画连续进度条，
  /// 其余段按 [steps] 显示；[steps] 为 null 时其余段为 pending。
  final double? downloadProgress;

  /// 呼吸相位驱动（取值 0..1 循环，周期 [RingGeometry.pulsePeriod]）。
  /// null 时进行中那段恒为实色（reduce motion、静态预览用）。
  final Animation<double>? repaint;

  /// 测试用的色相覆写。产品代码传 null。
  final QfliAvatarHue? hueOverride;

  /// 用户为该项目选择的图标文件路径（优先级最高）。
  final String? iconPath;

  /// 项目根目录路径，用于自动探测项目内自带的应用图标（第二优先级）。
  final String? projectPath;

  /// 直接传入的图标图片（优先于文件路径解析，供内存图片或测试使用）。
  final ImageProvider? iconImage;

  /// 项目主语言。非空且对应语言有独立吉祥物时，在右下角贴语言吉祥物贴纸；
  /// 侧栏不传。
  final String? language;

  /// 右下角语言吉祥物贴纸的透明轮廓细边颜色；默认取当前主题的卡片底色。
  final Color? badgeGapColor;

  /// 小尺寸阈值。
  static const double smallSize = 30;

  /// 带环时线宽随尺寸缩放：小于 [smallSize] 取 [RingGeometry.smallStroke]，
  /// 否则按比例缩放且不小于 [RingGeometry.minStroke]。
  static double strokeFor(double size) => size < smallSize
      ? RingGeometry.smallStroke
      : math.max(
          RingGeometry.stroke * (size / RingGeometry.canvas),
          RingGeometry.minStroke,
        );

  /// 判断给定工步与下载进度是否需要绘制五段环。
  static bool isRingActive({
    List<StepStatus>? steps,
    double? downloadProgress,
  }) =>
      downloadProgress != null ||
      (steps != null &&
          !steps.every((s) => s == StepStatus.pending || s == StepStatus.done));

  @override
  Widget build(BuildContext context) {
    final colors = workbenchColors(context);
    final tokens = qfliTokens(context);
    final showRing = isRingActive(
      steps: steps,
      downloadProgress: downloadProgress,
    );
    final faceSize = showRing ? _ringAvatarSize : size * 0.9;
    final mascotAsset = languageMascotAsset(language);

    Widget face = _AvatarFace(
      projectId: projectId,
      size: faceSize,
      hueOverride: hueOverride,
      iconPath: iconPath,
      projectPath: projectPath,
      iconImage: iconImage,
    );

    if (mascotAsset != null) {
      final badgeSize = (faceSize * 0.48).clamp(12.0, 26.0);
      final haloWidth = faceSize < 30 ? 1.0 : 1.35;
      final haloColor = badgeGapColor ?? tokens.card;
      // 透明贴纸直接贴在内嵌图标右下角，沿自身透明轮廓勾细边，不盖住五段环。
      final offset = showRing ? 1.5 : 3.0;
      face = SizedBox.square(
        dimension: faceSize,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            face,
            Positioned(
              right: -offset,
              bottom: -offset,
              child: _LanguageMascotBadge(
                assetPath: mascotAsset,
                size: badgeSize,
                haloWidth: haloWidth,
                haloColor: haloColor,
              ),
            ),
          ],
        ),
      );
    }

    return SizedBox.square(
      dimension: size,
      // 读屏时只读完整项目名。
      child: Semantics(
        key: const ValueKey('project-avatar'),
        container: true,
        label: name,
        image: true,
        excludeSemantics: true,
        child: showRing
            ? CustomPaint(
                key: const ValueKey('project-avatar-ring'),
                painter: _RingPainter(
                  steps: _effectiveSteps,
                  downloadProgress: downloadProgress,
                  phase: QfliMotion.pulses(context) ? repaint : null,
                  colors: colors,
                  trackColor: tokens.track,
                  faceSize: faceSize,
                ),
                child: Center(child: face),
              )
            : Center(child: face),
      ),
    );
  }

  List<StepStatus> get _effectiveSteps {
    final s = steps ?? List.filled(RingGeometry.count, StepStatus.pending);
    assert(s.length == RingGeometry.count, 'steps 必须有 5 段');
    return s;
  }

  /// 带环时内嵌方形边长：外径（减线宽）的 66%。
  double get _ringAvatarSize {
    final stroke = strokeFor(size);
    final outerDiameter = size - stroke;
    return outerDiameter * RingGeometry.innerRatio;
  }
}

class _AvatarFace extends StatelessWidget {
  const _AvatarFace({
    required this.projectId,
    required this.size,
    this.hueOverride,
    this.iconPath,
    this.projectPath,
    this.iconImage,
  });

  final String projectId;
  final double size;
  final QfliAvatarHue? hueOverride;
  final String? iconPath;
  final String? projectPath;
  final ImageProvider? iconImage;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final hue = hueOverride ?? avatarHueFor(tokens, projectId);
    final borderRadius = QfliTokens.avatarBorderRadius(size);
    final resolvedProvider = _resolveImage();

    Widget fallback() => SymbolIcon(
      MaterialSymbols.folderFill,
      key: const ValueKey('project-avatar-folder'),
      size: (size * 0.56).clamp(10.0, 32.0),
      color: hue.ink,
    );

    return Container(
      key: const ValueKey('project-avatar-face'),
      width: size,
      height: size,
      alignment: Alignment.center,
      clipBehavior: resolvedProvider != null ? Clip.antiAlias : Clip.none,
      decoration: BoxDecoration(color: hue.bg, borderRadius: borderRadius),
      child: resolvedProvider != null
          ? Image(
              key: const ValueKey('project-avatar-image'),
              image: resolvedProvider,
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              errorBuilder: (context, error, stackTrace) => fallback(),
            )
          : fallback(),
    );
  }

  ImageProvider? _resolveImage() {
    if (iconImage != null) return iconImage;
    final path = resolveProjectIconPath(
      iconPath: iconPath,
      projectPath: projectPath,
    );
    if (path == null) return null;
    return FileImage(File(path));
  }
}

class _LanguageMascotBadge extends StatelessWidget {
  const _LanguageMascotBadge({
    required this.assetPath,
    required this.size,
    required this.haloWidth,
    required this.haloColor,
  });

  final String assetPath;
  final double size;
  final double haloWidth;
  final Color haloColor;

  static const _haloDirs = [
    Offset(1, 0),
    Offset(-1, 0),
    Offset(0, 1),
    Offset(0, -1),
    Offset(0.707, 0.707),
    Offset(-0.707, 0.707),
    Offset(0.707, -0.707),
    Offset(-0.707, -0.707),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      key: const ValueKey('project-avatar-mascot'),
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (final dir in _haloDirs)
            Positioned(
              left: dir.dx * haloWidth,
              top: dir.dy * haloWidth,
              width: size,
              height: size,
              child: Image.asset(
                assetPath,
                width: size,
                height: size,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                color: haloColor,
                colorBlendMode: BlendMode.srcIn,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              ),
            ),
          Image.asset(
            assetPath,
            width: size,
            height: size,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stackTrace) =>
                const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// 同心圆角方形五段进度环画笔。
class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.steps,
    required this.downloadProgress,
    required this.phase,
    required this.colors,
    required this.trackColor,
    required this.faceSize,
  }) : super(repaint: phase);

  final List<StepStatus> steps;
  final double? downloadProgress;
  final Animation<double>? phase;
  final WorkbenchColors colors;
  final Color trackColor;
  final double faceSize;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = ProjectAvatar.strokeFor(size.width);
    final outerSide = size.width - stroke;
    if (outerSide <= 0) return;

    final innerRadius = QfliTokens.avatarRadius(faceSize);
    final uniformGap = (outerSide - faceSize) / 2;
    final ringRadius = math.min(
      math.max(innerRadius + uniformGap, 0.0),
      outerSide / 2,
    );

    final contour = _buildRoundedSquarePath(size, outerSide, ringRadius);
    final metrics = contour.computeMetrics().toList(growable: false);
    if (metrics.isEmpty) return;
    final metric = metrics.first;
    final total = metric.length;
    if (total <= 0) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = RingGeometry.cap
      ..strokeJoin = StrokeJoin.round;

    final slotLen = total / RingGeometry.count;
    final segLen = total * RingGeometry.segment;
    final padLen = (slotLen - segLen) / 2;

    for (var i = 0; i < RingGeometry.count; i++) {
      final segStart = i * slotLen + padLen;
      final segEnd = segStart + segLen;
      final status = steps[i];
      final isDownloadSlot =
          downloadProgress != null && i == LoopStep.build.index;

      if (isDownloadSlot) {
        final progress = downloadProgress!.clamp(0.0, 1.0);
        final drawn = segLen * progress;
        paint.strokeCap = StrokeCap.butt;
        if (drawn > 0) {
          paint.color = colors.brandGraphic;
          canvas.drawPath(
            metric.extractPath(segStart, segStart + drawn),
            paint,
          );
        }
        if (drawn < segLen) {
          paint.color = trackColor;
          canvas.drawPath(metric.extractPath(segStart + drawn, segEnd), paint);
        }
        paint.strokeCap = RingGeometry.cap;
      } else {
        paint.color = _colorFor(status);
        if (status == StepStatus.running && phase != null) {
          paint.color = paint.color.withValues(
            alpha: RingGeometry.opacityAt(phase!.value),
          );
        }
        canvas.drawPath(metric.extractPath(segStart, segEnd), paint);
      }
    }
  }

  /// 构造从 12 点钟方向出发、顺时针闭合的圆角方形路径（使用 arcTo 避开
  /// Radius.circular，与主题源码静态检查保持一致）。
  static Path _buildRoundedSquarePath(
    Size size,
    double side,
    double cornerRadius,
  ) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final half = side / 2;
    final r = cornerRadius.clamp(0.0, half);
    final left = cx - half;
    final top = cy - half;
    final right = cx + half;
    final bottom = cy + half;

    final path = Path()..moveTo(cx, top);
    if (r <= 0.001) {
      path
        ..lineTo(right, top)
        ..lineTo(right, bottom)
        ..lineTo(left, bottom)
        ..lineTo(left, top)
        ..lineTo(cx, top);
      return path;
    }

    path
      ..lineTo(right - r, top)
      ..arcTo(
        Rect.fromCircle(center: Offset(right - r, top + r), radius: r),
        -math.pi / 2,
        math.pi / 2,
        false,
      )
      ..lineTo(right, bottom - r)
      ..arcTo(
        Rect.fromCircle(center: Offset(right - r, bottom - r), radius: r),
        0,
        math.pi / 2,
        false,
      )
      ..lineTo(left + r, bottom)
      ..arcTo(
        Rect.fromCircle(center: Offset(left + r, bottom - r), radius: r),
        math.pi / 2,
        math.pi / 2,
        false,
      )
      ..lineTo(left, top + r)
      ..arcTo(
        Rect.fromCircle(center: Offset(left + r, top + r), radius: r),
        math.pi,
        math.pi / 2,
        false,
      )
      ..lineTo(cx, top);
    return path;
  }

  Color _colorFor(StepStatus status) => switch (status) {
    StepStatus.done || StepStatus.running => colors.brandGraphic,
    StepStatus.waiting => colors.waitFill,
    StepStatus.failed => colors.errorFill,
    StepStatus.pending => trackColor,
  };

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.steps != steps ||
      oldDelegate.downloadProgress != downloadProgress ||
      oldDelegate.phase != phase ||
      oldDelegate.colors != colors ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.faceSize != faceSize;
}

/// 紧凑的圆形五段进度指示器：用于侧栏与桌面项目表，放在项目名右侧，
/// 不包在项目图标外面。安静/空闲项目不显示（返回空占位）。
class MiniProgressRing extends StatelessWidget {
  const MiniProgressRing({
    super.key,
    this.steps,
    this.downloadProgress,
    this.repaint,
    this.size = 16,
  });

  /// 五段工步状态；为空且无下载进度时不渲染。
  final List<StepStatus>? steps;

  /// 下载进度（0..1）；非空时复用「构建」槽位画连续进度条。
  final double? downloadProgress;

  /// 呼吸相位驱动（0..1 循环）。
  final Animation<double>? repaint;

  /// 圆环外接边长，默认 16。
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!ProjectAvatar.isRingActive(
      steps: steps,
      downloadProgress: downloadProgress,
    )) {
      return const SizedBox.shrink();
    }
    final colors = workbenchColors(context);
    final tokens = qfliTokens(context);
    final effectiveSteps =
        steps ?? List.filled(RingGeometry.count, StepStatus.pending);
    assert(effectiveSteps.length == RingGeometry.count, 'steps 必须有 5 段');

    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _MiniCircleRingPainter(
          steps: effectiveSteps,
          downloadProgress: downloadProgress,
          phase: QfliMotion.pulses(context) ? repaint : null,
          colors: colors,
          trackColor: tokens.track,
        ),
      ),
    );
  }
}

class _MiniCircleRingPainter extends CustomPainter {
  _MiniCircleRingPainter({
    required this.steps,
    required this.downloadProgress,
    required this.phase,
    required this.colors,
    required this.trackColor,
  }) : super(repaint: phase);

  final List<StepStatus> steps;
  final double? downloadProgress;
  final Animation<double>? phase;
  final WorkbenchColors colors;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = (size.width * 0.15).clamp(2.0, 3.0);
    final radius = (size.width - stroke) / 2;
    if (radius <= 0) return;

    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = RingGeometry.cap;

    const full = math.pi * 2;
    const slotAngle = full / RingGeometry.count;
    const segAngle = full * RingGeometry.segment;
    const padAngle = (slotAngle - segAngle) / 2;
    const startBase = -math.pi / 2;

    for (var i = 0; i < RingGeometry.count; i++) {
      final start = startBase + i * slotAngle + padAngle;
      final status = steps[i];
      final isDownloadSlot =
          downloadProgress != null && i == LoopStep.build.index;

      if (isDownloadSlot) {
        final progress = downloadProgress!.clamp(0.0, 1.0);
        final drawn = segAngle * progress;
        paint.strokeCap = StrokeCap.butt;
        if (drawn > 0) {
          paint.color = colors.brandGraphic;
          canvas.drawArc(rect, start, drawn, false, paint);
        }
        if (drawn < segAngle) {
          paint.color = trackColor;
          canvas.drawArc(rect, start + drawn, segAngle - drawn, false, paint);
        }
        paint.strokeCap = RingGeometry.cap;
      } else {
        paint.color = _colorFor(status);
        if (status == StepStatus.running && phase != null) {
          paint.color = paint.color.withValues(
            alpha: RingGeometry.opacityAt(phase!.value),
          );
        }
        canvas.drawArc(rect, start, segAngle, false, paint);
      }
    }
  }

  Color _colorFor(StepStatus status) => switch (status) {
    StepStatus.done || StepStatus.running => colors.brandGraphic,
    StepStatus.waiting => colors.waitFill,
    StepStatus.failed => colors.errorFill,
    StepStatus.pending => trackColor,
  };

  @override
  bool shouldRepaint(_MiniCircleRingPainter oldDelegate) =>
      oldDelegate.steps != steps ||
      oldDelegate.downloadProgress != downloadProgress ||
      oldDelegate.phase != phase ||
      oldDelegate.colors != colors ||
      oldDelegate.trackColor != trackColor;
}
