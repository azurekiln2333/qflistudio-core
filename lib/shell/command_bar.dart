import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';

/// 命令面板里的一条动作：新建项目、打开文件夹、克隆、切到某个页签。
///
/// 由接线方按真实入口构造；没有动作时命令面板只找项目和说件事。
class CommandBarAction {
  const CommandBarAction({
    required this.id,
    required this.icon,
    required this.label,
    required this.onRun,
    this.hint,
  });

  /// 稳定 id，键盘与测试结果行用它做 key 的一部分。
  final String id;

  /// [MaterialSymbols] 里的一个图标名，由 [SymbolIcon] 绘制。
  final String icon;

  /// 显示与匹配用的名字。输入时按小写包含匹配。
  final String label;

  /// 行尾的快捷键提示（例如 Ctrl O）；没有就不显示。
  final String? hint;

  /// 执行动作。接线方负责关面板后的导航。
  final VoidCallback onRun;
}

/// 电脑顶部居中的命令面板。
///
/// 同时能找项目和说件事，Ctrl K / ⌘K 打开。空查询时列出 [actions]
/// （新建项目、打开文件夹、克隆、切到会话/工具/教程/设置）；输入后先匹配
/// [projects]（名称或路径），再匹配动作名。上下键在合并列表里移动，
/// 回车执行高亮项，Esc 关闭。
/// 用纯色，不叠玻璃。圆角是全局唯一的 [QfliTokens.radius]。
class CommandBar extends StatefulWidget {
  const CommandBar({
    super.key,
    required this.visible,
    required this.onClose,
    this.onSearch,
    this.onSubmit,
    this.projects = const <Project>[],
    this.actions = const <CommandBarAction>[],
    this.onOpenProject,
    this.maxResults = 6,
  });

  final bool visible;
  final VoidCallback onClose;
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

  static const ValueKey<String> barKey = ValueKey<String>('command-bar');
  static const ValueKey<String> fieldKey = ValueKey<String>(
    'command-bar-field',
  );
  static const ValueKey<String> resultsKey = ValueKey<String>(
    'command-bar-results',
  );

  @override
  State<CommandBar> createState() => _CommandBarState();
}

/// 结果列表里的一项：一个项目或一条动作。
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

