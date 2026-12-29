// 项目头像与五段状态环。规格：qflistudio-next 任务 12-26-workbench-ui
// design.md § 核心组件 1（用户 2026-12-26 已定）。
//
// 结构：
// - 不带环：方形（统一圆角），字母 + 色相底。
// - 带环：环形画布内放一个方形（环外径的 66%），外径减线宽的一半。
// - 整体小于 30 时：静态仍只画方块；有环的只留字和环，不画方块，
//   线宽 5。
//
// 环只在项目跑着或有等待时出现；纯静态项目不画（「在动」是异常状态）。
// 进行中那段呼吸：1.6 秒从实到 1/4 透明度回实，continuous。动画由
// [repaint] 驱动：调度者（列表页）持一个 1.6 秒的 AnimationController
// 统一驱动一屏里所有在动的环，并负责 reduce motion 与超过 20 个在动时
// 停驱动。不传 [repaint] 时进行中那段恒为实色。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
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
  /// 完成：主色。
  done,

  /// 进行中：图形主色，呼吸。
  running,

  /// 等待：主色改 waitFill。
  waiting,

  /// 没过：主色改 errorFill。
  failed,

  /// 未到达：track。
  pending,
}

/// 环的静态几何（单位即逻辑像素，画布 56 时还原设计值）。
abstract final class RingGeometry {
  /// 设计基准画布边长。
  static const double canvas = 56;

  /// 弧中心半径。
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

/// 项目头像。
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
    this.circular = false,
  });

  /// 项目编号：只用来散列取色相。
  final String projectId;

  /// 项目名：头像取首字符。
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

  /// 画成圆形（桌面项目表按设计图用圆头像）。默认 false 保留方形，
  /// 不影响侧栏 / 项目卡 / 手机端的方形头像。
  final bool circular;

  /// 小尺寸阈值。小于此值时：静态只画方块；有环的只留字和环，
  /// 不画内部方块，线宽取 [RingGeometry.smallStroke]。
  static const double smallSize = 30;

  /// 带环时线宽随尺寸缩放：小于 [smallSize] 取 [RingGeometry.smallStroke]，
  /// 否则按比例缩放且不小于 [RingGeometry.minStroke]。
  static double strokeFor(double size) => size < smallSize
      ? RingGeometry.smallStroke
      : math.max(
          RingGeometry.stroke * (size / RingGeometry.canvas),
          RingGeometry.minStroke,
        );

  @override
  Widget build(BuildContext context) {
    final colors = workbenchColors(context);
    final small = size < smallSize;
    final showRing = !_isStatic;
    // 小于 30 且有环：只留字，不画方块。
    final avatar = _AvatarFace(
      projectId: projectId,
      name: name,
      size: small && showRing
          ? size
          : (showRing ? _ringAvatarSize : size * 0.9),
      hueOverride: hueOverride,
      faceless: small && showRing,
      circular: circular,
    );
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
                painter: _RingPainter(
                  steps: _effectiveSteps,
                  downloadProgress: downloadProgress,
                  phase: QfliMotion.pulses(context) ? repaint : null,
                  colors: colors,
                  trackColor: qfliTokens(context).track,
                ),
                child: Center(child: avatar),
              )
            : Center(child: avatar),
      ),
    );
  }

  bool get _isStatic =>
      downloadProgress == null &&
      (steps == null ||
          steps!.every((s) => s == StepStatus.pending || s == StepStatus.done));

  List<StepStatus> get _effectiveSteps {
    final s = steps ?? List.filled(RingGeometry.count, StepStatus.pending);
    assert(s.length == RingGeometry.count, 'steps 必须有 5 段');
    return s;
  }

  /// 带环时内嵌方形边长：外径（减线宽一半）的 66%。
  double get _ringAvatarSize {
    final stroke = strokeFor(size);
    final outerDiameter = size - stroke;
    return outerDiameter * RingGeometry.innerRatio;
  }
}

class _AvatarFace extends StatelessWidget {
  const _AvatarFace({
    required this.projectId,
    required this.name,
    required this.size,
    this.hueOverride,
    this.faceless = false,
    this.circular = false,
  });

  final String projectId;
  final String name;
  final double size;
  final QfliAvatarHue? hueOverride;

  /// 只留字不画方块（小尺寸有环头像）。
  final bool faceless;

  /// 画成圆形（桌面项目表）；默认 false 保留方形。
  final bool circular;

  @override
  Widget build(BuildContext context) {
    // 色值唯一来源是主题 QfliTokens：当前主题的 token 已给出当前亮度
    // 正确的底/字色（浅底深字、深底浅字），不再按 brightness 选。
    final tokens = qfliTokens(context);
    final hue = hueOverride ?? avatarHueFor(tokens, projectId);
    final trimmed = name.trim();
    final letter = trimmed.isEmpty ? '?' : trimmed.characters.first;
    final text = Text(
      letter,
      key: const ValueKey('project-avatar-letter'),
      style: Theme.of(context).textTheme.titleMedium?.copyWith(color: hue.ink),
    );
    if (faceless) {
      return SizedBox(
        key: const ValueKey('project-avatar-face'),
        width: size,
        height: size,
        child: Center(
          child: FittedBox(
            child: Padding(padding: const EdgeInsets.all(2), child: text),
          ),
        ),
      );
    }
    return Container(
      key: const ValueKey('project-avatar-face'),
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hue.bg,
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : QfliTokens.radiusAll,
      ),
      child: FittedBox(
        child: Padding(padding: const EdgeInsets.all(2), child: text),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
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
    final stroke = ProjectAvatar.strokeFor(size.width);
    final center = size.center(Offset.zero);
    // 环中心半径占可用半径（外径减线宽一半）的比例，由基准值换算。
    const usable = RingGeometry.canvas / 2 - RingGeometry.stroke / 2;
    final radius = (size.width - stroke) / 2 * (RingGeometry.radius / usable);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = RingGeometry.cap;

    const full = math.pi * 2;
    const slotAngle = full / RingGeometry.count;
    const segAngle = full * RingGeometry.segment;
    const padAngle = (slotAngle - segAngle) / 2;
    final startBase = -math.pi / 2 - segAngle / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    for (var i = 0; i < RingGeometry.count; i++) {
      final start = startBase + i * slotAngle + padAngle;
      final status = steps[i];
      final isDownloadSlot =
          downloadProgress != null && i == LoopStep.build.index;
      paint.color = _colorFor(status);
      if (status == StepStatus.running && phase != null) {
        paint.color = paint.color.withValues(
          alpha: RingGeometry.opacityAt(phase!.value),
        );
      }
      if (isDownloadSlot) {
        // 下载复用「构建」槽位：连续进度条铺满该槽的进度部分，
        // 剩余用 track 补满。
        final progress = downloadProgress!.clamp(0.0, 1.0);
        const slotSweep = slotAngle - padAngle * 2;
        final drawn = slotSweep * progress;
        paint.strokeCap = StrokeCap.butt;
        paint.color = colors.brand;
        if (drawn > 0) {
          canvas.drawArc(rect, start, drawn, false, paint);
        }
        if (drawn < slotSweep) {
          paint.color = trackColor;
          canvas.drawArc(rect, start + drawn, slotSweep - drawn, false, paint);
        }
        paint.strokeCap = RingGeometry.cap;
      } else {
        canvas.drawArc(rect, start, segAngle, false, paint);
      }
    }
  }

  Color _colorFor(StepStatus status) => switch (status) {
    StepStatus.done || StepStatus.running => colors.brand,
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
      oldDelegate.trackColor != trackColor;
}
