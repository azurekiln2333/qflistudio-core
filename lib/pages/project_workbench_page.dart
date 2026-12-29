import 'package:flutter/material.dart';

import '../git/git_backend.dart';
import '../layout/breakpoints.dart';
import '../models/project.dart';
import '../trellis/trellis_panel.dart';
import '../trellis/trellis_project.dart';
import '../trellis/trellis_task_panel_view.dart';
import 'git/git_local_view.dart';

/// 项目页：事情、代码、构建、上线、备份、在哪跑（screens.md §4）。
///
/// 手机放不下时页签横滑，电脑竖着放在标题下。代码复用现有的
/// [GitLocalRepositoryView]；有 `.trellis` 的项目，任务直接显示成卡
/// （复用 [TrellisTaskPanelView]）。
///
/// 构建、上线、备份、在哪跑在 main 里还没有项目级数据模型
/// （见 feature-preservation-audit「不能虚构的数据契约」），这些页签只
/// 显示诚实空态，不造模型、不写推测字段。编辑器仍是同一个实例：打开
/// 编辑器交给 [onOpenEditor]，由宿主接现有的 `openEditorPage`，不新建。
class ProjectWorkbenchPage extends StatefulWidget {
  const ProjectWorkbenchPage({
    super.key,
    required this.project,
    this.onOpenEditor,
    this.onOpenPath,
    this.gitBackend,
  });

  final Project project;

  /// 打开代码编辑器。宿主接 `openEditorPage`，保证同一个编辑器实例。
  /// 为空时代码页不给出「打开编辑器」按钮。
  final VoidCallback? onOpenEditor;

  /// 打开相对项目根的路径（例如 `.trellis/workflow.md`）。
  /// 宿主通常接 `openEditorPage(project, initialOpenPath: path)`。
  final ValueChanged<String>? onOpenPath;

  /// 注入的本地 Git 后端；为空时按平台工厂创建。云端项目不创建。
  final GitBackend? gitBackend;

  @override
  State<ProjectWorkbenchPage> createState() => _ProjectWorkbenchPageState();
}

