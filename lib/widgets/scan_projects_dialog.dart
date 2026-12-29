import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/picker_service.dart';
import '../services/project_scanner.dart';
import '../store/project_store.dart';
import '../theme/qfli_tokens.dart';

/// 显示「扫描本地项目」对话框，批量发现并导入磁盘上已有的项目。
///
/// 返回成功导入的项目数量；取消或未导入返回 0。
Future<int> showScanProjectsDialog(
  BuildContext context,
  ProjectStore store, {
  Future<String?> Function()? pickDirectory,
  String? initialPath,
}) async {
  final result = await showDialog<int>(
    context: context,
    builder: (_) => _ScanProjectsDialog(
      store: store,
      pickDirectory: pickDirectory,
      initialPath: initialPath,
    ),
  );
  return result ?? 0;
}

class _ScanProjectsDialog extends StatefulWidget {
  const _ScanProjectsDialog({
    required this.store,
    this.pickDirectory,
    this.initialPath,
  });

  final ProjectStore store;
  final Future<String?> Function()? pickDirectory;
  final String? initialPath;

  @override
  State<_ScanProjectsDialog> createState() => _ScanProjectsDialogState();
}

class _ScanProjectsDialogState extends State<_ScanProjectsDialog> {
  late final TextEditingController _pathController = TextEditingController(
    text: widget.initialPath ?? '',
  );
  late final TextEditingController _ignoredController =
      TextEditingController(
        text: (ProjectScanner.defaultIgnoredDirNames.toList()..sort()).join(
          ', ',
        ),
      );
  int _maxDepth = ProjectScanner.defaultMaxDepth;
  bool _skipGitWorktrees = true;
  bool _scanning = false;
  bool _importing = false;
  int _importDone = 0;
  int _importTotal = 0;
  int _scanGeneration = 0;
  String? _error;
  ProjectScanResult? _result;
  final Set<String> _selectedPaths = {};

