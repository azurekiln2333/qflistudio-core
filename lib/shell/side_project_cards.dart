import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../editor/file_explorer.dart' show FileNode;
import '../i18n/studio_localizations.dart';
import '../models/project.dart';
import '../services/file_service.dart';
import '../theme/qfli_tokens.dart';
import '../workbench/local_copy.dart';

/// 项目态右栏的「分支 / Git」卡主体：当前分支、未提交变更数、ahead/behind。
///
/// 数据来自 [LocalCopyInspector.inspect]（本地读取，不新增网络请求）；
/// 没读到的字段留空，不编（AGENTS.md 第 4 条）。
class SideProjectGitFacts extends StatefulWidget {
  const SideProjectGitFacts({
    super.key,
    required this.project,
    required this.bounded,
    this.inspector,
  });

  final Project project;

  /// 有界高度（外层已分上限）：内容超上限在卡内滚动；无界宿主传 false，
  /// 列表不可滚、随内容自然高。
  final bool bounded;

  /// 测试注入；默认真实检查器（无 .git 直接返回，不 fork git）。
  final LocalCopyInspector? inspector;

  @override
  State<SideProjectGitFacts> createState() => SideProjectGitFactsState();
}

class SideProjectGitFactsState extends State<SideProjectGitFacts> {
  LocalCopyStatus? _status;
  String? _inspectedPath;

  @override
  void initState() {
    super.initState();
    _inspect();
  }

  @override
  void didUpdateWidget(covariant SideProjectGitFacts oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.path != widget.project.path) {
      // 换项目时先清掉旧状态，不把上一个项目的分支挂到新卡上。
      _status = null;
      _inspect();
    }
  }

  void _inspect() {
    final path = widget.project.path;
    _inspectedPath = path;
    final inspector = widget.inspector ?? const LocalCopyInspector();
    unawaited(
      inspector
          .inspect(widget.project)
          .then((status) {
            if (!mounted || _inspectedPath != path) return;
            setState(() => _status = status);
          })
          .onError<Object>((_, _) {
            // 读失败不留假状态：保持空白，等下一次项目切换再读。
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = Theme.of(context).extension<QfliTokens>();
    final scheme = theme.colorScheme;
    final l = StudioLocalizations.of(context);
    final mute = tokens?.mute ?? scheme.onSurfaceVariant;
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final mutedStyle = theme.textTheme.bodySmall?.copyWith(
      color: mute,
      fontSize: 12.5,
    );
    final bodyStyle = theme.textTheme.bodySmall?.copyWith(
      color: tokens?.ink,
      fontSize: 13.5,
    );

    final rows = <Widget>[];
    if (!status.isRepository) {
      rows.add(
        Text(
          l.isEnglish ? 'Not a Git repository' : '不是 Git 仓库',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: mutedStyle,
        ),
      );
    } else {
      final branch = status.branch;
      if (branch != null && branch.isNotEmpty) {
        rows.add(
          Row(
            children: [
              Icon(Icons.account_tree_outlined, size: 16, color: mute),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  branch,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  // 分支名用等宽（design.md：代码、分支名、日志 Roboto Mono）。
                  style: bodyStyle?.copyWith(
                    fontFamily: 'RobotoMono',
                    fontFamilyFallback: const ['monospace'],
                  ),
                ),
              ),
            ],
          ),
        );
      }
      final uncommitted = status.uncommitted;
      if (uncommitted != null) {
        rows.add(
          Text(
            l.isEnglish
                ? '$uncommitted uncommitted change${uncommitted == 1 ? '' : 's'}'
                : '$uncommitted 个未提交变更',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: bodyStyle,
          ),
        );
      }
      final unpushed = status.unpushed;
      final behind = status.behind;
      final syncParts = <String>[
        if (unpushed != null && unpushed > 0)
          l.isEnglish ? 'ahead $unpushed' : '领先 $unpushed',
        if (behind != null && behind > 0)
          l.isEnglish ? 'behind $behind' : '落后 $behind',
      ];
      if (syncParts.isNotEmpty) {
        rows.add(
          Text(
            syncParts.join(l.isEnglish ? ', ' : '，'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: mutedStyle,
          ),
        );
      }
      final error = status.error;
      if (error != null && error.isNotEmpty) {
        rows.add(
          Text(
            error,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: mutedStyle,
          ),
        );
      }
    }
    return ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: widget.bounded ? null : const NeverScrollableScrollPhysics(),
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          rows[i],
        ],
      ],
    );
  }
}

