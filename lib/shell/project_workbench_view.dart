import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../editor/project_history.dart';
import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_session_view.dart';
import '../models/project.dart';
import '../services/path_key.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/project_avatar.dart';

/// Agent-first project workbench: conversation first, code on demand.
enum ProjectWorkbenchMode { conversation, code, split }

/// Main-area project page for the desktop workbench.
///
/// It never renders an empty placeholder: with a matching session it opens the
/// real conversation view; without one it shows a "say something" composer and
/// the project's recent files. Code and split entry points delegate to the
/// caller, which owns the single retained editor instance.
class ProjectWorkbenchView extends StatefulWidget {
  const ProjectWorkbenchView({
    super.key,
    required this.project,
    required this.hub,
    required this.onBackProjects,
    required this.onOpenFile,
    required this.onModeChanged,
    required this.onStartConversation,
    this.branch,
  });

  final Project project;
  final HarnessHub hub;

  /// Back to the desktop project table.
  final VoidCallback onBackProjects;

  /// Opens [path] in the single retained editor owned by the shell.
  final ValueChanged<String> onOpenFile;

  /// Mode changes that the shell mirrors to the retained editor visibility.
  final ValueChanged<ProjectWorkbenchMode> onModeChanged;

  /// Starts a new conversation for this project with [text].
  final ValueChanged<String> onStartConversation;

  /// Current branch label when the caller already resolved it. Null hides the
  /// capsule; no fake branch is invented here.
  final String? branch;

  static const ValueKey<String> backKey = ValueKey<String>(
    'project-workbench-back',
  );
  static const ValueKey<String> thingsTabKey = ValueKey<String>(
    'project-workbench-tab-things',
  );
  static const ValueKey<String> codeTabKey = ValueKey<String>(
    'project-workbench-tab-code',
  );
  static const ValueKey<String> sayInputKey = ValueKey<String>(
    'project-workbench-say-input',
  );
  static const ValueKey<String> newSessionKey = ValueKey<String>(
    'project-workbench-new-session',
  );
  static const ValueKey<String> sessionSwitcherKey = ValueKey<String>(
    'project-workbench-session-switcher',
  );

  static ValueKey<String> modeKey(ProjectWorkbenchMode mode) =>
      ValueKey<String>('project-workbench-mode-${mode.name}');

  static ValueKey<String> recentFileKey(int index) =>
      ValueKey<String>('project-workbench-recent-file-$index');

  @override
  State<ProjectWorkbenchView> createState() => _ProjectWorkbenchViewState();
}

class _ProjectWorkbenchViewState extends State<ProjectWorkbenchView> {
  final _sayController = TextEditingController();
  ProjectWorkbenchMode _mode = ProjectWorkbenchMode.conversation;
  Future<ProjectSession>? _history;
  String? _selectedSessionId;

  @override
  void initState() {
    super.initState();
    _history = _loadHistory();
  }

