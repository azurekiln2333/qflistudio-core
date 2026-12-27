// 手机项目行的左滑动作条。
//
// 规格：design.md 手势表「项目行左滑」——
//   「露出『收藏』和『说件事』，要再点一下才做。滑到底也不自动执行。」
// 同一行里「同样的按钮」是详情里的收藏星与主按钮「说件事」，本组件只是
// 把这两个动作放到左滑里，不新增能力。
//
// 行为契约：
// - 只接受左滑（endToStart）。右滑、竖滑都让给父级（TabBarView 横切、
//   列表竖滚）：水平手势在竞技场里只有横移先过 slop 才会赢，竖向滚动
//   始终优先（design.md「横滑超过 12 且比竖向多一倍才算，竖着滚动优先」）。
// - 滑过阈值松手停在「打开」位，露出两个动作；没滑过就弹回收起。
// - 滑到底（拖过整行）也不自动执行任何动作；只有显式点动作按钮才执行。
// - 打开后：点动作执行并收起；点行内容先收起，不会先触发行内 InkWell
//   打开项目；系统返回先收起（由父级 PopScope 按 design.md「返回先关
//   最上面一层」接，本组件通过 [isOpen] 把状态暴露给父级）。
// - 减动画：不做滑动补间。动作条钉在行尾、叠在行上层，行不位移，动作
//   照样可点。
// - 语义：行读出「左滑出收藏和说件事」提示；两个动作是独立按钮，收藏
//   如实反映当前 favorite 状态。
//
// 颜色、圆角、时长、曲线唯一来源是 QfliTokens / QfliMotion，不写第二份数。

import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';

/// 手机项目行的左滑动作条。
///
/// [child] 是行本体（通常是一行项目卡）。左滑露出「收藏」「说件事」两个
/// 动作；点动作或收起由本组件处理，业务效果由 [onFavorite] / [onSay] 接。
class HomeProjectSwipe extends StatefulWidget {
  const HomeProjectSwipe({
    super.key,
    required this.child,
    required this.favorite,
    required this.onFavorite,
    required this.onSay,
  });

  /// 行本体。
  final Widget child;

  /// 当前收藏状态：动作图标与语义如实反映，执行交给 [onFavorite]。
  final bool favorite;

  /// 点「收藏」动作时调用。本组件不负责改数据，只发回调并收起。
  final VoidCallback onFavorite;

  /// 点「说件事」动作时调用。
  final VoidCallback onSay;

  /// 露出两个动作需要的开宽度（逻辑像素）。
  static const double actionExtent = 152;

  /// 单个动作按钮宽。
  static const double actionWidth = 76;

  /// 拖过该比例（相对 [actionExtent]）松手就停在打开位，否则弹回。
  static const double openThreshold = 0.4;

  /// 允许拖过开宽度的最大倍率（露出一小段回弹余量，但不会触发任何动作）。
  static const double overdragFactor = 1.4;

  /// 判定快甩的速度阈值（像素/秒）。
  static const double flingVelocity = 700;

  @override
  State<HomeProjectSwipe> createState() => HomeProjectSwipeState();
}

