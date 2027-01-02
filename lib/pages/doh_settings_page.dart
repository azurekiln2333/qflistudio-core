import 'package:flutter/material.dart';

import '../network/doh_config.dart';
import '../shell/large_screen_controller.dart';
import '../store/settings_store.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/settings_section.dart';

/// 全局 DoH (DNS-over-HTTPS) DNS 管理页面。
///
/// 保持与 `SettingsPage` 一致的分组卡片、配色、间距及 8px 圆角规范。
class DohSettingsPage extends StatefulWidget {
  const DohSettingsPage({super.key, required this.settings});

  final SettingsStore settings;

  @override
  State<DohSettingsPage> createState() => _DohSettingsPageState();
}

class _DohSettingsPageState extends State<DohSettingsPage> {
  SettingsStore get settings => widget.settings;

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openEndpointDialog({DohEndpoint? editing}) async {
    final result = await showDialog<_DohEndpointFormResult>(
      context: context,
      builder: (context) => _DohEndpointDialog(initial: editing),
    );
    if (result == null || !mounted) return;
    try {
      if (editing == null) {
        await settings.addCustomDohEndpoint(
          name: result.name,
          url: result.url,
          bootstrapIps: result.bootstrapIps,
        );
        _showMessage('已添加自定义 DoH 节点：${result.name}');
      } else {
        await settings.updateCustomDohEndpoint(
          id: editing.id,
          name: result.name,
          url: result.url,
          bootstrapIps: result.bootstrapIps,
        );
        _showMessage('已更新 DoH 节点：${result.name}');
      }
    } on Object catch (error) {
      _showMessage('保存失败：$error');
    }
  }

  Future<void> _confirmDelete(DohEndpoint endpoint) async {
    final isSelected = settings.dohConfig.selectedId == endpoint.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
        title: const Text('删除自定义 DoH 节点'),
        content: Text(
          isSelected
              ? '确认删除「${endpoint.name}」？删除当前选中节点后将自动切回可用预置节点。'
              : '确认删除自定义节点「${endpoint.name}」？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
              shape: const RoundedRectangleBorder(
                borderRadius: QfliTokens.radiusAll,
              ),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await settings.removeCustomDohEndpoint(endpoint.id);
    _showMessage(
      isSelected
          ? '已删除「${endpoint.name}」，并自动切回「${settings.dohConfig.selectedEndpoint.name}」'
          : '已删除「${endpoint.name}」',
    );
  }

  Future<void> _confirmResetDefaults() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
        title: const Text('恢复默认 DoH 列表'),
        content: const Text('将恢复默认预置节点列表、启用 DoH 并选中 AliDNS，已添加的自定义节点将被清除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              shape: const RoundedRectangleBorder(
                borderRadius: QfliTokens.radiusAll,
              ),
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await settings.resetDohDefaults();
    _showMessage('已恢复默认 DoH 节点列表');
  }

  Future<void> _toggleEndpointEnabled(DohEndpoint endpoint, bool value) async {
    final changed = await settings.setDohEndpointEnabled(endpoint.id, value);
    if (!changed) {
      _showMessage('至少保留一个已启用的 DoH 节点');
    }
  }

