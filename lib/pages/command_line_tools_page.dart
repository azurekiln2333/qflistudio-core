import 'dart:async';

import 'package:flutter/material.dart';

import '../harness/cli_tools/cli_tool_catalog.dart';
import '../harness/cli_tools/cli_tool_controller.dart';
import '../harness/cli_tools/cli_tool_spec.dart';
import '../harness/cli_tools/cli_tool_store.dart'
    show CliToolPersistenceException;
import '../theme/qfli_tokens.dart';

/// Displays tool discovery state without starting a host or an Agent process.
class CommandLineToolsPage extends StatefulWidget {
  const CommandLineToolsPage({super.key, required this.controller});

  /// Shared, caller-owned controller. Missing results are detected after load.
  final CliToolController controller;

  @override
  State<CommandLineToolsPage> createState() => _CommandLineToolsPageState();
}

class _CommandLineToolsPageState extends State<CommandLineToolsPage> {
  late final Map<CliToolId, TextEditingController> _overrideFields;
  late final Map<CliToolId, FocusNode> _overrideFocus;
  final Set<CliToolId> _busyTools = <CliToolId>{};
  final Set<CliToolId> _dirtyTools = <CliToolId>{};
  bool _checkingAll = false;
  bool _loadingSavedState = false;
  bool _automaticDetectionStarted = false;
  int _controllerGeneration = 0;
  String? _loadError;
  // Persistence errors stay on the controller so successful writes clear them.
  String? _actionError;

  bool get _loading => _loadingSavedState || widget.controller.isLoading;

