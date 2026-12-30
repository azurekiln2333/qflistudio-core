import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';

/// 右栏一张区块卡（用户 2026-12-30：每张卡固定一个区域、内容多了在卡内
/// 滚动、高度自适应，不能被列表撑满）。
///
/// 标题行 = 左侧折叠箭头 + 标题 + 右侧计数/操作（[trailing]）。点标题行
/// 折叠/展开：收起只剩标题行，AnimatedSize 平滑收高。
///
/// 高度由外层按 [SideStackCardSpec] 分好的上限约束（ConstrainedBox）：
/// 展开的卡内容短就收缩，内容超过上限时卡内列表自己滚动；无界高度宿主
/// 退回自然高度（[expand] 传 false，卡内不再出现 Flexible）。
class SideStackSectionCard extends StatelessWidget {
  const SideStackSectionCard({
    super.key,
    required this.cardId,
    required this.title,
    required this.collapsed,
    required this.onToggleCollapsed,
    required this.expand,
    required this.child,
    this.titleKey,
    this.trailing,
    this.collapsible = true,
  });

  /// 卡的稳定标识：折叠状态与测试 key 都按它取。
  final String cardId;

  /// 卡标题（.ph5：14px 加粗）。
  final String title;

  /// 是否收起（只剩标题行）。
  final bool collapsed;

  /// 点标题行切换折叠。不可折叠的卡（空状态卡）传 null。
  final VoidCallback? onToggleCollapsed;

  /// 标题行右侧的计数/操作（例如右栏收起按钮、计数灰字）。
  final Widget? trailing;

  /// 标题 Text 的测试 key。
  final Key? titleKey;

  /// 卡片区主体。有界高度时外层已给上限，主体按剩余高度夹在
  /// [ConstrainedBox] 里：内容短就收缩，超过上限由主体内部的
  /// shrinkWrap 列表滚动。[expand] 为 false（无界宿主）时主体直接排在
  /// 标题下，随内容自然高。
  final Widget child;
  final bool expand;

  /// 空状态这类卡不允许折叠。
  final bool collapsible;

  /// 标题行自然高度的上界（图标 18 + 行内边距 4，文字 14 号行高约 20）。
  /// 只用来给正文夹出剩余高度，标题行本身仍按自然高度排。
  static const double _titleRowExtent = 24;

  /// 标题与正文之间的间距（与下方 SizedBox 一致）。
  static const double _bodyGap = 8;

  /// 整张卡的 key（几何断言用）。
  static ValueKey<String> cardKey(String cardId) =>
      ValueKey<String>('side-stack-card-$cardId');

