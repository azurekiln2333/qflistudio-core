import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'agent_workspace_controller.dart';
import 'agent_workspace_models.dart';

typedef AgentWorkspacePaneBuilder =
    Widget Function(BuildContext context, AgentWorkspacePane pane, bool active);

/// Editor/transport-independent workspace browser. The embedder owns controller,
/// source, and each handle returned by its paneBuilder. Only visited panes mount.
class AgentWorkspaceView extends StatefulWidget {
  const AgentWorkspaceView({
    super.key,
    required this.controller,
    required this.paneBuilder,
    this.active = true,
    this.compact = false,
    this.maxRetainedPanes = 3,
  }) : assert(maxRetainedPanes > 0);
  final AgentWorkspaceController controller;
  final AgentWorkspacePaneBuilder paneBuilder;
  final bool active;
  final bool compact;
  final int maxRetainedPanes;
  @override
  State<AgentWorkspaceView> createState() => _AgentWorkspaceViewState();
}

class _AgentWorkspaceViewState extends State<AgentWorkspaceView> {
  final Set<String> _visited = {};
  @override
  void initState() {
    super.initState();
    if (widget.active) widget.controller.start();
  }

  @override
  void didUpdateWidget(AgentWorkspaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.stop();
      _visited.clear();
      if (widget.active) widget.controller.start();
    } else if (oldWidget.active != widget.active) {
      if (widget.active) {
        widget.controller.start();
      } else {
        widget.controller.stop();
      }
    }
  }

  @override
  void dispose() {
    widget.controller.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final snapshot = controller.snapshot;
      final selected = controller.selectedPane;
      if (selected != null) {
        // Reinsertion makes this a bounded least-recently-used view cache.
        _visited.remove(selected.id);
        _visited.add(selected.id);
      }
      _visited.removeWhere((id) => snapshot.pane(id) == null);
      while (_visited.length > widget.maxRetainedPanes) {
        _visited.remove(_visited.first);
      }
      final browser = _browser(context);
      final content = Column(
        children: [
          if (controller.error != null || snapshot.reason != null)
            MaterialBanner(
              content: Text('${controller.error ?? snapshot.reason}'),
              actions: [
                TextButton(
                  onPressed: controller.loading ? null : controller.refresh,
                  child: const Text('重试'),
                ),
              ],
            ),
          if (selected != null) _toolbar(context, selected),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_visited.isEmpty)
                  const Center(child: Text('选择一个 Herdr 面板')),
                for (final id in _visited)
                  if (snapshot.pane(id) case final AgentWorkspacePane pane)
                    _RetainedPane(
                      key: ValueKey('${pane.key}:${pane.sessionKey ?? ''}'),
                      active: widget.active && selected?.id == id,
                      child: Builder(
                        builder: (context) => widget.paneBuilder(
                          context,
                          pane,
                          widget.active && selected?.id == id,
                        ),
                      ),
                    ),
              ],
            ),
          ),
        ],
      );
      return LayoutBuilder(
        builder: (context, constraints) {
          if (widget.compact || constraints.maxWidth < 720) {
            return Column(
              children: [
                SizedBox(height: 220, child: browser),
                const Divider(height: 1),
                Expanded(child: content),
              ],
            );
          }
          return Row(
            children: [
              SizedBox(width: 260, child: browser),
              const VerticalDivider(width: 1),
              Expanded(child: content),
            ],
          );
        },
      );
    },
  );

  Widget _browser(BuildContext context) {
    final controller = widget.controller;
    final snapshot = controller.snapshot;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SizedBox(width: 12),
            const Expanded(child: Text('Herdr 工作区')),
            IconButton(
              tooltip: '刷新工作区',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: controller.loading ? null : controller.refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        if (controller.loading) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView.builder(
            key: const PageStorageKey('agent-workspace-browser'),
            itemCount: snapshot.workspaces.length,
            itemBuilder: (context, index) {
              final workspace = snapshot.workspaces[index];
              return ExpansionTile(
                key: PageStorageKey('workspace:${workspace.id}'),
                initiallyExpanded:
                    workspace.focused ||
                    workspace.tabs.any(
                      (tab) => tab.panes.any(
                        (pane) => pane.id == controller.selectedPaneId,
                      ),
                    ),
                title: Text(
                  workspace.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(workspace.id),
                children: [
                  for (final tab in workspace.tabs)
                    ExpansionTile(
                      key: PageStorageKey('tab:${tab.id}'),
                      initiallyExpanded: tab.id == workspace.activeTabId,
                      title: Text(
                        tab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      children: [
                        if (tab.layout != null) _topology(context, tab),
                        for (final pane in tab.panes)
                          ListTile(
                            key: ValueKey('agent-workspace-pane:${pane.key}'),
                            selected: pane.id == controller.selectedPaneId,
                            minVerticalPadding: 8,
                            leading: Icon(
                              pane.focused ? Icons.adjust : Icons.terminal,
                              size: 20,
                            ),
                            title: Text(
                              pane.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${pane.providerId} · ${pane.status ?? 'unknown'}',
                            ),
                            onTap: () => controller.selectPane(pane.id),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ),
        if (!snapshot.available)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Herdr 工作区暂不可用。终端会话仍可从会话列表打开。'),
          ),
      ],
    );
  }

  Widget _topology(BuildContext context, AgentWorkspaceTab tab) {
    final layout = tab.layout!;
    final area = layout.area;
    if (area.width <= 0 || area.height <= 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(8),
      child: SizedBox(
        height: 120,
        child: LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              for (final pane in tab.panes)
                if (layout.panes[pane.id] case final AgentWorkspaceRect rect)
                  Positioned(
                    left: (rect.x - area.x) / area.width * constraints.maxWidth,
                    top: (rect.y - area.y) / area.height * 120,
                    width: rect.width / area.width * constraints.maxWidth,
                    height: rect.height / area.height * 120,
                    child: Tooltip(
                      message: pane.title,
                      child: Material(
                        color: pane.id == widget.controller.selectedPaneId
                            ? scheme.primaryContainer
                            : scheme.surfaceContainerHighest,
                        shape: RoundedRectangleBorder(
                          side: BorderSide(color: scheme.outlineVariant),
                        ),
                        child: InkWell(
                          onTap: () => widget.controller.selectPane(pane.id),
                          child: Center(
                            child: Text(
                              pane.id,
                              maxLines: 1,
                              overflow: TextOverflow.clip,
                              style: Theme.of(context).textTheme.labelSmall,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context, AgentWorkspacePane pane) {
    final controller = widget.controller;
    final enabled = widget.active && !controller.busy;
    final layout = _tabOf(pane)?.layout;
    return Row(
      children: [
        const SizedBox(width: 8),
        Expanded(
          child: Text(pane.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        IconButton(
          tooltip: '在 Herdr 中聚焦',
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          onPressed: enabled && pane.supports(AgentWorkspaceOperation.focus)
              ? () => controller.focusPane(pane.id)
              : null,
          icon: const Icon(Icons.my_location),
        ),
        PopupMenuButton<String>(
          tooltip: '面板操作',
          enabled: enabled,
          constraints: const BoxConstraints(minWidth: 200),
          onSelected: (action) => unawaited(_action(pane, action)),
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'right',
              enabled: pane.supports(AgentWorkspaceOperation.split),
              child: const Text('向右拆分'),
            ),
            PopupMenuItem(
              value: 'down',
              enabled: pane.supports(AgentWorkspaceOperation.split),
              child: const Text('向下拆分'),
            ),
            for (final direction in AgentWorkspaceDirection.values)
              PopupMenuItem(
                value: 'resize:${direction.name}',
                enabled: pane.supports(AgentWorkspaceOperation.resize),
                child: Text('调整大小：${direction.name}'),
              ),
            PopupMenuItem(
              value: 'swap',
              enabled: pane.supports(AgentWorkspaceOperation.swap),
              child: const Text('交换面板…'),
            ),
            PopupMenuItem(
              value: 'move',
              enabled: pane.supports(AgentWorkspaceOperation.move),
              child: const Text('移动面板…'),
            ),
            PopupMenuItem(
              value: 'zoom',
              enabled: pane.supports(AgentWorkspaceOperation.zoom),
              child: Text(layout?.zoomed == true ? '取消缩放' : '缩放面板'),
            ),
          ],
          child: const SizedBox(
            width: 44,
            height: 44,
            child: Icon(Icons.more_vert),
          ),
        ),
      ],
    );
  }

  AgentWorkspaceTab? _tabOf(AgentWorkspacePane pane) {
    for (final workspace in widget.controller.snapshot.workspaces) {
      for (final tab in workspace.tabs) {
        if (tab.id == pane.tabId) return tab;
      }
    }
    return null;
  }

  Future<void> _action(AgentWorkspacePane pane, String action) async {
    final controller = widget.controller;
    if (action == 'right' || action == 'down') {
      await controller.splitPane(
        pane.id,
        action == 'right'
            ? AgentWorkspaceDirection.right
            : AgentWorkspaceDirection.down,
      );
    } else if (action.startsWith('resize:')) {
      await controller.resizePane(
        pane.id,
        AgentWorkspaceDirection.values.byName(action.substring(7)),
      );
    } else if (action == 'zoom') {
      await controller.zoomPane(
        pane.id,
        !(_tabOf(pane)?.layout?.zoomed ?? false),
      );
    } else if (action == 'swap' || action == 'move') {
      final target = await showDialog<AgentWorkspacePane>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(action == 'swap' ? '选择交换目标' : '选择移动目标'),
          children: [
            for (final workspace in controller.snapshot.workspaces)
              for (final tab in workspace.tabs)
                for (final candidate in tab.panes)
                  if (candidate.id != pane.id &&
                      (action == 'move' || candidate.tabId == pane.tabId))
                    SimpleDialogOption(
                      onPressed: () => Navigator.of(context).pop(candidate),
                      child: Text(
                        '${workspace.label} / ${tab.label} / ${candidate.title}',
                      ),
                    ),
          ],
        ),
      );
      final currentSource = controller.snapshot.pane(pane.id);
      final currentTarget = target == null
          ? null
          : controller.snapshot.pane(target.id);
      if (!mounted ||
          !widget.active ||
          target == null ||
          currentSource?.sessionKey != pane.sessionKey ||
          currentSource?.tabId != pane.tabId ||
          currentSource?.hostId != pane.hostId ||
          currentTarget?.sessionKey != target.sessionKey ||
          currentTarget?.tabId != target.tabId ||
          currentTarget?.hostId != target.hostId)
        return;
      if (action == 'swap') {
        await controller.swapPanes(pane.id, target.id);
      } else {
        await controller.movePane(
          pane.id,
          targetTabId: target.tabId,
          targetPaneId: target.id,
        );
      }
    }
  }
}

/// Unlike Offstage/IndexedStack, hidden panes perform no child layout/paint.
/// Their elements, scroll state and drafts remain mounted. Input and tickers are
/// disabled; the builder's active flag also lets the embedder pause output work.
class _RetainedPane extends SingleChildRenderObjectWidget {
  _RetainedPane({super.key, required this.active, required Widget child})
    : super(
        child: TickerMode(
          enabled: active,
          child: ExcludeFocus(
            excluding: !active,
            child: IgnorePointer(ignoring: !active, child: child),
          ),
        ),
      );
  final bool active;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRetainedPane(active);
  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderRetainedPane renderObject,
  ) => renderObject.active = active;
}

class _RenderRetainedPane extends RenderProxyBox {
  _RenderRetainedPane(this._active);
  bool _active;
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    markNeedsLayout();
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void performLayout() {
    if (_active) {
      super.performLayout();
    } else {
      size = constraints.smallest;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_active) super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      _active && super.hitTest(result, position: position);
  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_active) super.visitChildrenForSemantics(visitor);
  }
}