/// 暴露给父级：读取当前是否已打开，以及主动收起（系统返回、滚动、切页签）。
class HomeProjectSwipeState extends State<HomeProjectSwipe>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 当前露出量（像素，0 = 收起，[HomeProjectSwipe.actionExtent] = 全露）。
  double _dragExtent = 0;

  /// 是否已打开到动作位。
  bool get isOpen => _revealed >= HomeProjectSwipe.actionExtent - 0.5;

  /// 补间目标；null 表示不在补间，露出量就是 [_dragExtent]。
  double? _animTarget;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, value: 0)
      // 只在补间真正跑完那一帧把露出量定到目标并清目标。这一份状态监听
      // 在 initState 挂、dispose 摘，不随补间次数增加。
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && _animTarget != null) {
          setState(() {
            _dragExtent = _animTarget!;
            _animTarget = null;
          });
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Duration get _duration => QfliMotion.duration(context, QfliMotion.enter);
  Curve get _curve => QfliMotion.curve(context, QfliMotion.move);

  // -------------------------------------------------------------------------
  // 手势。Flutter 手势竞技场已保证：横向位移先过 slop 才赢，竖滚优先。
  // 因此这里不必再加自定义锁，直接吃横向拖即可，右滑（正位移）被钳到 0。
  // 手势一落到行上就先停掉进行中的补间，避免快速反复拖动残留动画。
  // -------------------------------------------------------------------------

  void _onDragStart(DragStartDetails details) {
    // 快速反复拖动：先把当前补间进度定格成拖动值，再停补间，避免回跳。
    _commitAnim();
  }

  void _onDragUpdate(DragUpdateDetails details) {
    // primaryDelta：向左为负。累加露出量 = 当前 - 位移（左移增大露出）。
    final next = _dragExtent - (details.primaryDelta ?? 0);
    setState(() {
      _dragExtent = next.clamp(
        0.0,
        HomeProjectSwipe.actionExtent * HomeProjectSwipe.overdragFactor,
      );
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final vx = details.velocity.pixelsPerSecond.dx;
    if (vx <= -HomeProjectSwipe.flingVelocity) {
      _animateTo(HomeProjectSwipe.actionExtent); // 快左甩打开。
    } else if (vx >= HomeProjectSwipe.flingVelocity) {
      _animateTo(0); // 快右甩收起。
    } else {
      final target =
          _dragExtent >=
              HomeProjectSwipe.actionExtent * HomeProjectSwipe.openThreshold
          ? HomeProjectSwipe.actionExtent
          : 0.0;
      _animateTo(target);
    }
  }

  void _onDragCancel() {
    _animateTo(isOpen ? HomeProjectSwipe.actionExtent : 0);
  }

  /// 把进行中的补间进度提交成拖动值并停补间，listener 只挂状态那一份。
  void _commitAnim() {
    if (_animTarget == null) {
      _controller.stop();
      return;
    }
    final settled = _revealed;
    _controller.stop();
    setState(() {
      _dragExtent = settled;
      _animTarget = null;
    });
  }

  /// 用「控制器 0→1 × 当前露出量到目标」驱动补间，只挂一份状态监听
  /// 在 initState，不逐次 addListener，快速反复调用也不残留。
  void _animateTo(double target) {
    _commitAnim();
    if ((_dragExtent - target).abs() < 0.5) {
      if (_dragExtent != target) setState(() => _dragExtent = target);
      return;
    }
    setState(() => _animTarget = target);
    _controller
      ..duration = _duration
      ..forward(from: 0);
  }

  /// 收起。供「点行内容」「点行外」「执行动作后」「系统返回」调用。
  void collapse() {
    if (_revealed <= 0) return;
    _animateTo(0);
  }

  void _handleFavorite() {
    collapse();
    widget.onFavorite();
  }

  void _handleSay() {
    collapse();
    widget.onSay();
  }

  /// 当前帧实际露出量：补间中用控制器插值，否则就是拖动值。
  double get _revealed {
    final target = _animTarget;
    if (target == null) return _dragExtent;
    final t = _curve.transform(_controller.value.clamp(0.0, 1.0));
    return _dragExtent + (target - _dragExtent) * t;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final reduceMotion = QfliMotion.reduceMotionOf(context);

    final favoriteLabel = widget.favorite ? '取消收藏' : '收藏';
    final favoriteIcon = widget.favorite
        ? Icons.star_rounded
        : Icons.star_outline_rounded;

    return Semantics(
      container: true,
      hint: '左滑出收藏和说件事',
      child: GestureDetector(
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: _onDragCancel,
        behavior: HitTestBehavior.translucent,
        // 补间用同一份 controller 驱动，每帧重建 Stack；拖动用 setState 重建。
        // AnimatedBuilder 只读 controller，不在 build 里新注册依赖。
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final r = _revealed;
            return Stack(
              children: [
                // 行本体：随拖动左移（减动画时不动）。已打开时点行内容先收起，
                // 不触发行内 InkWell。
                _RowLayer(
                  extent: r,
                  reduceMotion: reduceMotion,
                  onCollapse: collapse,
                  child: widget.child,
                ),
                // 动作条：钉在行尾右侧、叠在行上层。露出区可点；减动画下也
                // 在这一层，不被原行盖住。
                Positioned.fill(
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: _ActionStrip(
                      dragExtent: r,
                      extent: HomeProjectSwipe.actionExtent,
                      actionWidth: HomeProjectSwipe.actionWidth,
                      reduceMotion: reduceMotion,
                      favoriteLabel: favoriteLabel,
                      favoriteIcon: favoriteIcon,
                      onFavorite: _handleFavorite,
                      onSay: _handleSay,
                      brand: tokens.brand,
                      onBrand: tokens.onBrand,
                      tonal: tokens.tonal,
                      onTonal: tokens.onTonal,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 行本体层。正常模式随露出量左移；已打开时点行内容只收起、不打开项目。
class _RowLayer extends StatelessWidget {
  const _RowLayer({
    required this.extent,
    required this.reduceMotion,
    required this.onCollapse,
    required this.child,
  });

  final double extent;
  final bool reduceMotion;
  final VoidCallback onCollapse;
  final Widget child;

  bool get _isOpen => extent >= HomeProjectSwipe.actionExtent - 0.5;

  @override
  Widget build(BuildContext context) {
    final row = Transform.translate(
      offset: reduceMotion ? Offset.zero : Offset(-extent, 0),
      child: child,
    );
    // 未打开：原样返回，行内 InkWell 正常点（打开项目等）。
    if (!_isOpen) return row;
    // 已打开：用一层透明遮罩吃掉点击，点行内容只触发收起，不打开项目。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onCollapse,
      child: AbsorbPointer(child: row),
    );
  }
}

/// 露出的两个动作：收藏、说件事。钉在行尾、叠在行上层。
class _ActionStrip extends StatelessWidget {
  const _ActionStrip({
    required this.dragExtent,
    required this.extent,
    required this.actionWidth,
    required this.reduceMotion,
    required this.favoriteLabel,
    required this.favoriteIcon,
    required this.onFavorite,
    required this.onSay,
    required this.brand,
    required this.onBrand,
    required this.tonal,
    required this.onTonal,
  });

  final double dragExtent;
  final double extent;
  final double actionWidth;
  final bool reduceMotion;
  final String favoriteLabel;
  final IconData favoriteIcon;
  final VoidCallback onFavorite;
  final VoidCallback onSay;
  final Color brand;
  final Color onBrand;
  final Color tonal;
  final Color onTonal;

  @override
  Widget build(BuildContext context) {
    // 完全收起时不渲染动作，动作既不可见也不可达。
    if (dragExtent <= 0) return const SizedBox.shrink();

    final strip = SizedBox(
      width: extent,
      child: Row(
        children: [
          _ActionButton(
            width: actionWidth,
            color: tonal,
            foreground: onTonal,
            icon: favoriteIcon,
            label: favoriteLabel,
            actionKey: const ValueKey('home-project-swipe-favorite'),
            onTap: onFavorite,
          ),
          _ActionButton(
            width: actionWidth,
            color: brand,
            foreground: onBrand,
            icon: Icons.chat_bubble_outline_rounded,
            label: '说件事',
            actionKey: const ValueKey('home-project-swipe-say'),
            onTap: onSay,
          ),
        ],
      ),
    );

    if (reduceMotion) {
      // 减动画：露出量 > 0 即淡入，不做位移。动作条在行上层，可点。
      return Opacity(
        opacity: (dragExtent / extent).clamp(0.0, 1.0),
        child: strip,
      );
    }
    // 正常：露出区随位移从右侧滑入，宽度固定，超出裁掉。
    final widthFactor = (dragExtent / extent).clamp(0.0, 1.0);
    return ClipRect(
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        widthFactor: widthFactor,
        child: strip,
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.width,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.label,
    required this.actionKey,
    required this.onTap,
  });

  final double width;
  final Color color;
  final Color foreground;
  final IconData icon;
  final String label;
  final Key actionKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: double.infinity,
      child: Material(
        color: color,
        child: InkWell(
          key: actionKey,
          onTap: onTap,
          child: Semantics(
            button: true,
            label: label,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 22, color: foreground),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
