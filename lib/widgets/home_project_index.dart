// 手机项目清单右侧的首字母快速条。规格：qflistudio-next 任务
// 12-26-workbench-ui screens.md §1「放不下时」一行（用户 2026-12-26 已定）：
// 「50 个以上项目时『其他』按最近使用排，右侧出字母快速条（手机）。」
//
// 行为：
// - 项目数 ≤ [HomeProjectIndex.minProjects]（50）时不渲染（宽 0），
//   不挡列表操作。
// - 只收集清单里真实出现的首字母，按 A→Z 排；非拉丁字母（中文、日文、
//   数字、符号）归到末尾的「#」。
// - 点某个字母回调该字母在原清单里第一项的 index；清单保持最近使用
//   排序（不为了分组重新排序，分组按首字母在原清单里的首次出现定位）。
// - 每条目 44 逻辑像素高，满足 components.md「点击区至少 44」；
//   大字（200%）时字号被钳制，条目仍 44，不溢出、不遮挡列表：
//   整条用半透明主题底色 + 统一圆角，悬浮在列表右侧边缘内。
// - 语义：每个字母是可点的 button，读屏读出「跳到字母 X」。

import 'package:flutter/material.dart';

import '../models/project.dart';
import '../theme/qfli_tokens.dart';

/// 手机项目清单右侧的首字母快速条。
class HomeProjectIndex extends StatelessWidget {
  const HomeProjectIndex({
    super.key,
    required this.projects,
    required this.onJump,
  });

  /// 真实项目清单（保持现有排序，通常是最近使用）。
  final List<Project> projects;

  /// 点中字母时回调：该字母在 [projects] 里第一项的 index。
  final ValueChanged<int> onJump;

  /// 出现快速条的最小项目数。screens.md §1：50 个以上才出。
  static const int minProjects = 50;

  /// 非拉丁字母的归组标签。
  static const String otherLabel = '#';

  /// 单个条目的最小点击区边长（components.md：点击区至少 44）。
  static const double itemExtent = 44;

  /// 整条宽度。窄屏不遮挡列表操作：只覆盖在右侧边缘内。
  static const double barWidth = itemExtent;

  /// 条目字号上限：大字模式下不让字母撑破 44 高的条目。
  static const double _fontSize = 13;

  /// 是否该显示快速条（项目数超过 50）。
  static bool isNeeded(int projectCount) => projectCount > minProjects;

  /// 项目名的首字母归组：拉丁字母大写，其余归 [otherLabel]。
  static String sectionOf(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return otherLabel;
    final unit = trimmed.codeUnitAt(0);
    final upper = unit >= 0x61 && unit <= 0x7A ? unit - 0x20 : unit;
    if (upper >= 0x41 && upper <= 0x5A) {
      return String.fromCharCode(upper);
    }
    return otherLabel;
  }

  /// 按清单顺序收集（字母 → 首项 index），拉丁字母按 A→Z 排，「#」最后。
  @visibleForTesting
  static List<MapEntry<String, int>> sectionsOf(List<Project> projects) {
    final firstIndex = <String, int>{};
    for (var i = 0; i < projects.length; i++) {
      firstIndex.putIfAbsent(sectionOf(projects[i].name), () => i);
    }
    final letters =
        firstIndex.keys.where((key) => key != otherLabel).toList()..sort();
    return [
      for (final letter in letters) MapEntry(letter, firstIndex[letter]!),
      if (firstIndex.containsKey(otherLabel))
        MapEntry(otherLabel, firstIndex[otherLabel]!),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!isNeeded(projects.length)) {
      return const SizedBox.shrink();
    }
    final sections = sectionsOf(projects);
    if (sections.isEmpty) {
      return const SizedBox.shrink();
    }
    final tokens = qfliTokens(context);
    // 字号钳制：大字模式不让字母撑破条目，条目仍 44 高。
    final media = MediaQuery.of(context);
    final scale = media.textScaler.scale(_fontSize) / _fontSize;
    final clampedScaler = TextScaler.linear(
      scale > 1.25 ? 1.25 : (scale < 1 ? 1 : scale),
    );
    return Semantics(
      container: true,
      label: '项目首字母快速跳转',
      child: Container(
        key: const ValueKey('home-project-index-bar'),
        width: barWidth,
        // 半透明主题底色：压在列表上不刺眼，也不和列表行混淆。
        decoration: BoxDecoration(
          color: tokens.container.withValues(alpha: 0.85),
          borderRadius: QfliTokens.radiusAll,
        ),
        child: MediaQuery(
          data: media.copyWith(textScaler: clampedScaler),
          child: ListView.builder(
            // 字母个数通常远小于可显示高度；超出时允许滚动，不溢出。
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: sections.length,
            itemExtent: itemExtent,
            itemBuilder: (context, index) {
              final section = sections[index];
              return _IndexEntry(
                label: section.key,
                onTap: () => onJump(section.value),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _IndexEntry extends StatelessWidget {
  const _IndexEntry({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    return Semantics(
      button: true,
      label: '跳到字母 $label',
      child: InkWell(
        key: ValueKey('home-project-index-$label'),
        onTap: onTap,
        borderRadius: QfliTokens.radiusAll,
        overlayColor: WidgetStateProperty.fromMap(
          <WidgetStatesConstraint, Color>{
            WidgetState.pressed: tokens.ink.withValues(alpha: 0.10),
            WidgetState.hovered: tokens.ink.withValues(alpha: 0.06),
          },
        ),
        child: SizedBox.square(
          dimension: HomeProjectIndex.itemExtent,
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: tokens.mute,
                fontSize: HomeProjectIndex._fontSize,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