  @override
  void didUpdateWidget(covariant ProjectWorkbenchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.id != widget.project.id ||
        oldWidget.project.path != widget.project.path) {
      _history = _loadHistory();
      _selectedSessionId = null;
      _mode = ProjectWorkbenchMode.conversation;
    }
  }

  @override
  void dispose() {
    _sayController.dispose();
    super.dispose();
  }

  Future<ProjectSession> _loadHistory() async {
    try {
      return await ProjectHistory.load(widget.project.path);
    } on Object {
      return const ProjectSession(cursors: {}, openFiles: [], activeFile: null);
    }
  }

  List<HarnessSessionInfo> _projectSessions() {
    final sessions = [
      for (final session in widget.hub.allSessions)
        if (_isProjectPath(widget.project.path, session.cwd)) session,
    ];
    sessions.sort((a, b) {
      final rank = _statusRank(a.status).compareTo(_statusRank(b.status));
      if (rank != 0) return rank;
      final at = a.updatedAt;
      final bt = b.updatedAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    return sessions;
  }

  static int _statusRank(HarnessSessionStatus status) => switch (status) {
    HarnessSessionStatus.working => 0,
    HarnessSessionStatus.blocked => 1,
    HarnessSessionStatus.idle => 2,
    HarnessSessionStatus.done => 3,
    HarnessSessionStatus.unknown => 4,
    HarnessSessionStatus.exited => 5,
  };

  static bool _isProjectPath(String projectPath, String? cwd) {
    if (cwd == null || cwd.trim().isEmpty) return false;
    final root = canonicalPathKey(projectPath).replaceAll('\\', '/');
    final current = canonicalPathKey(cwd).replaceAll('\\', '/');
    if (root.isEmpty || current.isEmpty) return false;
    if (current == root) return true;
    final prefix = root.endsWith('/') ? root : '$root/';
    return current.startsWith(prefix);
  }

  HarnessSessionInfo? _selectedSession(List<HarnessSessionInfo> sessions) {
    if (sessions.isEmpty) return null;
    final selected = _selectedSessionId;
    if (selected != null) {
      for (final session in sessions) {
        if (session.id == selected) return session;
      }
    }
    return sessions.first;
  }

  void _selectMode(ProjectWorkbenchMode mode) {
    if (_mode == mode) return;
    setState(() => _mode = mode);
    widget.onModeChanged(mode);
  }

  void _openCode([String? path]) {
    setState(() => _mode = ProjectWorkbenchMode.code);
    widget.onModeChanged(ProjectWorkbenchMode.code);
    if (path != null) widget.onOpenFile(path);
  }

  Future<void> _submitSay() async {
    final text = _sayController.text.trim();
    if (text.isEmpty) return;
    _sayController.clear();
    widget.onStartConversation(text);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    final scheme = Theme.of(context).colorScheme;
    final line = tokens?.line ?? scheme.outlineVariant;
    return Container(
      color: tokens?.card ?? scheme.surface,
      child: ListenableBuilder(
        listenable: widget.hub,
        builder: (context, _) {
          final sessions = _projectSessions();
          final session = _selectedSession(sessions);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(context, tokens, line, sessions),
              Container(height: 1, color: line),
              Expanded(child: _body(context, tokens, session)),
            ],
          );
        },
      ),
    );
  }

  Widget _toolbar(
    BuildContext context,
    QfliTokens? tokens,
    Color line,
    List<HarnessSessionInfo> sessions,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final branch = widget.branch?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      child: Row(
        children: [
          IconButton(
            key: ProjectWorkbenchView.backKey,
            tooltip: '返回项目列表',
            onPressed: widget.onBackProjects,
            icon: const Icon(Icons.arrow_back),
          ),
          ProjectAvatar(
            projectId: widget.project.id,
            name: widget.project.name,
            size: 28,
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              widget.project.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                color: tokens?.ink ?? scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (branch.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: tokens?.sunk ?? scheme.surfaceContainerHigh,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: line),
              ),
              child: Text(
                branch,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: tokens?.mute ?? scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
          const SizedBox(width: 12),
          _tabButton(
            key: ProjectWorkbenchView.thingsTabKey,
            label: '事情',
            selected: _mode != ProjectWorkbenchMode.code,
            onPressed: () => _selectMode(ProjectWorkbenchMode.conversation),
            tokens: tokens,
          ),
          _tabButton(
            key: ProjectWorkbenchView.codeTabKey,
            label: '代码',
            selected: _mode == ProjectWorkbenchMode.code,
            onPressed: () => _openCode(),
            tokens: tokens,
          ),
          const Spacer(),
          _modeSwitch(tokens, line),
          const SizedBox(width: 8),
          _sessionControls(tokens, sessions),
        ],
      ),
    );
  }

  Widget _tabButton({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onPressed,
    required QfliTokens? tokens,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextButton(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: selected
            ? (tokens?.ink ?? scheme.onSurface)
            : (tokens?.mute ?? scheme.onSurfaceVariant),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
      child: Text(label),
    );
  }

  Widget _modeSwitch(QfliTokens? tokens, Color line) {
    final scheme = Theme.of(context).colorScheme;
    Widget button(ProjectWorkbenchMode mode, String label) {
      final selected = _mode == mode;
      return TextButton(
        key: ProjectWorkbenchView.modeKey(mode),
        onPressed: () => _selectMode(mode),
        style: TextButton.styleFrom(
          backgroundColor: selected
              ? (tokens?.tonal ?? scheme.secondaryContainer)
              : Colors.transparent,
          foregroundColor: selected
              ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
              : (tokens?.mute ?? scheme.onSurfaceVariant),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: Theme.of(context).textTheme.labelMedium,
        ),
        child: Text(label),
      );
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: line),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(ProjectWorkbenchMode.conversation, '对话流'),
          button(ProjectWorkbenchMode.code, '代码'),
          button(ProjectWorkbenchMode.split, '分屏'),
        ],
      ),
    );
  }

  Widget _sessionControls(
    QfliTokens? tokens,
    List<HarnessSessionInfo> sessions,
  ) {
    final selected = _selectedSession(sessions);
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sessions.length > 1)
          DropdownButton<String>(
            key: ProjectWorkbenchView.sessionSwitcherKey,
            value: selected?.id,
            underline: const SizedBox.shrink(),
            borderRadius: QfliTokens.radiusAll,
            items: [
              for (final session in sessions)
                DropdownMenuItem<String>(
                  value: session.id,
                  child: Text(
                    session.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _selectedSessionId = value),
          )
        else if (selected != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              selected.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: tokens?.mute ?? scheme.onSurfaceVariant,
              ),
            ),
          ),
        IconButton(
          key: ProjectWorkbenchView.newSessionKey,
          tooltip: '新建会话',
          onPressed: () => widget.onStartConversation(''),
          icon: const Icon(Icons.add_comment_outlined),
        ),
      ],
    );
  }

  Widget _body(
    BuildContext context,
    QfliTokens? tokens,
    HarnessSessionInfo? session,
  ) {
    if (_mode == ProjectWorkbenchMode.code) {
      return _recentFilesPanel(tokens, fullPage: true);
    }
    final conversation = session == null
        ? _sayAndRecent(tokens)
        : HubSessionView(
            key: ValueKey('project-workbench-session-${session.id}'),
            hub: widget.hub,
            session: session,
          );
    if (_mode == ProjectWorkbenchMode.split) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: conversation),
          Container(width: 1, color: tokens?.line),
          SizedBox(width: 360, child: _recentFilesPanel(tokens)),
        ],
      );
    }
    return conversation;
  }

  Widget _sayAndRecent(QfliTokens? tokens) {
    final scheme = Theme.of(context).colorScheme;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          children: [
            Text(
              '说件事',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: tokens?.ink ?? scheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              decoration: BoxDecoration(
                color: tokens?.panel ?? scheme.surfaceContainerLow,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: tokens?.line ?? scheme.outlineVariant),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: ProjectWorkbenchView.sayInputKey,
                      controller: _sayController,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => unawaited(_submitSay()),
                      decoration: const InputDecoration(
                        hintText: '让 Agent 在这个项目里做一件事…',
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton.filled(
                    tooltip: '开始',
                    onPressed: () => unawaited(_submitSay()),
                    icon: const Icon(Icons.north_east, size: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            _recentFilesSection(tokens),
          ],
        ),
      ),
    );
  }

  Widget _recentFilesPanel(QfliTokens? tokens, {bool fullPage = false}) {
    final scheme = Theme.of(context).colorScheme;
    final content = ListView(
      padding: EdgeInsets.fromLTRB(fullPage ? 24 : 16, fullPage ? 28 : 16, 16, 24),
      children: [
        Text(
          '代码',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: tokens?.ink ?? scheme.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _recentFilesSection(tokens),
      ],
    );
    return Container(
      color: tokens?.card ?? scheme.surface,
      child: fullPage
          ? Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: content,
              ),
            )
          : content,
    );
  }

  Widget _recentFilesSection(QfliTokens? tokens) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<ProjectSession>(
      future: _history,
      builder: (context, snapshot) {
        final session = snapshot.data;
        final files = _recentFiles(session);
        if (session == null || files.isEmpty) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '最近文件',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: tokens?.mute ?? scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: tokens?.panel ?? scheme.surfaceContainerLow,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: tokens?.line ?? scheme.outlineVariant),
              ),
              child: Column(
                children: [
                  for (var index = 0; index < files.length; index++) ...[
                    if (index > 0)
                      Divider(height: 1, color: tokens?.line ?? scheme.outlineVariant),
                    ListTile(
                      key: ProjectWorkbenchView.recentFileKey(index),
                      dense: true,
                      leading: const Icon(Icons.insert_drive_file_outlined, size: 18),
                      title: Text(
                        files[index],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => widget.onOpenFile(
                        p.join(widget.project.path, files[index]),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<String> _recentFiles(ProjectSession? session) {
    if (session == null) return const [];
    final files = <String>[];
    final active = session.activeFile;
    if (active != null && active.isNotEmpty) files.add(active);
    for (final file in session.openFiles) {
      if (file.isNotEmpty && !files.contains(file)) files.add(file);
    }
    return files.take(6).toList(growable: false);
  }
}
