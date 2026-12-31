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

  /// 卡片区主体。有界高度时主体在 [Flexible] 里拿标题剩下的高度：
  /// 内容短就收缩，超过上限由主体内部的 shrinkWrap 列表滚动。
  /// [expand] 为 false（无界宿主）时主体直接排在标题下，随内容自然高。
  final Widget child;
  final bool expand;

  /// 空状态这类卡不允许折叠。
  final bool collapsible;

  /// 标题与正文之间的间距。
  static const double _bodyGap = 8;

  /// 标题行基准高度：1 号文字缩放下图标 18 + 行内边距 4，文字 14 号
  /// 行高约 20；取 24。随 textScaler 线性放大，用来判断「连标题都放
  /// 不下」的兜底路径（真正排版时标题行仍按自然高度，不写死）。
  static double _titleHeightEstimate(BuildContext context) =>
      24 * MediaQuery.textScalerOf(context).scale(1.0);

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
    final canToggle = collapsible && onToggleCollapsed != null;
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
      // 三条路径（t1h 2026-12-30）：
      // ① 有界且放得下标题：Column(min) 自然排版，正文 Flexible(loose)
      //    内容短收缩、内容长占剩余高度且内部列表自己滚动，不越上限。
      //    不用 AnimatedSize：它按子内容自然高度量高，动画中间态会把
      //    正文顶出上限。
      // ② 有界但连标题都放不下：ClipRect 包 OverflowBox，只排标题行的
      //    min Column，超出裁掉。这条路没有任何 Flexible/Expanded（滚动
      //    视图同理不能包 Flexible，所以不用滚动视图兜底）。
      // ③ 无界宿主：Column(min) 自然高，保留 AnimatedSize 收高动画。
      // 标题是否放得下用 textScaler 估算的标题行高 + 纵向内边距判断。
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.hasBoundedHeight) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTitle(canToggle),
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
          }
          if (constraints.maxHeight >= _titleHeightEstimate(context)) {
            // Column(min) + Flexible(loose)：内容短按内容收缩到 max 以下，
            // 内容长正文只占剩余高度、内部列表自己滚动，总高不越上限。
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTitle(canToggle),
                if (collapsed)
                  const SizedBox(width: double.infinity)
                else ...[
                  const SizedBox(height: _bodyGap),
                  Flexible(fit: FlexFit.loose, child: child),
                ],
              ],
            );
          }
          return ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: 0,
              maxHeight: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [_buildTitle(canToggle)],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 标题行：折叠箭头 + 标题 + 右侧计数/操作。点按切折叠。
  Widget _buildTitle(bool canToggle) {
    return InkWell(
      key: canToggle ? toggleKey(cardId) : null,
      borderRadius: QfliTokens.radiusAll,
      mouseCursor: canToggle
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onTap: canToggle ? onToggleCollapsed : null,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Builder(
          builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            final tokens = Theme.of(context).extension<QfliTokens>();
            final mute = tokens?.mute ?? scheme.onSurfaceVariant;
            return Row(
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
          },
        ),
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
  List<SideStackCardSpec> cards, {
  double textScaler = 1.0,
}) {
  if (cards.isEmpty) return const [];
  // 文字放大时标题行跟着变高：每张卡的 min 至少放得下标题（28 垂直
  // 内边距 + 标题行 ~24 按倍数放大），保证卡内不裁标题。
  final titleFloor = 28.0 + 24.0 * textScaler;
  final specs = [
    for (final card in cards)
      card.minHeight >= titleFloor || textScaler <= 1.0
          ? card
          : SideStackCardSpec(
              id: card.id,
              minHeight: titleFloor,
              maxHeight: card.maxHeight,
              weight: card.weight,
            ),
  ];
  if (available <= 0) return [for (final _ in specs) 0.0];
  final minTotal = specs.fold<double>(0, (sum, card) => sum + card.minHeight);
  // min 之和超过 available 时不再给超额：按 min 给，外层栏滚动兜住。
  if (minTotal >= available) {
    return [for (final card in specs) card.minHeight];
  }
  final weightTotal = specs.fold<int>(0, (sum, card) => sum + card.weight);
  final heights = <double>[
    for (final card in specs)
      (available * card.weight / weightTotal)
          .clamp(card.minHeight, card.maxHeight)
          .toDouble(),
  ];
  for (var pass = 0; pass < 2; pass++) {
    final used = heights.fold<double>(0, (sum, height) => sum + height);
    final leftover = available - used;
    if (leftover <= 0.01) break;
    final growable = <int>[
      for (var i = 0; i < specs.length; i++)
        if (heights[i] < specs[i].maxHeight - 0.01) i,
    ];
    if (growable.isEmpty) break;
    final growWeight = growable.fold<int>(0, (sum, i) => sum + specs[i].weight);
    for (final i in growable) {
      final share = leftover * specs[i].weight / growWeight;
      heights[i] = (heights[i] + share)
          .clamp(0.0, specs[i].maxHeight)
          .toDouble();
    }
  }
  return heights;
}
