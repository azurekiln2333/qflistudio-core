import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';

/// MD3 设置分组，供个人页与各设置页共用。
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
                color: tokens.mute,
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
}
