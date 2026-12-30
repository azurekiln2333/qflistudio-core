import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../store/settings_store.dart';
import 'qfli_glass_preference.dart';
import 'qfli_tokens.dart';

/// 桌面弹出层的局部玻璃（命令浮层、弹出菜单、对话框）。
///
/// 上一版整窗透明又丑又卡，所以模糊只留在弹出层：挂载着 [QfliPopupGlass]
/// 的层存在期间才有一个 `BackdropFilter`，常驻区域（侧栏、顶栏、主卡、
/// 右栏）一律不加。
///
/// 表面参数（Step 2 单）：底色 `card` 加 [opacity]（约 0.85）+ 1px
/// `line` 描边 + 一层柔和阴影，模糊 [sigma] 不超过 12。降级为实色
/// （`card`，不透明）的条件：系统高对比度、系统「降低透明度」、减弱动态
/// （低内存/帧率降级信号经 [lowMemory] 注入，内存压力回调本次挂载内
/// 降级），或用户在设置里把玻璃效果关掉。
///
/// 与 [QfliGlass] 的分工：`resolveQfliGlassEnabled` 对桌面一律纯色（t15
/// 整窗磨砂的结论），弹出层是新一轮决定，所以这里走自己的合成逻辑，
/// 不改全局判定，也不影响 bar/overlay 两处老角色。
///
/// 圆角只用 [QfliTokens.radiusAll]，不写渐变，颜色只取 `QfliTokens`。
class QfliPopupGlass extends StatefulWidget {
  const QfliPopupGlass({
    super.key,
    required this.child,
    this.settings,
    this.enabled,
    this.lowMemory = false,
    this.opacity = 0.85,
    this.borderRadius = QfliTokens.radiusAll,
  });

  final Widget child;

  /// 应用设置。提供时把用户玻璃偏好与减弱动态合并进启用状态。
  final SettingsStore? settings;

  /// 不经过 [SettingsStore] 的调用方直接给启用状态（缺省 true）。
  final bool? enabled;

  /// 低内存或滚动连续掉帧的运行时降级信号（design.md 纯色回退）。
  final bool lowMemory;

  /// 玻璃态底色的不透明度（实色回退恒为 1）。
  final double opacity;

  final BorderRadiusGeometry borderRadius;

  /// 弹出层模糊上限：design.md 的 24 是整窗时代的值，弹出层用 12。
  static const double sigma = 12;

  /// 弹出层阴影只有一层，柔和、不带色。
  static const List<BoxShadow> shadows = [
    BoxShadow(color: Color(0x18000000), blurRadius: 16, offset: Offset(0, 6)),
  ];

  /// 合成弹出层玻璃启用状态（纯函数，测试直接注入信号）。
  ///
  /// [preference] 传 `SettingsStore.effectiveGlassPreference`（应用内
  /// 减弱动态已合并成 off）；没接设置时由 [reduceMotion] 传系统
  /// `disableAnimations`。与全局玻璃判定唯一的差别是桌面不一刀切纯色：
  /// 桌面弹出层是局部小面积模糊，成本可控（Step 2 单）。其余回退一致。
  static bool resolveEnabled({
    required bool callerEnabled,
    required QfliGlassPreference preference,
    required bool reduceMotion,
    required bool highContrast,
    required bool reduceTransparency,
    required bool lowMemory,
  }) {
    if (!callerEnabled) return false;
    if (preference == QfliGlassPreference.off) return false;
    if (reduceMotion || highContrast || reduceTransparency) return false;
    if (lowMemory) return false;
    return true;
  }

  @override
  State<QfliPopupGlass> createState() => _QfliPopupGlassState();
}

class _QfliPopupGlassState extends State<QfliPopupGlass>
    with WidgetsBindingObserver {
  /// 「降低透明度」原生探针结果。null 表示尚未返回或失败，按 false 处理：
  /// 读不到不拦玻璃（与 bar 角色「探针返回前一律纯色」不同——弹出层
  /// 生命周期以秒计，先实色再闪成玻璃比先玻璃更难受，且桌面平台
  /// 该开关罕见）。
  bool? _reduceTransparency;

  /// 系统报过内存压力：本次挂载期间降级实色，不加回来。
  bool _memoryPressured = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.settings?.addListener(_onChanged);
    _probe();
  }

  @override
  void didUpdateWidget(QfliPopupGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings?.removeListener(_onChanged);
      widget.settings?.addListener(_onChanged);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.settings?.removeListener(_onChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台时重探：系统开关可能在后台被改掉。
    if (state == AppLifecycleState.resumed) _probe();
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    if (_memoryPressured) return;
    setState(() => _memoryPressured = true);
  }

  void _onChanged() => setState(() {});

  Future<void> _probe() async {
    final reduce = await probeReduceTransparency();
    if (!mounted) return;
    setState(() => _reduceTransparency = reduce);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final settings = widget.settings;
    final glass = QfliPopupGlass.resolveEnabled(
      callerEnabled: widget.enabled ?? true,
      preference:
          settings?.effectiveGlassPreference ?? QfliGlassPreference.auto,
      reduceMotion:
          settings == null && MediaQuery.disableAnimationsOf(context),
      highContrast: MediaQuery.highContrastOf(context),
      reduceTransparency: _reduceTransparency ?? false,
      lowMemory: widget.lowMemory || _memoryPressured,
    );
    return _surface(tokens, glass);
  }

  Widget _surface(QfliTokens tokens, bool glass) {
    final decoration = BoxDecoration(
      color: glass
          ? tokens.card.withValues(alpha: widget.opacity)
          : tokens.card,
      borderRadius: widget.borderRadius,
      border: Border.all(color: tokens.line),
      boxShadow: QfliPopupGlass.shadows,
    );
    Widget surface = DecoratedBox(decoration: decoration, child: widget.child);
    if (glass) {
      surface = BackdropFilter(
        filter: ui.ImageFilter.blur(
          sigmaX: QfliPopupGlass.sigma,
          sigmaY: QfliPopupGlass.sigma,
        ),
        child: surface,
      );
    }
    // BackdropFilter 必须先裁剪，不裁会糊掉整屏（design.md 玻璃）。
    return ClipRRect(borderRadius: widget.borderRadius, child: surface);
  }
}