/// 项目态右栏的「项目文件」卡主体：当前项目的文件树。
///
/// 复用 FileExplorer 的 [FileNode] 与同一套行样式（缩进 18/层、折叠箭头、
/// 文件夹/文件图标），数据走 [FileService.listSorted] 懒加载；点文件调
/// [onOpenFile]（外壳接到 LargeScreenController.openProjectFile）。
class SideProjectFileTree extends StatefulWidget {
  const SideProjectFileTree({
    super.key,
    required this.rootPath,
    required this.rootName,
    required this.bounded,
    this.onOpenFile,
  });

  final String rootPath;
  final String rootName;

  /// 有界高度（外层已分上限）：树超上限在卡内滚动；无界宿主传 false，
  /// 树不可滚、随内容自然高。
  final bool bounded;

  /// 点文件。null 时文件行只展示不可点。
  final ValueChanged<String>? onOpenFile;

  @override
  State<SideProjectFileTree> createState() => SideProjectFileTreeState();
}

class SideProjectFileTreeState extends State<SideProjectFileTree> {
  final Map<String, List<FileNode>> _children = {};
  final Set<String> _expanded = {};
  late FileNode _root;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(covariant SideProjectFileTree oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rootPath != widget.rootPath) _reset();
  }

  void _reset() {
    _children.clear();
    _expanded.clear();
    _root = FileNode(path: widget.rootPath, name: widget.rootName, isDir: true);
    _expanded.add(_root.path);
    unawaited(_loadChildren(_root));
  }

  List<FileNode> _childrenOf(FileNode dir) => _children[dir.path] ?? const [];

  Future<void> _loadChildren(FileNode dir) async {
    List<FileNode> nodes;
    try {
      final entities = await FileService.listSorted(dir.path);
      nodes = [
        for (final entity in entities)
          FileNode(
            path: entity.path,
            name: p.basename(entity.path),
            isDir: entity is Directory,
          ),
      ];
    } on FileSystemException {
      nodes = const [];
    } on PlatformException {
      // 原生返回错误（权限被收回、书签失效）。保留旧节点（对齐 FileExplorer）。
      nodes = _children[dir.path] ?? const [];
    } on StateError {
      // 外部根的列表由原生提供；读不到时保留旧节点（对齐 FileExplorer）。
      nodes = _children[dir.path] ?? const [];
    }
    if (!mounted) return;
    setState(() => _children[dir.path] = nodes);
  }

  void _toggle(FileNode node) {
    setState(() {
      if (_expanded.contains(node.path)) {
        _expanded.remove(node.path);
      } else {
        _expanded.add(node.path);
        if (!_children.containsKey(node.path)) unawaited(_loadChildren(node));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: widget.bounded ? null : const NeverScrollableScrollPhysics(),
      children: [_buildNode(context, _root, 0)],
    );
  }

  Widget _buildNode(BuildContext context, FileNode node, int depth) {
    final expanded = node.isDir && _expanded.contains(node.path);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildRow(context, node, depth),
        if (expanded)
          for (final child in _childrenOf(node))
            _buildNode(context, child, depth + 1),
      ],
    );
  }

  Widget _buildRow(BuildContext context, FileNode node, int depth) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final expanded = node.isDir && _expanded.contains(node.path);
    final openFile = widget.onOpenFile;
    return InkWell(
      key: ValueKey('side-file-row-${node.path}'),
      borderRadius: QfliTokens.radiusAll,
      mouseCursor: node.isDir || openFile != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      hoverColor: scheme.onSurface.withValues(alpha: 0.08),
      onTap: () {
        if (node.isDir) {
          _toggle(node);
        } else {
          openFile?.call(node.path);
        }
      },
      child: ConstrainedBox(
        // 行高与编辑器文件树桌面值一致（file_explorer.dart largeScreen 桌面
        // minHeight 28、竖向内边距 0）：不低于设计表点击区 26，文本放大时
        // 行随内容长高不裁切。
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            SizedBox(width: depth * 18.0),
            if (node.isDir)
              Icon(
                expanded
                    ? Icons.keyboard_arrow_down
                    : Icons.keyboard_arrow_right,
                size: 18,
                color: scheme.onSurfaceVariant,
              )
            else
              const SizedBox(width: 18),
            const SizedBox(width: 2),
            Icon(
              node.isDir
                  ? (expanded ? Icons.folder_open : Icons.folder_outlined)
                  : FileService.iconForFile(node.name),
              size: 18,
              color: node.isDir ? scheme.primary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: depth == 0 ? FontWeight.w600 : null,
                  fontSize: 13.5,
                  color: node.isDir
                      ? tokens?.ink ?? scheme.onSurface
                      : (tokens?.mute ?? scheme.onSurfaceVariant),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