  /// 标题行折叠热区的 key。
  static ValueKey<String> toggleKey(String cardId) =>
      ValueKey<String>('side-stack-card-toggle-$cardId');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final mute = tokens?.mute ?? scheme.onSurfaceVariant;
    final canToggle = collapsible && onToggleCollapsed != null;
    final titleRow = Row(
      children: [
        if (collapsible)
          AnimatedRotation(
            turns: collapsed ? 0 : 0.25,
            duration: QfliMotion.duration(context, QfliMotion.tap),
            child: SymbolIcon(
              MaterialSymbols.chevronRight,
              size: 18,
              color: mute,
            ),
          )
        else
          const SizedBox(width: 18),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            key: titleKey,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: tokens?.ink,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
    return Container(
      key: cardKey(cardId),
      padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
      // 高度交给父级（分配上限或自然高度），这里只负责裁掉溢出。
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        // 右栏每个区块是独立的圆角卡片（.right section，圆角只有 8 一个数），
        // 卡间留白，保持不透明（t15），靠底色深浅分层次，不加描边和阴影。
        color: tokens?.card ?? scheme.surfaceContainerLow,
        borderRadius: QfliTokens.radiusAll,
      ),
      // 卡被分配器压了高度上限时，AnimatedSize 按子内容自然高度量高，
      // 会把正文顶到上限之外（折叠/展开动画中同样如此）。所以有界宿主
      // 不走 AnimatedSize：标题预留 [_titleRowExtent]，正文只拿剩下的
      // （不足 1px 不建），外 Column 总高任何时候都不超过约束上限，
      // 超出部分由正文内部的 shrinkWrap 列表滚动 + 外层 clip 兜住。
      // 无界宿主没有上限问题，保留 AnimatedSize 的收高动画。
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bounded = constraints.hasBoundedHeight;
          final bodyMax = bounded
              ? math.max(
                  0.0,
                  constraints.maxHeight - _titleRowExtent - _bodyGap,
                )
              : double.infinity;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            // 内容短就收缩：外层 Column 恒为 min，高度由约束上限与内容
            // 共同决定；无界宿主下内部不出现 Flexible（否则炸）。
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                key: canToggle ? toggleKey(cardId) : null,
                borderRadius: QfliTokens.radiusAll,
                mouseCursor: canToggle
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                onTap: canToggle ? onToggleCollapsed : null,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: titleRow,
                ),
              ),
              if (bounded)
                (collapsed || bodyMax < 1)
                    ? const SizedBox(width: double.infinity)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: _bodyGap),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxHeight: bodyMax),
                            child: child,
                          ),
                        ],
                      )
              else
                AnimatedSize(
                  duration: QfliMotion.duration(context, QfliMotion.swap),
                  curve: QfliMotion.move,
                  alignment: Alignment.topCenter,
                  child: collapsed
                      ? const SizedBox(width: double.infinity)
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: _bodyGap),
                            child,
                          ],
                        ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 一张展开的卡的高度分配参数（min/max/权重）。
@immutable
class SideStackCardSpec {
  const SideStackCardSpec({
    required this.id,
    required this.minHeight,
    required this.maxHeight,
    required this.weight,
  });

  /// 卡的稳定标识（折叠状态按 id 记）。
  final String id;

  /// 分配到的最小高度；可用高度不够分时才破例（按 min 等比缩）。
  final double minHeight;

  /// 单卡高度上限：内容再长也不超过，超出卡内滚动。
  final double maxHeight;

  /// 分剩余高度的权重。
  final int weight;
}

/// 按右栏可用高度给每张展开的卡分高度（纯函数，方便测试）。
///
/// 规则（用户 2026-12-30）：
/// - 先按权重比例分 [available]；
/// - 每张卡钳在 [SideStackCardSpec.minHeight] /
///   [SideStackCardSpec.maxHeight] 之间；被 max 卡住剩下的二次分给
///   没到 max 的卡（按权重，两轮收敛）；
/// - 所有卡的 min 加起来都超过 [available] 时，退化为按 min 等比缩到
///   [available]（不让栏溢出）。
List<double> allocateSideCardHeights(
  double available,
  List<SideStackCardSpec> cards,
) {
  if (cards.isEmpty) return const [];
  if (available <= 0) return [for (final _ in cards) 0.0];
  final minTotal = cards.fold<double>(0, (sum, card) => sum + card.minHeight);
  if (minTotal >= available) {
    final scale = available / minTotal;
    return [for (final card in cards) card.minHeight * scale];
  }
  final weightTotal = cards.fold<int>(0, (sum, card) => sum + card.weight);
  final heights = <double>[
    for (final card in cards)
      (available * card.weight / weightTotal)
          .clamp(card.minHeight, card.maxHeight)
          .toDouble(),
  ];
  for (var pass = 0; pass < 2; pass++) {
    final used = heights.fold<double>(0, (sum, height) => sum + height);
    final leftover = available - used;
    if (leftover <= 0.01) break;
    final growable = <int>[
      for (var i = 0; i < cards.length; i++)
        if (heights[i] < cards[i].maxHeight - 0.01) i,
    ];
    if (growable.isEmpty) break;
    final growWeight = growable.fold<int>(0, (sum, i) => sum + cards[i].weight);
    for (final i in growable) {
      final share = leftover * cards[i].weight / growWeight;
      heights[i] = (heights[i] + share)
          .clamp(0.0, cards[i].maxHeight)
          .toDouble();
    }
  }
  return heights;
}
