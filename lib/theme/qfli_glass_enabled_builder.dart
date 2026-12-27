// 玻璃启用状态的唯一产品消费者。
//
// 把七个信号合成一个 `enabled` bool：
//   1. SettingsStore.glassPreference（auto/on/off）
//   2. SettingsStore.reduceMotion（应用内「减弱动态效果」，强制纯色）
//   3. MediaQuery.highContrastOf
//   4. probeReduceTransparency（qflistudio/accessibility 通道）
//   5. probeAndroidSdkInt（仅安卓；其它平台忽略）
//   6. lowMemory（低内存或滚动连续掉帧的运行时降级信号，由调用方注入）
//   7. didHaveMemoryPressure（系统内存压力回调，一旦触发本次会话即降级）
//
// 探针返回前与探针失败都安全显示纯色（enabled: false）。安卓、iOS、鸿蒙
// 在原生值返回前一律纯色，不猜平台能力；返回后按结果重建。应用回到前台
// 时重新探一次，因为系统开关（降低透明度、安卓版本不可变但设置可改）
// 可能在后台被用户改动。系统报内存压力时降级纯色，与 design.md「卡的
// 时候先丢什么」第 1 级一致，这次挂载期间不再加回来。SettingsStore 是
// ChangeNotifier，偏好变化触发刷新；MediaQuery 变化（高对比度）由框架
// 在 build 时直读，不需要额外状态。
//
// 不改 QfliGlass API：builder 只产出 bool，调用方传给 QfliGlass.enabled。
// reduceMotion 与 glassPreference 的合并由 SettingsStore.effectiveGlassPreference
// 完成，本 builder 只负责把系统信号（高对比度、降透明度、SDK、低内存、
// 内存压力）接进来。

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';

import '../store/settings_store.dart';
import 'qfli_glass_preference.dart';

/// 合成玻璃启用状态的 builder。
///
/// 用法：
/// ```dart
/// QfliGlassEnabledBuilder(
///   settings: settings,
///   builder: (context, enabled) => QfliGlass(
///     role: QfliGlassRole.bar,
///     enabled: enabled,
///     child: ...,
///   ),
/// )
/// ```
class QfliGlassEnabledBuilder extends StatefulWidget {
  const QfliGlassEnabledBuilder({
    super.key,
    required this.settings,
    required this.builder,
    this.lowMemory = false,
  });

  /// 应用设置。玻璃偏好从这里读，偏好变化时重建。
  final SettingsStore settings;

  /// 用合成后的 enabled 构建子树。
  final Widget Function(BuildContext context, bool enabled) builder;

  /// 低内存或滚动连续掉帧的运行时降级信号。
  ///
  /// 为 true 时强制纯色（对应 design.md「卡的时候先丢什么」第 1 级与
  /// 「纯色回退」的低内存条目）。默认 false。信号源尚未接入时保持默认，
  /// 不在这里读任何不存在的原生通道。
  final bool lowMemory;

  @override
  State<QfliGlassEnabledBuilder> createState() =>
      _QfliGlassEnabledBuilderState();
}

class _QfliGlassEnabledBuilderState extends State<QfliGlassEnabledBuilder>
    with WidgetsBindingObserver {
  /// 原生探针结果。null 表示尚未返回或失败，按安全值（纯色）处理。
  bool? _reduceTransparency;
  int? _androidSdkInt;

  /// 探针是否已返回（无论成功或失败）。未返回时一律纯色。
  bool _probeCompleted = false;
  int _probeRevision = 0;

  /// 系统报过内存压力。一旦为 true，本次挂载期间强制纯色，不加回来。
  bool _memoryPressured = false;

  @override
  void initState() {
    super.initState();
    widget.settings.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    _probe();
  }

  @override
  void didUpdateWidget(QfliGlassEnabledBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings != widget.settings) {
      oldWidget.settings.removeListener(_onSettingsChanged);
      widget.settings.addListener(_onSettingsChanged);
    }
    // lowMemory 是普通字段，build 时直读，不需要额外处理。
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 回到前台时重探：「降低透明度」等系统开关可能在后台被改掉。
    // 重探返回前不改动已显示的值，避免闪烁。
    if (state == AppLifecycleState.resumed) {
      _probe();
    }
  }

  @override
  void didHaveMemoryPressure() {
    // 系统报内存压力：降级纯色，对应 design.md「卡的时候先丢什么」第 1 级。
    // 这次挂载期间不再加回来，避免压力没真正解除就反复切换。
    super.didHaveMemoryPressure();
    if (_memoryPressured) return;
    setState(() => _memoryPressured = true);
  }

  void _onSettingsChanged() {
    setState(() {});
  }

  /// 异步探原生值。探针失败或超时保持 null，但标记已完成。
  ///
  /// 已显示的值在重探返回前保持不变：探针完成只更新结果，不先把界面
  /// 打回纯色再等，避免回前台时闪一下。
  Future<void> _probe() async {
    final revision = ++_probeRevision;
    final reduce = await probeReduceTransparency();
    final sdk = !kIsWeb && Platform.isAndroid
        ? await probeAndroidSdkInt()
        : null;
    if (!mounted || revision != _probeRevision) return;
    setState(() {
      _reduceTransparency = reduce;
      _androidSdkInt = sdk;
      _probeCompleted = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    // reduceMotion 与 glassPreference 的合并由 SettingsStore 完成：
    // 减弱动态开启时 effectiveGlassPreference 返回 off。
    final preference = widget.settings.effectiveGlassPreference;
    final highContrast = MediaQuery.highContrastOf(context);

    // 探针返回前一律纯色（安卓、iOS、鸿蒙、桌面都一样）：不猜平台能力，
    // 首帧宁可在能模糊的机器上纯色，也不在不能模糊的机器上掉帧。
    // 探针完成后：reduceTransparency 读不到按 false，SDK 按「未知」处理，
    // 由 resolveQfliGlassEnabled 的安卓分支回退纯色。
    final enabled = _probeCompleted
        ? resolveQfliGlassEnabled(
            preference: preference,
            highContrast: highContrast,
            reduceTransparency: _reduceTransparency ?? false,
            lowMemory: widget.lowMemory || _memoryPressured,
            operatingSystem: kIsWeb ? 'web' : Platform.operatingSystem,
            androidSdkInt: _androidSdkInt,
          )
        : false;

    return widget.builder(context, enabled);
  }
}
