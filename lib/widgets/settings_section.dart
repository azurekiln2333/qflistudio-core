import 'package:flutter/material.dart';

import '../shell/large_screen_controller.dart';
import '../theme/qfli_tokens.dart';

/// MD3 设置分组，供个人页与各设置页共用。
///
/// 一块分段列表：外面四个角是 [QfliTokens.radius]（8），里面的行之间只有
/// 2 的缝（手机）或 1 像素线（电脑），不给行单独做圆角。组与组之间留 8。
class SettingsSection extends StatelessWidget {
  const SettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.cardShape,
  });

  final String title;
  final List<Widget> children;
  final ShapeBorder? cardShape;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    // 行高：手机至少 72，电脑 42。设置行只有一个标题行，用最小高度约束。
    final minRowHeight = largeScreen ? 42.0 : 72.0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              largeScreen ? 4 : 8,
              0,
              largeScreen ? 4 : 8,
              6,
            ),
            child: Text(
              title,
              style: theme.textTheme.labelLarge?.copyWith(color: tokens.mute),
            ),
          ),
          Card.filled(
            margin: EdgeInsets.zero,
            shape: cardShape ?? QfliTokens.shape,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    largeScreen
                        ? Divider(height: 1, thickness: 1, color: tokens.line)
                        : Container(height: 2, color: tokens.bg),
                  ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minRowHeight),
                    child: children[i],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
