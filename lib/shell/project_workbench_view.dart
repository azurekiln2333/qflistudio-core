import 'dart:async';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../editor/project_history.dart';
import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_session_view.dart';
import '../models/project.dart';
import '../services/path_key.dart';
import '../theme/brand_fill.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../widgets/project_avatar.dart';

/// Agent-first project workbench: conversation first, code on demand.
enum ProjectWorkbenchMode { conversation, code, split }

/// Main-area project page for the desktop workbench.
///
/// The default tab is 「代码」: the shell opens or resumes the single retained
/// editor and resolves the first real file, so the middle never renders an
/// empty placeholder. The Agent-first conversation view stays intact under
/// 「事情」: with a matching session it opens the real conversation view;
/// without one it shows a "say something" composer and the project's recent
/// files. Code and split entry points delegate to the caller, which owns the
/// single retained editor instance.
class ProjectWorkbenchView extends StatefulWidget {
  const ProjectWorkbenchView({
    super.key,
    required this.project,
    required this.hub,
    required this.onBackProjects,
    required this.onOpenFile,
    required this.onModeChanged,
    required this.onStartConversation,
    this.expandSession,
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

  /// 右栏「⤢ 放大到中间」选中的项目会话。切换到这个会话时，工作台落在
  /// 「事情」页签，把它的对话流展示在中间主区。
  final HarnessSessionInfo? expandSession;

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
  static const ValueKey<String> codePanelKey = ValueKey<String>(
    'project-workbench-code-panel',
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

  /// 右栏「⤢ 放大到中间」的归属判断：会话 cwd 在项目根目录内才算这个项目
  /// 的会话（路径归一化后比较）。
  static bool sessionInProject(String projectPath, String? cwd) {
    if (cwd == null || cwd.trim().isEmpty) return false;
    final root = canonicalPathKey(projectPath).replaceAll('\\', '/');
    final current = canonicalPathKey(cwd).replaceAll('\\', '/');
    if (root.isEmpty || current.isEmpty) return false;
    if (current == root) return true;
    final prefix = root.endsWith('/') ? root : '$root/';
    return current.startsWith(prefix);
  }

  @override
  State<ProjectWorkbenchView> createState() => _ProjectWorkbenchViewState();
}

class _ProjectWorkbenchViewState extends State<ProjectWorkbenchView> {
  final _sayController = TextEditingController();
  ProjectWorkbenchMode _mode = ProjectWorkbenchMode.code;
  Future<ProjectSession>? _history;
  ProjectSession? _session;
  String? _selectedSessionId;

  @override
  void initState() {
    super.initState();
    _startHistoryLoad();
    final expand = widget.expandSession;
    if (expand != null) {
      // 右栏「⤢ 放大到中间」带着会话进来：直接落在「事情」页签。
      _selectedSessionId = expand.id;
      _mode = ProjectWorkbenchMode.conversation;
    }
    // 首帧后把初始页签同步给外壳：「代码」由外壳打开/恢复单一保活编辑器，
    // 「事情」由外壳把编辑器最小化。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onModeChanged(_mode);
    });
  }

  @override
  void didUpdateWidget(covariant ProjectWorkbenchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    var modeChanged = false;
    if (oldWidget.project.id != widget.project.id ||
        oldWidget.project.path != widget.project.path) {
      _startHistoryLoad();
      _selectedSessionId = null;
      _mode = ProjectWorkbenchMode.code;
      modeChanged = true;
    }
    final expand = widget.expandSession;
    if (expand != null && expand.id != oldWidget.expandSession?.id) {
      _selectedSessionId = expand.id;
      if (_mode != ProjectWorkbenchMode.conversation) {
        _mode = ProjectWorkbenchMode.conversation;
        modeChanged = true;
      }
    }
    // 帧后再通知外壳：didUpdateWidget 里直接触发编辑器显隐会在别的组件
    // 构建期间通知监听者。
    if (modeChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onModeChanged(_mode);
      });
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

  void _startHistoryLoad() {
    _session = null;
    final future = _loadHistory();
    _history = future;
    unawaited(
      future.then((session) {
        if (!mounted || !identical(_history, future)) return;
        setState(() => _session = session);
      }),
    );
  }

  List<HarnessSessionInfo> _projectSessions() {
    final sessions = [
      for (final session in widget.hub.allSessions)
        if (ProjectWorkbenchView.sessionInProject(
          widget.project.path,
          session.cwd,
        ))
          session,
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
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
      child: Row(
        children: [
          IconButton(
            key: ProjectWorkbenchView.backKey,
            tooltip: '返回项目列表',
            onPressed: widget.onBackProjects,
            icon: const SymbolIcon(MaterialSymbols.arrowBack, size: 18),
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
          ProjectAvatar(
            projectId: widget.project.id,
            name: widget.project.name,
            size: 28,
            iconPath: widget.project.iconPath,
            projectPath: widget.project.path,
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
        backgroundColor: selected
            ? (tokens?.tonal ?? scheme.secondaryContainer)
            : Colors.transparent,
        foregroundColor: selected
            ? (tokens?.onTonal ?? scheme.onSecondaryContainer)
            : (tokens?.mute ?? scheme.onSurfaceVariant),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const RoundedRectangleBorder(borderRadius: QfliTokens.radiusAll),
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
          icon: const SymbolIcon(MaterialSymbols.addComment, size: 18),
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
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
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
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
                border: Border.all(
                  color: tokens?.line ?? scheme.outlineVariant,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                    style: brandIconButtonStyle(context),
                    tooltip: '开始',
                    onPressed: () => unawaited(_submitSay()),
                    icon: const SymbolIcon(MaterialSymbols.openInNew, size: 18),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            _recentFilesSection(tokens),
          ],
        ),
      ),
    );
  }

  Widget _recentFilesPanel(QfliTokens? tokens, {bool fullPage = false}) {
    final scheme = Theme.of(context).colorScheme;
    final inset = fullPage ? 22.0 : 12.0;
    final content = ListView(
      padding: EdgeInsets.fromLTRB(inset, inset, inset, inset),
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
      key: fullPage ? ProjectWorkbenchView.codePanelKey : null,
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
      initialData: _session,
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
                border: Border.all(
                  color: tokens?.line ?? scheme.outlineVariant,
                ),
              ),
              child: Column(
                children: [
                  for (var index = 0; index < files.length; index++) ...[
                    if (index > 0)
                      Divider(
                        height: 1,
                        indent: 18,
                        endIndent: 18,
                        color: tokens?.line ?? scheme.outlineVariant,
                      ),
                    _RecentFileRow(
                      key: ProjectWorkbenchView.recentFileKey(index),
                      label: files[index],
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

/// 最近文件行：design.md 电脑间距表行高 42、hover 离边 8、统一圆角 8。
class _RecentFileRow extends StatefulWidget {
  const _RecentFileRow({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_RecentFileRow> createState() => _RecentFileRowState();
}

class _RecentFileRowState extends State<_RecentFileRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: AnimatedContainer(
          duration: QfliMotion.duration(context, QfliMotion.tap),
          height: 42,
          decoration: BoxDecoration(
            color: _hover
                ? (tokens?.sunk ?? scheme.surfaceContainerHigh)
                : Colors.transparent,
            borderRadius: QfliTokens.radiusAll,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              mouseCursor: SystemMouseCursors.click,
              borderRadius: QfliTokens.radiusAll,
              hoverColor: Colors.transparent,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    SymbolIcon(
                      MaterialSymbols.folder,
                      size: 18,
                      color: tokens?.mute ?? scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: tokens?.ink ?? scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
