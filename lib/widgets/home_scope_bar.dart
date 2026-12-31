// 手机首页的筛选条：一行圆角小方块，横着滑。
//
// 规格：qflistudio-next 任务 12-26-workbench-ui screens.md 第 1 节第 3 项和
// 预览图。前面是能切页的几项（全部、收藏、按语言、云项目、Agents、GitHub），
// 长按可以拖动换顺序；「没推送、没备份、没下载、复刻来的、GitHub 账号」跟在
// 「收藏」后面，有数的才出现，带数字。

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../pages/home_project_tabs.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import 'home_project_filters.dart';
import 'material_symbols.dart';

class HomeScopeBar extends StatefulWidget {
  const HomeScopeBar({
    super.key,
    required this.controller,
    required this.scopes,
    required this.labelOf,
    required this.filters,
    required this.onReorder,
  });

  /// 跟下面的翻页共用：第几项选中就停在第几页。
  final TabController controller;

  /// 能切页的几项，按用户排好的顺序。长度跟 [controller] 一致。
  final List<ProjectScope> scopes;

  final String Function(ProjectScope scope) labelOf;

  /// 状态筛选。只对「全部」那一页起作用，点它会先回到「全部」。
  final HomeProjectFilterController filters;

  /// 长按拖动松手：把第一个位置的那项挪到第二个位置。
  final void Function(int from, int to) onReorder;

  /// 整行高，也是点按高度。平时 46，字放大时跟着长高；看得见的小方块比它
  /// 矮 12，平时 34。
  static double heightOf(BuildContext context) =>
      math.max(46, MediaQuery.textScalerOf(context).scale(14) * 1.45 + 20);

  @override
  State<HomeScopeBar> createState() => _HomeScopeBarState();
}

class _HomeScopeBarState extends State<HomeScopeBar> {
  final Map<ProjectScope, GlobalKey> _keys = {};
  int? _shown;

  @override
  void initState() {
    super.initState();
    _shown = widget.controller.index;
    widget.controller.addListener(_reveal);
  }

  @override
  void didUpdateWidget(covariant HomeScopeBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    oldWidget.controller.removeListener(_reveal);
    widget.controller.addListener(_reveal);
    _shown = widget.controller.index;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_reveal);
    super.dispose();
  }

  /// 换页后把选中的那项滑到看得见的地方。
  void _reveal() {
    final index = widget.controller.index;
    if (index == _shown || index >= widget.scopes.length) return;
    _shown = index;
    final target = _keys[widget.scopes[index]]?.currentContext;
    if (target == null) return;
    Scrollable.ensureVisible(
      target,
      alignment: 0.5,
      duration: QfliMotion.duration(context, QfliMotion.swap),
      curve: QfliMotion.curve(context, QfliMotion.move),
    );
  }

  void _select(int index) {
    if (widget.scopes[index] == ProjectScope.history) widget.filters.clear();
    widget.controller.animateTo(index);
  }

  void _toggle(HomeProjectFilter filter) {
    widget.filters.toggle(filter);
    if (!widget.filters.active) return;
    final all = widget.scopes.indexOf(ProjectScope.history);
    if (all >= 0) widget.controller.animateTo(all);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.controller.animation,
        widget.filters,
      ]),
      builder: (context, _) {
        final current =
            (widget.controller.animation?.value ??
                    widget.controller.index.toDouble())
                .round();
        final onAll =
            current < widget.scopes.length &&
            widget.scopes[current] == ProjectScope.history;
        final filters = [
          for (final filter in widget.filters.filters)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _Chip(
                key: ValueKey(
                  'home-filter-${filter.accountLogin ?? filter.id.name}',
                ),
                label: '${filter.label} ${filter.count}',
                selected: onAll && widget.filters.isSelected(filter),
                onTap: () => _toggle(filter),
              ),
            ),
        ];
        // 状态筛选跟在「收藏」后面；没有「收藏」就放最后。
        final favorite = widget.scopes.indexOf(ProjectScope.favorite);
        final split = favorite < 0 ? widget.scopes.length : favorite + 1;
        return SizedBox(
          height: HomeScopeBar.heightOf(context),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 14, right: 8),
            child: Row(
              children: [
                for (var index = 0; index < split; index++)
                  _scope(context, index, current),
                ...filters,
                for (var index = split; index < widget.scopes.length; index++)
                  _scope(context, index, current),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _scope(BuildContext context, int index, int current) {
    final tokens = qfliTokens(context);
    final scope = widget.scopes[index];
    final label = widget.labelOf(scope);
    final chip = Tab(
      key: ValueKey('home-scope-tab-${scope.name}'),
      height: HomeScopeBar.heightOf(context),
      child: _Chip(
        label: label,
        selected:
            index == current &&
            !(scope == ProjectScope.history && widget.filters.active),
        onTap: () => _select(index),
      ),
    );
    return DragTarget<int>(
      key: ValueKey('home-scope-drop-$index'),
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (details) => widget.onReorder(details.data, index),
      builder: (context, candidate, _) => Container(
        key: _keys.putIfAbsent(scope, GlobalKey.new),
        padding: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: candidate.isEmpty
                  ? Colors.transparent
                  : tokens.brandGraphic,
              width: 2,
            ),
          ),
        ),
        child: LongPressDraggable<int>(
          key: ValueKey('home-scope-drag-${scope.name}'),
          data: index,
          feedback: Material(
            color: tokens.container,
            elevation: 4,
            borderRadius: QfliTokens.radiusAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text(label),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.4, child: chip),
          child: chip,
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final foreground = selected ? tokens.onTonal : tokens.mute;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        // 上下留白也算点到，手指按 46 高。
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        excludeFromSemantics: true,
        child: SizedBox(
          height: HomeScopeBar.heightOf(context),
          child: Center(
            widthFactor: 1,
            child: AnimatedContainer(
              duration: QfliMotion.duration(context, QfliMotion.swap),
              curve: QfliMotion.curve(context, QfliMotion.move),
              height: HomeScopeBar.heightOf(context) - 12,
              decoration: BoxDecoration(
                color: selected ? tokens.tonal : Colors.transparent,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(
                  color: selected ? Colors.transparent : tokens.outline,
                ),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: QfliTokens.radiusAll,
                  onTap: onTap,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: selected ? 9 : 13,
                      right: 13,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (selected) ...[
                          SymbolIcon(
                            MaterialSymbols.check,
                            size: 18,
                            color: foreground,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          label,
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: foreground,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
