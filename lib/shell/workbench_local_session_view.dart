import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import '../agent_ui/models/agent_session_identity.dart';
import '../chat/composer_state.dart';
import '../harness/hub/agents_index.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/studio/studio_agent_host.dart';
import '../harness/ui/hub_session_view.dart';
import '../models/project.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../vibe_coding/vibe_agent_facade.dart';
import '../widgets/material_symbols.dart';
import 'agent_runtime_factory.dart';
import 'large_screen_controller.dart';
import 'retained_session_body.dart';
import 'workbench_agent_pane.dart';

/// A bounded set of independently owned local views, never an editor route.
/// Recently visited sessions keep their transcript, expansion and scroll state.
/// Eviction releases only the corresponding openView lease; drafts remain here.
class WorkbenchLocalSessionView extends StatefulWidget {
  const WorkbenchLocalSessionView({
    super.key,
    required this.row,
    required this.hub,
    required this.onClose,
    this.auth,
    this.store,
    this.settings,
  });

  final AgentsIndexRow row;
  final HarnessHub hub;
  final VoidCallback onClose;
  final AuthStore? auth;
  final ProjectStore? store;
  final SettingsStore? settings;

  @override
  State<WorkbenchLocalSessionView> createState() =>
      _WorkbenchLocalSessionViewState();
}

class _WorkbenchLocalSessionViewState extends State<WorkbenchLocalSessionView> {
  static const _maxRetainedViews = 3;
  final _visited = LinkedHashMap<String, AgentsIndexRow>();
  final Map<String, ComposerState> _drafts = {};
  String _selected = '';

  String _key(AgentsIndexRow row) => AgentSessionIdentity(
    hostId: row.session.hostId,
    providerId: row.session.providerId,
    sessionId: row.session.id,
    sourceRef: row.session.sourceRef,
  ).key;

  @override
  void initState() {
    super.initState();
    _select(widget.row);
  }

  @override
  void didUpdateWidget(WorkbenchLocalSessionView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.hub, widget.hub)) _visited.clear();
    _select(widget.row);
  }

  void _select(AgentsIndexRow row) {
    _selected = _key(row);
    _visited.remove(_selected);
    _visited[_selected] = row;
    while (_visited.length > _maxRetainedViews) {
      _visited.remove(_visited.keys.first);
    }
  }

  ComposerState _draft(String key) =>
      _drafts.putIfAbsent(key, ComposerState.new);

  @override
  void dispose() {
    // Child views remove listeners during this same unmount. Defer disposal of
    // caller-owned draft notifiers until those children have detached.
    final drafts = _drafts.values.toList();
    scheduleMicrotask(() {
      for (final draft in drafts) {
        draft.dispose();
      }
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = TickerMode.of(context);
    final row = _visited[_selected] ?? widget.row;
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('workbench-session-view'),
      children: [
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: SizedBox(
            key: const ValueKey('workbench-session-header'),
            height: LargeScreenScope.isDesktop(context) ? 44 : 48,
            child: Row(
              children: [
                const SizedBox(width: 12),
                const SymbolIcon(MaterialSymbols.forum, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    row.session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Flexible(
                  child: Text(
                    row.hostLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
                IconButton(
                  key: const ValueKey('workbench-session-close'),
                  tooltip: '关闭视图（会话继续运行）',
                  onPressed: widget.onClose,
                  icon: const SymbolIcon(MaterialSymbols.close, size: 20),
                ),
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              for (final entry in _visited.entries)
                _retained(
                  key: ValueKey(entry.key),
                  visible: visible && entry.key == _selected,
                  child: entry.value.session.hostId == kStudioHostId
                      ? _StandaloneStudioSession(
                          row: entry.value,
                          auth: widget.auth,
                          store: widget.store,
                          settings: widget.settings,
                          composer: _draft(entry.key),
                          active: visible && entry.key == _selected,
                        )
                      : HubSessionView(
                          hub: widget.hub,
                          session: entry.value.session,
                          independent: true,
                          active: visible && entry.key == _selected,
                          composer: _draft(entry.key),
                          onClose: () {
                            if (entry.key == _selected) widget.onClose();
                          },
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _retained({
    required Key key,
    required bool visible,
    required Widget child,
  }) => RetainedSessionBody(key: key, active: visible, child: child);
}

/// Resolve the stored project ID, never infer Studio ownership from cwd/title.
/// The existing application runtime owns facades and persistence; this widget
/// owns only its presentation and never starts a retained editor.
class _StandaloneStudioSession extends StatefulWidget {
  const _StandaloneStudioSession({
    required this.row,
    required this.auth,
    required this.store,
    required this.settings,
    required this.active,
    required this.composer,
  });

  final AgentsIndexRow row;
  final AuthStore? auth;
  final ProjectStore? store;
  final SettingsStore? settings;
  final bool active;
  final ComposerState composer;

  @override
  State<_StandaloneStudioSession> createState() =>
      _StandaloneStudioSessionState();
}

class _StandaloneStudioSessionState extends State<_StandaloneStudioSession> {
  AgentRuntime? _runtime;
  Project? _project;
  Object? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final generation = ++_generation;
    final sessionId = widget.row.session.id;
    final auth = widget.auth;
    final store = widget.store;
    final settings = widget.settings;
    try {
      if (auth == null || store == null || settings == null) {
        throw StateError('缺少内置 Agent 运行时');
      }
      final runtime = await studioAgentRuntime(
        auth: auth,
        store: store,
        settings: settings,
      );
      if (!mounted || generation != _generation) return;
      final meta = runtime.sessions.metaOf(sessionId);
      if (meta == null) throw StateError('此会话已删除');
      Project? project;
      for (final candidate in store.projects) {
        if (candidate.id == meta.projectId) {
          project = candidate;
          break;
        }
      }
      if (project == null) throw StateError('此会话所属项目不可用');
      await widget.composer.bindProject(project.id, projectRoot: project.path);
      if (!mounted || generation != _generation) return;
      // Existence is checked again before mounting the facade owner. The
      // runtime itself fences deletion racing its bounded transcript open.
      if (runtime.sessions.metaOf(sessionId)?.projectId != project.id) {
        throw StateError('此会话已删除');
      }
      setState(() {
        _runtime = runtime;
        _project = project;
        _error = null;
      });
    } on Object catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() => _error = error);
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final runtime = _runtime;
    final project = _project;
    if (runtime != null && project != null) {
      return WorkbenchAgentPane(
        key: ValueKey(widget.row.session.id),
        project: project,
        runtime: runtime,
        auth: widget.auth!,
        settings: widget.settings!,
        sessionId: widget.row.session.id,
        composer: widget.composer,
        active: widget.active,
      );
    }
    if (_error == null) {
      return const Center(
        key: ValueKey('workbench-session-loading'),
        child: CircularProgressIndicator(),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('无法打开此会话：$_error'),
          TextButton(
            key: const ValueKey('workbench-session-retry'),
            onPressed: () {
              setState(() => _error = null);
              unawaited(_open());
            },
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}
