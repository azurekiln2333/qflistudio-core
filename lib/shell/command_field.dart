import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../store/settings_store.dart';
import '../theme/qfli_glass.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_popup_glass.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import 'command_bar.dart';
import 'shortcut_label.dart';

/// 电脑顶部居中的常显输入框。
///
/// 一直显示，不是按 Ctrl K 才出来（Ctrl K / ⌘K 只是把焦点移进来）。同时能
/// 找项目和说件事：聚焦或输入时在正下方浮出结果，先匹配 [projects]（名称
/// 或路径），再匹配 [actions]（空查询时全列）。上下键在合并列表里移动，
/// 回车执行高亮项（没有高亮项就当说件事提交），Esc 清空并失焦。
///
/// 430 宽、34 高，输入框纯色；结果浮层桌面端不透明（t15 取消磨砂），
/// 移动端沿用磨砂玻璃叠加淡入。
class CommandField extends StatefulWidget {
  const CommandField({
    super.key,
    this.focusNode,
    this.onSearch,
    this.onSubmit,
    this.projects = const <Project>[],
    this.actions = const <CommandBarAction>[],
    this.onOpenProject,
    this.maxResults = 6,
    this.settings,
  });

  /// 接线方传入的 FocusNode；Ctrl K 快捷键聚焦时用它。null 时内部自建。
  final FocusNode? focusNode;

  final ValueChanged<String>? onSearch;
  final ValueChanged<String>? onSubmit;

  /// 已注册项目，用于本地匹配展示。展示层，不改查询语义。
  final List<Project> projects;

  /// 空查询时列出、输入时按名字匹配的动作。
  final List<CommandBarAction> actions;

  /// 打开选中项目。复用 workbench 的编辑器打开动作。
  final ValueChanged<Project>? onOpenProject;

  /// 匹配项目最多展示的条数。
  final int maxResults;

  /// 应用设置：结果浮层的桌面玻璃读取用户玻璃偏好与减弱动态。
  final SettingsStore? settings;

  static const double width = 430;
  static const double height = 34;

  static const ValueKey<String> fieldKey = ValueKey<String>(
    'command-field-input',
  );
  static const ValueKey<String> overlayKey = ValueKey<String>(
    'command-field-results',
  );

  @override
  State<CommandField> createState() => _CommandFieldState();
}

sealed class _Entry {
  const _Entry();
}

class _ProjectEntry extends _Entry {
  const _ProjectEntry(this.project);
  final Project project;
}

class _ActionEntry extends _Entry {
  const _ActionEntry(this.action);
  final CommandBarAction action;
}