  @override
  void initState() {
    super.initState();
    final initial = widget.initialPath?.trim() ?? '';
    if (initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_runScan());
      });
    }
  }

  @override
  void dispose() {
    _pathController.dispose();
    _ignoredController.dispose();
    super.dispose();
  }

  /// 逗号/换行/分号分隔的忽略目录清单（大小写不敏感）。
  Set<String> _ignoredDirNames() => {
    for (var part in _ignoredController.text.split(RegExp(r'[,;\n]')))
      if (part.trim().isNotEmpty) part.trim().toLowerCase(),
  };

  List<ScannedProject> get _importable {
    final result = _result;
    if (result == null) return const [];
    return result.projects.where((item) => !item.alreadyAdded).toList();
  }

  int get _selectedCount => _selectedPaths.length;

  Future<void> _pickFolder() async {
    if (_importing) return;
    String? picked;
    try {
      if (widget.pickDirectory != null) {
        picked = await widget.pickDirectory!();
      } else {
        final doc = await PickerService.pickDocument(folder: true);
        picked = doc?.path;
      }
    } catch (_) {
      // 当前环境不支持目录选择时保留手动输入。
    }
    if (!mounted || picked == null || picked.trim().isEmpty) return;
    _pathController.text = picked.trim();
    await _runScan();
  }

  Future<void> _runScan() async {
    if (_importing) return;
    final rawPath = _pathController.text.trim().replaceAll('"', '');
    if (rawPath.isEmpty) {
      setState(() => _error = '请先选择或输入要扫描的目录');
      return;
    }
    if (!Directory(rawPath).existsSync()) {
      setState(() {
        _error = '目录不存在：$rawPath';
        _result = null;
        _selectedPaths.clear();
      });
      return;
    }
    final generation = ++_scanGeneration;
    setState(() {
      _scanning = true;
      _error = null;
    });
    try {
      final existingPaths = [
        for (final project in widget.store.projects)
          if (!project.isCloud) project.path,
      ];
      final result = await ProjectScanner.scan(
        rawPath,
        existingPaths: existingPaths,
        maxDepth: _maxDepth,
        skipGitWorktrees: _skipGitWorktrees,
        ignoredDirNames: _ignoredDirNames(),
      );
      if (!mounted || generation != _scanGeneration) return;
      setState(() {
        _scanning = false;
        _result = result;
        _selectedPaths
          ..clear()
          ..addAll(
            result.projects
                .where((item) => !item.alreadyAdded)
                .map((item) => item.path),
          );
      });
    } on Object catch (error) {
      if (!mounted || generation != _scanGeneration) return;
      setState(() {
        _scanning = false;
        _error = '扫描失败：$error';
      });
    }
  }

  void _toggleAll() {
    final candidates = _importable;
    if (candidates.isEmpty) return;
    setState(() {
      if (_selectedPaths.length == candidates.length) {
        _selectedPaths.clear();
      } else {
        _selectedPaths
          ..clear()
          ..addAll(candidates.map((item) => item.path));
      }
    });
  }

  void _toggleProject(ScannedProject item) {
    if (item.alreadyAdded || _importing) return;
    setState(() {
      if (!_selectedPaths.remove(item.path)) {
        _selectedPaths.add(item.path);
      }
    });
  }

  Future<void> _importSelected() async {
    final result = _result;
    if (result == null || _importing || _selectedPaths.isEmpty) return;
    final targets = result.projects
        .where(
          (item) => !item.alreadyAdded && _selectedPaths.contains(item.path),
        )
        .toList();
    if (targets.isEmpty) return;
    setState(() {
      _importing = true;
      _importDone = 0;
      _importTotal = targets.length;
      _error = null;
    });
    var imported = 0;
    String? firstError;
    for (final item in targets) {
      final outcome = await widget.store.addExisting(item.path);
      if (!mounted) return;
      if (outcome.error == null && outcome.project != null) {
        imported++;
      } else {
        firstError ??= '${item.name}：${outcome.error}';
      }
      setState(() => _importDone++);
    }
    if (!mounted) return;
    if (imported > 0) {
      Navigator.of(context).pop(imported);
      return;
    }
    setState(() {
      _importing = false;
      _error = firstError ?? '未能导入所选项目';
    });
  }

  String _displayPath(ScannedProject item, String rootPath) {
    if (rootPath.isEmpty) return item.path;
    final relative = p.relative(item.path, from: rootPath);
    return relative == '.' ? item.path : relative;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = qfliTokens(context);
    final result = _result;
    final importable = _importable;
    final allSelected =
        importable.isNotEmpty && _selectedPaths.length == importable.length;

    // 不用 AlertDialog：它的 IntrinsicWidth 会向上问固有尺寸，而内容里的
    // shrinkWrap 列表不支持固有尺寸（CI 报 RenderShrinkWrappingViewport
    // does not support returning intrinsic dimensions）。Dialog 不量固有宽。
    return Dialog(
      key: const ValueKey('scan-projects-dialog'),
      shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('扫描本地项目', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 16),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: TextField(
                              key: const ValueKey('scan-projects-path-field'),
                              controller: _pathController,
                              enabled: !_importing,
                              onSubmitted: (_) => unawaited(_runScan()),
                              decoration: InputDecoration(
                                labelText: '扫描目录',
                                hintText: '选择或输入包含项目的文件夹',
                                prefixIcon: const Icon(
                                  Icons.folder_open_outlined,
                                ),
                                suffixIcon: IconButton(
                                  key: const ValueKey(
                                    'scan-projects-pick-button',
                                  ),
                                  tooltip: '选择文件夹',
                                  onPressed: _importing ? null : _pickFolder,
                                  icon: const Icon(Icons.folder_outlined),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            height: 56,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                            ),
                            decoration: BoxDecoration(
                              border: Border.all(color: tokens.line),
                              borderRadius: QfliTokens.radiusAll,
                            ),
                            child: DropdownButtonHideUnderline(
                              child: DropdownButton<int>(
                                value: _maxDepth,
                                onChanged: _importing
                                    ? null
                                    : (value) {
                                        if (value == null ||
                                            value == _maxDepth) {
                                          return;
                                        }
                                        setState(() => _maxDepth = value);
                                        if (_pathController.text
                                            .trim()
                                            .isNotEmpty) {
                                          unawaited(_runScan());
                                        }
                                      },
                                items: const [
                                  DropdownMenuItem(
                                    value: 1,
                                    child: Text('1 层'),
                                  ),
                                  DropdownMenuItem(
                                    value: 2,
                                    child: Text('2 层'),
                                  ),
                                  DropdownMenuItem(
                                    value: 3,
                                    child: Text('3 层'),
                                  ),
                                  DropdownMenuItem(
                                    value: 4,
                                    child: Text('4 层'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            height: 56,
                            child: FilledButton.tonalIcon(
                              key: const ValueKey('scan-projects-run-button'),
                              onPressed: _scanning || _importing
                                  ? null
                                  : _runScan,
                              icon: const Icon(
                                Icons.manage_search_outlined,
                                size: 18,
                              ),
                              label: const Text('扫描'),
                              style: FilledButton.styleFrom(
                                shape: const RoundedRectangleBorder(
                                  borderRadius: QfliTokens.radiusAll,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      SwitchListTile(
                        key: const ValueKey('scan-projects-skip-worktrees'),
                        value: _skipGitWorktrees,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('跳过 Git worktree'),
                        subtitle: const Text(
                          'worktree 检出不是独立项目（.git 是指向主仓库的文件）',
                        ),
                        onChanged: _importing
                            ? null
                            : (value) {
                                setState(() => _skipGitWorktrees = value);
                                if (_pathController.text.trim().isNotEmpty) {
                                  unawaited(_runScan());
                                }
                              },
                      ),
                      TextField(
                        key: const ValueKey('scan-projects-ignored-dirs'),
                        controller: _ignoredController,
                        enabled: !_importing,
                        maxLines: 2,
                        minLines: 1,
                        decoration: const InputDecoration(
                          labelText: '忽略目录',
                          hintText: '逗号或换行分隔，如 node_modules, build, Temp',
                          isDense: true,
                        ),
                        onSubmitted: (_) => unawaited(_runScan()),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (_scanning) ...[
                        const LinearProgressIndicator(minHeight: 2),
                        const SizedBox(height: 24),
                        Center(
                          child: Text(
                            '正在扫描目录，请稍候…',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.mute,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                      ] else if (_importing) ...[
                        const LinearProgressIndicator(minHeight: 2),
                        const SizedBox(height: 24),
                        Center(
                          child: Text(
                            '正在导入 $_importDone / $_importTotal…',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: tokens.mute,
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                      ] else if (result == null) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 28,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.sunk,
                            borderRadius: QfliTokens.radiusAll,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.manage_search_outlined,
                                size: 32,
                                color: tokens.mute,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '选择一个目录开始扫描',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '自动识别 Git、Flutter、Node、Python、Rust、Go、Java、OHOS 等项目',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.mute,
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.tonalIcon(
                                onPressed: _pickFolder,
                                icon: const Icon(
                                  Icons.folder_open_outlined,
                                  size: 18,
                                ),
                                label: const Text('选择文件夹'),
                                style: FilledButton.styleFrom(
                                  shape: const RoundedRectangleBorder(
                                    borderRadius: QfliTokens.radiusAll,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (result.projects.isEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 28,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.sunk,
                            borderRadius: QfliTokens.radiusAll,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.folder_off_outlined,
                                size: 30,
                                color: tokens.mute,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '未找到项目',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: tokens.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '已扫描 ${result.scannedDirs} 个目录，可调大层数或更换目录。',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.mute,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                [
                                  '找到 ${result.projects.length} 个项目',
                                  '${importable.length} 个可导入',
                                  if (result.truncated) '已达上限',
                                ].join(' · '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: tokens.mute,
                                ),
                              ),
                            ),
                            if (importable.isNotEmpty)
                              TextButton(
                                key: const ValueKey(
                                  'scan-projects-toggle-all',
                                ),
                                onPressed: _toggleAll,
                                child: Text(allSelected ? '取消全选' : '全选可导入'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 300),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: tokens.line),
                              borderRadius: QfliTokens.radiusAll,
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: result.projects.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: tokens.line),
                              itemBuilder: (context, index) {
                                final item = result.projects[index];
                                final checked = _selectedPaths.contains(
                                  item.path,
                                );
                                return InkWell(
                                  onTap: item.alreadyAdded
                                      ? null
                                      : () => _toggleProject(item),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: item.alreadyAdded
                                              ? true
                                              : checked,
                                          onChanged: item.alreadyAdded
                                              ? null
                                              : (_) => _toggleProject(item),
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      item.name,
                                                      maxLines: 1,
                                                      overflow: TextOverflow
                                                          .ellipsis,
                                                      style: theme
                                                          .textTheme
                                                          .bodyMedium
                                                          ?.copyWith(
                                                            color:
                                                                item.alreadyAdded
                                                                ? tokens.mute
                                                                : tokens.ink,
                                                            fontWeight:
                                                                FontWeight
                                                                    .w500,
                                                          ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  _Tag(
                                                    label:
                                                        item.language.isNotEmpty
                                                        ? item.language
                                                        : item.marker,
                                                    tokens: tokens,
                                                  ),
                                                  if (item.alreadyAdded) ...[
                                                    const SizedBox(width: 6),
                                                    _Tag(
                                                      label: '已添加',
                                                      tokens: tokens,
                                                      muted: true,
                                                    ),
                                                  ],
                                                ],
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                _displayPath(
                                                  item,
                                                  result.rootPath,
                                                ),
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis,
                                                style: theme
                                                    .textTheme
                                                    .bodySmall
                                                    ?.copyWith(
                                                      color: tokens.mute,
                                                    ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _importing
                        ? null
                        : () => Navigator.of(context).pop(0),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    key: const ValueKey('scan-projects-import-button'),
                    onPressed: _scanning || _importing || _selectedCount == 0
                        ? null
                        : _importSelected,
                    icon: const Icon(Icons.playlist_add, size: 18),
                    label: Text(
                      _selectedCount > 0 ? '导入已选 ($_selectedCount)' : '导入已选',
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.brand,
                      foregroundColor: tokens.onBrand,
                      shape: const RoundedRectangleBorder(
                        borderRadius: QfliTokens.radiusAll,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.tokens, this.muted = false});

  final String label;
  final QfliTokens tokens;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: muted ? tokens.sunk : tokens.tonal,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: muted ? tokens.mute : tokens.onTonal,
          fontSize: 11,
        ),
      ),
    );
  }
}
