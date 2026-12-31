import 'package:flutter/material.dart';

import '../shell/large_screen_controller.dart';
import '../theme/qfli_tokens.dart';

/// 教程页和工具页跟首页共用的字号（design.md 的字体表）。
///
/// 电脑的数写全：平板也用大屏布局，但它的主题还是手机字号。
abstract final class PageText {
  static bool _desktop(BuildContext context) =>
      LargeScreenScope.maybeOf(context) != null;

  /// 页面标题：电脑 23/28，跟首页的「项目」一样。
  static TextStyle? title(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return text.titleLarge?.copyWith(color: qfliTokens(context).ink);
  }

  /// 分组标题：手机 22/28，电脑是 12/17 的灰字。
  static TextStyle? group(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final tokens = qfliTokens(context);
    if (_desktop(context)) {
      return text.labelSmall?.copyWith(
        fontSize: 12,
        height: 17 / 12,
        fontWeight: FontWeight.w500,
        color: tokens.mute,
      );
    }
    return text.titleLarge?.copyWith(color: tokens.ink);
  }

  /// 说明：手机 14/20，电脑 12.5/18，都是灰字。
  static TextStyle? caption(BuildContext context) {
    final desktop = _desktop(context);
    return Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: desktop ? 12.5 : 14,
      height: desktop ? 18 / 12.5 : 20 / 14,
      color: qfliTokens(context).mute,
    );
  }
}

/// 筛选条的样子，跟首页一致。
///
/// 手机：选中是薄荷底加勾，没选中是一圈细边框。电脑：选中是灰底深字，
/// 没选中只有字。
@immutable
class PageChipStyle {
  const PageChipStyle._({
    required this.label,
    required this.background,
    required this.selectedColor,
    required this.side,
    required this.padding,
    required this.showCheckmark,
    required this.checkmarkColor,
  });

  factory PageChipStyle.of(BuildContext context, {required bool selected}) {
    final tokens = qfliTokens(context);
    final base = Theme.of(context).textTheme.labelLarge;
    if (LargeScreenScope.maybeOf(context) != null) {
      return PageChipStyle._(
        label: base?.copyWith(
          fontSize: 13.5,
          height: 20 / 13.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? tokens.ink : tokens.mute,
        ),
        background: tokens.card,
        selectedColor: tokens.sunk,
        side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        showCheckmark: false,
        checkmarkColor: tokens.ink,
      );
    }
    return PageChipStyle._(
      label: base?.copyWith(
        fontSize: 14,
        height: 20 / 14,
        fontWeight: FontWeight.w600,
        color: selected ? tokens.onTonal : tokens.mute,
      ),
      background: tokens.bg,
      selectedColor: tokens.tonal,
      side: BorderSide(color: selected ? Colors.transparent : tokens.outline),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      showCheckmark: selected,
      checkmarkColor: tokens.onTonal,
    );
  }

  /// 两个筛选条之间的距离。
  static double gap(BuildContext context) =>
      LargeScreenScope.maybeOf(context) != null ? 2 : 8;

  final TextStyle? label;

  /// 页面自己的底色。写成透明的话，芯片会露出主题的画布色，电脑白卡上就
  /// 多出一块灰底。
  final Color background;
  final Color selectedColor;
  final BorderSide side;
  final EdgeInsets padding;
  final bool showCheckmark;
  final Color checkmarkColor;
}

/// 一组列表是一整块：外面四个角是统一的圆角，行之间只留 2 的缝。
abstract final class PageListBlock {
  static const double gap = 2;

  static BorderRadius radius({required bool first, required bool last}) =>
      BorderRadius.vertical(
        top: first ? const Radius.circular(QfliTokens.radius) : Radius.zero,
        bottom: last ? const Radius.circular(QfliTokens.radius) : Radius.zero,
      );
}
