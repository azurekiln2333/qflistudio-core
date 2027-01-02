import 'package:flutter/material.dart';

import '../theme/qfli_tokens.dart';
import '../tools/ported/netrix_localizations.dart';
import '../tools/tool_state_store.dart';

/// 工具页右上角标题栏的显示设置按钮。
///
/// 点击后弹出 [ToolsDisplaySettingsSheet]，用于切换“标准 / 紧凑”显示密度与
/// “一列 / 两列”卡片列数。
class ToolsDisplaySettingsButton extends StatelessWidget {
  const ToolsDisplaySettingsButton({super.key, this.state});

  /// 稳定的测试与定位键。
  static const Key buttonKey = ValueKey<String>(
    'tools-display-settings-button',
  );

  /// 工具页状态；为 null 时使用 [ToolStateStore.instance]。
  final ToolStateStore? state;

  @override
  Widget build(BuildContext context) {
    final strings = NetrixLocalizations.of(context);
    return IconButton(
      key: buttonKey,
      tooltip: strings.displaySettings,
      icon: const Icon(Icons.tune_outlined),
      onPressed: () => showToolsDisplaySettingsSheet(context, state: state),
    );
  }
}

/// 弹出工具页显示设置 ModalBottomSheet（遵循项目 8px 圆角及深浅色主题规范）。
Future<void> showToolsDisplaySettingsSheet(
  BuildContext context, {
  ToolStateStore? state,
}) {
  final store = state ?? ToolStateStore.instance;
  final tokens = qfliTokens(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    shape: QfliTokens.shapeTop,
    backgroundColor: tokens.bg,
    builder: (sheetContext) => ToolsDisplaySettingsSheet(state: store),
  );
}

/// 工具页显示设置弹层内容：实时切换并持久化显示密度与卡片列数。
class ToolsDisplaySettingsSheet extends StatelessWidget {
  const ToolsDisplaySettingsSheet({super.key, this.state});

  static const Key sheetKey = ValueKey<String>('tools-display-settings-sheet');

  /// 工具页状态；为 null 时使用 [ToolStateStore.instance]。
  final ToolStateStore? state;

  @override
  Widget build(BuildContext context) {
    final store = state ?? ToolStateStore.instance;
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final strings = NetrixLocalizations.of(context);
    final buttonStyle = ButtonStyle(
      shape: const WidgetStatePropertyAll<OutlinedBorder>(QfliTokens.shape),
      backgroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.selected)) return tokens.tonal;
        return tokens.card;
      }),
      foregroundColor: WidgetStateProperty.resolveWith<Color?>((states) {
        if (states.contains(WidgetState.selected)) return tokens.onTonal;
        return tokens.ink;
      }),
      side: WidgetStatePropertyAll<BorderSide>(
        BorderSide(color: tokens.outline),
      ),
    );

    return SafeArea(
      key: sheetKey,
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        child: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  strings.displaySettings,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  strings.displayDensity,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tokens.mute,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<ToolCardDensity>(
                  style: buttonStyle,
                  segments: <ButtonSegment<ToolCardDensity>>[
                    ButtonSegment<ToolCardDensity>(
                      value: ToolCardDensity.standard,
                      icon: const Icon(Icons.view_agenda_outlined),
                      label: Text(strings.standard),
                    ),
                    ButtonSegment<ToolCardDensity>(
                      value: ToolCardDensity.compact,
                      icon: const Icon(Icons.view_compact_outlined),
                      label: Text(strings.compact),
                    ),
                  ],
                  selected: <ToolCardDensity>{store.density},
                  showSelectedIcon: false,
                  onSelectionChanged: (values) {
                    if (values.isNotEmpty) {
                      store.setDensity(values.first);
                    }
                  },
                ),
                const SizedBox(height: 16),
                Text(
                  strings.cardColumnsLabel,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: tokens.mute,
                  ),
                ),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  style: buttonStyle,
                  segments: <ButtonSegment<int>>[
                    ButtonSegment<int>(
                      value: 1,
                      icon: const Icon(Icons.view_agenda_outlined),
                      label: Text(strings.oneColumn),
                    ),
                    ButtonSegment<int>(
                      value: 2,
                      icon: const Icon(Icons.view_column_outlined),
                      label: Text(strings.twoColumns),
                    ),
                  ],
                  selected: <int>{store.cardColumns},
                  showSelectedIcon: false,
                  onSelectionChanged: (values) {
                    if (values.isNotEmpty) {
                      store.setCardColumns(values.first);
                    }
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