class _ProjectWorkbenchPageState extends State<ProjectWorkbenchPage>
    with SingleTickerProviderStateMixin {
  static const _tabs = ['事情', '代码', '构建', '上线', '备份', '在哪跑'];

  late final TabController _tabController;
  int _desktopIndex = 0;

  TrellisProject? _trellis;
  bool _trellisLoaded = false;

  GitBackend? _backend;
  String? _backendError;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
    _loadTrellis();
    _openBackend();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadTrellis() async {
    final project = await TrellisProject.load(widget.project.path);
    if (!mounted) return;
    setState(() {
      _trellis = project;
      _trellisLoaded = true;
    });
  }

  void _openBackend() {
    if (widget.project.isCloud) return;
    if (widget.gitBackend != null) {
      _backend = widget.gitBackend;
      return;
    }
    try {
      _backend = GitBackendFactory.open(widget.project.path);
    } on Object catch (error) {
      _backendError = '$error';
    }
  }

  bool get _isDesktop =>
      MediaQuery.sizeOf(context).width >= Breakpoints.sidebarPersistent;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.project.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: _isDesktop ? _buildDesktop(context) : _buildPhone(context),
    );
  }

  /// 手机：页签放不下时横滑，内容跟着 TabBarView 手势走。
  Widget _buildPhone(BuildContext context) {
    return Column(
      children: [
        TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [for (final label in _tabs) Tab(text: label)],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [for (var i = 0; i < _tabs.length; i++) _bodyFor(i)],
          ),
        ),
      ],
    );
  }

  /// 电脑：竖着放在标题下，主区换内容。
  Widget _buildDesktop(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavigationRail(
          selectedIndex: _desktopIndex,
          onDestinationSelected: (index) =>
              setState(() => _desktopIndex = index),
          labelType: NavigationRailLabelType.all,
          destinations: [
            for (final label in _tabs)
              NavigationRailDestination(
                icon: Icon(_iconFor(label)),
                label: Text(label),
              ),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: _bodyFor(_desktopIndex)),
      ],
    );
  }

  IconData _iconFor(String label) => switch (label) {
    '事情' => Icons.task_alt_outlined,
    '代码' => Icons.code_outlined,
    '构建' => Icons.build_outlined,
    '上线' => Icons.rocket_launch_outlined,
    '备份' => Icons.backup_outlined,
    '在哪跑' => Icons.dns_outlined,
    _ => Icons.circle_outlined,
  };

  Widget _bodyFor(int index) => switch (_tabs[index]) {
    '事情' => _buildThings(context),
    '代码' => _buildCode(context),
    _ => _buildEmpty(
      _tabs[index],
      key: ValueKey('project-workbench-empty-${_tabs[index]}'),
    ),
  };

  /// 事情：有 `.trellis` 的项目任务直接显示成卡；没有就诚实说没有。
  Widget _buildThings(BuildContext context) {
    if (!_trellisLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final trellis = _trellis;
    if (trellis == null) {
      return _HintCard(
        key: const ValueKey('project-workbench-things-empty'),
        icon: Icons.task_alt_outlined,
        title: '这个项目还没有事情',
        body: '有 .trellis 的项目，任务会直接显示成卡。这个项目没有 .trellis '
            '工作流，新建的事情会出现在这里。',
        actionLabel: widget.onOpenEditor == null ? null : '打开编辑器',
        onAction: widget.onOpenEditor,
      );
    }
    final panel = buildTrellisTaskPanel(trellis);
    return TrellisTaskPanelView(panel: panel, onOpenPath: widget.onOpenPath);
  }

  /// 代码：本地项目复用现有仓库界面；没有后端或云端项目就诚实空态。
  Widget _buildCode(BuildContext context) {
    final backend = _backend;
    if (widget.project.isCloud) {
      return _HintCard(
        key: const ValueKey('project-workbench-code-unavailable'),
        icon: Icons.cloud_outlined,
        title: '云端项目的 Git 在服务器上',
        body: '云端项目的暂存、提交和推送走服务器 Git。打开编辑器里的 Git 页'
            '继续使用现有云端操作。',
        actionLabel: widget.onOpenEditor == null ? null : '打开编辑器',
        onAction: widget.onOpenEditor,
      );
    }
    if (backend == null) {
      return _HintCard(
        key: const ValueKey('project-workbench-code-unavailable'),
        icon: Icons.code_off_outlined,
        title: '本地 Git 不可用',
        body: _backendError == null
            ? '当前平台无法创建本地 Git 后端。'
            : '无法打开本地 Git：$_backendError',
        actionLabel: widget.onOpenEditor == null ? null : '打开编辑器',
        onAction: widget.onOpenEditor,
      );
    }
    return Column(
      children: [
        if (widget.onOpenEditor != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                key: const ValueKey('project-workbench-open-editor'),
                onPressed: widget.onOpenEditor,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('打开编辑器'),
              ),
            ),
          ),
        Expanded(
          child: GitLocalRepositoryView(
            project: widget.project,
            backend: backend,
          ),
        ),
      ],
    );
  }

  /// 构建、上线、备份、在哪跑：main 里还没有项目级数据模型，诚实空态。
  Widget _buildEmpty(String label, {required Key key}) {
    final (icon, body) = switch (label) {
      '构建' => (
        Icons.build_outlined,
        '构建记录在 main 里还没有数据模型。有 .trellis 的项目，构建状态会跟在'
            '事情卡后面。这里的每一次构建一行、失败日志先显示，等数据模型定了再接。',
      ),
      '上线' => (
        Icons.rocket_launch_outlined,
        '上线状态在 main 里还没有数据模型。版本、健康、日志、重启和回滚，等'
            '数据模型定了再接。',
      ),
      '备份' => (
        Icons.backup_outlined,
        '备份状态在 main 里还没有项目级数据模型。主仓库和各平台备份的'
            '一致状态，等数据模型定了再接。',
      ),
      '在哪跑' => (
        Icons.dns_outlined,
        '运行位置选择在 main 里还没有项目级入口。自动、这台设备、电脑、'
            'VPS 等选项，等入口定了再接。',
      ),
      _ => (Icons.circle_outlined, ''),
    };
    return _HintCard(key: key, icon: icon, title: label, body: body);
  }
}

/// 空态卡：停下的地方一定有原因，能给的下一步就给一个。
class _HintCard extends StatelessWidget {
  const _HintCard({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 32, color: scheme.onSurfaceVariant),
                const SizedBox(height: 12),
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: 14),
                  FilledButton.tonal(onPressed: onAction, child: Text(actionLabel!)),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
