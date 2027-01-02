import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../editor/editor_header_fold.dart';
import '../editor/project_history.dart';
import '../git/git_backend.dart';
import '../git/git_branch_label.dart';
import '../harness/harness_host.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/ui/hub_session_view.dart';
import '../harness/ui/hub_status.dart';
import '../layout/breakpoints.dart';
import '../models/project.dart';
import '../pages/git/git_local_view.dart';
import '../services/path_key.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../trellis/trellis_project.dart';
import '../widgets/material_symbols.dart';
import '../widgets/project_avatar.dart';
import '../workbench/account_project.dart';
import '../workbench/local_copy.dart';
import '../workbench/remote_sync_status.dart';

/// Presentation mode mirrored to the outer workbench shell and retained editor.
enum ProjectWorkbenchMode { conversation, code, split }

/// Visible tabs on the Project Open Page in this phase.
///
/// The full specification defines 6 tabs (事情, 代码, 构建, 上线, 备份, 在哪跑).
/// 「构建」 and 「上线」 currently have no real data sources, so they are
/// intentionally omitted rather than exposed as empty/stub tabs.
enum ProjectWorkbenchTab { things, code, backup, runtime }

/// Project Open Page (项目打开页 / Project Workbench).
///
/// - Default view is 「事情」: left grouped task list (「等你的」「在跑的」
///   「做完的（收起）」, including `.trellis` task cards when present), right
///   conversation/chat panel, and a split-screen toggle button in the top-right.
/// - The tabs always run from left to right. On a large screen
///   (`width >= Breakpoints.sidebarPersistent`, or whenever the shell embeds
///   the editor) one row holds back, icon, name, branch and the current tab's
///   own buttons, the tabs sit in a row under it, and the content takes the
///   full width. The narrow layout has scrollable chips under the title.
/// - Switching to 「代码」 preserves [GitLocalRepositoryView] and the single
///   kept-alive `RetainedEditorController` (via [onOpenEditor] / [onOpenFile]);
///   on mobile, tapping 「代码」 enters the editor when downloaded.
/// - 「备份」 and 「在哪跑」 keep their existing partial data views.
/// - On a phone the page is a route of its own ([phonePage]): one conversation
///   takes the whole page, and Back leaves it before it leaves the project.
///   Over the embedded editor the title and the chips keep the same size
///   across all tabs, and fold away while typing or scrolling down the code.
/// - When not downloaded locally, 「事情」 stays viewable as normal while
///   「代码」 shows a clear download prompt/button.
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
    this.localCopyStatus,
    this.accountProject,
    this.trellisProject,
    this.gitBackend,
    this.onOpenEditor,
    this.onDownloadProject,
    this.onAuthorize,
    this.embeddedEditorHost,
    this.editorActive = false,
    this.initialTab = ProjectWorkbenchTab.things,
    this.remotesInspector,
    this.phonePage = false,
    this.topBarInset = 0,
    this.studioSessions = const [],
    this.onOpenStudioSession,
  });

  final Project project;
  final HarnessHub hub;

  /// Back to the project list.
  final VoidCallback onBackProjects;

  /// Opens [path] in the single retained editor owned by the shell.
  final ValueChanged<String> onOpenFile;

  /// Mode changes mirrored to the shell's retained editor visibility.
  final ValueChanged<ProjectWorkbenchMode> onModeChanged;

  /// Starts a new conversation for this project with [text].
  final ValueChanged<String> onStartConversation;

  /// Session expanded from the right-hand side stack into 「事情」.
  final HarnessSessionInfo? expandSession;

  /// Current branch label when already resolved. Null hides the badge.
  final String? branch;

  /// Local download status for this project. When `notDownloaded` or
  /// `downloading`, 「代码」 shows the download prompt instead of the repo view.
  final LocalCopyStatus? localCopyStatus;

  /// Optional account project metadata backing the 「备份」 partial data view.
  final AccountProjectContent? accountProject;

  /// Optional preloaded `.trellis` project (otherwise loaded from disk).
  final TrellisProject? trellisProject;

  /// Optional injected [GitBackend] for 「代码」's [GitLocalRepositoryView].
  final GitBackend? gitBackend;

  /// Opens or resumes the single kept-alive `RetainedEditorController` editor.
  final VoidCallback? onOpenEditor;

  /// Invoked when the user taps 「下载」 in the not-downloaded 「代码」 state.
  final VoidCallback? onDownloadProject;

  /// Invoked when the user taps 「去授权」 after a push permission/protection
  /// failure inside [GitLocalRepositoryView].
  final VoidCallback? onAuthorize;

  /// Optional kept-alive editor host (e.g. `RetainedEditorHost`) embedded
  /// directly inside the desktop 「代码」 tab content area so the outer project
  /// title header and tabs remain persistently visible.
  final Widget? embeddedEditorHost;

  /// Whether the single retained editor is currently active for this project.
  final bool editorActive;

  /// Initial tab selected when this view mounts (defaults to 「事情」).
  final ProjectWorkbenchTab initialTab;

  /// Reads the Git remotes that 「备份」 shows when no [accountProject] is
  /// given (injected by tests).
  final RemoteSyncInspector? remotesInspector;

  /// Whether this view is the phone's own project route. It then always uses
  /// the mobile layout, handles the system Back gesture, and leaves the Git
  /// view unbuilt while the editor covers it.
  final bool phonePage;

  /// Room the large layout keeps free at the right end of its first row, for a
  /// button that the shell floats in that corner.
  final double topBarInset;

  /// Built-in Agent sessions of this project, listed in 「事情」 beside the
  /// hub's. The editor's Agent pane draws them, so a tap goes to
  /// [onOpenStudioSession] instead of the hub.
  final List<HarnessSessionInfo> studioSessions;

  /// Opens one of [studioSessions] in the editor's Agent pane.
  final ValueChanged<HarnessSessionInfo>? onOpenStudioSession;

  static const ValueKey<String> backKey = ValueKey<String>(
    'project-workbench-back',
  );
  static const ValueKey<String> thingsTabKey = ValueKey<String>(
    'project-workbench-tab-things',
  );
  static const ValueKey<String> codeTabKey = ValueKey<String>(
    'project-workbench-tab-code',
  );
  static const ValueKey<String> backupTabKey = ValueKey<String>(
    'project-workbench-tab-backup',
  );
  static const ValueKey<String> runtimeTabKey = ValueKey<String>(
    'project-workbench-tab-runtime',
  );
  static const ValueKey<String> desktopTabListKey = ValueKey<String>(
    'project-workbench-desktop-tabs',
  );
  static const ValueKey<String> mobileTabBarKey = ValueKey<String>(
    'project-workbench-mobile-tabs',
  );
  static const ValueKey<String> splitToggleKey = ValueKey<String>(
    'project-workbench-split-toggle',
  );
  static const ValueKey<String> waitingSectionKey = ValueKey<String>(
    'project-workbench-section-waiting',
  );
  static const ValueKey<String> runningSectionKey = ValueKey<String>(
    'project-workbench-section-running',
  );
  static const ValueKey<String> completedSectionKey = ValueKey<String>(
    'project-workbench-section-completed',
  );
  static const ValueKey<String> completedToggleKey = ValueKey<String>(
    'project-workbench-completed-toggle',
  );
  static const ValueKey<String> codePanelKey = ValueKey<String>(
    'project-workbench-code-panel',
  );
  static const ValueKey<String> openEditorKey = ValueKey<String>(
    'project-workbench-open-editor',
  );
  static const ValueKey<String> embeddedEditorSlotKey = ValueKey<String>(
    'project-workbench-embedded-editor-slot',
  );
  static const ValueKey<String> codeViewEditorButtonKey = ValueKey<String>(
    'project-workbench-code-view-editor',
  );
  static const ValueKey<String> codeViewGitButtonKey = ValueKey<String>(
    'project-workbench-code-view-git',
  );
  static const ValueKey<String> notDownloadedCodeKey = ValueKey<String>(
    'project-workbench-not-downloaded-code',
  );
  static const ValueKey<String> downloadProjectButtonKey = ValueKey<String>(
    'project-workbench-download-button',
  );
  static const ValueKey<String> backupPanelKey = ValueKey<String>(
    'project-workbench-backup-panel',
  );
  static const ValueKey<String> runtimePanelKey = ValueKey<String>(
    'project-workbench-runtime-panel',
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
  static const ValueKey<String> conversationBackKey = ValueKey<String>(
    'project-workbench-conversation-back',
  );

  static ValueKey<String> modeKey(ProjectWorkbenchMode mode) =>
      ValueKey<String>('project-workbench-mode-${mode.name}');

  static ValueKey<String> recentFileKey(int index) =>
      ValueKey<String>('project-workbench-recent-file-$index');

  static ValueKey<String> trellisTaskCardKey(String dirName) =>
      ValueKey<String>('project-workbench-trellis-task-$dirName');

  static ValueKey<String> sessionItemKey(String sessionId) =>
      ValueKey<String>('project-workbench-session-item-$sessionId');

  /// Determines whether a session's [cwd] belongs to [projectPath].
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

enum _ThingsBucket { waiting, running, completed }

class _ProjectWorkbenchViewState extends State<ProjectWorkbenchView> {
  final _sayController = TextEditingController();

  ProjectWorkbenchTab _currentTab = ProjectWorkbenchTab.things;
  ProjectWorkbenchTab get _tab => _currentTab;
  set _tab(ProjectWorkbenchTab value) {
    _currentTab = value;
    _headerFolded = false;
    // GitLocalRepositoryView disposes the backend it was given when it leaves
    // the tree, so the next visit to 「代码」 has to open a new one.
    if (value != ProjectWorkbenchTab.code) {
      _ownedGitBackend = null;
      _gitSetupError = null;
    }
  }

  ProjectWorkbenchMode _mode = ProjectWorkbenchMode.conversation;
  bool _splitEnabled = false;
  bool _completedExpanded = false;
  bool _mobileShowingConversation = false;
  bool _composeNew = false;
  bool _codeShowingGit = false;

  /// The code under the phone's header was scrolled down.
  bool _headerFolded = false;

  /// Last tab rendered in the non-embedded content layer so entering the
  /// embedded editor cross-fades from the outgoing tab without flashing Git.
  ProjectWorkbenchTab? _visibleNonEditorTab;

  Future<ProjectSession>? _history;
  ProjectSession? _session;
  String? _selectedSessionId;

  Future<TrellisProject?>? _trellisFuture;
  TrellisProject? _trellisProject;

  GitBackend? _ownedGitBackend;
  String? _gitSetupError;

  RemoteSyncInspector? _remotesInspector;
  List<RemoteSyncEntry>? _remotes;

  /// Branch read from the local copy when the host passes none.
  String? _localBranch;

  bool get _isDownloaded {
    final phase = widget.localCopyStatus?.phase;
    return phase != LocalCopyPhase.notDownloaded &&
        phase != LocalCopyPhase.downloading;
  }

  @override
  void initState() {
    super.initState();
    final startInEmbeddedEditor =
        widget.editorActive &&
        widget.embeddedEditorHost != null &&
        _isDownloaded;
    _tab = startInEmbeddedEditor ? ProjectWorkbenchTab.code : widget.initialTab;
    _visibleNonEditorTab = startInEmbeddedEditor ? null : _tab;
    _mode = _tab == ProjectWorkbenchTab.code
        ? ProjectWorkbenchMode.code
        : ProjectWorkbenchMode.conversation;
    _startHistoryLoad();
    _startTrellisLoad();
    unawaited(_loadLocalBranch());
    if (_tab == ProjectWorkbenchTab.backup) _loadRemotes();
    final expand = widget.expandSession;
    if (expand != null) {
      _selectedSessionId = expand.id;
      _composeNew = false;
      _mobileShowingConversation = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.onModeChanged(_mode);
      if (_tab == ProjectWorkbenchTab.code &&
          widget.embeddedEditorHost != null &&
          _isDownloaded &&
          !widget.editorActive) {
        widget.onOpenEditor?.call();
      }
    });
  }

  @override
  void didUpdateWidget(covariant ProjectWorkbenchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    var modeChanged = false;
    if (oldWidget.project.id != widget.project.id ||
        oldWidget.project.path != widget.project.path) {
      _disposeOwnedGitBackend();
      _cancelRemotes();
      _startHistoryLoad();
      _startTrellisLoad();
      _localBranch = null;
      unawaited(_loadLocalBranch());
      _selectedSessionId = null;
      _composeNew = false;
      _mobileShowingConversation = false;
      final startInEmbeddedEditor =
          widget.editorActive &&
          widget.embeddedEditorHost != null &&
          _isDownloaded;
      _tab = startInEmbeddedEditor
          ? ProjectWorkbenchTab.code
          : ProjectWorkbenchTab.things;
      _visibleNonEditorTab = startInEmbeddedEditor ? null : _tab;
      _splitEnabled = false;
      _completedExpanded = false;
      _codeShowingGit = false;
      final nextMode = startInEmbeddedEditor
          ? ProjectWorkbenchMode.code
          : ProjectWorkbenchMode.conversation;
      if (_mode != nextMode) {
        _mode = nextMode;
        modeChanged = true;
      }
    } else if (oldWidget.trellisProject != widget.trellisProject) {
      _trellisProject = widget.trellisProject;
      if (_trellisProject == null) _startTrellisLoad();
    } else if (oldWidget.gitBackend != widget.gitBackend) {
      _disposeOwnedGitBackend();
    }
    if (widget.phonePage && widget.editorActive && !oldWidget.editorActive) {
      // The Git view leaves the tree under the editor and disposes its backend.
      // Coming back opens a new one, so it also shows what was just edited.
      _ownedGitBackend = null;
      _gitSetupError = null;
    }
    if (widget.editorActive != oldWidget.editorActive) _headerFolded = false;
    if (widget.phonePage && !widget.editorActive && oldWidget.editorActive) {
      // Recent files and task cards may have changed in the editor.
      _startHistoryLoad();
      _startTrellisLoad();
      if (widget.embeddedEditorHost != null &&
          _tab == ProjectWorkbenchTab.code &&
          !_codeShowingGit) {
        // Closed from its own menu or left with Back: its slot is empty now.
        _tab = ProjectWorkbenchTab.things;
        _mode = ProjectWorkbenchMode.conversation;
        modeChanged = true;
      }
    }
    if (widget.editorActive &&
        !oldWidget.editorActive &&
        widget.embeddedEditorHost != null &&
        _isDownloaded &&
        _tab != ProjectWorkbenchTab.code) {
      _tab = ProjectWorkbenchTab.code;
      _codeShowingGit = false;
      if (_mode != ProjectWorkbenchMode.code) {
        _mode = ProjectWorkbenchMode.code;
        modeChanged = true;
      }
    }
    final expand = widget.expandSession;
    if (expand != null && expand.id != oldWidget.expandSession?.id) {
      _selectedSessionId = expand.id;
      _composeNew = false;
      _mobileShowingConversation = true;
      _tab = ProjectWorkbenchTab.things;
      final nextMode = _splitEnabled
          ? ProjectWorkbenchMode.split
          : ProjectWorkbenchMode.conversation;
      if (_mode != nextMode) {
        _mode = nextMode;
        modeChanged = true;
      }
    }
    if (modeChanged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onModeChanged(_mode);
      });
    }
  }

  @override
  void dispose() {
    _disposeOwnedGitBackend();
    _cancelRemotes();
    _sayController.dispose();
    super.dispose();
  }

  void _disposeOwnedGitBackend() {
    final owned = _ownedGitBackend;
    _ownedGitBackend = null;
    _gitSetupError = null;
    if (owned != null) unawaited(owned.dispose());
  }

  void _cancelRemotes() {
    _remotesInspector?.cancel();
    _remotesInspector = null;
    _remotes = null;
  }

  /// Lists the repository's own remotes for 「备份」. Local Git only: nothing
  /// here touches the network.
  void _loadRemotes() {
    if (widget.accountProject != null || widget.project.isCloud) return;
    if (!_isDownloaded || _remotesInspector != null) return;
    final inspector = widget.remotesInspector ?? RemoteSyncInspector();
    _remotesInspector = inspector;
    unawaited(() async {
      var remotes = const <RemoteSyncEntry>[];
      try {
        remotes = (await inspector.inspect(widget.project.path)).remotes;
      } on RemoteSyncCancelled {
        return;
      } on Object {
        // No Git or an unreadable folder: 「备份」 keeps its empty hint.
      }
      if (!mounted || !identical(_remotesInspector, inspector)) return;
      setState(() => _remotes = remotes);
    }());
  }

  GitBackend? _resolveGitBackend() {
    if (widget.gitBackend != null) return widget.gitBackend;
    if (!_isDownloaded || widget.project.isCloud) return null;
    if (_ownedGitBackend != null || _gitSetupError != null) {
      return _ownedGitBackend;
    }
    if (!Directory(widget.project.path).existsSync()) return null;
    try {
      _ownedGitBackend = GitBackendFactory.open(widget.project.path);
    } on GitOperationException catch (error) {
      _gitSetupError = error.message;
    } on Object catch (error) {
      _gitSetupError = '无法打开本地 Git：$error';
    }
    return _ownedGitBackend;
  }

  Future<ProjectSession> _loadHistory() async {
    if (!_isDownloaded) {
      return const ProjectSession(cursors: {}, openFiles: [], activeFile: null);
    }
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

  void _startTrellisLoad() {
    if (widget.trellisProject != null) {
      _trellisProject = widget.trellisProject;
      _trellisFuture = null;
      return;
    }
    _trellisProject = null;
    if (!_isDownloaded) {
      _trellisFuture = null;
      return;
    }
    final future = TrellisProject.load(widget.project.path);
    _trellisFuture = future;
    unawaited(
      future.then((loaded) {
        if (!mounted || !identical(_trellisFuture, future)) return;
        setState(() => _trellisProject = loaded);
      }),
    );
  }

  List<HarnessSessionInfo> _projectSessions() => [
    for (final session in widget.hub.allSessions)
      if (_sessionInThisProject(session)) session,
  ]..sort(_compareSessions);

  bool _sessionInThisProject(HarnessSessionInfo session) {
    final project = widget.project;
    if (ProjectWorkbenchView.sessionInProject(project.path, session.cwd)) {
      return true;
    }
    // A project pulled from a paired computer lives in another folder there.
    if (project.deviceHostId == null ||
        session.hostId != project.deviceHostId) {
      return false;
    }
    final deviceRoot = project.deviceRoot ?? '';
    return session.id == project.deviceSessionId ||
        (deviceRoot.trim().isNotEmpty &&
            ProjectWorkbenchView.sessionInProject(deviceRoot, session.cwd));
  }

  static int _compareSessions(HarnessSessionInfo a, HarnessSessionInfo b) {
    final rank = _statusRank(a.status).compareTo(_statusRank(b.status));
    if (rank != 0) return rank;
    final at = a.updatedAt;
    final bt = b.updatedAt;
    if (at == null && bt == null) return 0;
    if (at == null) return 1;
    if (bt == null) return -1;
    return bt.compareTo(at);
  }

  static int _statusRank(HarnessSessionStatus status) => switch (status) {
    HarnessSessionStatus.blocked => 0,
    HarnessSessionStatus.working => 1,
    HarnessSessionStatus.idle => 2,
    HarnessSessionStatus.done => 3,
    HarnessSessionStatus.unknown => 4,
    HarnessSessionStatus.exited => 5,
  };

  static _ThingsBucket _sessionBucket(HarnessSessionStatus status) =>
      switch (status) {
        HarnessSessionStatus.blocked => _ThingsBucket.waiting,
        HarnessSessionStatus.working ||
        HarnessSessionStatus.idle => _ThingsBucket.running,
        HarnessSessionStatus.done ||
        HarnessSessionStatus.exited ||
        HarnessSessionStatus.unknown => _ThingsBucket.completed,
      };

  static _ThingsBucket _trellisBucket(TrellisTask task) => switch (task.status
      .toLowerCase()) {
    'planning' || 'waiting' || 'blocked' || 'review' => _ThingsBucket.waiting,
    'in_progress' || 'running' || 'active' => _ThingsBucket.running,
    _ => task.isActive ? _ThingsBucket.running : _ThingsBucket.completed,
  };

  HarnessSessionInfo? _selectedSession(List<HarnessSessionInfo> sessions) {
    if (_composeNew || sessions.isEmpty) return null;
    final selected = _selectedSessionId;
    if (selected != null) {
      for (final session in sessions) {
        if (session.id == selected) return session;
      }
    }
    return sessions.first;
  }

  /// Shows [session] from the 「事情」 list. Built-in sessions belong to the
  /// editor's Agent pane; every other session opens on this page.
  void _openListedSession(HarnessSessionInfo session) {
    if (widget.studioSessions.any((item) => identical(item, session))) {
      widget.onOpenStudioSession?.call(session);
      return;
    }
    setState(() {
      _selectedSessionId = session.id;
      _composeNew = false;
      _mobileShowingConversation = true;
    });
  }

  /// Whether the narrow layout shows a conversation instead of the list.
  bool _mobileConversationOpen(HarnessSessionInfo? session) =>
      _tab == ProjectWorkbenchTab.things &&
      _mobileShowingConversation &&
      (session != null || _composeNew);

  void _closeMobileConversation() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _mobileShowingConversation = false;
      _composeNew = false;
    });
  }

  /// Reads only HEAD, and only when the host does not know the branch.
  Future<void> _loadLocalBranch() async {
    final project = widget.project;
    if (widget.phonePage || widget.branch != null || project.isCloud) return;
    final branch = await readProjectGitBranch(project.path);
    if (!mounted ||
        project.path != widget.project.path ||
        branch == _localBranch) {
      return;
    }
    setState(() => _localBranch = branch);
  }

  void _selectTab(ProjectWorkbenchTab tab, {required bool isMobile}) {
    final nextMode = switch (tab) {
      ProjectWorkbenchTab.code => ProjectWorkbenchMode.code,
      ProjectWorkbenchTab.things =>
        _splitEnabled
            ? ProjectWorkbenchMode.split
            : ProjectWorkbenchMode.conversation,
      ProjectWorkbenchTab.backup ||
      ProjectWorkbenchTab.runtime => ProjectWorkbenchMode.conversation,
    };
    final modeChanged = _mode != nextMode;
    setState(() {
      _tab = tab;
      _mode = nextMode;
      if (tab == ProjectWorkbenchTab.code) {
        _codeShowingGit = false;
      }
    });
    if (modeChanged) widget.onModeChanged(nextMode);
    // The branch may have changed in the editor or the Git view.
    unawaited(_loadLocalBranch());
    if (tab == ProjectWorkbenchTab.backup) _loadRemotes();
    if (tab == ProjectWorkbenchTab.code &&
        _isDownloaded &&
        (isMobile || widget.embeddedEditorHost != null)) {
      widget.onOpenEditor?.call();
    }
  }

  void _handleOpenFile(String path) {
    if (widget.embeddedEditorHost != null && _isDownloaded) {
      final modeChanged = _mode != ProjectWorkbenchMode.code;
      setState(() {
        _tab = ProjectWorkbenchTab.code;
        _mode = ProjectWorkbenchMode.code;
        _codeShowingGit = false;
      });
      if (modeChanged) widget.onModeChanged(ProjectWorkbenchMode.code);
    }
    widget.onOpenFile(path);
  }

  void _toggleSplit() {
    final nextSplit = !_splitEnabled;
    final nextMode = nextSplit
        ? ProjectWorkbenchMode.split
        : ProjectWorkbenchMode.conversation;
    setState(() {
      _tab = ProjectWorkbenchTab.things;
      _splitEnabled = nextSplit;
      _mode = nextMode;
    });
    widget.onModeChanged(nextMode);
  }

  void _openEditor() {
    if (!_isDownloaded) return;
    if (_mode != ProjectWorkbenchMode.code) {
      setState(() {
        _tab = ProjectWorkbenchTab.code;
        _mode = ProjectWorkbenchMode.code;
      });
      widget.onModeChanged(ProjectWorkbenchMode.code);
    }
    widget.onOpenEditor?.call();
  }

  Future<void> _submitSay() async {
    final text = _sayController.text.trim();
    if (text.isEmpty) return;
    _sayController.clear();
    // The phone comes back to the list, where the new conversation shows up.
    if (widget.phonePage) _closeMobileConversation();
    widget.onStartConversation(text);
  }

  static String _tabLabel(ProjectWorkbenchTab tab) => switch (tab) {
    ProjectWorkbenchTab.things => '事情',
    ProjectWorkbenchTab.code => '代码',
    ProjectWorkbenchTab.backup => '备份',
    ProjectWorkbenchTab.runtime => '在哪跑',
  };

  static String _tabIcon(ProjectWorkbenchTab tab) => switch (tab) {
    ProjectWorkbenchTab.things => MaterialSymbols.forum,
    ProjectWorkbenchTab.code => MaterialSymbols.folderOpen,
    ProjectWorkbenchTab.backup => MaterialSymbols.cloudDone,
    ProjectWorkbenchTab.runtime => MaterialSymbols.devices,
  };

  static ValueKey<String> _tabKey(ProjectWorkbenchTab tab) => switch (tab) {
    ProjectWorkbenchTab.things => ProjectWorkbenchView.thingsTabKey,
    ProjectWorkbenchTab.code => ProjectWorkbenchView.codeTabKey,
    ProjectWorkbenchTab.backup => ProjectWorkbenchView.backupTabKey,
    ProjectWorkbenchTab.runtime => ProjectWorkbenchView.runtimeTabKey,
  };

  /// Page margin of the plain content tabs (design.md 「间距」).
  double get _pageInset => widget.phonePage ? 16 : 20;

  @override
  Widget build(BuildContext context) {
    final theme = qfliTokens(context);
    // On a phone this is a page like the project list, with cards on the page
    // colour. On a large screen it sits inside the shell's main card.
    final tokens = widget.phonePage
        ? theme.copyWith(card: theme.bg, panel: theme.card)
        : theme;
    return LayoutBuilder(
      builder: (context, constraints) {
        // The narrow layout has no slot for the embedded editor, so a shell
        // that embeds it keeps the large layout at every width it allows.
        final isMobile =
            widget.phonePage ||
            (widget.embeddedEditorHost == null &&
                constraints.maxWidth < Breakpoints.sidebarPersistent);
        return Container(
          color: tokens.card,
          child: ListenableBuilder(
            listenable: widget.hub,
            builder: (context, _) {
              final sessions = _projectSessions();
              final session = _selectedSession(sessions);
              if (isMobile) {
                final layout = _mobileLayout(
                  context,
                  tokens,
                  sessions,
                  session,
                  constraints.maxWidth,
                );
                if (!widget.phonePage) return layout;
                return PopScope<Object?>(
                  canPop: !_mobileConversationOpen(session),
                  onPopInvokedWithResult: (didPop, _) {
                    // The editor above this page takes Back for itself.
                    if (didPop || widget.editorActive) return;
                    _closeMobileConversation();
                  },
                  child: layout,
                );
              }
              return _desktopLayout(
                context,
                tokens,
                sessions,
                session,
                constraints.maxWidth,
              );
            },
          ),
        );
      },
    );
  }

  Widget _desktopLayout(
    BuildContext context,
    QfliTokens tokens,
    List<HarnessSessionInfo> sessions,
    HarnessSessionInfo? session,
    double totalWidth,
  ) {
    final showEmbeddedEditor =
        _tab == ProjectWorkbenchTab.code &&
        _isDownloaded &&
        !_codeShowingGit &&
        widget.embeddedEditorHost != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _desktopTopBar(context, tokens, sessions, totalWidth),
        SingleChildScrollView(
          key: ProjectWorkbenchView.desktopTabListKey,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              for (final tab in ProjectWorkbenchTab.values) ...[
                if (tab.index > 0) const SizedBox(width: 4),
                _desktopTabItem(
                  context,
                  tokens,
                  tab: tab,
                  selected: _tab == tab,
                  onTap: () => _selectTab(tab, isMobile: false),
                ),
              ],
            ],
          ),
        ),
        Container(height: 1, color: tokens.line),
        Expanded(
          child: _embeddedContentStack(
            context,
            tokens,
            sessions: sessions,
            selectedSession: session,
            isMobile: false,
            availableWidth: totalWidth,
            showEmbeddedEditor: showEmbeddedEditor,
          ),
        ),
      ],
    );
  }

  Widget _embeddedContentStack(
    BuildContext context,
    QfliTokens tokens, {
    required List<HarnessSessionInfo> sessions,
    required HarnessSessionInfo? selectedSession,
    required bool isMobile,
    required double availableWidth,
    required bool showEmbeddedEditor,
  }) {
    if (!showEmbeddedEditor) {
      _visibleNonEditorTab = _tab;
    }
    final nonEditorTab = _visibleNonEditorTab;
    final tabLayer = nonEditorTab == null
        ? const SizedBox.shrink()
        : _aboveKeyboard(
            context,
            _tabBody(
              context,
              tokens,
              tab: nonEditorTab,
              sessions: sessions,
              selectedSession: selectedSession,
              isMobile: isMobile,
              availableWidth: availableWidth,
            ),
          );
    return _EmbeddedContentTransition(
      showEmbeddedEditor: showEmbeddedEditor,
      tabBody: tabLayer,
      editorHost: widget.embeddedEditorHost,
    );
  }

  /// The phone page lets the keyboard height through to the editor, which
  /// makes room for it itself. The other content does so here.
  Widget _aboveKeyboard(BuildContext context, Widget child) {
    if (!widget.phonePage) return child;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return MediaQuery.removeViewInsets(
      context: context,
      removeBottom: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: child,
      ),
    );
  }

  Widget _mobileLayout(
    BuildContext context,
    QfliTokens tokens,
    List<HarnessSessionInfo> sessions,
    HarnessSessionInfo? session,
    double totalWidth,
  ) {
    final phone = widget.phonePage;
    final conversationOpen = phone && _mobileConversationOpen(session);
    final showEmbeddedEditor =
        !conversationOpen &&
        _tab == ProjectWorkbenchTab.code &&
        _isDownloaded &&
        !_codeShowingGit &&
        widget.embeddedEditorHost != null;
    final header = conversationOpen
        ? _phoneConversationHeader(context, tokens, session)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: phone
                    ? const EdgeInsets.fromLTRB(4, 4, 16, 4)
                    : const EdgeInsets.fromLTRB(12, 10, 12, 8),
                child: Row(
                  children: [
                    Expanded(child: _projectTitleHeader(context, tokens)),
                    // A phone has no room for the second pane.
                    if (_tab == ProjectWorkbenchTab.things && !phone) ...[
                      const SizedBox(width: 6),
                      _splitToggleButton(context, tokens),
                    ] else if (_tab == ProjectWorkbenchTab.code &&
                        _isDownloaded &&
                        widget.embeddedEditorHost != null) ...[
                      const SizedBox(width: 6),
                      _codeSubViewToggle(context, tokens),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: phone
                    ? const EdgeInsets.fromLTRB(0, 0, 0, 10)
                    : const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: SingleChildScrollView(
                  key: ProjectWorkbenchView.mobileTabBarKey,
                  padding: phone
                      ? const EdgeInsets.symmetric(horizontal: 16)
                      : null,
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (
                        var i = 0;
                        i < ProjectWorkbenchTab.values.length;
                        i++
                      ) ...[
                        if (i > 0) const SizedBox(width: 6),
                        _horizontalTabChip(
                          context,
                          tokens,
                          tab: ProjectWorkbenchTab.values[i],
                          selected: _tab == ProjectWorkbenchTab.values[i],
                          onTap: () => _selectTab(
                            ProjectWorkbenchTab.values[i],
                            isMobile: true,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FoldingHeader(
          folded:
              phone &&
              showEmbeddedEditor &&
              (_headerFolded || MediaQuery.viewInsetsOf(context).bottom > 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              header,
              Container(height: 1, color: tokens.line),
            ],
          ),
        ),
        Expanded(
          child: NotificationListener<EditorHeaderFoldNotification>(
            onNotification: (notification) {
              if (notification.folded != _headerFolded) {
                setState(() => _headerFolded = notification.folded);
              }
              return true;
            },
            child: _embeddedContentStack(
              context,
              tokens,
              sessions: sessions,
              selectedSession: session,
              isMobile: true,
              availableWidth: totalWidth,
              showEmbeddedEditor: showEmbeddedEditor,
            ),
          ),
        ),
      ],
    );
  }

  /// The phone's title row over one conversation: back to 「事情」, what it is
  /// about, and the project it belongs to.
  Widget _phoneConversationHeader(
    BuildContext context,
    QfliTokens tokens,
    HarnessSessionInfo? session,
  ) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
      child: Row(
        children: [
          IconButton(
            key: ProjectWorkbenchView.conversationBackKey,
            tooltip: '返回事情列表',
            onPressed: _closeMobileConversation,
            icon: const SymbolIcon(MaterialSymbols.arrowBack, size: 24),
            constraints: const BoxConstraints.tightFor(width: 48, height: 48),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  session?.title ?? '说件事',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.titleMedium?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  widget.project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelMedium?.copyWith(color: tokens.mute),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Back, icon, name and branch in one row. The branch follows the name
  /// ([branchAfterName]) or sits at the row's end.
  Widget _projectTitleHeader(
    BuildContext context,
    QfliTokens tokens, {
    bool branchAfterName = false,
  }) {
    final branch = (widget.branch ?? _localBranch)?.trim() ?? '';
    // A finger needs 48 on a phone.
    final phone = widget.phonePage;
    final name = Text(
      widget.project.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: tokens.ink,
        fontWeight: FontWeight.w600,
      ),
    );
    return Row(
      children: [
        IconButton(
          key: ProjectWorkbenchView.backKey,
          tooltip: '返回项目列表',
          onPressed: widget.onBackProjects,
          icon: SymbolIcon(MaterialSymbols.arrowBack, size: phone ? 24 : 18),
          constraints: phone
              ? const BoxConstraints.tightFor(width: 48, height: 48)
              : const BoxConstraints.tightFor(width: 30, height: 30),
          padding: EdgeInsets.zero,
          visualDensity: phone ? null : VisualDensity.compact,
        ),
        const SizedBox(width: 4),
        ProjectAvatar(
          projectId: widget.project.id,
          name: widget.project.name,
          size: phone ? 32 : 26,
          iconPath: widget.project.iconPath,
          projectPath: widget.project.path,
        ),
        const SizedBox(width: 8),
        if (branchAfterName) ...[
          Flexible(flex: 3, child: name),
          if (branch.isNotEmpty) ...[
            const SizedBox(width: 8),
            Flexible(flex: 2, child: _branchBadge(context, tokens, branch)),
          ],
        ] else ...[
          Expanded(child: name),
          if (branch.isNotEmpty) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: _branchBadge(context, tokens, branch),
            ),
          ],
        ],
      ],
    );
  }

  Widget _branchBadge(BuildContext context, QfliTokens tokens, String branch) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Text(
        branch,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(
          context,
        ).textTheme.labelSmall?.copyWith(color: tokens.mute),
      ),
    );
  }

  Widget _desktopTabItem(
    BuildContext context,
    QfliTokens tokens, {
    required ProjectWorkbenchTab tab,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final bg = selected ? tokens.tonal : Colors.transparent;
    final fg = selected ? tokens.onTonal : tokens.mute;
    return Material(
      color: bg,
      borderRadius: QfliTokens.radiusAll,
      child: InkWell(
        key: _tabKey(tab),
        onTap: onTap,
        borderRadius: QfliTokens.radiusAll,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SymbolIcon(_tabIcon(tab), size: 18, color: fg),
              const SizedBox(width: 8),
              Text(
                _tabLabel(tab),
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: fg,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _horizontalTabChip(
    BuildContext context,
    QfliTokens tokens, {
    required ProjectWorkbenchTab tab,
    required bool selected,
    required VoidCallback onTap,
  }) {
    // The phone's chips match the filter chips of its project list across all
    // 4 tabs so switching to 「代码」 never shrinks or alters the tab chrome.
    final idle = widget.phonePage ? Colors.transparent : tokens.sunk;
    final bg = selected ? tokens.tonal : idle;
    final fg = selected ? tokens.onTonal : tokens.mute;
    return AnimatedContainer(
      duration: QfliMotion.duration(context, QfliMotion.swap),
      curve: QfliMotion.curve(context, QfliMotion.move),
      height: 34,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(
          color: selected ? Colors.transparent : tokens.outline,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: QfliTokens.radiusAll,
        child: InkWell(
          key: _tabKey(tab),
          onTap: onTap,
          borderRadius: QfliTokens.radiusAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SymbolIcon(_tabIcon(tab), size: 16, color: fg),
                const SizedBox(width: 6),
                Text(
                  _tabLabel(tab),
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The large screen's first row: the project on the left, the current tab's
  /// own buttons at the right end.
  Widget _desktopTopBar(
    BuildContext context,
    QfliTokens tokens,
    List<HarnessSessionInfo> sessions,
    double totalWidth,
  ) {
    return ConstrainedBox(
      // One height for every tab, so the tabs below never move.
      constraints: const BoxConstraints(minHeight: 52),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          2,
          math.max(16, widget.topBarInset),
          2,
        ),
        child: Row(
          children: [
            Expanded(
              child: _projectTitleHeader(
                context,
                tokens,
                branchAfterName: true,
              ),
            ),
            const SizedBox(width: 12),
            if (_tab == ProjectWorkbenchTab.things) ...[
              _sessionControls(
                tokens,
                sessions,
                titleWidth: totalWidth >= 900 ? 240 : 140,
              ),
              const SizedBox(width: 8),
              _splitToggleButton(context, tokens),
            ] else if (_tab == ProjectWorkbenchTab.code && _isDownloaded)
              widget.embeddedEditorHost != null
                  ? _codeSubViewToggle(context, tokens)
                  : _openEditorButton(tokens),
          ],
        ),
      ),
    );
  }

  Widget _codeSubViewToggle(BuildContext context, QfliTokens tokens) {
    Widget segment({
      required Key key,
      required String label,
      required String icon,
      required bool selected,
      required VoidCallback onTap,
    }) {
      final bg = selected ? tokens.tonal : Colors.transparent;
      final fg = selected ? tokens.onTonal : tokens.mute;
      return Material(
        color: bg,
        borderRadius: QfliTokens.radiusAll,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: QfliTokens.radiusAll,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SymbolIcon(icon, size: 15, color: fg),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: tokens.sunk,
        borderRadius: QfliTokens.radiusAll,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment(
            key: ProjectWorkbenchView.codeViewEditorButtonKey,
            label: '编辑器',
            icon: MaterialSymbols.folderOpen,
            selected: !_codeShowingGit,
            onTap: () {
              if (!_codeShowingGit) return;
              setState(() => _codeShowingGit = false);
              widget.onOpenEditor?.call();
            },
          ),
          const SizedBox(width: 2),
          segment(
            key: ProjectWorkbenchView.codeViewGitButtonKey,
            label: 'Git',
            icon: MaterialSymbols.merge,
            selected: _codeShowingGit,
            onTap: () {
              if (_codeShowingGit) return;
              setState(() => _codeShowingGit = true);
            },
          ),
        ],
      ),
    );
  }

  Widget _splitToggleButton(BuildContext context, QfliTokens tokens) {
    return TextButton.icon(
      key: ProjectWorkbenchView.splitToggleKey,
      onPressed: _toggleSplit,
      style: TextButton.styleFrom(
        backgroundColor: _splitEnabled ? tokens.tonal : tokens.sunk,
        foregroundColor: _splitEnabled ? tokens.onTonal : tokens.mute,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: QfliTokens.shape,
      ),
      icon: SymbolIcon(
        MaterialSymbols.viewSidebar,
        size: 16,
        color: _splitEnabled ? tokens.onTonal : tokens.mute,
      ),
      label: Text(_splitEnabled ? '退出分屏' : '分屏'),
    );
  }

  Widget _openEditorButton(QfliTokens tokens) {
    return FilledButton.icon(
      key: ProjectWorkbenchView.openEditorKey,
      onPressed: _openEditor,
      style: FilledButton.styleFrom(
        backgroundColor: tokens.brand,
        foregroundColor: tokens.onBrand,
        shape: QfliTokens.shape,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        minimumSize: const Size(0, 34),
      ),
      icon: SymbolIcon(
        MaterialSymbols.openInNew,
        size: 16,
        color: tokens.onBrand,
      ),
      label: const Text('打开编辑器'),
    );
  }

  Widget _sessionControls(
    QfliTokens tokens,
    List<HarnessSessionInfo> sessions, {
    required double titleWidth,
  }) {
    final selected = _selectedSession(sessions);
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
                  // The project shares this row, so a long title is cut.
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: titleWidth),
                    child: Text(
                      session.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
            ],
            onChanged: (value) => setState(() {
              _selectedSessionId = value;
              _composeNew = false;
            }),
          ),
        IconButton(
          key: ProjectWorkbenchView.newSessionKey,
          tooltip: '说件事',
          onPressed: () {
            setState(() {
              _composeNew = true;
              _mobileShowingConversation = true;
            });
            widget.onStartConversation('');
          },
          icon: const SymbolIcon(MaterialSymbols.addComment, size: 18),
          constraints: const BoxConstraints.tightFor(width: 32, height: 32),
          padding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }

  Widget _tabBody(
    BuildContext context,
    QfliTokens tokens, {
    required ProjectWorkbenchTab tab,
    required List<HarnessSessionInfo> sessions,
    required HarnessSessionInfo? selectedSession,
    required bool isMobile,
    required double availableWidth,
  }) {
    final body = switch (tab) {
      ProjectWorkbenchTab.things => _thingsBody(
        context,
        tokens,
        sessions: sessions,
        selectedSession: selectedSession,
        isMobile: isMobile,
        availableWidth: availableWidth,
      ),
      ProjectWorkbenchTab.code => _codeBody(context, tokens),
      ProjectWorkbenchTab.backup => _backupBody(context, tokens),
      ProjectWorkbenchTab.runtime => _runtimeBody(context, tokens),
    };
    final duration = QfliMotion.duration(context, QfliMotion.swap);
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: duration,
      switchInCurve: QfliMotion.curve(context, QfliMotion.enterCurve),
      switchOutCurve: QfliMotion.curve(context, QfliMotion.exitCurve),
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) =>
          FadeTransition(opacity: animation, child: child),
      child: KeyedSubtree(key: ValueKey<ProjectWorkbenchTab>(tab), child: body),
    );
  }

  // ---------------------------------------------------------------------------
  // 「事情」 tab: grouped task list + .trellis cards + conversation + split
  // ---------------------------------------------------------------------------

  Widget _thingsBody(
    BuildContext context,
    QfliTokens tokens, {
    required List<HarnessSessionInfo> sessions,
    required HarnessSessionInfo? selectedSession,
    required bool isMobile,
    required double availableWidth,
  }) {
    final trellisTasks = _trellisProject?.tasks ?? const <TrellisTask>[];
    final waitingSessions = <HarnessSessionInfo>[];
    final runningSessions = <HarnessSessionInfo>[];
    final completedSessions = <HarnessSessionInfo>[];
    final listed = widget.studioSessions.isEmpty
        ? sessions
        : ([...sessions, ...widget.studioSessions]..sort(_compareSessions));
    for (final s in listed) {
      switch (_sessionBucket(s.status)) {
        case _ThingsBucket.waiting:
          waitingSessions.add(s);
        case _ThingsBucket.running:
          runningSessions.add(s);
        case _ThingsBucket.completed:
          completedSessions.add(s);
      }
    }

    final waitingTasks = <TrellisTask>[];
    final runningTasks = <TrellisTask>[];
    final completedTasks = <TrellisTask>[];
    for (final task in trellisTasks) {
      switch (_trellisBucket(task)) {
        case _ThingsBucket.waiting:
          waitingTasks.add(task);
        case _ThingsBucket.running:
          runningTasks.add(task);
        case _ThingsBucket.completed:
          completedTasks.add(task);
      }
    }

    final taskList = _thingsTaskList(
      context,
      tokens,
      waitingSessions: waitingSessions,
      runningSessions: runningSessions,
      completedSessions: completedSessions,
      waitingTasks: waitingTasks,
      runningTasks: runningTasks,
      completedTasks: completedTasks,
      // The phone shows one thing at a time, so no card is the current one.
      selectedSessionId: widget.phonePage ? null : selectedSession?.id,
      isMobile: isMobile,
    );

    final conversation = selectedSession == null
        ? _sayAndRecent(tokens)
        : HubSessionView(
            key: ValueKey('project-workbench-session-${selectedSession.id}'),
            hub: widget.hub,
            session: selectedSession,
            // The phone's title row already names it and leads back.
            compact: widget.phonePage,
            embedded: widget.phonePage,
          );

    if (isMobile) {
      if (_mobileConversationOpen(selectedSession)) {
        if (widget.phonePage) return conversation;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: tokens.panel,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: () =>
                        setState(() => _mobileShowingConversation = false),
                    icon: const SymbolIcon(MaterialSymbols.arrowBack, size: 16),
                    label: const Text('返回事情列表'),
                    style: TextButton.styleFrom(
                      foregroundColor: tokens.ink,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
            Container(height: 1, color: tokens.line),
            Expanded(child: conversation),
          ],
        );
      }
      return taskList;
    }

    final listWidth = availableWidth >= 900 ? 300.0 : 256.0;
    final filesWidth = availableWidth >= 980
        ? 320.0
        : math.min(260.0, availableWidth * 0.4);
    // Three columns need room for a readable conversation. Without it the
    // split shows the conversation and the files, and leaving the split brings
    // the list back.
    final showList =
        !_splitEnabled || availableWidth - listWidth - filesWidth >= 320;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showList) ...[
          SizedBox(width: listWidth, child: taskList),
          Container(width: 1, color: tokens.line),
        ],
        Expanded(child: conversation),
        if (_splitEnabled) ...[
          Container(width: 1, color: tokens.line),
          SizedBox(width: filesWidth, child: _recentFilesPanel(tokens)),
        ],
      ],
    );
  }

  Widget _thingsTaskList(
    BuildContext context,
    QfliTokens tokens, {
    required List<HarnessSessionInfo> waitingSessions,
    required List<HarnessSessionInfo> runningSessions,
    required List<HarnessSessionInfo> completedSessions,
    required List<TrellisTask> waitingTasks,
    required List<TrellisTask> runningTasks,
    required List<TrellisTask> completedTasks,
    required String? selectedSessionId,
    required bool isMobile,
  }) {
    final waitingCount = waitingSessions.length + waitingTasks.length;
    final runningCount = runningSessions.length + runningTasks.length;
    final completedCount = completedSessions.length + completedTasks.length;

    return Container(
      color: tokens.card,
      child: ListView(
        padding: widget.phonePage
            ? const EdgeInsets.all(16)
            : const EdgeInsets.all(12),
        children: [
          if (isMobile) ...[
            FilledButton.icon(
              onPressed: () => setState(() {
                _composeNew = true;
                _mobileShowingConversation = true;
              }),
              style: FilledButton.styleFrom(
                backgroundColor: tokens.brand,
                foregroundColor: tokens.onBrand,
                shape: QfliTokens.shape,
                minimumSize: Size.fromHeight(widget.phonePage ? 48 : 44),
              ),
              icon: SymbolIcon(
                MaterialSymbols.addComment,
                size: 18,
                color: tokens.onBrand,
              ),
              label: const Text('说件事'),
            ),
            const SizedBox(height: 12),
          ],
          _thingsGroupHeader(
            context,
            tokens,
            key: ProjectWorkbenchView.waitingSectionKey,
            title: '等你的',
            count: waitingCount,
            accent: tokens.waitText,
          ),
          const SizedBox(height: 6),
          if (waitingCount == 0)
            _emptyGroupHint(context, tokens, '当前没有等待处理的事项')
          else ...[
            for (final session in waitingSessions)
              _sessionCard(
                context,
                tokens,
                session: session,
                selected: session.id == selectedSessionId,
                accent: tokens.waitText,
                onTap: () => _openListedSession(session),
              ),
            for (final task in waitingTasks)
              _trellisTaskCard(
                context,
                tokens,
                task: task,
                accent: tokens.waitText,
              ),
          ],
          const SizedBox(height: 14),
          _thingsGroupHeader(
            context,
            tokens,
            key: ProjectWorkbenchView.runningSectionKey,
            title: '在跑的',
            count: runningCount,
            accent: tokens.runningText,
          ),
          const SizedBox(height: 6),
          if (runningCount == 0)
            _emptyGroupHint(context, tokens, '当前没有运行中的事项')
          else ...[
            for (final session in runningSessions)
              _sessionCard(
                context,
                tokens,
                session: session,
                selected: session.id == selectedSessionId,
                accent: tokens.runningText,
                onTap: () => _openListedSession(session),
              ),
            for (final task in runningTasks)
              _trellisTaskCard(
                context,
                tokens,
                task: task,
                accent: tokens.runningText,
              ),
          ],
          const SizedBox(height: 14),
          InkWell(
            key: ProjectWorkbenchView.completedToggleKey,
            borderRadius: QfliTokens.radiusAll,
            onTap: () =>
                setState(() => _completedExpanded = !_completedExpanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                key: ProjectWorkbenchView.completedSectionKey,
                children: [
                  Icon(
                    _completedExpanded
                        ? Icons.keyboard_arrow_down
                        : Icons.keyboard_arrow_right,
                    size: 18,
                    color: tokens.mute,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _completedExpanded ? '做完的' : '做完的（收起）',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: tokens.mute,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '$completedCount',
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: tokens.mute),
                  ),
                ],
              ),
            ),
          ),
          if (_completedExpanded) ...[
            const SizedBox(height: 6),
            if (completedCount == 0)
              _emptyGroupHint(context, tokens, '还没有已完成的事项')
            else ...[
              for (final session in completedSessions)
                _sessionCard(
                  context,
                  tokens,
                  session: session,
                  selected: session.id == selectedSessionId,
                  accent: tokens.mute,
                  onTap: () => _openListedSession(session),
                ),
              for (final task in completedTasks)
                _trellisTaskCard(
                  context,
                  tokens,
                  task: task,
                  accent: tokens.mute,
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _thingsGroupHeader(
    BuildContext context,
    QfliTokens tokens, {
    required Key key,
    required String title,
    required int count,
    required Color accent,
  }) {
    return Row(
      key: key,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          title,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: tokens.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '$count',
          style: Theme.of(
            context,
          ).textTheme.labelSmall?.copyWith(color: tokens.mute),
        ),
      ],
    );
  }

  Widget _emptyGroupHint(
    BuildContext context,
    QfliTokens tokens,
    String message,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      child: Text(
        message,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: tokens.mute),
      ),
    );
  }

  Widget _sessionCard(
    BuildContext context,
    QfliTokens tokens, {
    required HarnessSessionInfo session,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    final bg = selected ? tokens.tonal : tokens.panel;
    final titleColor = selected ? tokens.onTonal : tokens.ink;
    final subColor = selected ? tokens.onTonal : tokens.mute;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: bg,
        borderRadius: QfliTokens.radiusAll,
        child: InkWell(
          key: ProjectWorkbenchView.sessionItemKey(session.id),
          onTap: onTap,
          borderRadius: QfliTokens.radiusAll,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: QfliTokens.radiusAll,
              border: Border.all(
                color: selected ? tokens.brand : tokens.line,
                width: selected ? 1.2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        session.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: titleColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      harnessStatusLabel(session.status),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: selected ? tokens.onTonal : accent,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                if (session.updatedAt != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    harnessRelativeTime(session.updatedAt!),
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: subColor),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _trellisTaskCard(
    BuildContext context,
    QfliTokens tokens, {
    required TrellisTask task,
    required Color accent,
  }) {
    final existingDocs = [
      for (final doc in task.docs)
        if (doc.exists) doc,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        key: ProjectWorkbenchView.trellisTaskCardKey(task.dirName),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: tokens.panel,
          borderRadius: QfliTokens.radiusAll,
          border: Border.all(color: tokens.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: tokens.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  task.phase.label,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            if (task.description.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                task.description,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.mute),
              ),
            ],
            if (existingDocs.isNotEmpty) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final doc in existingDocs)
                    InkWell(
                      borderRadius: QfliTokens.radiusAll,
                      onTap: () => _handleOpenFile(
                        p.join(widget.project.path, doc.relativePath),
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.sunk,
                          borderRadius: QfliTokens.radiusAll,
                          border: Border.all(color: tokens.line),
                        ),
                        child: Text(
                          doc.name,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(color: tokens.runningText),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sayAndRecent(QfliTokens tokens) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: EdgeInsets.all(_pageInset),
          children: [
            if (!widget.phonePage) ...[
              Text(
                '说件事',
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Container(
              decoration: BoxDecoration(
                color: tokens.panel,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: tokens.line),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: ProjectWorkbenchView.sayInputKey,
                      controller: _sayController,
                      autofocus: widget.phonePage,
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
                  FilledButton(
                    onPressed: () => unawaited(_submitSay()),
                    style: FilledButton.styleFrom(
                      backgroundColor: tokens.brand,
                      foregroundColor: tokens.onBrand,
                      shape: QfliTokens.shape,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      minimumSize: const Size(40, 40),
                    ),
                    child: SymbolIcon(
                      MaterialSymbols.openInNew,
                      size: 18,
                      color: tokens.onBrand,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _recentFilesSection(tokens),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 「代码」 tab: not-downloaded prompt OR GitLocalRepositoryView + retained editor
  // ---------------------------------------------------------------------------

  Widget _codeBody(BuildContext context, QfliTokens tokens) {
    if (!_isDownloaded) {
      return _notDownloadedCodeView(context, tokens);
    }
    if (widget.phonePage &&
        widget.embeddedEditorHost == null &&
        widget.editorActive) {
      // Fully covered by the editor: reading the repository can wait.
      return Container(
        key: ProjectWorkbenchView.codePanelKey,
        color: tokens.card,
      );
    }
    final gitBackend = _resolveGitBackend();
    return Container(
      key: ProjectWorkbenchView.codePanelKey,
      color: tokens.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.embeddedEditorHost == null &&
              (widget.phonePage ||
                  MediaQuery.sizeOf(context).width <
                      Breakpoints.sidebarPersistent))
            Padding(
              padding: widget.phonePage
                  ? const EdgeInsets.fromLTRB(16, 12, 16, 8)
                  : const EdgeInsets.fromLTRB(12, 10, 12, 4),
              child: _openEditorButton(tokens),
            ),
          if (gitBackend != null)
            Expanded(
              child: GitLocalRepositoryView(
                key: ValueKey('project-workbench-git-${widget.project.path}'),
                project: widget.project,
                backend: gitBackend,
                onAuthorize: widget.onAuthorize,
              ),
            )
          else
            Expanded(child: _recentFilesPanel(tokens, fullPage: true)),
        ],
      ),
    );
  }

  Widget _notDownloadedCodeView(BuildContext context, QfliTokens tokens) {
    final status = widget.localCopyStatus;
    final downloading = status?.phase == LocalCopyPhase.downloading;
    final progress = status?.progress;
    return Center(
      key: ProjectWorkbenchView.notDownloadedCodeKey,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Container(
          margin: const EdgeInsets.all(20),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: tokens.panel,
            borderRadius: QfliTokens.radiusAll,
            border: Border.all(color: tokens.line),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SymbolIcon(
                MaterialSymbols.cloudDownload,
                size: 36,
                color: tokens.mute,
              ),
              const SizedBox(height: 12),
              Text(
                downloading ? '正在下载项目到这台设备' : '项目还没下载到这台设备',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '下载后可查看文件、分支、暂存和提交；「事情」页签现在照常可看。',
                textAlign: TextAlign.center,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: tokens.mute),
              ),
              const SizedBox(height: 16),
              if (downloading) ...[
                LinearProgressIndicator(
                  value: progress,
                  color: tokens.brand,
                  backgroundColor: tokens.track,
                ),
                if (progress != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    '${(progress * 100).round()}%',
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: tokens.mute),
                  ),
                ],
              ] else
                FilledButton.icon(
                  key: ProjectWorkbenchView.downloadProjectButtonKey,
                  onPressed: widget.onDownloadProject,
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.brand,
                    foregroundColor: tokens.onBrand,
                    shape: QfliTokens.shape,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                  icon: SymbolIcon(
                    MaterialSymbols.download,
                    size: 18,
                    color: tokens.onBrand,
                  ),
                  label: const Text('下载项目'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 「备份」 tab: existing partial data view from AccountProjectContent
  // ---------------------------------------------------------------------------

  Widget _backupBody(BuildContext context, QfliTokens tokens) {
    final account = widget.accountProject;
    final primary = account?.primary;
    final mirrors = account?.mirrors ?? const <AccountRemote>[];
    final forkOf = account?.forkOf;
    final remotes = account == null ? _remotes : null;
    final reading =
        account == null && _remotesInspector != null && _remotes == null;
    final hasAny =
        primary != null ||
        mirrors.isNotEmpty ||
        forkOf != null ||
        (remotes?.isNotEmpty ?? false);

    return Container(
      key: ProjectWorkbenchView.backupPanelKey,
      color: tokens.card,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.all(_pageInset),
            children: [
              Text(
                '备份和托管平台',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              if (!hasAny)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: tokens.panel,
                    borderRadius: QfliTokens.radiusAll,
                    border: Border.all(color: tokens.line),
                  ),
                  child: Text(
                    reading ? '正在读取仓库地址…' : '暂无备份仓库配置。绑定主仓库或添加镜像后，会在这里显示同步状态。',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: tokens.mute),
                  ),
                )
              else ...[
                if (primary != null) ...[
                  _backupRow(
                    context,
                    tokens,
                    role: '主仓库',
                    provider: primary.provider,
                    url: primary.url,
                    extra: account?.defaultBranch,
                  ),
                  const SizedBox(height: 8),
                ],
                for (final mirror in mirrors) ...[
                  _backupRow(
                    context,
                    tokens,
                    role: '备份镜像',
                    provider: mirror.provider,
                    url: mirror.url,
                  ),
                  const SizedBox(height: 8),
                ],
                for (final remote in remotes ?? const <RemoteSyncEntry>[]) ...[
                  _backupRow(
                    context,
                    tokens,
                    role: remote.name == 'origin' ? '主仓库' : '其他远端',
                    provider: remote.name,
                    url: remote.url,
                  ),
                  const SizedBox(height: 8),
                ],
                if (forkOf != null && forkOf.isNotEmpty)
                  _backupRow(
                    context,
                    tokens,
                    role: '复刻来源',
                    provider: 'upstream',
                    url: forkOf,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _backupRow(
    BuildContext context,
    QfliTokens tokens, {
    required String role,
    required String provider,
    required String url,
    String? extra,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.panel,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Row(
        children: [
          SymbolIcon(MaterialSymbols.cloudDone, size: 18, color: tokens.mute),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$role · $provider',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.mute),
                ),
              ],
            ),
          ),
          if (extra != null && extra.isNotEmpty) ...[
            const SizedBox(width: 8),
            _branchBadge(context, tokens, extra),
          ],
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 「在哪跑」 tab: existing partial data view from HarnessHub hosts
  // ---------------------------------------------------------------------------

  Widget _runtimeBody(BuildContext context, QfliTokens tokens) {
    final hosts = widget.hub.hosts;
    final projectSessions = _projectSessions();

    return Container(
      key: ProjectWorkbenchView.runtimePanelKey,
      color: tokens.card,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: EdgeInsets.all(_pageInset),
            children: [
              Text(
                '运行环境',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: tokens.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              if (hosts.isEmpty)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: tokens.panel,
                    borderRadius: QfliTokens.radiusAll,
                    border: Border.all(color: tokens.line),
                  ),
                  child: Text(
                    '当前没有已连接的运行主机。',
                    style: Theme.of(
                      context,
                    ).textTheme.bodyMedium?.copyWith(color: tokens.mute),
                  ),
                )
              else
                for (final host in hosts) ...[
                  _runtimeHostRow(
                    context,
                    tokens,
                    host: host,
                    projectSessionCount: projectSessions
                        .where((s) => s.hostId == host.id)
                        .length,
                  ),
                  const SizedBox(height: 8),
                ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _runtimeHostRow(
    BuildContext context,
    QfliTokens tokens, {
    required HarnessHost host,
    required int projectSessionCount,
  }) {
    final state = widget.hub.stateOf(host.id);
    final statusLabel = switch (state) {
      HarnessHostState.online => '在线',
      HarnessHostState.connecting => '连接中',
      HarnessHostState.offline => '离线',
      HarnessHostState.unsupported => '不可用',
    };
    final statusColor = switch (state) {
      HarnessHostState.online => tokens.runningText,
      HarnessHostState.connecting => tokens.waitText,
      HarnessHostState.offline => tokens.mute,
      HarnessHostState.unsupported => tokens.errorText,
    };
    final icon = switch (host.kind) {
      HarnessHostKind.local => MaterialSymbols.computer,
      HarnessHostKind.remote => MaterialSymbols.dns,
      HarnessHostKind.studio => MaterialSymbols.cloudDone,
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tokens.panel,
        borderRadius: QfliTokens.radiusAll,
        border: Border.all(color: tokens.line),
      ),
      child: Row(
        children: [
          SymbolIcon(icon, size: 18, color: tokens.mute),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  host.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: tokens.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  projectSessionCount > 0
                      ? '当前项目 $projectSessionCount 个会话'
                      : '当前项目暂无会话',
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: tokens.mute),
                ),
              ],
            ),
          ),
          Text(
            statusLabel,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: statusColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Recent files panel
  // ---------------------------------------------------------------------------

  Widget _recentFilesPanel(QfliTokens tokens, {bool fullPage = false}) {
    final inset = fullPage ? _pageInset : 12.0;
    final content = ListView(
      padding: EdgeInsets.all(inset),
      children: [
        Text(
          '代码',
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
            color: tokens.ink,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        _recentFilesSection(tokens),
      ],
    );
    return Container(
      color: tokens.card,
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

  Widget _recentFilesSection(QfliTokens tokens) {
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
              style: Theme.of(
                context,
              ).textTheme.labelLarge?.copyWith(color: tokens.mute),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: tokens.panel,
                borderRadius: QfliTokens.radiusAll,
                border: Border.all(color: tokens.line),
              ),
              child: Column(
                children: [
                  for (var index = 0; index < files.length; index++) ...[
                    if (index > 0)
                      Divider(
                        height: 1,
                        indent: 18,
                        endIndent: 18,
                        color: tokens.line,
                      ),
                    _RecentFileRow(
                      key: ProjectWorkbenchView.recentFileKey(index),
                      label: files[index],
                      onTap: () => _handleOpenFile(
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
    final tokens = qfliTokens(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: AnimatedContainer(
          duration: QfliMotion.duration(context, QfliMotion.tap),
          height: 42,
          decoration: BoxDecoration(
            color: _hover ? tokens.sunk : Colors.transparent,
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
                      color: tokens.mute,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: tokens.ink,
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

/// Cross-fades between the regular tab body and the kept-alive embedded editor
/// slot without cutting off the editor's exit animation via `Offstage`.
class _EmbeddedContentTransition extends StatefulWidget {
  const _EmbeddedContentTransition({
    required this.showEmbeddedEditor,
    required this.tabBody,
    required this.editorHost,
  });

  final bool showEmbeddedEditor;
  final Widget tabBody;
  final Widget? editorHost;

  @override
  State<_EmbeddedContentTransition> createState() =>
      _EmbeddedContentTransitionState();
}

class _EmbeddedContentTransitionState extends State<_EmbeddedContentTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: QfliMotion.swap,
    reverseDuration: QfliMotion.swap,
    value: widget.showEmbeddedEditor ? 1 : 0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final duration = QfliMotion.duration(context, QfliMotion.swap);
    _controller.duration = duration;
    _controller.reverseDuration = duration;
  }

  @override
  void didUpdateWidget(covariant _EmbeddedContentTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showEmbeddedEditor == widget.showEmbeddedEditor) return;
    final duration = QfliMotion.duration(context, QfliMotion.swap);
    _controller.duration = duration;
    _controller.reverseDuration = duration;
    if (widget.showEmbeddedEditor) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showEditor = widget.showEmbeddedEditor;
    final editorHost = widget.editorHost;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final curve = QfliMotion.curve(
          context,
          _controller.status == AnimationStatus.reverse
              ? QfliMotion.exitCurve
              : QfliMotion.enterCurve,
        );
        final editorOpacity = _controller.drive(CurveTween(curve: curve));
        final tabOpacity = ReverseAnimation(editorOpacity);
        final tabVisible = !showEditor || !_controller.isCompleted;
        final editorVisible = showEditor || !_controller.isDismissed;
        return Stack(
          fit: StackFit.expand,
          children: [
            Offstage(
              offstage: !tabVisible,
              child: TickerMode(
                enabled: tabVisible,
                child: ExcludeFocus(
                  excluding: showEditor,
                  child: ExcludeSemantics(
                    excluding: showEditor,
                    child: IgnorePointer(
                      ignoring: showEditor,
                      child: FadeTransition(
                        opacity: tabOpacity,
                        child: widget.tabBody,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (editorHost != null)
              KeyedSubtree(
                key: ProjectWorkbenchView.embeddedEditorSlotKey,
                child: Offstage(
                  offstage: !editorVisible,
                  child: TickerMode(
                    enabled: editorVisible,
                    child: ExcludeFocus(
                      excluding: !showEditor,
                      child: ExcludeSemantics(
                        excluding: !showEditor,
                        child: IgnorePointer(
                          ignoring: !showEditor,
                          child: FadeTransition(
                            opacity: editorOpacity,
                            child: editorHost,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
