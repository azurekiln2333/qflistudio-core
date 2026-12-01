import 'dart:async';

import 'package:flutter/foundation.dart';

/// Workspace metadata in source order. IDs are opaque and source-scoped.
@immutable
class AgentWorkspaceSnapshot {
  const AgentWorkspaceSnapshot({
    this.workspaces = const [],
    this.focusedWorkspaceId,
    this.focusedTabId,
    this.focusedPaneId,
    this.available = true,
    this.reason,
  });

  final List<AgentWorkspace> workspaces;
  final String? focusedWorkspaceId;
  final String? focusedTabId;
  final String? focusedPaneId;
  final bool available;
  final String? reason;

  AgentWorkspacePane? pane(String id) {
    for (final workspace in workspaces) {
      for (final tab in workspace.tabs) {
        for (final pane in tab.panes) {
          if (pane.id == id) return pane;
        }
      }
    }
    return null;
  }
}

@immutable
class AgentWorkspace {
  const AgentWorkspace({
    required this.id,
    required this.label,
    required this.tabs,
    this.activeTabId,
    this.focused = false,
  });

  final String id;
  final String label;
  final List<AgentWorkspaceTab> tabs;
  final String? activeTabId;
  final bool focused;
}

@immutable
class AgentWorkspaceTab {
  const AgentWorkspaceTab({
    required this.id,
    required this.workspaceId,
    required this.label,
    required this.panes,
    this.layout,
    this.focused = false,
  });

  final String id;
  final String workspaceId;
  final String label;
  final List<AgentWorkspacePane> panes;
  final AgentWorkspaceLayout? layout;
  final bool focused;
}

enum AgentWorkspaceOperation { focus, prompt, split, resize, move, swap, zoom }

enum AgentWorkspaceDirection { left, right, up, down }

@immutable
class AgentWorkspacePane {
  const AgentWorkspacePane({
    required this.id,
    required this.hostId,
    required this.workspaceId,
    required this.tabId,
    required this.title,
    this.providerId = 'shell',
    this.status,
    this.cwd,
    this.focused = false,
    this.sessionKey,
    this.operations = const {},
  });

  final String id;
  final String hostId;
  final String workspaceId;
  final String tabId;
  final String title;
  final String providerId;
  final String? status;
  final String? cwd;
  final bool focused;

  /// Exact source-session identity, not a title/cwd/latest-file heuristic.
  /// Changes when the occupant or its active branch changes.
  final String? sessionKey;
  final Set<AgentWorkspaceOperation> operations;

  String get key => '${hostId.length}:$hostId${id.length}:$id';
  bool supports(AgentWorkspaceOperation operation) =>
      operations.contains(operation);
}

@immutable
class AgentWorkspaceRect {
  const AgentWorkspaceRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });
  final double x;
  final double y;
  final double width;
  final double height;
}

@immutable
class AgentWorkspaceLayout {
  const AgentWorkspaceLayout({
    required this.area,
    required this.panes,
    this.zoomed = false,
    this.focusedPaneId,
  });
  final AgentWorkspaceRect area;
  final Map<String, AgentWorkspaceRect> panes;
  final bool zoomed;
  final String? focusedPaneId;
}

/// Injected operations. Implementations must validate exact targets, never focus
/// the current pane implicitly, and return freshly read authoritative metadata.
abstract interface class AgentWorkspaceSource {
  AgentWorkspaceSnapshot get current;
  Stream<AgentWorkspaceSnapshot> watch();
  Future<AgentWorkspaceSnapshot> refresh();
  Future<void> focusPane(String paneId);
  Future<void> promptPane(String paneId, String text);
  Future<void> splitPane(String paneId, AgentWorkspaceDirection direction);
  Future<void> resizePane(
    String paneId,
    AgentWorkspaceDirection direction,
    double amount,
  );
  Future<void> swapPanes(String sourcePaneId, String targetPaneId);
  Future<void> movePane(
    String paneId, {
    required String targetTabId,
    String? targetPaneId,
    AgentWorkspaceDirection direction = AgentWorkspaceDirection.right,
  });
  Future<void> zoomPane(String paneId, bool zoomed);
}
