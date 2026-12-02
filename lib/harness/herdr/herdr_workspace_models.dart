import '../../agent_ui/workspace/agent_workspace_models.dart';
import 'herdr_models.dart';

/// One atomic `api snapshot`; each list retains the server's order.
class HerdrWorkspaceSnapshot {
  const HerdrWorkspaceSnapshot({
    required this.workspaces,
    required this.tabs,
    required this.panes,
    required this.layouts,
    this.focusedWorkspaceId,
    this.focusedTabId,
    this.focusedPaneId,
  });
  factory HerdrWorkspaceSnapshot.fromJson(Map<String, dynamic> json) =>
      HerdrWorkspaceSnapshot(
        workspaces: [
          for (final raw in _objects(json['workspaces']))
            HerdrWorkspaceInfo.fromJson(raw),
        ],
        tabs: _objects(json['tabs']),
        panes: [
          for (final raw in _objects(json['panes']))
            HerdrAgentInfo.fromJson(raw),
        ],
        layouts: _objects(json['layouts']),
        focusedWorkspaceId: json['focused_workspace_id'] as String?,
        focusedTabId: json['focused_tab_id'] as String?,
        focusedPaneId: json['focused_pane_id'] as String?,
      );
  final List<HerdrWorkspaceInfo> workspaces;
  final List<Map<String, dynamic>> tabs;
  final List<HerdrAgentInfo> panes;
  final List<Map<String, dynamic>> layouts;
  final String? focusedWorkspaceId;
  final String? focusedTabId;
  final String? focusedPaneId;

  AgentWorkspaceSnapshot toPresentation({required String hostId}) =>
      AgentWorkspaceSnapshot(
        focusedWorkspaceId: focusedWorkspaceId,
        focusedTabId: focusedTabId,
        focusedPaneId: focusedPaneId,
        workspaces: List.unmodifiable([
          for (final workspace in workspaces)
            AgentWorkspace(
              id: workspace.workspaceId,
              label: workspace.displayLabel,
              focused: workspace.focused,
              activeTabId: workspace.activeTabId,
              tabs: List.unmodifiable([
                for (final tab in tabs)
                  if (tab['workspace_id'] == workspace.workspaceId &&
                      tab['tab_id'] is String)
                    AgentWorkspaceTab(
                      id: tab['tab_id'] as String,
                      workspaceId: workspace.workspaceId,
                      label: (tab['label'] as String?)?.isNotEmpty == true
                          ? tab['label'] as String
                          : tab['tab_id'] as String,
                      focused: tab['focused'] == true,
                      layout: _layout(tab['tab_id'] as String),
                      panes: List.unmodifiable([
                        for (final pane in panes)
                          if (pane.tabId == tab['tab_id'])
                            AgentWorkspacePane(
                              id: pane.paneId,
                              hostId: hostId,
                              workspaceId: pane.workspaceId,
                              tabId: pane.tabId,
                              title: pane.displayTitle,
                              providerId: pane.providerId,
                              status: pane.status.name,
                              cwd: pane.cwd,
                              focused: pane.focused,
                              sessionKey:
                                  pane.agentSession?.key ?? pane.terminalId,
                              operations: {
                                if (pane.agentKind.isNotEmpty)
                                  AgentWorkspaceOperation.focus,
                                if (pane.agentKind.isNotEmpty)
                                  AgentWorkspaceOperation.prompt,
                                AgentWorkspaceOperation.split,
                                AgentWorkspaceOperation.resize,
                                AgentWorkspaceOperation.move,
                                AgentWorkspaceOperation.swap,
                                AgentWorkspaceOperation.zoom,
                              },
                            ),
                      ]),
                    ),
              ]),
            ),
        ]),
      );

  AgentWorkspaceLayout? _layout(String tabId) {
    for (final layout in layouts) {
      if (layout['tab_id'] != tabId) continue;
      final area = layout['area'];
      if (area is! Map<String, dynamic>) return null;
      return AgentWorkspaceLayout(
        area: _rect(area),
        zoomed: layout['zoomed'] == true,
        focusedPaneId: layout['focused_pane_id'] as String?,
        panes: Map.unmodifiable({
          for (final pane in _objects(layout['panes']))
            if (pane['pane_id'] is String &&
                pane['rect'] is Map<String, dynamic>)
              pane['pane_id'] as String: _rect(
                pane['rect'] as Map<String, dynamic>,
              ),
        }),
      );
    }
    return null;
  }
}

List<Map<String, dynamic>> _objects(Object? raw) => raw is List
    ? [
        for (final value in raw)
          if (value is Map<String, dynamic>) value,
      ]
    : const [];
AgentWorkspaceRect _rect(Map<String, dynamic> raw) => AgentWorkspaceRect(
  x: (raw['x'] as num?)?.toDouble() ?? 0,
  y: (raw['y'] as num?)?.toDouble() ?? 0,
  width: (raw['width'] as num?)?.toDouble() ?? 0,
  height: (raw['height'] as num?)?.toDouble() ?? 0,
);