class _CommandBarState extends State<CommandBar> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  int _highlighted = 0;

  /// 打开前占着焦点的控件。纯关闭时把焦点还给它。
  FocusNode? _previousFocus;

  /// 打开项目或执行动作后置真，dispose 不再归还焦点（新页面自己接焦点）。
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.visible) {
      _rememberFocus();
      // 挂载即打开时显式抢焦：autofocus 的应用时机依赖平台帧调度，
      // 焦点可能留在旧控件上，导致 Esc 后无处归还。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.visible) _focusNode.requestFocus();
      });
    }
  }

  void _rememberFocus() {
    final current = FocusManager.instance.primaryFocus;
    if (current != null && current != _focusNode) {
      _previousFocus = current;
    }
  }

  @override
  void dispose() {
    _returnFocus();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _returnFocus() {
    if (_leaving) return;
    final previous = _previousFocus;
    if (previous != null && previous.canRequestFocus) {
      previous.requestFocus();
    }
    _previousFocus = null;
  }

  @override
  void didUpdateWidget(covariant CommandBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.visible && widget.visible) {
      _rememberFocus();
      _focusNode.requestFocus();
    }
    if (oldWidget.visible && !widget.visible) {
      _returnFocus();
      _controller.clear();
      _highlighted = 0;
      _leaving = false;
    }
  }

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

  /// 合并后的可高亮列表：项目在前，动作在后。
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
        _leaving = true;
        widget.onOpenProject!.call(project);
        widget.onClose();
      case _ActionEntry(:final action):
        _leaving = true;
        action.onRun();
        widget.onClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final l = StudioLocalizations.of(context);
    final entries = _entries(_controller.text);
    if (_highlighted >= entries.length) {
      _highlighted = entries.isEmpty ? 0 : entries.length - 1;
    }
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.only(top: 8, left: 16, right: 16),
        child: Material(
          color: Colors.transparent,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // 窄窗下不超过可用宽度；200% 缩放下不超过可视高度。
              final available = constraints.maxWidth;
              final width = available.isFinite && available < 520
                  ? available
                  : 520.0;
              final rawHeight = constraints.maxHeight;
              final maxHeight = rawHeight.isFinite ? rawHeight * 0.7 : 480.0;
              return Container(
                key: CommandBar.barKey,
                width: width,
                constraints: BoxConstraints(
                  maxWidth: 520,
                  maxHeight: maxHeight,
                ),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: QfliTokens.radiusAll,
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Focus(
                      onKeyEvent: (node, event) {
                        if (event is! KeyDownEvent) {
                          return KeyEventResult.ignored;
                        }
                        // 中文输入法 composing 时把按键留给输入法选字/取消，
                        // 不拦截上下键和 Esc。
                        if (_controller.value.composing.isValid) {
                          return KeyEventResult.ignored;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.escape) {
                          widget.onClose();
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          if (entries.isNotEmpty) {
                            setState(() {
                              _highlighted =
                                  (_highlighted + 1) % entries.length;
                            });
                          }
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          if (entries.isNotEmpty) {
                            setState(() {
                              _highlighted =
                                  (_highlighted - 1 + entries.length) %
                                  entries.length;
                            });
                          }
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextField(
                        key: CommandBar.fieldKey,
                        controller: _controller,
                        focusNode: _focusNode,
                        autofocus: true,
                        style: Theme.of(context).textTheme.bodyMedium,
                        decoration: InputDecoration(
                          hintText: l.isEnglish
                              ? 'Find a project or say something'
                              : '找项目或说件事',
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          suffixIcon: IconButton(
                            tooltip: l.isEnglish ? 'Close' : '关闭',
                            onPressed: widget.onClose,
                            icon: const SymbolIcon(
                              MaterialSymbols.close,
                              size: 18,
                            ),
                          ),
                        ),
                        onChanged: (value) {
                          setState(() => _highlighted = 0);
                          widget.onSearch?.call(value);
                        },
                        onSubmitted: (value) {
                          // 中文输入法 composing 回车是上屏，不当提交/打开。
                          if (_controller.value.composing.isValid) return;
                          if (entries.isNotEmpty &&
                              (_highlighted < entries.length)) {
                            final entry = entries[_highlighted];
                            // 有动作可执行、或有打开项目的入口时才走结果项。
                            if (entry is _ActionEntry ||
                                widget.onOpenProject != null) {
                              _runEntry(entry);
                              return;
                            }
                          }
                          widget.onSubmit?.call(value);
                          widget.onClose();
                        },
                      ),
                    ),
                    if (entries.isNotEmpty)
                      Flexible(
                        child: ListView.builder(
                          key: CommandBar.resultsKey,
                          shrinkWrap: true,
                          padding: EdgeInsets.zero,
                          itemCount: entries.length,
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            final highlighted = index == _highlighted;
                            return InkWell(
                              key: ValueKey('command-bar-result-$index'),
                              onTap: () => _runEntry(entry),
                              child: Container(
                                color: highlighted
                                    ? scheme.primary.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                                child: switch (entry) {
                                  _ProjectEntry(:final project) => Row(
                                    children: [
                                      SymbolIcon(
                                        MaterialSymbols.folder,
                                        size: 18,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              project.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(
                                                context,
                                              ).textTheme.bodyMedium,
                                            ),
                                            Text(
                                              project.path,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color:
                                                        scheme.onSurfaceVariant,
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
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          action.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodyMedium,
                                        ),
                                      ),
                                      if (action.hint case final hint?)
                                        Text(
                                          hint,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                    ],
                                  ),
                                },
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