  @override
  Widget build(BuildContext context) {
    final largeScreen = LargeScreenScope.maybeOf(context) != null;
    final tokens = qfliTokens(context);
    return Scaffold(
      backgroundColor: largeScreen ? tokens.panel : null,
      appBar: AppBar(
        title: const Text('DoH DNS 设置'),
        actions: [
          IconButton(
            key: const ValueKey('doh-add-action'),
            tooltip: '新增自定义节点',
            icon: const Icon(Icons.add),
            onPressed: () => _openEndpointDialog(),
          ),
          IconButton(
            key: const ValueKey('doh-reset-action'),
            tooltip: '恢复默认',
            icon: const Icon(Icons.restore),
            onPressed: _confirmResetDefaults,
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final config = settings.dohConfig;
          final selected = config.selectedEndpoint;
          return Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: largeScreen ? 740 : 840),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  largeScreen ? 22 : 16,
                  largeScreen ? 22 : 12,
                  largeScreen ? 22 : 16,
                  32,
                ),
                children: [
                  SettingsSection(
                    refinedDesktop: true,
                    title: '全局开关',
                    children: [
                      SwitchListTile(
                        key: const ValueKey('doh-global-switch'),
                        secondary: const Icon(Icons.dns_outlined),
                        title: const Text('启用 DoH (DNS-over-HTTPS)'),
                        subtitle: Text(
                          config.enabled
                              ? '当前主节点：${selected.name}。主节点失败时自动回退至其余已启用节点或系统 DNS。'
                              : '已关闭，当前使用系统默认 DNS 解析。',
                        ),
                        value: config.enabled,
                        onChanged: settings.setDohEnabled,
                      ),
                    ],
                  ),
                  SettingsSection(
                    refinedDesktop: true,
                    title: 'DoH 节点列表',
                    children: [
                      for (final endpoint in config.endpoints)
                        _DohEndpointTile(
                          key: ValueKey('doh-node-${endpoint.id}'),
                          endpoint: endpoint,
                          isSelected: endpoint.id == selected.id,
                          dohEnabled: config.enabled,
                          onSelect: () =>
                              settings.selectDohEndpoint(endpoint.id),
                          onToggleEnabled: (value) =>
                              _toggleEndpointEnabled(endpoint, value),
                          onEdit: endpoint.isPreset
                              ? null
                              : () => _openEndpointDialog(editing: endpoint),
                          onDelete: endpoint.isPreset
                              ? null
                              : () => _confirmDelete(endpoint),
                        ),
                      ListTile(
                        key: const ValueKey('doh-add-node-tile'),
                        leading: const Icon(Icons.add_circle_outline),
                        title: const Text('新增自定义 DoH 节点'),
                        subtitle: const Text(
                          '填写合法的 https:// Endpoint 与可选引导 IP',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openEndpointDialog(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DohEndpointTile extends StatelessWidget {
  const _DohEndpointTile({
    super.key,
    required this.endpoint,
    required this.isSelected,
    required this.dohEnabled,
    required this.onSelect,
    required this.onToggleEnabled,
    this.onEdit,
    this.onDelete,
  });

  final DohEndpoint endpoint;
  final bool isSelected;
  final bool dohEnabled;
  final VoidCallback onSelect;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final activeHighlight = isSelected && dohEnabled;
    final subtitleLines = <String>[
      endpoint.url,
      if (endpoint.bootstrapIps.isNotEmpty)
        'Bootstrap IP：${endpoint.bootstrapIps.join(', ')}',
    ];

    return ListTile(
      onTap: onSelect,
      leading: Icon(
        isSelected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: activeHighlight
            ? tokens.brand
            : isSelected
            ? tokens.ink
            : tokens.mute,
      ),
      title: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            endpoint.name,
            style: TextStyle(
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: endpoint.enabled ? tokens.ink : tokens.mute,
            ),
          ),
          _DohTag(
            label: endpoint.isPreset ? '预置' : '自定义',
            background: tokens.sunk,
            foreground: tokens.mute,
          ),
          if (activeHighlight)
            _DohTag(
              label: '当前生效',
              background: tokens.tonal,
              foreground: tokens.onTonal,
            )
          else if (!endpoint.enabled)
            _DohTag(
              label: '已停用',
              background: tokens.sunk,
              foreground: tokens.mute,
            ),
        ],
      ),
      subtitle: Text(
        subtitleLines.join('\n'),
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      isThreeLine: endpoint.bootstrapIps.isNotEmpty,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onEdit != null)
            IconButton(
              key: ValueKey('doh-edit-${endpoint.id}'),
              tooltip: '编辑节点',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: const Icon(Icons.edit_outlined, size: 19),
              onPressed: onEdit,
            ),
          if (onDelete != null)
            IconButton(
              key: ValueKey('doh-delete-${endpoint.id}'),
              tooltip: '删除节点',
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              icon: Icon(
                Icons.delete_outline,
                size: 19,
                color: Theme.of(context).colorScheme.error,
              ),
              onPressed: onDelete,
            ),
          Switch(
            key: ValueKey('doh-enable-${endpoint.id}'),
            value: endpoint.enabled,
            onChanged: onToggleEnabled,
          ),
        ],
      ),
    );
  }
}

class _DohTag extends StatelessWidget {
  const _DohTag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 14 / 11,
          fontWeight: FontWeight.w500,
          color: foreground,
        ),
      ),
    );
  }
}

class _DohEndpointFormResult {
  const _DohEndpointFormResult({
    required this.name,
    required this.url,
    required this.bootstrapIps,
  });

  final String name;
  final String url;
  final List<String> bootstrapIps;
}

class _DohEndpointDialog extends StatefulWidget {
  const _DohEndpointDialog({this.initial});

  final DohEndpoint? initial;

  @override
  State<_DohEndpointDialog> createState() => _DohEndpointDialogState();
}

class _DohEndpointDialogState extends State<_DohEndpointDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _urlController = TextEditingController(
    text: widget.initial?.url ?? '',
  );
  late final TextEditingController _bootstrapController = TextEditingController(
    text: widget.initial?.bootstrapIps.join(', ') ?? '',
  );

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    _bootstrapController.dispose();
    super.dispose();
  }

  void _submit() {
    if (_formKey.currentState?.validate() != true) return;
    final parsedIps = DohEndpoint.parseBootstrapIps(_bootstrapController.text);
    Navigator.of(context).pop(
      _DohEndpointFormResult(
        name: _nameController.text.trim(),
        url: _urlController.text.trim(),
        bootstrapIps: parsedIps.ips,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.initial != null;
    const inputBorder = OutlineInputBorder(borderRadius: QfliTokens.radiusAll);
    return AlertDialog(
      scrollable: true,
      shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
      title: Text(isEditing ? '编辑自定义 DoH 节点' : '新增自定义 DoH 节点'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('doh-field-name'),
                controller: _nameController,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '节点名称',
                  hintText: '例如：Quad9 / 自建 DoH',
                  border: inputBorder,
                ),
                validator: DohEndpoint.validateName,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('doh-field-url'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Endpoint URL',
                  hintText: 'https://dns.example.com/dns-query',
                  border: inputBorder,
                ),
                validator: DohEndpoint.validateUrl,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('doh-field-bootstrap'),
                controller: _bootstrapController,
                decoration: const InputDecoration(
                  labelText: 'Bootstrap IP（可选）',
                  hintText: '逗号分隔，例如：9.9.9.9, 149.112.112.112',
                  border: inputBorder,
                ),
                validator: (value) =>
                    DohEndpoint.parseBootstrapIps(value).error,
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('doh-dialog-save'),
          style: FilledButton.styleFrom(
            shape: const RoundedRectangleBorder(
              borderRadius: QfliTokens.radiusAll,
            ),
          ),
          onPressed: _submit,
          child: Text(isEditing ? '保存' : '添加'),
        ),
      ],
    );
  }
}