class _CommandFieldState extends State<CommandField> {
  final _controller = TextEditingController();
  final _layerLink = LayerLink();
  final _overlayController = OverlayPortalController();
  final _tapRegionGroup = Object();
  late final FocusNode _focusNode = widget.focusNode ?? FocusNode();
  int _highlighted = 0;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_focusChanged);
  }

  void _syncOverlay() {
    final shouldShow = _showOverlay && _entries(_controller.text).isNotEmpty;
    if (shouldShow && !_overlayController.isShowing) {
      _overlayController.show();
    } else if (!shouldShow && _overlayController.isShowing) {
      _overlayController.hide();
    }
  }

  void _focusChanged() {
    final focused = _focusNode.hasFocus;
    if (focused != _focused) {
      setState(() {
        _focused = focused;
        _syncOverlay();
      });
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_focusChanged);
    if (widget.focusNode == null) _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  bool get _showOverlay => _focused || _controller.text.trim().isNotEmpty;

  List<Project> _matchProjects(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const <Project>[];
    final results = widget.projects
        .where(
          (project) =>
              project.name.toLowerCase().contains(q) ||
              project.path.toLowerCase().contains(q),
        )
        .toList();
    if (results.length <= widget.maxResults) return results;
    return results.sublist(0, widget.maxResults);
  }

  List<CommandBarAction> _matchActions(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return widget.actions;
    return widget.actions
        .where((action) => action.label.toLowerCase().contains(q))
        .toList();
  }

  List<_Entry> _entries(String query) {
    final q = query.trim();
    if (q.isEmpty) {
      return [for (final action in widget.actions) _ActionEntry(action)];
    }
    return [
      for (final project in _matchProjects(q)) _ProjectEntry(project),
      for (final action in _matchActions(q)) _ActionEntry(action),
    ];
  }

  void _runEntry(_Entry entry) {
    switch (entry) {
      case _ProjectEntry(:final project):
        if (widget.onOpenProject == null) return;
        widget.onOpenProject!.call(project);
        _dismiss();
      case _ActionEntry(:final action):
        action.onRun();
        _dismiss();
    }
  }

  /// 执行完一项或 Esc：清空并失焦，结果浮层收起。
  void _dismiss() {
    _controller.clear();
    setState(() {
      _highlighted = 0;
      if (_overlayController.isShowing) _overlayController.hide();
    });
    _focusNode.unfocus();
  }

  void _submit(String value) {
    // 中文输入法 composing 回车是上屏，不当提交/打开。
    if (_controller.value.composing.isValid) return;
    final entries = _entries(_controller.text);
    if (entries.isNotEmpty && _highlighted < entries.length) {
      final entry = entries[_highlighted];
      if (entry is _ActionEntry || widget.onOpenProject != null) {
        _runEntry(entry);
        return;
      }
    }
    widget.onSubmit?.call(value);
    _dismiss();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // 中文输入法 composing 时把按键留给输入法选字/取消。
    if (_controller.value.composing.isValid) return KeyEventResult.ignored;
    final entries = _entries(_controller.text);
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _dismiss();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (entries.isNotEmpty) {
        setState(() => _highlighted = (_highlighted + 1) % entries.length);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (entries.isNotEmpty) {
        setState(
          () => _highlighted =
              (_highlighted - 1 + entries.length) % entries.length,
        );
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildOverlay(BuildContext context) {
    final entries = _entries(_controller.text);
    if (!_showOverlay || entries.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    // 桌面端用弹出层局部玻璃（Step 2：只有弹出层挂 BackdropFilter，
    // 常驻区不模糊），移动端保留 QfliGlass 磨砂。
    // 桌面浮层走 QfliPopupGlass。平台用 defaultTargetPlatform：debug
    // 下它自动读 debugDefaultTargetPlatformOverride（widget 测试跑在
    // flutter_tester 上 Platform.is* 全 false，测试靠 override 指定
    // 桌面平台），生产环境就是真实平台。
    final platform = defaultTargetPlatform;
    final desktopPopup =
        !kIsWeb &&
        (platform == TargetPlatform.windows ||
            platform == TargetPlatform.macOS ||
            platform == TargetPlatform.linux);
    if (_highlighted >= entries.length) {
      _highlighted = entries.length - 1;
    }
    final list = ListView.builder(
      shrinkWrap: true,
      // 浮层内边距对齐弹出层标准：上下至少 8（原 4）；左右 8 让条目
      // hover 底色不贴浮层边缘。
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final highlighted = index == _highlighted;
        return InkWell(
          key: ValueKey('command-field-result-$index'),
          canRequestFocus: false,
          borderRadius: QfliTokens.radiusAll,
          onHover: (hovering) {
            if (hovering && _highlighted != index) {
              setState(() => _highlighted = index);
            }
          },
          onTap: () => _runEntry(entry),
          child: AnimatedContainer(
            duration: QfliMotion.duration(context, QfliMotion.tap),
            decoration: BoxDecoration(
              color: highlighted
                  ? (tokens?.tonal ?? scheme.primary.withValues(alpha: 0.12))
                  : Colors.transparent,
              borderRadius: QfliTokens.radiusAll,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: switch (entry) {
              _ProjectEntry(:final project) => Row(
                children: [
                  SymbolIcon(
                    MaterialSymbols.folder,
                    size: 18,
                    color: tokens?.mute ?? scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          project.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: tokens?.ink),
                        ),
                        Text(
                          project.path,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: tokens?.mute ?? scheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _ActionEntry(:final action) => Row(
                children: [
                  SymbolIcon(
                    action.icon,
                    size: 18,
                    color: tokens?.mute ?? scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      action.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: tokens?.ink),
                    ),
                  ),
                  if (action.hint case final hint?)
                    Text(
                      hint,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: tokens?.mute ?? scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            },
          ),
        );
      },
    );
    return CompositedTransformFollower(
      link: _layerLink,
      showWhenUnlinked: false,
      offset: const Offset(0, CommandField.height + 6),
      child: Align(
        alignment: Alignment.topLeft,
        child: TapRegion(
          groupId: _tapRegionGroup,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: QfliMotion.duration(context, QfliMotion.swap),
            curve: QfliMotion.curve(context, QfliMotion.enterCurve),
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, (1 - value) * -4),
                child: child,
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: tokens == null
                  ? Container(
                      key: CommandField.overlayKey,
                      width: CommandField.width,
                      constraints: const BoxConstraints(maxHeight: 320),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: QfliTokens.radiusAll,
                        border: Border.all(
                          color: scheme.outlineVariant,
                          width: 0.75,
                        ),
                      ),
                      child: list,
                    )
                  : desktopPopup
                  ? QfliPopupGlass(
                      settings: widget.settings,
                      child: Container(
                        key: CommandField.overlayKey,
                        width: CommandField.width,
                        constraints: const BoxConstraints(maxHeight: 320),
                        // 底色/描边/阴影由 QfliPopupGlass 统一给。
                        child: list,
                      ),
                    )
                  : Container(
                      key: CommandField.overlayKey,
                      width: CommandField.width,
                      constraints: const BoxConstraints(maxHeight: 320),
                      decoration: BoxDecoration(
                        // 圆角全 app 只有 8 一个数。移动端由 QfliGlass 提供
                        // 玻璃底色，这里不再着色。
                        color: Colors.transparent,
                        borderRadius: QfliTokens.radiusAll,
                        border: Border.all(color: tokens.line, width: 0.75),
                        boxShadow: QfliPopupGlass.shadows,
                      ),
                      child: QfliGlass(
                        role: QfliGlassRole.overlay,
                        enabled: !MediaQuery.highContrastOf(context),
                        borderRadius: QfliTokens.radiusAll,
                        showTopBorder: false,
                        child: list,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final l = StudioLocalizations.of(context);
    final entries = _entries(_controller.text);
    if (_highlighted >= entries.length) {
      _highlighted = entries.isEmpty ? 0 : entries.length - 1;
    }
    // 圆角全 app 只有 8 一个数；桌面端输入框用原型 .cmd 的 panel 色（不透明）。
    final pillRadius = QfliTokens.radiusAll;
    final fillColor = tokens?.panel ?? scheme.surfaceContainerHigh;
    final mutedColor = tokens?.mute ?? scheme.onSurfaceVariant;
    return OverlayPortal(
      controller: _overlayController,
      overlayChildBuilder: _buildOverlay,
      child: CompositedTransformTarget(
        link: _layerLink,
        child: TapRegion(
          groupId: _tapRegionGroup,
          // 最宽 430；窗口窄时跟着外层约束变窄，不溢出。
          child: SizedBox(
            width: CommandField.width,
            height: CommandField.height,
            child: Focus(
              onKeyEvent: _onKey,
              child: TextField(
                key: CommandField.fieldKey,
                controller: _controller,
                focusNode: _focusNode,
                groupId: _tapRegionGroup,
                onTapOutside: (_) {
                  if (_focusNode.hasFocus) _focusNode.unfocus();
                },
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: tokens?.ink,
                  fontSize: 13.5,
                ),
                decoration: InputDecoration(
                  hintText: l.isEnglish
                      ? 'Find a project, or say something to do'
                      : '找项目，或者说一件要做的事',
                  hintStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: mutedColor,
                    fontSize: 13.5,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: fillColor,
                  border: OutlineInputBorder(
                    borderRadius: pillRadius,
                    borderSide: BorderSide.none,
                  ),
                  // 原型 .cmd 平时没有描边，聚焦时才描品牌色。
                  enabledBorder: OutlineInputBorder(
                    borderRadius: pillRadius,
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: pillRadius,
                    borderSide: BorderSide(
                      color: tokens?.brandGraphic ?? scheme.primary,
                      width: 1.25,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 8,
                  ),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.only(left: 11, right: 9),
                    child: SymbolIcon(
                      MaterialSymbols.search,
                      size: 18,
                      color: mutedColor,
                    ),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 0,
                  ),
                  suffixIcon: Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Center(
                      widthFactor: 1,
                      // 右侧 kbd 键帽（原型无背景边框，纯灰字）。
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 5,
                        ),
                        child: Text(
                          shortcutLabel('Ctrl K'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: mutedColor, fontSize: 11.5),
                        ),
                      ),
                    ),
                  ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 0,
                    minHeight: 0,
                  ),
                ),
                onChanged: (value) {
                  setState(() {
                    _highlighted = 0;
                    _syncOverlay();
                  });
                  widget.onSearch?.call(value);
                },
                onSubmitted: _submit,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
