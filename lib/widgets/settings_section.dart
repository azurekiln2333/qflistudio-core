import 'package:flutter/material.dart';

import '../shell/large_screen_controller.dart';
import '../theme/qfli_tokens.dart';

/// MD3 设置分组，供个人页与各设置页共用。
///
/// 手机端保持 MD3  filled 卡片。桌面工作台（[refinedDesktop] 且存在
/// `LargeScreenScope`）改为现代精致卡片：小号 mute 分组标题置于卡片上方，
/// 纯白/深色 `tokens.card` 卡面加 1px `tokens.line` 细描边，行内用 1px 浅
/// 分隔线隔开，行高紧凑。未设 [refinedDesktop] 的旧页面视觉不变。
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.cardShape,
    this.refinedDesktop = false,
  });

  final String title;
  final List<Widget> children;
  final ShapeBorder? cardShape;

  /// 桌面工作台内使用精致卡片样式。手机端与其它页面不受影响。
  final bool refinedDesktop;

  @override
  Widget build(BuildContext context) {
    final desktop = refinedDesktop && LargeScreenScope.maybeOf(context) != null;
    return desktop ? _buildDesktop(context) : _buildMaterial(context);
  }

  Widget _buildMaterial(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          Card.filled(
            margin: EdgeInsets.zero,
            shape: cardShape,
            child: Column(children: children),
          ),
        ],
      ),
    );
  }

  Widget _buildDesktop(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    // 行高紧凑、标题 13.5、副标题 12 mute、圆角 8 的 hover，交给一张
    // ListTileTheme 收口，传入的各行无需逐个改。
    final tileTheme = theme.listTileTheme.copyWith(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      minVerticalPadding: 0,
      shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
      iconColor: tokens.mute,
      titleTextStyle: theme.textTheme.bodyMedium?.copyWith(
        fontSize: 13.5,
        height: 20 / 13.5,
        fontWeight: FontWeight.w500,
        color: tokens.ink,
      ),
      subtitleTextStyle: theme.textTheme.bodySmall?.copyWith(
        fontSize: 12,
        height: 17 / 12,
        color: tokens.mute,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            child: Text(
              title,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 12,
                height: 17 / 12,
                fontWeight: FontWeight.w500,
                color: tokens.mute,
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: QfliTokens.radiusAll,
              border: Border.all(color: tokens.line),
            ),
            clipBehavior: Clip.antiAlias,
            child: ListTileTheme(
              data: tileTheme,
              child: Column(children: _spacedChildren(tokens)),
            ),
          ),
        ],
      ),
    );
  }

  /// 行间插 1px 浅分隔线，行本体左右离边 8 让 hover/选中底色不贴卡边。
  List<Widget> _spacedChildren(QfliTokens tokens) {
    final result = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        result.add(
          Divider(
            height: 1,
            thickness: 1,
            indent: 16,
            endIndent: 16,
            color: tokens.line,
          ),
        );
      }
      result.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: children[i],
        ),
      );
    }
    return result;
  }
}
