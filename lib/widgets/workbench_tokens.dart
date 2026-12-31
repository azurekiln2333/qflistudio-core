// 新工作台共用件的视觉常量适配层。
//
// 颜色、圆角与头像色相的唯一来源是主题的 `QfliTokens`
//（lib/theme/qfli_tokens.dart），本文件不写第二份数值。组件通过
// [workbenchColors] 从 `Theme.of(context)` 读 `QfliTokens`，拿到与
// 本文件旧 API 同名的语义色。
//
// 这里只做两件事：
// - [workbenchColors]：把 `QfliTokens` 映射到组件用的语义命名。
// - [avatarHueFor]：按项目编号（字符串）散列取 `QfliTokens.avatarHues`
//   里的一档。色值来自 `QfliTokens`，不在此重写。
//
// 两条硬规矩（design.md 用户的决定）：
// - 任何地方不许渐变、不许彩色阴影。
// - 圆角只有 `QfliTokens.radius` 一处；组件用 [QfliTokens.radius]，不要在
//   这里或组件里写第二个数。

import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';

/// 组件用语义色。全部取值来自 [QfliTokens]，不含任何独立数值。
class WorkbenchColors {
  const WorkbenchColors._(this._tokens);

  final QfliTokens _tokens;

  /// 实心绿底：主按钮、打勾的圆。上面的字和图标一律 [onBrand]（白）。
  Color get brand => _tokens.brand;

  /// 环、进度、细线：上面没有字的图形。
  Color get brandGraphic => _tokens.brandGraphic;

  /// 实心绿底上的字和图标，白色。
  Color get onBrand => _tokens.onBrand;

  /// 次按钮、选中的筛选条。
  Color get tonal => _tokens.tonal;

  /// 次按钮上的字。
  Color get onTonal => _tokens.onTonal;

  /// 导航栏选中指示器。
  Color get indicator => _tokens.indicator;

  /// 「在跑」的字色；图形（环段、圆点）用 [brandGraphic]。
  Color get runningText => _tokens.runningText;

  /// 「等你」的字色。
  Color get waitText => _tokens.waitText;

  /// 「等你」的图形色：环段、圆点、提示条。
  Color get waitFill => _tokens.wait;

  /// 「没过」的字色。
  Color get errorText => _tokens.errorText;

  /// 「没过」的图形色。
  Color get errorFill => _tokens.error;

  /// 未到达的环段、进度底。
  Color get track => _tokens.track;

  /// 正文色（映射 ColorScheme.onSurface）。按下底的本色。
  Color get ink => _tokens.ink;

  /// 按下底色：`ink` 10% 透明，components.md「每个可点的东西都要有的
  /// 状态」规定按下 `ink` 10%。唯一来源是 [QfliTokens.ink]。
  Color get pressedOverlay => _tokens.ink.withValues(alpha: 0.10);

  /// 悬停底色：`ink` 6% 透明，components.md 规定悬停 `ink` 6%。
  Color get hoverOverlay => _tokens.ink.withValues(alpha: 0.06);

  /// 行 / 卡片 InkWell 的状态层颜色。按下与悬停都来自唯一
  /// [QfliTokens.ink]，不走 MD3 默认的第二份来源。焦点反馈由
  /// `WorkbenchFocusOutline` 的 2 像素外框负责（components.md），
  /// 状态层不重复给底色；未匹配的状态默认透明。
  WidgetStateProperty<Color> get stateLayerOverlay =>
      WidgetStateProperty.fromMap(<WidgetStatesConstraint, Color>{
        WidgetState.pressed: pressedOverlay,
        WidgetState.hovered: hoverOverlay,
      });
}

/// 从主题读组件用语义色。`QfliTokens` 缺失时回退浅色 token。
WorkbenchColors workbenchColors(BuildContext context) =>
    WorkbenchColors._(qfliTokens(context));

/// 项目头像的八档色相已由 `QfliTokens.avatarHues` 承载（色值唯一来源）。
/// 本函数只做「字符串项目编号 → 一档色相」的稳定映射，不再写色值。
///
/// 组件里的项目编号是字符串（core `Project.id`），`QfliTokens`
/// 自带的 `avatarHueForProject(int)` 吃整型，无法直接用；这里用 FNV-1a
/// 把字符串编号散列成索引，再取 `QfliTokens.avatarHues` 对应档。
/// 同一编号在任何设备、任何主题下取到同一档（design.md L78）。
QfliAvatarHue avatarHueFor(QfliTokens tokens, String projectId) {
  var hash = 0x811C9DC5;
  for (final unit in projectId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return tokens.avatarHues[hash % tokens.avatarHues.length];
}