  bool get _busy =>
      _loading ||
      _checkingAll ||
      _busyTools.isNotEmpty ||
      widget.controller.checking.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _overrideFields = <CliToolId, TextEditingController>{
      for (final tool in kCliToolCatalog)
        tool.id: TextEditingController(
          text: widget.controller.overrideFor(tool.id) ?? '',
        ),
    };
    _overrideFocus = <CliToolId, FocusNode>{
      for (final tool in kCliToolCatalog) tool.id: FocusNode(),
    };
    widget.controller.addListener(_syncSavedOverrides);
    unawaited(_loadSavedState());
  }

  @override
  void didUpdateWidget(covariant CommandLineToolsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.controller, widget.controller)) return;
    oldWidget.controller.removeListener(_syncSavedOverrides);
    _controllerGeneration++;
    _automaticDetectionStarted = false;
    _dirtyTools.clear();
    _busyTools.clear();
    _checkingAll = false;
    _loadingSavedState = false;
    _loadError = null;
    _actionError = null;
    _syncSavedOverrides();
    widget.controller.addListener(_syncSavedOverrides);
    unawaited(_loadSavedState());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncSavedOverrides);
    for (final field in _overrideFields.values) {
      field.dispose();
    }
    for (final focus in _overrideFocus.values) {
      focus.dispose();
    }
    super.dispose();
  }

  Future<void> _loadSavedState() async {
    final controller = widget.controller;
    if (controller.isLoaded) {
      _scheduleAutomaticDetection();
      return;
    }
    _loadingSavedState = true;
    try {
      await controller.load();
    } on Object catch (error) {
      if (mounted && identical(controller, widget.controller)) {
        setState(() => _loadError = error.toString());
      }
    } finally {
      if (mounted && identical(controller, widget.controller)) {
        setState(() => _loadingSavedState = false);
      }
    }
  }

  void _syncSavedOverrides() {
    for (final tool in kCliToolCatalog) {
      // A result update for another row must not discard an unfocused draft.
      if (_dirtyTools.contains(tool.id)) continue;
      final saved = widget.controller.overrideFor(tool.id) ?? '';
      final field = _overrideFields[tool.id]!;
      if (field.text != saved) field.text = saved;
    }
    _scheduleAutomaticDetection();
  }

  void _scheduleAutomaticDetection() {
    final controller = widget.controller;
    if (_automaticDetectionStarted ||
        !controller.isLoaded ||
        controller.isLoading) {
      return;
    }
    _automaticDetectionStarted = true;
    final generation = _controllerGeneration;
    // Controller notifications can arrive while a parent is building.
    scheduleMicrotask(() {
      unawaited(_detectMissing(controller, generation));
    });
  }

  Future<void> _detectMissing(
    CliToolController controller,
    int generation,
  ) async {
    bool isCurrent() =>
        mounted &&
        generation == _controllerGeneration &&
        identical(controller, widget.controller);
    if (!isCurrent() || _checkingAll) return;
    setState(() => _checkingAll = true);
    try {
      for (final tool in kCliToolCatalog) {
        if (!isCurrent()) return;
        // A manual or shared-controller check can finish while this queue waits.
        if (controller.resultFor(tool.id) != null ||
            controller.isChecking(tool.id)) {
          continue;
        }
        await controller.redetect(tool.id);
      }
    } on Object catch (error) {
      if (isCurrent() && error is! CliToolPersistenceException) {
        setState(() => _actionError = error.toString());
      }
    } finally {
      if (isCurrent()) setState(() => _checkingAll = false);
    }
  }

  Future<void> _saveOverride(CliToolId id) async {
    if (_busy) return;
    final path = _overrideFields[id]!.text.trim();
    if (path.isEmpty) {
      _showMessage('请输入可执行文件路径，或清除手动路径');
      return;
    }
    _dirtyTools.remove(id);
    await _runToolAction(id, (controller) => controller.setOverride(id, path));
  }

  Future<void> _clearOverride(CliToolId id) async {
    if (_busy) return;
    _dirtyTools.remove(id);
    await _runToolAction(id, (controller) => controller.clearOverride(id));
  }

  Future<void> _recheck(CliToolId id) async {
    await _runToolAction(id, (controller) async {
      await controller.redetect(id);
    });
  }

  Future<void> _runToolAction(
    CliToolId id,
    Future<void> Function(CliToolController controller) action,
  ) async {
    if (_busy) return;
    final controller = widget.controller;
    setState(() {
      _busyTools.add(id);
      _actionError = null;
    });
    try {
      await action(controller);
    } on Object catch (error) {
      if (mounted &&
          identical(controller, widget.controller) &&
          error is! CliToolPersistenceException) {
        setState(() => _actionError = error.toString());
      }
    } finally {
      if (mounted && identical(controller, widget.controller)) {
        setState(() => _busyTools.remove(id));
      }
    }
  }

  Future<void> _recheckAll() async {
    if (_busy) return;
    final controller = widget.controller;
    setState(() {
      _checkingAll = true;
      _actionError = null;
    });
    try {
      await controller.redetectAll();
    } on Object catch (error) {
      if (mounted &&
          identical(controller, widget.controller) &&
          error is! CliToolPersistenceException) {
        setState(() => _actionError = '重新检测失败：$error');
      }
    } finally {
      if (mounted && identical(controller, widget.controller)) {
        setState(() => _checkingAll = false);
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('命令行工具')),
    body: ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          const Text(
            '打开本页后自动检测没有记录的工具。保存、清除路径或重新检测时检查版本。\n'
            '检测状态只表示路径和版本，不表示登录或协议状态。',
          ),
          if (_loading) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(key: ValueKey('cli-tools-loading')),
          ],
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.tonalIcon(
              key: const ValueKey('cli-tools-recheck-all'),
              onPressed: _busy ? null : _recheckAll,
              icon: _checkingAll
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: const Text('全部重新检测'),
            ),
          ),
          if (_loadError case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '读取已保存状态失败：$error',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (widget.controller.hasUnsavedOverride ||
              widget.controller.hasUnsavedResult)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                switch ((
                  widget.controller.hasUnsavedOverride,
                  widget.controller.hasUnsavedResult,
                )) {
                  (true, true) => '未保存：手动路径和检测结果都只在本次会话生效',
                  (true, false) => '未保存：手动路径只在本次会话生效',
                  (false, true) => '未保存：检测结果只在本次会话生效',
                  _ => '',
                },
                key: const ValueKey('cli-tools-unsaved-state'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if ((_actionError ?? widget.controller.persistenceError?.toString())
              case final error?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                '操作失败：$error',
                key: const ValueKey('cli-tools-action-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
          for (var index = 0; index < kCliToolCatalog.length; index++) ...[
            if (index > 0) const Divider(height: 24),
            _toolRow(context, kCliToolCatalog[index]),
          ],
        ],
      ),
    ),
  );

  Widget _toolRow(BuildContext context, CliToolSpec tool) {
    final result = widget.controller.resultFor(tool.id);
    final override = widget.controller.overrideFor(tool.id);
    final checking = widget.controller.isChecking(tool.id);
    final busy = _busy;
    final rowBusy = _busyTools.contains(tool.id) || checking;
    final theme = Theme.of(context);
    return Column(
      key: ValueKey('cli-tool-${tool.id.name}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tool.label, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        _detailLine(
          '路径',
          result?.resolvedPath ?? (result == null ? '尚未检测' : '未解析到路径'),
        ),
        _detailLine(
          '版本',
          result?.version ?? (result == null ? '尚未检测' : '未读取到版本'),
        ),
        _detailLine(
          '状态',
          _statusLabel(checking ? CliDiscoveryStatus.checking : result?.status),
        ),
        _detailLine('来源', _sourceLabel(result?.pathSource)),
        _detailLine('最近检测', _checkedAt(result?.checkedAt)),
        if (result?.diagnosticCode case final diagnostic?)
          _detailLine('诊断', diagnostic),
        const SizedBox(height: 8),
        TextField(
          key: ValueKey('cli-tool-override-${tool.id.name}'),
          controller: _overrideFields[tool.id],
          focusNode: _overrideFocus[tool.id],
          enabled: !busy,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: '手动可执行文件路径',
            hintText: '输入完整路径，清除后使用自动发现',
            border: const OutlineInputBorder(
              borderRadius: QfliTokens.radiusAll,
            ),
            isDense: true,
            suffixIcon: override == null || override.isEmpty
                ? null
                : const Icon(Icons.edit_location_alt_outlined),
          ),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          onChanged: (value) {
            if (value == (widget.controller.overrideFor(tool.id) ?? '')) {
              _dirtyTools.remove(tool.id);
            } else {
              _dirtyTools.add(tool.id);
            }
          },
          onSubmitted: (_) => _saveOverride(tool.id),
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          children: [
            TextButton(
              key: ValueKey('cli-tool-save-${tool.id.name}'),
              onPressed: busy ? null : () => _saveOverride(tool.id),
              child: const Text('保存路径'),
            ),
            TextButton(
              key: ValueKey('cli-tool-clear-${tool.id.name}'),
              onPressed: busy || override == null || override.isEmpty
                  ? null
                  : () => _clearOverride(tool.id),
              child: const Text('清除'),
            ),
            TextButton.icon(
              key: ValueKey('cli-tool-recheck-${tool.id.name}'),
              onPressed: busy ? null : () => _recheck(tool.id),
              icon: rowBusy
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh, size: 18),
              label: const Text('重新检测'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _detailLine(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 1),
    child: SelectableText('$label：$value'),
  );

  String _statusLabel(CliDiscoveryStatus? status) => switch (status) {
    null => '尚未检测',
    CliDiscoveryStatus.checking => '检测中',
    CliDiscoveryStatus.available => '可用',
    CliDiscoveryStatus.notFound => '未找到',
    CliDiscoveryStatus.invalidOverride => '手动路径无效',
    CliDiscoveryStatus.versionUnavailable => '无法读取版本',
    CliDiscoveryStatus.probeFailed => '检测失败',
    CliDiscoveryStatus.unsupportedPlatform => '当前平台不支持',
  };

  String _sourceLabel(CliPathSource? source) => switch (source) {
    null => '无',
    CliPathSource.system => '系统路径',
    CliPathSource.manualOverride => '手动路径',
    CliPathSource.legacyProviderConfig => '原提供方配置',
  };

  String _checkedAt(DateTime? checkedAt) {
    if (checkedAt == null) return '从未检测';
    return checkedAt.toLocal().toIso8601String().replaceFirst('T', ' ');
  }
}
