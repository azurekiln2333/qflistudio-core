import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';

/// 按压反馈容器。把 [child] 包一层，按下时按平台决定是否缩放。
///
/// 按下、松开、取消都转发给 点击回调 所在的子树（通常是 InkWell），
/// 这里只管缩放，不管点击逻辑。
class PressableScale extends StatefulWidget {
  const PressableScale({super.key, required this.child});

  /// 被包裹的内容（通常是一行或一张卡，内部含 InkWell）。
  final Widget child;

  /// 按下缩放比：统一取 [QfliMotion.pressScale]（0.98）。
  static const double pressedScale = QfliMotion.pressScale;

  /// 按下 / 松开动画时长（design.md `tap` = 100 毫秒）。
  static const Duration duration = QfliMotion.tap;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: PressableScale.duration,
      reverseDuration: PressableScale.duration,
      value: 0,
    );
    _scale = Tween<double>(
      begin: 1,
      end: PressableScale.pressedScale,
    ).animate(CurveTween(curve: QfliMotion.move).animate(_controller));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _enabled {
    // 只在移动平台缩放；桌面只保留 InkWell 的 pressed overlay。
    final platform = Theme.of(context).platform;
    return switch (platform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.fuchsia => true,
      _ => false,
    };
  }

  void _down(PointerDownEvent _) {
    _controller.forward(from: _controller.value); // 1 → 0.97。
  }

  void _release([PointerEvent? _]) {
    // 长按进入多选会先替换项目行，抬手仍会发给原来的 Listener。
    if (!mounted) return;
    _controller.reverse(from: _controller.value); // 回到 1。
  }

  @override
  Widget build(BuildContext context) {
    // 桌面不包指针监听，也不缩：直接返回 child，避免额外的命中测试层。
    if (!_enabled || QfliMotion.reduceMotionOf(context)) return widget.child;
    // 用 Listener 而非 GestureDetector：指针通知不参与手势竞技场，
    // 不与子树 InkWell 的 onTap 冲突。
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerUp: _release,
      onPointerCancel: _release,
      child: ScaleTransition(scale: _scale, child: widget.child),
    );
  }
}
