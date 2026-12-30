import 'dart:async';

import 'package:flutter/material.dart';

import '../agent_ui/workspace/agent_workspace.dart';
import '../chat/composer_state.dart';
import '../harness/harness_host.dart';
import '../harness/herdr/herdr_host.dart';
import '../harness/herdr/herdr_workspace_source.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_session_view.dart';
import '../widgets/material_symbols.dart';

/// Local workspace browser. Metadata and pane leases belong to this view, not
/// the retained editor or the hub's legacy activeHandle selection.
class WorkbenchHerdrWorkspaceView extends StatefulWidget {
  const WorkbenchHerdrWorkspaceView({
    super.key,
    required this.host,
    required this.hub,
    required this.onClose,
  });

  final HerdrHost host;
  final HarnessHub hub;
  final VoidCallback onClose;

  @override
  State<WorkbenchHerdrWorkspaceView> createState() =>
      _WorkbenchHerdrWorkspaceViewState();
}

class _WorkbenchHerdrWorkspaceViewState
    extends State<WorkbenchHerdrWorkspaceView> {
  late AgentWorkspaceController _controller;
  late HerdrWorkspaceSource _source;
  final Map<String, ComposerState> _drafts = {};

  @override
  void initState() {
    super.initState();
    _controller = _createController();
  }

  AgentWorkspaceController _createController() {
    _source = HerdrWorkspaceSource(host: widget.host);
    return AgentWorkspaceController(source: _source);
  }

  @override
  void didUpdateWidget(WorkbenchHerdrWorkspaceView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.host, widget.host)) {
      _controller.dispose();
      unawaited(_source.dispose());
      _controller = _createController();
    }
  }

  HarnessSessionInfo _session(AgentWorkspacePane pane) {
    // Preserve the selected snapshot binding, not a newer host row. Acceptance
    // compares this sourceRef with the independent lease before exposing input.
    // Shell panes use only their exact pane ID, without an invented agent.
    return HarnessSessionInfo(
      id: pane.id,
      hostId: pane.hostId,
      providerId: pane.providerId,
      title: pane.title,
      status: switch (pane.status) {
        'working' => HarnessSessionStatus.working,
        'idle' => HarnessSessionStatus.idle,
        'done' => HarnessSessionStatus.done,
        'blocked' => HarnessSessionStatus.blocked,
        'exited' => HarnessSessionStatus.exited,
        _ => HarnessSessionStatus.unknown,
      },
      capabilities: const {HarnessCapability.terminal},
      cwd: pane.cwd,
      sourceRef: pane.sessionKey ?? pane.id,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    unawaited(_source.dispose());
    final drafts = _drafts.values.toList();
    Future.microtask(() {
      for (final draft in drafts) {
        draft.dispose();
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    key: const ValueKey('workbench-herdr-workspaces'),
    children: [
      Row(
        children: [
          const SizedBox(width: 12),
          const Expanded(child: Text('Herdr 工作区')),
          IconButton(
            tooltip: '关闭视图（会话继续运行）',
            onPressed: widget.onClose,
            icon: const SymbolIcon(MaterialSymbols.close),
          ),
        ],
      ),
      const Divider(height: 1),
      Expanded(
        child: AgentWorkspaceView(
          controller: _controller,
          active: TickerMode.of(context),
          paneBuilder: (context, pane, active) {
            final key = '${pane.key}:${pane.sessionKey ?? ''}';
            return HubSessionView(
              key: ValueKey(key),
              hub: widget.hub,
              session: _session(pane),
              independent: true,
              active: active,
              composer: _drafts.putIfAbsent(key, ComposerState.new),
            );
          },
        ),
      ),
    ],
  );
}
