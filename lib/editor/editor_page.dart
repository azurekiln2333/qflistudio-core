import 'dart:async';
import 'dart:io';

import 'package:qfli_studio_core/editor/editor_page_diag.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';

import '../config/ohos_platform.dart';
import '../chat/composer_draft.dart';
import '../git/git_backend.dart';
import '../git/git_branch_label.dart';
import '../models/project.dart';
import '../i18n/studio_localizations.dart';
import '../pages/git/git_worktree_guard.dart';
import '../pages/git_page.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../community/community_widgets.dart';
import 'editor_delete_fix.dart';
import 'editor_selection_toolbar.dart';
import '../services/cloud_sync_service.dart';
import '../services/file_encoding.dart';
import '../services/project_file_access.dart';
import '../services/code_formatter.dart';
import '../services/local_web_server.dart';
import '../services/runner_service.dart';
import '../services/online_program.dart';
import '../services/share_service.dart';
import '../services/archive_share_service.dart';
import '../services/cloud_project_actions.dart';
import '../services/studio_profile.dart';
import '../services/web_preview_file.dart';
import '../services/task_activity_service.dart';
import '../widgets/retained_page.dart';
import '../workspace/editor_workspace.dart';
import '../workspace/saved_workspace.dart';
import '../workspace/workspace_store.dart';
import 'editor_fonts.dart';
import 'editor_quick_bar.dart';
import 'code_minimap.dart';
import 'symbols_bar.dart';
import 'editor_controller.dart';
import 'editor_analysis_controller.dart';
import 'editor_bottom_inset.dart';
import 'editor_debug_controller.dart';
import 'editor_debug_widgets.dart';
import 'editor_output_panel.dart';
import 'editor_diagnostics.dart';
import 'editor_find_panel.dart';
import 'editor_header_fold.dart';
import 'file_explorer.dart';
import 'new_file_dialog.dart';
import 'highlight_themes.dart';
import 'open_file.dart';
import 'editor_problems_bar.dart';
import 'project_history.dart';
import 'terminal_pane.dart';
import 'package:flutter/scheduler.dart';

import '../pages/settings_page.dart';
import '../pages/content_tools_pages.dart';
import '../services/local_audit_service.dart';
import '../services/local_stats_service.dart';
import '../services/picker_service.dart';
import 'ai_panel.dart';
import 'open_performance.dart';
import '../interop/interop_run_dialog.dart';
import '../interop/interop_snapshot_capture.dart';
import '../interop/interop_snapshot_handler.dart' show InteropSnapshotHandler;
import '../interop/interop_sibling_memory.dart';
import '../interop/interop_targets.dart';
import '../layout/breakpoints.dart';
import '../shell/login_gate.dart';
import '../shell/workbench_state.dart';
import '../sync/device_sync_launcher.dart';
import '../chat/composer_state.dart';
import '../vibe_coding/agent_file_change.dart';
import '../vibe_coding/vibe_agent_facade.dart';
import 'agent/agent_dock.dart';
import 'agent/agent_pane_switcher.dart';
import 'agent/editor_agent_host.dart';
import 'agent/editor_sidebar_tabs.dart';
import '../shell/large_screen_controller.dart';
import '../shell/shortcut_label.dart';
import 'agent/session_list_view.dart';
import '../harness/harness_host.dart';
import '../harness/harness_session_target.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/hub/harness_hosts.dart';
import '../harness/hub/default_harness_hosts.dart';
import '../harness/studio/studio_agent_host.dart';
import '../harness/ui/hub_agents_surface.dart';
import '../harness/ui/hub_session_list.dart';
import '../harness/ui/task_work_page.dart';
import '../pages/devices_remote_page.dart';
import '../theme/qfli_tokens.dart';

enum _BottomPanel {
  none,
  terminal,
  ai,
  problems,
  output,
  debug,
  debugConsole,
  ports,
}

class SaveIntent extends Intent {
  const SaveIntent();
}

class FindIntent extends Intent {
  const FindIntent();
}

class GotoLineIntent extends Intent {
  const GotoLineIntent();
}

class FormatIntent extends Intent {
  const FormatIntent();
}

enum _EditorCommand {
  terminal,
  bottomPanel,
  agent,
  closeTab,
  nextTab,
  previousTab,
  newFile,
  run,
}

class _EditorCommandIntent extends Intent {
  const _EditorCommandIntent(this.command);

  final _EditorCommand command;
}

/// Delegate page-owned shortcuts without disabling an absent Agent's binding.
class _PageCodeShortcuts extends DefaultCodeShortcutsActivatorsBuilder {
  const _PageCodeShortcuts({required this.hasAgent});

  final bool hasAgent;

  @override
  List<ShortcutActivator>? build(CodeShortcutType type) {
    if (type == CodeShortcutType.save ||
        (hasAgent && type == CodeShortcutType.lineSelect)) {
      return const [];
    }
    return super.build(type);
  }
}

/// Borrows one controller and overrides only its newline entry point.
class _InlineSourceController extends CodeLineEditingControllerDelegate {
  _InlineSourceController({
    required super.delegate,
    required VoidCallback? Function() readOnNewLine,
  }) : _readOnNewLine = readOnNewLine;

  final VoidCallback? Function() _readOnNewLine;
  final List<VoidCallback> _forwardedListeners = [];
  bool _disposed = false;

  @override
  void applyNewLine() {
    if (_disposed) return;
    final onNewLine = _readOnNewLine();
    if (onNewLine != null) {
      onNewLine();
    } else {
      delegate.applyNewLine();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    if (_disposed) return;
    _forwardedListeners.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (_forwardedListeners.remove(listener)) {
      super.removeListener(listener);
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final listener in _forwardedListeners.toList()) {
      super.removeListener(listener);
    }
    _forwardedListeners.clear();
    // The base delegate disposes the borrowed controller. Core owns that object.
  }
}

/// Presentation style when [EditorPage] is embedded inside a workbench slot.
enum EmbeddedEditorPresentation {
  /// Desktop/tablet workbench embedded mode: streamlined chrome, file tabs live
  /// in the workbench header, quick bar and default symbol bar are hidden.
  desktop,

  /// Mobile/compact embedded mode: sits inside [ProjectWorkbenchView]'s Code
  /// slot below the project header and tabs. One row on top holds the file
  /// tree, the file tabs, run, AI and more; the quick bar sits at the bottom
  /// and makes way for the symbols while the keyboard is up.
  mobile,
}

/// 编辑器页：左侧文件树卡片 + 可选文件标签栏 + re_editor 代码编辑区
/// + minimap 鸟瞰 + 本地终端面板 + 运行。
class EditorPage extends StatefulWidget {
  const EditorPage({
    super.key,
    required this.project,
    required this.auth,
    required this.store,
    required this.settings,
    this.initialOpenPath,
    this.openRequest = 0,
    this.agentPaneRequest = 0,
    this.onMinimize,
    this.onClose,
    this.retainedVisibility,
    this.workspace,
    this.workspaceMembers = const [],
    this.workspaceStore,
    this.onWorkspaceSaved,
    this.onProjectSelected,
    this.agentRuntime,
    this.composerDefaults,
    this.agentEnabled = false,
    this.initialHarnessSession,
    this.composerPrefill,
    this.harnessHub,
    this.ownsHarnessHub = true,
    this.gitBackendFactory,
    this.cloudSyncOpener,
    this.androidSnapshotHandler,
    this.embedded = false,
    this.embeddedPresentation = EmbeddedEditorPresentation.desktop,
  });

  final Project project;
  final AuthStore auth;
  final ProjectStore store;
  final SettingsStore settings;

  /// Whether this editor is embedded inside [ProjectWorkbenchView]'s Code tab.
  ///
  /// When [embeddedPresentation] is [EmbeddedEditorPresentation.desktop],
  /// embedded mode removes redundant outer chrome, aligns surface colors with
  /// [QfliTokens.card] / [QfliTokens.panel], and collapses the optional Agent
  /// dock to 0px width by default. When [EmbeddedEditorPresentation.mobile],
  /// embedded mode keeps mobile touch editing chrome (quick bar, file tabs,
  /// symbol bar, file drawer, and keyboard-safe bottom inset).
  final bool embedded;

  /// Presentation style used when [embedded] is true.
  final EmbeddedEditorPresentation embeddedPresentation;

  /// Optional Android host flow over synchronously captured editor buffers.
  ///
  /// Null preserves the legacy disk-based interop route and its dirty-buffer
  /// refusal. Other platforms ignore this callback. The host owns native
  /// lifetime independently of the callback's UI outcome; see
  /// [InteropSnapshotHandler]. The existing entry-to-target map is unchanged.
  final InteropSnapshotHandler? androidSnapshotHandler;

  /// 进入编辑器后自动打开的文件（新建项目模板的主文件）。
  final String? initialOpenPath;

  /// A new request also opens a file when this page is already mounted. Existing
  /// open files are selected through EditorController without replacing text.
  final int openRequest;

  /// 每次递增都把 Agent 面板切到前台。
  ///
  /// 从「工具 → 远程电脑」旧入口跳进来时用它直接落在 Agents 面板上，
  /// 而不是先落在编辑器里让人再找按钮。
  final int agentPaneRequest;
  final VoidCallback? onMinimize;
  final VoidCallback? onClose;
  final ValueListenable<bool>? retainedVisibility;

  /// Explicitly saved workspace this session belongs to, if any.
  ///
  /// A workspace open restores its own ordered tab/cursor session; a standalone
  /// open (null) never restores workspace membership or foreign tabs.
  final SavedWorkspace? workspace;

  /// Resolved surviving member projects for [workspace], primary first.
  final List<Project> workspaceMembers;

  /// Store that receives workspace session snapshots. Defaults to the shared
  /// [WorkspaceStore.instance].
  final WorkspaceStore? workspaceStore;

  /// Reports a newly attached saved workspace so a retained session can update
  /// its identity without rebuilding (and losing) the live editor state.
  final void Function(SavedWorkspace workspace, List<Project> members)?
  onWorkspaceSaved;

  /// Lets the retained owner open external projects as standalone sessions.
  final ValueChanged<Project>? onProjectSelected;

  /// 打开 Agent 面板的运行时。
  ///
  /// 为空时在第一次展开 Agent 面板时解析应用级单例；测试注入用。
  /// agent 嵌在本页内，不另开页面（design.md §11.1）。
  final AgentRuntime? agentRuntime;

  /// 按项目记住的模型 / 推理强度 / 权限模式（design.md §4 第 9 条）。
  ///
  /// 为空时用文件实现；测试注入内存实现，避开目录探测定时器。
  final ComposerDefaultsStore? composerDefaults;

  /// 是否把 agent 嵌入本页。
  ///
  /// 默认关闭：直接构造 `EditorPage` 的地方行为与基线完全一致（菜单「AI 助手」
  /// 打开旧面板，没有 agent 入口、分段和右栏）。宿主 `retained_editor_host`
  /// 负责按产品策略打开，见 design.md §11.2。
  final bool agentEnabled;

  /// 首帧后要选中的会话。
  ///
  /// 目标主机是内置 Agent 时选中 [WorkbenchState.sessionId]；其它主机走 Hub
  /// 的 [HarnessHub.openSession]。见 design.md §2.3。
  final HarnessSessionTarget? initialHarnessSession;

  /// 首帧就要填进 Agent 输入卡片的附件。
  ///
  /// 分享进来的文件用它：只预填，不自动发送。
  final ComposerDraft? composerPrefill;

  /// 调用方已经持有的 hub。
  ///
  /// 首页 Agents 标签跳进来时传这一份，避免同一台电脑开两条连接。
  final HarnessHub? harnessHub;

  /// 是否由本页释放 [harnessHub]（或自建的 hub）。
  final bool ownsHarnessHub;

  /// Test seam for the local Git route.
  ///
  /// Production leaves this null: GitPage asks [GitBackendFactory] for the
  /// platform adapter. Widget tests inject a deterministic backend so the
  /// navigation and dirty-buffer contracts do not run real Git processes.
  final GitBackend Function(Project project)? gitBackendFactory;

  /// Test seam for delayed/failing opens. The page owns every returned service,
  /// including services that finish opening after the page has been disposed.
  final Future<CloudSyncService> Function(Project project)? cloudSyncOpener;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> with TickerProviderStateMixin {
  static const double _sidebarWidth = 300;
  static const double _cardMargin = 12;
  static const double _wideBreakpoint = 720;

  bool get _isDesktopEmbedded =>
      widget.embedded &&
      widget.embeddedPresentation == EmbeddedEditorPresentation.desktop;

  bool get _isMobileEmbedded =>
      widget.embedded &&
      widget.embeddedPresentation == EmbeddedEditorPresentation.mobile;

  bool get _usesDesktopWorkbenchChrome =>
      widget.embedded ? _isDesktopEmbedded : _largeScreen != null;

  Color? _embeddedSurfaceColor(BuildContext context) {
    if (!widget.embedded) return null;
    final tokens = Theme.of(context).extension<QfliTokens>();
    if (_isMobileEmbedded) {
      return tokens?.bg ?? Theme.of(context).scaffoldBackgroundColor;
    }
    return tokens?.card ?? Theme.of(context).scaffoldBackgroundColor;
  }

  late final EditorController _editor;
  late final EditorAnalysisController _analysis;
  late final EditorDebugController _debugger;
  final _output = EditorOutputBuffer();
  final _previewConsole = EditorOutputBuffer();
  DebugPauseToken? _shownPause;
  Object? _loggedAnalysis;
  Future<void>? _stoppingPreview;
  bool _closeTerminalWhenIdle = false;
  final _sessionRestored = Completer<void>();
  Future<void> _pendingOpen = Future<void>.value();
  final _hiddenViews =
      <
        OpenFile,
        ({CodeLineSelection selection, double? vertical, double? horizontal})
      >{};
  int _visibilityGeneration = 0;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final GlobalKey<TerminalPaneState> _terminalKey =
      GlobalKey<TerminalPaneState>();

  TabController? _tabController;

  bool? _explorerVisible;
  bool _terminalCollapsed = false;
  bool _runningFileTool = false;
  bool _terminalCreated = false;
  bool _runningProject = false;
  _FormatTicket? _formatTicket;
  int _formatGeneration = 0;
  bool _formatRebuildQueued = false;

  /// Preferred expanded height, preserved across collapse and viewport clamps.
  double _terminalHeight = TerminalPanelMetrics.defaultExpandedHeight;

  /// Live height while a resize drag is in progress. Null when not dragging; the
  /// displayed height then comes from viewport clamping of [_terminalHeight].
  double? _terminalDragHeight;
  bool _draggingTerminal = false;

  /// Raw accumulated drag displacement from the anchor, kept *unclamped* so
  /// many small steps can cross the collapse threshold. The displayed height is
  /// [_terminalDragHeight] (clamped); the preference commits on drag end.
  double _terminalDragTotal = 0;

  /// Height the panel had when the current drag began. Raw gesture displacement
  /// is added to this anchor, so many small steps accumulate instead of each
  /// being clamped away.
  double _terminalDragAnchor = 0;

  bool _aiCollapsed = false;
  _BottomPanel _selectedBottomPanel = _BottomPanel.none;
  _BottomPanel _lastBottomPanel = _BottomPanel.terminal;

  _BottomPanel get _bottomPanel => _selectedBottomPanel;
  set _bottomPanel(_BottomPanel panel) {
    if (panel != _BottomPanel.none) _lastBottomPanel = panel;
    _selectedBottomPanel = panel;
  }

  bool get _terminalVisible => _bottomPanel == _BottomPanel.terminal;

  /// agent 宿主：持有侧边栏分段、主体分段和对话流收起状态。
  ///
  /// 离线产品为 null，页面上不出现任何 agent 控件。
  EditorAgentHost? _agentHost;

  /// harness hub：本机、Herdr、已绑定电脑和内置 Agent 的主机池。
  ///
  /// 和 agent 宿主同级：主机由 [HarnessHosts] 装配，没有注册时为空，
  /// 面板只显示内置 Agent 的原生会话。
  HarnessHub? _harnessHub;
  bool _ownsHarnessHub = false;

  /// agent 文件变更事件的订阅；换运行时或销毁时摘掉。
  StreamSubscription<AgentFileChange>? _agentFileSub;

  /// 已订阅的运行时。用来避免每帧重建宿主时重复订阅。
  AgentRuntime? _agentFileRuntime;

  /// 磁盘冲突提示的串行化：同时只会有一个对话框。
  bool _diskPromptOpen = false;

  /// 文件树刷新信号。agent 写入、新建或删除后递增。
  final ValueNotifier<int> _treeRefresh = ValueNotifier<int>(0);

  /// 上一次看到的窄屏主体分段，用来发现「回到编辑器」。
  MainPane _lastMainPane = MainPane.editor;

  /// 输入卡片的选择记忆。构造不触 IO，磁盘读写延到首次读取。
  ///
  /// 文件实现按实例缓存整张表，多实例会互相覆盖，故全应用共用一个。
  static final ComposerDefaultsStore _sharedComposerDefaults =
      FileComposerDefaultsStore();

  late final ComposerDefaultsStore _composerDefaults =
      widget.composerDefaults ?? _sharedComposerDefaults;

  /// 编辑器列与 Agent 面板的保活 key。
  ///
  /// 跨断点时两者在两套布局之间移动，[GlobalKey] 让同一份 Element（连同
  /// 终端会话、输入卡片草稿）原地迁移而不重建。
  final GlobalKey _editorColumnKey = GlobalKey(debugLabel: 'editor-column');
  final GlobalKey _agentPaneKey = GlobalKey(debugLabel: 'editor-agent-pane');

  /// Preferred desktop width; its drag handle clamps it to 320–720 dp.
  double _agentPaneWidth = Breakpoints.agentPaneWidth;
  double? _agentDragWidth;
  final Map<String, Future<String?>> _branchLabels = {};
  final Map<OpenFile, _WorkbenchSelectionToolbarController> _selectionMenus =
      {};

  /// Mirror of the terminal prompt's focus state, kept in sync by
  /// [_onTerminalInputFocusChanged].
  ///
  /// `EditorPage` needs it during layout to decide whether the panel may become
  /// header-only (see `build`'s `compactPanel`), and the pane owns the actual
  /// `FocusNode`.
  bool _terminalInputHasFocus = false;
  WebPreviewSession? _previewServer;
  StreamSubscription<String>? _debugSub;
  Timer? _historyTimer;
  final Map<String, Timer> _activityTimers = {};
  final Map<String, int> _manualSaveGeneration = {};
  final Map<String, int> _autoEditGeneration = {};
  bool _leaving = false;

  // Workspace session state is separate from project history. It is written to
  // the saved workspace document, never into another project's history.json.
  SavedWorkspace? _workspace;
  List<Project> _workspaceMembers = const [];
  Map<String, List<String>> _workspaceExpandedDirs = const {};
  Map<String, bool> _workspaceRootExpanded = const {};

  /// Tabs whose owner project disappeared while the session was live. Their
  /// buffers are kept, but saving/running would either fail or recreate a
  /// deleted directory, so both are blocked until the user exports the text.
  final Set<String> _orphanedPaths = {};

  /// Non-blocking cache for `_agentFileExists`.
  ///
  /// A long Agent conversation can link dozens of file paths. Rendering each
  /// card must not run a synchronous `existsSync()` per link (it stalls the UI
  /// isolate on Windows). The synchronous callback reads this cache and kicks
  /// an async probe for unknown paths; the card repaints once the probe lands.
  final Map<String, bool> _agentFileExistsCache = <String, bool>{};
  late bool Function(String) _agentFileExistsCallback = _agentFileExists;

  /// Paths whose existence probe is already in flight.
  final Set<String> _agentFileExistsProbing = <String>{};

  /// Upper bound so a very long conversation cannot grow the cache without
  /// limit. The oldest-inserted entry is dropped first.
  static const int _agentFileExistsCacheLimit = 512;

  WorkspaceStore get _workspaceStore =>
      widget.workspaceStore ?? WorkspaceStore.instance;

  // 双指缩放字号 + 滚动收键盘（raw pointer，不与编辑器手势竞争）。
  late double _fontSize;
  late double _savedFontSize;
  final Map<OpenFile, Widget> _codeViews = {};
  final Map<OpenFile, InlineDocumentEditor> _inlineDocuments = {};
  final Map<OpenFile, _InlineSourceController> _inlineSourceControllers = {};
  final Set<OpenFile> _inlineFocusDocuments = {};
  OpenFile? _inlineActiveDocument;
  bool _inlineRebuildQueued = false;
  final Map<int, Offset> _activePointers = {};
  double? _pinchStartDistance;
  double? _pinchStartFontSize;
  ValueChanged<double>? _pinchSourceFontSizeChanged;

  /// 长按空行时强制显示选择工具栏（仅粘贴），点击关闭后复位。
  bool _pasteToolbarVisible = false;
  Timer? _longPressTimer;

  /// 首帧选会话时正在等 hub 的那几处等待。
  ///
  /// 等待里有 15 秒定时器与 hub 监听，页面先关掉时必须就地收尾：
  /// 定时器留着越过 `dispose`，在测试里会变成「定时器仍未结束」。
  final Set<VoidCallback> _sessionWaits = {};

  // 云端同步（仅云端项目）。
  CloudSyncService? _cloud;
  StreamSubscription<SyncState>? _cloudSub;
  SyncState _syncState = SyncState.idle;
  String? _syncError;

  LargeScreenController? _largeScreen;
  Widget _workbenchFiles(BuildContext _) =>
      _buildExplorerCard(context, onFileOpened: _onTreeFileOpened);

  @override
  void initState() {
    super.initState();
    // TEMP-DIAG (remove after device verification): trace every focus change so
    // a device reproduction shows exactly what receives focus after a tab-bar
    // touch, and in what order.
    FocusManager.instance.addListener(_diagFocus);
    EditorPageDiag.probeAlive('EditorPage.initState');
    _fontSize = _savedFontSize = widget.settings.editorFontSize;
    _applyWorkspace(widget.workspace, widget.workspaceMembers);
    _editor = EditorController(
      project: widget.project,
      onContentChanged: _onFileContentChanged,
    );
    _analysis = EditorAnalysisController(
      editor: _editor,
      analyzer: StudioProfile.current?.codeAnalyzer,
      formatFailure: (error) =>
          StudioLocalizations.of(context).localAnalysisFailed(error.toString()),
    );
    _debugger = EditorDebugController(
      editor: _editor,
      isFileAvailable: (file) => !_isOrphaned(file),
      isProjectAvailable: _isProjectAvailable,
    );
    _debugger.addListener(_onDebuggerChanged);
    _analysis.addListener(_onAnalysisChanged);
    widget.retainedVisibility?.addListener(_onRetainedVisibilityChanged);
    if (widget.agentEnabled && EditorAgentHost.supported) {
      final host = EditorAgentHost(
        project: widget.project,
        auth: widget.auth,
        store: widget.store,
        settings: widget.settings,
        runtime: widget.agentRuntime,
      );
      host.addListener(_onAgentHostChanged);
      _agentHost = host;
      _lastMainPane = host.state.mainPane;
      _harnessHub =
          widget.harnessHub ??
          harnessHubFor(
            auth: widget.auth,
            store: widget.store,
            settings: widget.settings,
            projectRoot: widget.project.path,
            runtime: widget.agentRuntime,
            projectId: widget.project.id,
            signedIn: () => widget.auth.isLoggedIn,
          );
      _ownsHarnessHub = widget.ownsHarnessHub;
      // 注入的运行时已就绪：现在就订阅它的文件变更事件。
      _syncAgentFileEvents();
      if (widget.agentPaneRequest > 0) {
        // 旧「远程电脑」入口跳进来：首帧之后直接落在 Agents 面板上。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _revealAgentPane();
        });
      }
      final initialTarget = widget.initialHarnessSession;
      if (initialTarget != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_openInitialHarnessSession(initialTarget));
        });
      }
    }
    OpenPerformance.mark('EditorPage initState');
    _editor.addListener(_syncTabController);
    _editor.addListener(_onEditorChanged);
    widget.settings.addListener(_onSettingsChanged);
    if (widget.project.isCloud && StudioProfile.current?.offlineOnly != true) {
      unawaited(_openCloudSync());
    }
    // Restore existing tabs, then select an explicitly requested file.
    //
    // Deferred past the first frame so the route transition is not competing
    // with file reads for the UI isolate: `_restoreSession` does stat/list IO
    // per open file, and on a phone that is enough to drop the first frames of
    // the push animation. The editor shows its empty state until this runs.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      OpenPerformance.mark('EditorPage first frame');
      SchedulerBinding.instance.scheduleTask(
        () => _restoreSession().whenComplete(() {
          if (!_sessionRestored.isCompleted) _sessionRestored.complete();
          if (mounted) _scheduleHistorySave();
        }),
        Priority.animation,
        debugLabel: 'restoreSession',
      );
    });
  }

  @override
  void didUpdateWidget(covariant EditorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _largeScreen?.refreshFiles();
    if (oldWidget.embedded != widget.embedded ||
        oldWidget.embeddedPresentation != widget.embeddedPresentation) {
      _codeViews.clear();
    }
    if (!p.equals(oldWidget.project.path, widget.project.path)) {
      // A different project means different files on disk: cached existence
      // answers for the old root no longer apply.
      _invalidateAgentFileExistsCache();
    }
    if (oldWidget.retainedVisibility != widget.retainedVisibility) {
      oldWidget.retainedVisibility?.removeListener(
        _onRetainedVisibilityChanged,
      );
      widget.retainedVisibility?.addListener(_onRetainedVisibilityChanged);
    }
    final path = widget.initialOpenPath;
    if (path != null &&
        (oldWidget.openRequest != widget.openRequest ||
            oldWidget.initialOpenPath != path)) {
      _pendingOpen = _pendingOpen.then((_) async {
        await _sessionRestored.future;
        if (mounted) await _openInitialFile(path);
      });
    }
    if (oldWidget.workspace?.id != widget.workspace?.id) {
      if (_workspace?.id == widget.workspace?.id) {
        // The same saved workspace was promoted into this live session; keep
        // the live expansion/tab state instead of reloading an older snapshot.
        _workspace = widget.workspace;
        _workspaceMembers = widget.workspaceMembers;
      } else {
        _applyWorkspace(widget.workspace, widget.workspaceMembers);
      }
    } else {
      if (!identical(oldWidget.workspace, widget.workspace)) {
        // Metadata can change while the retained identity stays the same.
        // Keep live expansion and dirty buffers instead of reloading a session.
        _workspace = widget.workspace;
      }
      if (!_sameWorkspaceMembers(
        oldWidget.workspaceMembers,
        widget.workspaceMembers,
      )) {
        _workspaceMembers = widget.workspaceMembers;
      }
    }
    if (oldWidget.workspace?.id != widget.workspace?.id ||
        !_sameWorkspaceMembers(
          oldWidget.workspaceMembers,
          widget.workspaceMembers,
        )) {
      _reconcileWorkspaceMembers();
    }
    // Workbench session entry can reuse this editor with a different shared hub.
    // Switch before handling its reveal/target requests; never dispose a caller's hub.
    if (_largeScreen != null &&
        _agentHost != null &&
        !identical(oldWidget.harnessHub, widget.harnessHub)) {
      for (final cancel in _sessionWaits.toList()) {
        cancel();
      }
      _sessionWaits.clear();
      final previousHub = _harnessHub;
      final previousOwned = _ownsHarnessHub;
      _harnessHub =
          widget.harnessHub ??
          harnessHubFor(
            auth: widget.auth,
            store: widget.store,
            settings: widget.settings,
            projectRoot: widget.project.path,
            runtime: _agentHost?.runtime,
            projectId: widget.project.id,
            signedIn: () => widget.auth.isLoggedIn,
          );
      _ownsHarnessHub = widget.harnessHub == null || widget.ownsHarnessHub;
      if (previousOwned) previousHub?.dispose();
    }
    if (oldWidget.agentPaneRequest != widget.agentPaneRequest) {
      _revealAgentPane();
    }
    final target = widget.initialHarnessSession;
    if (target != null &&
        (target != oldWidget.initialHarnessSession ||
            (_largeScreen != null &&
                !identical(oldWidget.harnessHub, widget.harnessHub)))) {
      unawaited(_openInitialHarnessSession(target));
    }
  }

  /// 把 Agent 面板切到前台，并把右栏展开。
  ///
  /// 宽屏展开对话流；中窄屏切到 Agent 分段。没有 agent 的离线产品直接忽略。
  void _revealAgentPane() {
    final host = _agentHost;
    if (host == null) return;
    host.activate();
    host.state.setAgentPaneCollapsed(false);
    host.state.showMainPane(MainPane.agent);
  }

  /// 「从电脑同步」按钮的动作。
  ///
  /// 只在项目来自配对电脑时被挂上（见 `AiPanel.onDeviceSync` 的调用点），
  /// 因此这里不必再判断一次；真正的连接与失败说明都在 [DeviceSyncLauncher]。
  void _syncFromComputer() {
    unawaited(
      const DeviceSyncLauncher().run(
        context,
        project: widget.project,
        store: widget.store,
        settings: widget.settings,
        auth: widget.auth,
      ),
    );
  }

  /// 首帧选中会话。  ///
  /// 内置 Agent 的会话由本页自己画，因此不走 Hub：直接选中会话 id 就落在
  /// 内置面板里（裁定 R1）。其它主机要先等会话出现在列表里，再交给 Hub 打开。
  ///
  /// 内置会话不看 hub 里有没有内置主机：首页那份 hub 不绑项目，本来就不装
  /// 内置主机，靠 hub 判定会让首页点内置会话只弹一句错误。
  Future<void> _openInitialHarnessSession(HarnessSessionTarget target) async {
    final hub = _harnessHub;
    if (hub == null) return;
    if (target.hostId == kStudioHostId) {
      _revealAgentPane();
      _agentHost?.selectSession(target.sessionId);
      return;
    }
    final host = hub.hostById(target.hostId);
    if (host == null) {
      _showSnack('打不开这个会话：主机不在线');
      return;
    }
    _revealAgentPane();
    final session = await _awaitHubSession(
      hub,
      target,
      bind: _sessionWaits.add,
    );
    if (!mounted || !identical(_harnessHub, hub)) return;
    if (session == null) {
      _showSnack('打不开这个会话：等待超时');
      return;
    }
    try {
      await hub.openSession(session, hostId: target.hostId);
    } on Object catch (error) {
      if (mounted) _showSnack('打不开这个会话：$error');
    }
  }

  /// 等目标会话出现在 hub 的列表里。超时返回 null。
  ///
  /// 只监听通知，不依赖 hub 的新方法，接口提交因此不扩大 hub 的接口面。
  ///
  /// 监听与定时器都通过 [bind] 绑到页面生命周期：页面先被销毁时立刻收尾，
  /// 否则那个 15 秒定时器会越过 `dispose` 留在测试的假时钟里
  /// （「A Timer is still pending even after the widget tree was disposed」）。
  Future<HarnessSessionInfo?> _awaitHubSession(
    HarnessHub hub,
    HarnessSessionTarget target, {
    void Function(VoidCallback cancel)? bind,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    HarnessSessionInfo? find() {
      for (final session in hub.sessionsOf(target.hostId)) {
        if (session.id == target.sessionId) return session;
      }
      return null;
    }

    final cached = find();
    if (cached != null) return cached;
    hub.ensureListening(target.hostId);
    final completer = Completer<HarnessSessionInfo?>();
    void settle(HarnessSessionInfo? info) {
      if (!completer.isCompleted) completer.complete(info);
    }

    void onHubChanged() {
      final found = find();
      if (found != null) settle(found);
    }

    hub.addListener(onHubChanged);
    final timer = Timer(timeout, () => settle(null));
    void cancel() {
      timer.cancel();
      settle(null);
      hub.removeListener(onHubChanged);
    }

    bind?.call(cancel);
    try {
      onHubChanged();
      return await completer.future;
    } finally {
      timer.cancel();
      hub.removeListener(onHubChanged);
    }
  }

  static bool _sameWorkspaceMembers(List<Project> a, List<Project> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!p.equals(a[i].path, b[i].path)) return false;
    }
    return true;
  }

  void _applyWorkspace(SavedWorkspace? workspace, List<Project> members) {
    _workspace = workspace;
    _workspaceMembers = members.isEmpty ? [widget.project] : members;
    final session = workspace?.session;
    final expanded = session?.expandedDirs ?? const <String, List<String>>{};
    _workspaceExpandedDirs = {
      for (final entry in expanded.entries)
        entry.key: List<String>.of(entry.value),
    };
    _workspaceRootExpanded = {...?session?.rootExpanded};
  }

  Future<void> _closeEditor() async {
    if (!await _confirmDiscardDirty() || !mounted) return;
    try {
      await _stopPreview();
      await _debugger.close();
    } catch (error) {
      _showSnack('关闭前清理失败，请重试：$error');
      return;
    }
    if (mounted) widget.onClose?.call();
  }

  void _onRetainedVisibilityChanged() {
    if (widget.retainedVisibility?.value == true) {
      _largeScreen?.activateFiles(this);
    }
    final generation = ++_visibilityGeneration;
    if (widget.retainedVisibility?.value != true) {
      for (final menu in _selectionMenus.values) {
        menu.hide(context);
      }
      if (_hiddenViews.isNotEmpty) return;
      for (final file in _editor.files) {
        final scroll = file.scrollController;
        _hiddenViews[file] = (
          selection: file.controller.selection,
          vertical: scroll.verticalScroller.hasClients
              ? scroll.verticalScroller.offset
              : null,
          horizontal: scroll.horizontalScroller.hasClients
              ? scroll.horizontalScroller.offset
              : null,
        );
      }
      return;
    }
    // Focus notifications run asynchronously, and mobile re_editor cancels
    // non-collapsed selections when losing focus. Restore only after the live
    // view has laid out again, without requesting editor or terminal focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _visibilityGeneration ||
          widget.retainedVisibility?.value != true) {
        return;
      }
      for (final entry in _hiddenViews.entries) {
        final file = entry.key;
        if (!_editor.files.contains(file)) continue;
        file.controller.selection = entry.value.selection;
        final scroll = file.scrollController;
        void restoreScroll(ScrollController controller, double? offset) {
          if (offset == null || !controller.hasClients) return;
          controller.jumpTo(
            offset
                .clamp(
                  controller.position.minScrollExtent,
                  controller.position.maxScrollExtent,
                )
                .toDouble(),
          );
        }

        restoreScroll(scroll.verticalScroller, entry.value.vertical);
        restoreScroll(scroll.horizontalScroller, entry.value.horizontal);
      }
      _hiddenViews.clear();
    });
  }

  Future<void> _restoreSession() async {
    if (!mounted) return;
    OpenPerformance.mark('restoreSession start');
    final workspaceSession = _workspace;
    final ProjectSession? history;
    final List<ProjectDocumentSession> documents;
    if (workspaceSession != null) {
      // A workspace restores only its own session document. Project history is
      // deliberately not consulted, so opening the same project standalone
      // cannot resurrect workspace tabs.
      history = null;
      documents = workspaceSession.session.documents;
      final expanded = workspaceSession.session.expandedDirs;
      _workspaceExpandedDirs = {
        for (final entry in expanded.entries)
          entry.key: List<String>.of(entry.value),
      };
      _workspaceRootExpanded = {...workspaceSession.session.rootExpanded};
    } else {
      final loaded = await ProjectHistory.load(widget.project.path);
      history = loaded;
      // The main release keeps standalone opens single-project: legacy
      // cross-root rows written by older builds are ignored rather than
      // restored as a workspace. Language products keep their history contract.
      documents = isMainStudioRelease
          ? [
              for (final document in loaded.documents)
                if (p.equals(document.projectPath, widget.project.path))
                  document,
            ]
          : loaded.documents;
    }
    if (!mounted) return;
    final restoredDocuments = documents.isNotEmpty
        ? documents
        : [
            for (final rel in history?.openFiles ?? const <String>[])
              ProjectDocumentSession(
                projectPath: widget.project.path,
                relativePath: rel,
                cursor:
                    history!.cursors[rel] ??
                    const FileCursor(
                      baseIndex: 0,
                      baseOffset: 0,
                      extentIndex: 0,
                      extentOffset: 0,
                    ),
                isActive: rel == history.activeFile,
              ),
          ];
    final opened = <String>[];
    String? activePath;
    final seen = <String>{};
    for (final document in restoredDocuments) {
      final Project owner;
      if (workspaceSession != null) {
        Project? match;
        for (final member in _workspaceMembers) {
          if (!member.isCloud && p.equals(member.path, document.projectPath)) {
            match = member;
            break;
          }
        }
        if (match == null) continue;
        owner = match;
      } else if (isMainStudioRelease) {
        if (!p.equals(document.projectPath, widget.project.path)) continue;
        owner = widget.project;
      } else {
        if (p.equals(document.projectPath, widget.project.path)) {
          owner = widget.project;
        } else {
          final matches = widget.store.projects.where(
            (project) =>
                !project.isCloud &&
                p.equals(project.path, document.projectPath),
          );
          if (matches.isEmpty) continue;
          owner = matches.first;
        }
      }
      if (p.isAbsolute(document.relativePath)) continue;
      final abs = p.normalize(p.join(owner.path, document.relativePath));
      if (!p.isWithin(owner.path, abs) || !seen.add(p.canonicalize(abs))) {
        continue;
      }
      // Async existence check: the sync form blocks the isolate once per
      // remembered tab, and a project can remember several.
      if (!await File(abs).exists()) continue;
      try {
        if (!p.isWithin(
          await Directory(owner.path).resolveSymbolicLinks(),
          await File(abs).resolveSymbolicLinks(),
        )) {
          continue;
        }
      } on FileSystemException {
        continue;
      }
      if (!mounted) return;
      final error = await _editor.openPath(
        abs,
        ownerProjectName: owner.name,
        ownerProjectPath: owner.path,
        ownerProjectType: owner.type,
        cursor: document.cursor,
      );
      if (!mounted) return;
      if (error == null) {
        opened.add(abs);
        if (document.isActive) activePath = abs;
      }
    }
    OpenPerformance.mark('restoreSession done (${opened.length} tabs)');
    final initialPath = widget.initialOpenPath;
    if (initialPath != null) {
      await _openInitialFile(initialPath);
      return;
    }
    if (opened.isNotEmpty) {
      if (activePath != null) {
        final idx = _editor.files.indexWhere(
          (f) => p.equals(f.path, activePath!),
        );
        if (idx >= 0) {
          _editor.select(idx);
          return;
        }
      }
      return;
    }
  }

  /// 保存会话（光标 + 打开列表）到项目内 history.json。
  Future<void> _saveHistory() async {
    if (!_sessionRestored.isCompleted) return;
    final cursors = <String, FileCursor>{};
    final openFiles = <String>[];
    final documents = <ProjectDocumentSession>[];
    String? activeRel;
    for (final f in _editor.files) {
      if (f.readOnly) continue;
      if (!p.isWithin(f.projectRootPath, f.path)) continue;
      // Orphaned buffers (owner left the workspace) never write their path back
      // into the saved session; recovery is explicit via "另存为…".
      if (_isOrphaned(f)) continue;
      final ownedByPrimary = p.equals(f.projectRootPath, widget.project.path);
      // The main release standalone history owns only this project's own tabs.
      if (_workspace == null && isMainStudioRelease && !ownedByPrimary) {
        continue;
      }
      final rel = p
          .relative(f.path, from: f.projectRootPath)
          .replaceAll('\\', '/');
      final sel = f.controller.selection;
      final cursor = FileCursor(
        // Folding changes visible indices; a restored document is unfolded.
        baseIndex: f.controller.codeLines.index2lineIndex(sel.baseIndex),
        baseOffset: sel.baseOffset,
        extentIndex: f.controller.codeLines.index2lineIndex(sel.extentIndex),
        extentOffset: sel.extentOffset,
      );
      documents.add(
        ProjectDocumentSession(
          projectPath: f.projectRootPath,
          relativePath: rel,
          cursor: cursor,
          isActive: identical(f, _editor.current),
        ),
      );
      if (ownedByPrimary) {
        openFiles.add(rel);
        cursors[rel] = cursor;
        if (identical(f, _editor.current)) activeRel = rel;
      }
    }
    final workspace = _workspace;
    if (workspace != null) {
      await _workspaceStore.saveSession(
        workspace,
        WorkspaceSessionSnapshot(
          primaryPath: widget.project.path,
          documents: documents,
          expandedDirs: _workspaceExpandedDirs,
          rootExpanded: _workspaceRootExpanded,
        ),
      );
      return;
    }
    await ProjectHistory.save(
      widget.project.path,
      cursors: cursors,
      openFiles: openFiles,
      activeFile: activeRel,
      documents: documents,
    );
  }

  /// Keeps the editor session in sync with the explorer's explicit workspace
  /// save/update/delete action. Workspace metadata and tabs are persisted into
  /// the workspace document; the project's own history is untouched.
  void _onWorkspaceChanged(EditorWorkspaceState state) {
    final attached = state.saved;
    setState(() {
      _workspace = state.saved;
      _workspaceMembers = state.members;
      _workspaceExpandedDirs = state.expandedDirs;
      _workspaceRootExpanded = state.rootExpanded;
    });
    if (attached != null) {
      widget.onWorkspaceSaved?.call(attached, state.members);
    }
    _reconcileWorkspaceMembers();
    _largeScreen?.refreshFiles();
    unawaited(_saveHistory());
  }

  bool _isProjectAvailable(String projectPath) =>
      _workspace == null ||
      _workspaceMembers.any(
        (member) =>
            workspacePathKey(member.path) == workspacePathKey(projectPath),
      );

  bool _isOrphaned(OpenFile open) =>
      !_isProjectAvailable(open.projectRootPath) ||
      _orphanedPaths.contains(workspacePathKey(open.path));

  /// Drops clean tabs whose owner left the workspace and keeps dirty buffers
  /// as explicit recovery items. No source file is modified or recreated.
  void _reconcileWorkspaceMembers() {
    if (_workspace == null) {
      _orphanedPaths.clear();
      return;
    }
    final allowed = <String>{
      for (final member in _workspaceMembers) workspacePathKey(member.path),
    };
    for (var i = _editor.files.length - 1; i >= 0; i--) {
      final file = _editor.files[i];
      if (allowed.contains(workspacePathKey(file.projectRootPath))) {
        _orphanedPaths.remove(workspacePathKey(file.path));
        continue;
      }
      final ticket = _formatTicket;
      if (ticket != null && identical(ticket.file, file)) {
        _cancelFormatTicket(ticket);
      }
      if (file.dirty) {
        _orphanedPaths.add(workspacePathKey(file.path));
      } else {
        _editor.closeAt(i);
      }
    }
    if (_orphanedPaths.isNotEmpty && mounted) {
      // Called from didUpdateWidget (build phase): defer to the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _orphanedPaths.isEmpty) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('部分项目已不可用；未保存的改动仍保留在编辑器中，可通过「另存为…」导出')),
        );
      });
    }
  }

  /// Explicit recovery for a buffer whose project root disappeared.
  Future<void> _recoverOrphanedFile() async {
    final open = _editor.current;
    if (open == null) return;
    final location = await PickerService.saveDocument(suggestedName: open.name);
    final path = location?.path;
    if (path == null || path.isEmpty) return;
    try {
      await File(path).writeAsBytes(
        TextCodec.byName(open.encoding).encode(open.controller.text),
        flush: true,
      );
      if (!mounted) return;
      _showSnack('已另存为 $path');
    } on FileSystemException catch (error) {
      if (mounted) _showSnack('另存失败：${error.message}');
    }
  }

  @override
  void dispose() {
    _largeScreen?.unregisterFiles(this);
    // 首帧选会话的等待先收尾：它们握着 15 秒定时器与 hub 监听，
    // 放在这里最靠前，保证后面的拆除不会再把它们拉到。
    for (final cancel in _sessionWaits.toList()) {
      cancel();
    }
    _sessionWaits.clear();
    widget.retainedVisibility?.removeListener(_onRetainedVisibilityChanged);
    _agentFileSub?.cancel();
    _agentFileSub = null;
    _invalidateAgentFileExistsCache();
    _treeRefresh.dispose();
    _agentHost?.removeListener(_onAgentHostChanged);
    _agentHost?.dispose();
    _agentHost = null;
    if (_ownsHarnessHub) _harnessHub?.dispose();
    _harnessHub = null;
    _hiddenViews.clear();
    // TEMP-DIAG (remove after device verification).
    FocusManager.instance.removeListener(_diagFocus);
    _leaving = true;
    _cancelFormatTicket(_formatTicket, notify: false);
    for (final timer in _activityTimers.values) {
      timer.cancel();
      TaskActivityService.report(widget.auth, 'save_file');
    }
    _activityTimers.clear();
    _saveHistory(); // 离开编辑器时保存现场（异步落盘）
    widget.settings.removeListener(_onSettingsChanged);
    _editor.removeListener(_syncTabController);
    _editor.removeListener(_onEditorChanged);
    _longPressTimer?.cancel();
    _historyTimer?.cancel();
    _cloudSub?.cancel();
    _debugSub?.cancel();
    _cloud?.dispose();
    _tabController?.dispose();
    for (final menu in _selectionMenus.values) {
      menu.hide(context);
    }
    _selectionMenus.clear();
    _analysis.removeListener(_onAnalysisChanged);
    _debugger.removeListener(_onDebuggerChanged);
    _debugger.dispose();
    _analysis.dispose();
    _output.dispose();
    _previewConsole.dispose();
    for (final controller in _inlineSourceControllers.values) {
      controller.dispose();
    }
    _inlineSourceControllers.clear();
    for (final contribution in _inlineDocuments.values) {
      contribution.removeListener(_onInlineDocumentChanged);
      contribution.dispose();
    }
    _inlineDocuments.clear();
    _inlineFocusDocuments.clear();
    _editor.dispose();
    // 收尾回调可能在早先的取消动作之后又挂上定时器：这里再扫一遍再交给框架。
    _historyTimer?.cancel();
    _historyTimer = null;
    for (final timer in _activityTimers.values) {
      timer.cancel();
    }
    _activityTimers.clear();
    unawaited(
      _stopPreview().catchError((Object error) {
        debugPrint('Editor preview cleanup failed: $error');
      }),
    );
    super.dispose();
  }

  Future<void> _openCloudSync() async {
    CloudSyncService? opened;
    try {
      final project = widget.project;
      opened =
          await (widget.cloudSyncOpener?.call(project) ??
              CloudSyncService.open(
                cloudId: project.cloudId!,
                cachePath: project.path,
                name: project.name,
              ));
      if (!mounted) {
        // Construction acquires CloudWorkspaceActivity. No page dispose can
        // release this late service, because it was never assigned to _cloud.
        opened.dispose();
        return;
      }
      setState(() => _cloud = opened);
      _cloudSub = opened.stateStream.listen((state) {
        if (mounted) setState(() => _syncState = state);
      });
      await _pullInitial();
    } catch (_) {
      // Catch both failed opens and unexpected initial-pull failures. Never
      // leave an owned service/activity lease behind, or leak a Future error.
      final subscription = identical(_cloud, opened) ? _cloudSub : null;
      if (identical(_cloud, opened)) {
        _cloudSub = null;
        _cloud = null;
      }
      opened?.dispose();
      try {
        await subscription?.cancel();
      } catch (_) {
        // Cleanup failure must not escape the detached initialization Future.
      }
      if (mounted) {
        setState(() {
          _syncState = SyncState.offline;
          _syncError = '云端同步初始化失败，请重新打开项目';
        });
      }
    }
  }

  Future<void> _pullInitial() async {
    final token = widget.auth.token;
    if (token == null) {
      setState(() => _syncError = '云端项目需要登录（我的页）');
      return;
    }
    final cacheEmpty = !_cloud!.existsAnyFile();
    final result = await _cloud!.pullAll(
      token: token,
      onlyIfMissing: !cacheEmpty,
    );
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _syncError = result.error);
    } else if (result.pulled > 0) {
      setState(() => _syncError = null);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已从云端拉取 ${result.pulled} 个文件')));
    }
  }

  void _onSettingsChanged() {
    if (!mounted) return;
    setState(() {
      if (_savedFontSize != widget.settings.editorFontSize) {
        _fontSize = _savedFontSize = widget.settings.editorFontSize;
      }
      _codeViews.clear();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final largeScreen = LargeScreenScope.maybeOf(context);
    // The shell can hide its retained center without changing editor identity.
    if (largeScreen != null && !TickerMode.valuesOf(context).enabled) {
      for (final menu in _selectionMenus.values) {
        menu.hide(context);
      }
    }
    if (!identical(largeScreen, _largeScreen)) {
      _largeScreen?.unregisterFiles(this);
      _largeScreen = largeScreen;
      largeScreen?.registerFiles(this, _workbenchFiles);
      if (widget.retainedVisibility?.value ?? true) {
        largeScreen?.activateFiles(this);
      }
    }
    _codeViews.clear();
  }

  void _onEditorChanged() {
    _synchronizeFormatTicket();
    final current = _editor.current;
    if (!identical(_inlineActiveDocument, current)) {
      for (final entry in _selectionMenus.entries) {
        if (!identical(entry.key, current)) entry.value.hide(context);
      }
      final previous = _inlineActiveDocument;
      _inlineActiveDocument = current;
      _unfoldPageHeader();
      if (_inlineFocusDocuments.contains(previous) ||
          _inlineFocusDocuments.contains(current)) {
        _onInlineDocumentChanged();
      }
    }
    if (!_sessionRestored.isCompleted) return;
    if (_editor.current?.readOnly == true) return; // 历史快照只读
    _scheduleHistorySave();
  }

  /// Another file or the Agent pane starts with the project page's header in
  /// place: the scroll that folded it belongs to the file that was left.
  void _unfoldPageHeader() {
    if (!mounted || !_isMobileEmbedded) return;
    const EditorHeaderFoldNotification(folded: false).dispatch(context);
  }

  void _openProblemsPanel() => setState(() {
    _terminalKey.currentState?.unfocusInput();
    _bottomPanel = _BottomPanel.problems;
  });

  void _scheduleHistorySave() {
    // `mounted` 在整个 dispose 体内都是 true，用它挡不住销毁窗口：
    // `_editor.dispose()`、晚到的 openPath 回调与自动保存收尾都在那之后才走到这里。
    // 销毁开始后再挂 1.5 秒定时器就是泄漏，改用 `_leaving`。
    if (_leaving) return;
    _historyTimer?.cancel();
    _historyTimer = Timer(const Duration(milliseconds: 1500), () {
      unawaited(_saveHistory());
    });
  }

  void _onFileContentChanged(OpenFile open) {
    if (_leaving) return;
    _scheduleHistorySave();
    // A buffer whose project was removed must not be written back and recreate
    // the deleted directory; the user exports it explicitly instead.
    if (_isOrphaned(open)) return;
    if (!widget.settings.autoSave && !widget.project.isCloud) return;
    _activityTimers.remove(open.path)?.cancel();
    final editGeneration = (_autoEditGeneration[open.path] ?? 0) + 1;
    _autoEditGeneration[open.path] = editGeneration;
    final bytes = TextCodec.byName(open.encoding).encode(open.controller.text);
    final save = _editor.saveFile(
      open,
      backup: widget.settings.backupEnabled,
      bytes: bytes,
      shouldSave: () =>
          mounted && _editor.files.contains(open) && !_isOrphaned(open),
    );
    unawaited(
      _finishAutoSave(
        open.path,
        bytes,
        save,
        widget.auth.token,
        _manualSaveGeneration[open.path] ?? 0,
        editGeneration,
      ),
    );
  }

  /// Previous line count per path, so a save can report a line delta.
  /// Updated on every recorded save.
  final Map<String, int> _localLineCounts = {};

  /// Records a save into the local stats and audit stores.
  ///
  /// The line delta comes from the difference against the last recorded count
  /// for this path, which is the cheapest honest source: the editor does not
  /// hand out its previous buffer here, and keeping one integer per open file
  /// is far less work than the estimate is worth. The UI labels the figure as an
  /// estimate for that reason.
  Future<void> _recordLocalSave(String path, List<int> bytes) async {
    final name = p.basename(path);
    final lines = _lineCount(bytes);
    final previous = _localLineCounts[path];
    _localLineCounts[path] = lines;
    await LocalStatsService.instance.recordSave(
      project: widget.project.name,
      path: path,
      previousLineCount: previous,
      newLineCount: previous == null ? null : lines,
    );
    await LocalAuditService.instance.record(
      kind: LocalAuditKind.save,
      action: '保存 $name',
      project: widget.project.name,
      path: path,
    );
  }

  static int _lineCount(List<int> bytes) {
    if (bytes.isEmpty) return 0;
    var lines = 1;
    for (final byte in bytes) {
      if (byte == 0x0A) lines++;
    }
    return lines;
  }

  Future<void> _finishAutoSave(
    String path,
    List<int> bytes,
    Future<String?> save,
    String? token,
    int manualGeneration,
    int editGeneration,
  ) async {
    final error = await save;
    if (error != null) {
      if (mounted) _showSnack('自动保存失败：$error');
      return;
    }
    if ((_manualSaveGeneration[path] ?? 0) == manualGeneration &&
        _autoEditGeneration[path] == editGeneration) {
      // Local stats/audit alongside the server-side activity report. The two
      // are independent: the server one queues a reward event, this one only
      // writes to the local JSON file.
      unawaited(_recordLocalSave(path, bytes));
      if (_leaving) {
        TaskActivityService.report(widget.auth, 'save_file');
      } else {
        _activityTimers.remove(path)?.cancel();
        _activityTimers[path] = Timer(const Duration(seconds: 2), () {
          _activityTimers.remove(path);
          TaskActivityService.report(widget.auth, 'save_file');
        });
      }
    }
    final cloud = _cloud;
    if (cloud == null || token == null || widget.auth.token != token) return;
    final syncError = await cloud.pushBytes(token, path, bytes);
    if (mounted && _syncError != syncError) {
      setState(() => _syncError = syncError);
    }
  }

  Future<void> _pullFromCloud() async {
    final token = widget.auth.token;
    if (token == null || _cloud == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从云端拉取？'),
        content: const Text('服务器文件将覆盖本地镜像中已存在的同名文件（未同步的本地修改会丢失）。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('拉取'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final result = await _cloud!.pullAll(token: token);
    if (!mounted) return;
    if (result.error != null) {
      setState(() => _syncError = result.error);
    } else {
      setState(() => _syncError = null);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已更新 ${result.pulled} 个文件')));
    }
  }

  /// Opens Git for the project that owns the active file.
  ///
  /// The owner is captured before any dialog or await so a tab switch cannot
  /// retarget the operation. Without an open file the primary project is used.
  /// An orphaned owner is refused instead of silently falling back.
  void _openGit() {
    final active = _editor.current;
    if (active != null && _isOrphaned(active)) {
      _showSnack('项目已从工作区移除，无法打开 Git');
      return;
    }
    final owner = active == null ? widget.project : _gitOwnerOf(active);
    if (owner == null) {
      _showSnack('找不到文件所属项目，无法打开 Git');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GitPage(
          project: owner,
          auth: widget.auth,
          backend: widget.gitBackendFactory?.call(owner),
          beforeWorktreeChange: _guardGitWorktreeChange,
          onWorktreeChanged: _afterGitWorktreeChanged,
        ),
      ),
    );
  }

  /// Resolves the registered project for an open document without assuming the
  /// primary root. Order: primary match, live workspace member, registry.
  Project? _gitOwnerOf(OpenFile open) {
    final rootKey = workspacePathKey(open.projectRootPath);
    if (workspacePathKey(widget.project.path) == rootKey) {
      return widget.project;
    }
    for (final member in _workspaceMembers) {
      if (workspacePathKey(member.path) == rootKey) return member;
    }
    for (final project in widget.store.projects) {
      if (workspacePathKey(project.path) == rootKey) return project;
    }
    return null;
  }

  /// Refuses checkout/merge/pull while affected buffers hold unsaved text.
  ///
  /// Saving is offered explicitly; cancellation leaves the worktree untouched.
  Future<bool> _guardGitWorktreeChange(GitWorktreeChangeRequest request) async {
    if (!mounted) return false;
    final rootKey = workspacePathKey(request.root);
    bool affected(OpenFile open) {
      if (open.readOnly || !open.dirty) return false;
      if (workspacePathKey(open.projectRootPath) != rootKey) return false;
      if (_isOrphaned(open)) return false;
      if (request.touchesWholeRoot) return true;
      return request.paths.any((relative) {
        final target = p.normalize(p.join(open.projectRootPath, relative));
        return p.equals(target, p.normalize(open.path));
      });
    }

    final dirty = _editor.files.where(affected).toList();
    if (dirty.isEmpty) return true;
    final names = dirty
        .take(6)
        .map((open) => '· ${open.tabLabel(open.ownerProjectName)}')
        .join('\n');
    final more = dirty.length > 6 ? '\n…共 ${dirty.length} 个文件' : '';
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        key: const ValueKey('editor-git-dirty-guard'),
        scrollable: true,
        title: Text('${request.operation}前先保存'),
        content: Text('以下文件有未保存的修改。\n$names$more\n\n操作可能覆盖磁盘内容。'),
        actions: [
          TextButton(
            key: const ValueKey('editor-git-dirty-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('editor-git-dirty-save'),
            onPressed: () => Navigator.of(dialogContext).pop('save'),
            child: const Text('保存并继续'),
          ),
        ],
      ),
    );
    if (action != 'save' || !mounted) return false;
    for (final open in dirty) {
      if (!mounted || !_editor.files.contains(open)) return false;
      final error = await _editor.saveFile(
        open,
        shouldSave: () =>
            mounted && _editor.files.contains(open) && !_isOrphaned(open),
      );
      if (!mounted) return false;
      if (error != null) {
        _showSnack('保存失败：$error');
        return false;
      }
    }
    return !dirty.any((open) => _editor.files.contains(open) && open.dirty);
  }

  /// Refreshes the tree and reloads only clean buffers after Git rewrote files.
  ///
  /// A failed checkout/merge/pull can still have started rewriting the worktree
  /// before it stopped, so [diskMayHaveChanged] keeps the same reload for that
  /// case; dirty buffers are skipped either way.
  Future<void> _afterGitWorktreeChanged(
    String root, {
    bool diskMayHaveChanged = false,
  }) async {
    if (!mounted) return;
    _treeRefresh.value++;
    _invalidateAgentFileExistsCache();
    if (_largeScreen != null) {
      setState(() => _branchLabels.remove(root));
    }
    final rootKey = workspacePathKey(root);
    for (final open in [..._editor.files]) {
      if (!mounted || !_editor.files.contains(open)) return;
      if (open.readOnly) continue;
      if (workspacePathKey(open.projectRootPath) != rootKey) continue;
      if (open.dirty) continue;
      final file = File(open.path);
      if (!await file.exists()) {
        if (!mounted) return;
        _closeTabsRemovedOnDisk(open.path);
        continue;
      }
      await _editor.reloadFromDisk(open);
    }
  }

  /// 顶栏副标题：当前打开文件的路径（过长时省略中段）。
  String _currentFileSubtitle() {
    final open = _editor.current;
    if (open == null) return '未打开文件';
    final relative = p.isWithin(widget.project.path, open.path)
        ? p.relative(open.path, from: widget.project.path)
        : open.path;
    if (relative.length <= 36) return relative;
    return '…${p.separator}${p.basename(open.path)}';
  }

  void _undoCurrent() {
    final open = _editor.current;
    if (open == null) return;
    open.controller.undo();
  }

  // ---- 双指缩放字号 + 滚动收键盘（raw pointer 监听，不参与手势竞技场）----

  // TEMP-DIAG (remove after device verification): see [EditorPageDiag].
  FocusNode? _diagLastFocus;
  void _diagFocus() {
    if (!EditorPageDiag.enabled || !mounted || _leaving) return;
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _diagLastFocus)) return;
    _diagLastFocus = node;
    final focusContext = node?.context;
    EditorPageDiag.diag(
      'primaryFocus -> label=${node?.debugLabel} '
      'widget=${focusContext?.mounted == true ? focusContext!.widget.runtimeType : null} '
      'hasFocus=${node?.hasFocus}',
    );
  }

  void _handlePointerDown(PointerDownEvent event) {
    EditorPageDiag.diag(
      'editor Listener.onPointerDown pos=${event.position} '
      'visible=$_terminalVisible collapsed=$_terminalCollapsed '
      'dragging=$_draggingTerminal '
      'focusBefore=${FocusManager.instance.primaryFocus?.debugLabel}',
    );
    // Touching the editor area hides a visible paste toolbar.
    if (_pasteToolbarVisible) {
      setState(() => _pasteToolbarVisible = false);
    }
    // Touching the editor hands the layout back to the code: collapse the
    // terminal to its header. `_terminalHeight` is deliberately left untouched
    // so re-expanding restores the height the user had dragged to.
    //
    // Skipped while the user is dragging the panel's height, because that drag
    // drives the collapse state itself from the gesture.
    //
    // A raw `Listener.onPointerDown` is used (not a GestureDetector) so the
    // editor keeps full ownership of taps, selection, scrolling and the soft
    // keyboard: this only observes the touch.
    if (_terminalVisible && !_terminalCollapsed && !_draggingTerminal) {
      setState(() => _terminalCollapsed = true);
    }
    // OHOS fix: release the terminal's focus (and therefore its platform IME
    // connection) *before* the editor's tap can request focus. re_editor opens
    // its IME connection synchronously from a FocusNode listener, so without
    // this ordering the terminal's teardown runs after the editor's
    // TextInput.show and the OHOS IME dismisses the keyboard it just raised.
    if (isOhosPlatform && _terminalVisible) {
      _terminalKey.currentState?.unfocusInput();
    }
    _activePointers[event.pointer] = event.position;
    if (_activePointers.length == 2) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
      final points = _activePointers.values.toList();
      _pinchStartDistance = (points[0] - points[1]).distance;
      final open = _editor.current;
      final contribution = _inlineDocumentFor(open);
      final updateFontSize = contribution?.onSourceFontSizeChanged;
      _pinchSourceFontSizeChanged = updateFontSize == null
          ? null
          : (size) {
              if (open != null &&
                  _inlineDocumentAvailable(open) &&
                  identical(_inlineDocuments[open], contribution)) {
                updateFontSize(size);
              }
            };
      _pinchStartFontSize =
          contribution?.sourceTextStyle?.fontSize ?? _fontSize;
    } else if (_activePointers.length == 1 && _largeScreen == null) {
      // 单指按下：启动长按计时器，500ms 后弹出粘贴工具栏。
      _longPressTimer?.cancel();
      _longPressTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted && !_pasteToolbarVisible) {
          setState(() => _pasteToolbarVisible = true);
        }
      });
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    final start = _activePointers[event.pointer];
    if (_activePointers.containsKey(event.pointer)) {
      _activePointers[event.pointer] = event.position;
    }
    // 手指移动超过阈值：取消长按计时器。
    if (_longPressTimer != null && start != null) {
      if ((start - event.position).distance > 14) {
        _longPressTimer!.cancel();
        _longPressTimer = null;
      }
    }
    if (_activePointers.length >= 2 && _pinchStartDistance != null) {
      final points = _activePointers.values.toList();
      final distance = (points[0] - points[1]).distance;
      if (_pinchStartDistance! > 0) {
        final fontSize =
            (_pinchStartFontSize! * distance / _pinchStartDistance!).clamp(
              EditorFonts.minSize,
              EditorFonts.maxSize,
            );
        final updateFontSize = _pinchSourceFontSizeChanged;
        if (updateFontSize != null) {
          updateFontSize(fontSize);
        } else {
          setState(() {
            _fontSize = fontSize;
            _codeViews.clear();
          });
        }
      }
      return;
    }
  }

  void _handlePointerUp(PointerEvent event) {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _activePointers.remove(event.pointer);
    if (_activePointers.length < 2) {
      if (_pinchStartFontSize != null && _pinchSourceFontSizeChanged == null) {
        unawaited(widget.settings.setEditorFont(size: _fontSize));
      }
      _pinchStartDistance = null;
      _pinchStartFontSize = null;
      _pinchSourceFontSizeChanged = null;
    }
  }

  Future<void> _openInitialFile(String path) async {
    if (!mounted) return;
    // 模板主文件是相对路径（如 src/main.py），必须拼到项目根下。
    final abs = p.isAbsolute(path) ? path : p.join(widget.project.path, path);
    final error = await _editor.openPath(abs);
    OpenPerformance.mark('entry file loaded');
    if (error != null && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  /// 标签页数量变化时同步 TabController。
  void _syncTabController() {
    if (!mounted) return;
    final count = _editor.files.length;
    _codeViews.removeWhere((file, _) => !_editor.files.contains(file));
    _selectionMenus.removeWhere((file, menu) {
      if (_editor.files.contains(file)) return false;
      menu.hide(context);
      return true;
    });
    for (final file in _inlineDocuments.keys.toList()) {
      if (_editor.files.contains(file)) continue;
      _inlineSourceControllers.remove(file)?.dispose();
      final contribution = _inlineDocuments.remove(file)!;
      contribution.removeListener(_onInlineDocumentChanged);
      contribution.dispose();
      _inlineFocusDocuments.remove(file);
    }
    final old = _tabController;
    if (old != null && old.length == count) {
      if (old.index != _editor.currentIndex &&
          _editor.currentIndex >= 0 &&
          count > 0) {
        old.index = _editor.currentIndex;
      }
      return;
    }
    final initial = _editor.currentIndex.clamp(0, count > 0 ? count - 1 : 0);
    old?.dispose();
    if (count == 0) {
      _tabController = null;
    } else {
      _tabController = TabController(
        length: count,
        vsync: this,
        initialIndex: initial,
      );
      _tabController!.addListener(() {
        if (!_tabController!.indexIsChanging &&
            _tabController!.index != _editor.currentIndex) {
          _editor.select(_tabController!.index);
        }
      });
    }
    unawaited(_saveHistory()); // 打开/关闭标签后保存会话
    setState(() {});
  }

  void _toggleExplorer() {
    final shell = _largeScreen;
    if (shell != null) {
      shell.showFiles();
      return;
    }
    final wide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
    if (wide && !_isMobileEmbedded) {
      // 侧栏默认隐藏，第一次点击为展开。
      setState(() => _explorerVisible = !(_explorerVisible ?? false));
    } else {
      _scaffoldKey.currentState?.openDrawer();
    }
  }

  void _closeDrawer() {
    _scaffoldKey.currentState?.closeDrawer();
  }

  // ---- Agent 面板 ----

  void _onAgentHostChanged() {
    if (!mounted) return;
    _syncAgentFileEvents();
    // 从 Agent 分段切回编辑器：回到视图，对一次磁盘。
    final host = _agentHost;
    if (host != null) {
      final pane = host.state.mainPane;
      if (_largeScreen != null &&
          pane == MainPane.agent &&
          layoutOf(MediaQuery.sizeOf(context).width) != WorkbenchLayout.wide) {
        for (final menu in _selectionMenus.values) {
          menu.hide(context);
        }
      }
      if (pane == MainPane.editor && _lastMainPane != MainPane.editor) {
        unawaited(_recheckOpenTabsFromDisk());
      }
      if (pane == MainPane.agent && _lastMainPane != pane) _unfoldPageHeader();
      _lastMainPane = pane;
    }
    setState(() {});
  }

  /// 宿主解析出运行时后订阅它的文件变更事件，重复调用无副作用。
  void _syncAgentFileEvents() {
    final runtime = _agentHost?.runtime;
    if (identical(runtime, _agentFileRuntime)) return;
    _agentFileSub?.cancel();
    _agentFileSub = null;
    _agentFileRuntime = runtime;
    if (runtime == null) return;
    _agentFileSub = runtime.fileChanges.listen(_onAgentFileChanged);
  }

  /// agent 写盘后：刷新文件树，再把打开的标签页对齐磁盘。
  void _onAgentFileChanged(AgentFileChange change) {
    if (!mounted) return;
    if (!_belongsToThisPage(change)) return;
    _treeRefresh.value++;
    _invalidateAgentFileExistsCache();
    if (change.kind == AgentFileChangeKind.removed) {
      _closeTabsRemovedOnDisk(change.absolutePath);
      return;
    }
    unawaited(
      _recheckOpenTabsFromDisk(onlyPaths: {p.normalize(change.absolutePath)}),
    );
  }

  /// 事件是否落在这个页面打开的项目里。工作区里其他项目的会话不属于本页。
  bool _belongsToThisPage(AgentFileChange change) {
    final root = p.normalize(widget.project.path);
    return p.equals(change.projectRoot, root) ||
        p.isWithin(root, p.normalize(change.projectRoot));
  }

  /// 把打开的标签页对齐磁盘。
  ///
  /// 干净缓冲静默重新读取；有未保存修改的缓冲先问用户，绝不静默覆盖。
  /// [onlyPaths] 非空时只处理这些绝对路径。
  Future<void> _recheckOpenTabsFromDisk({Set<String>? onlyPaths}) async {
    if (!mounted) return;
    for (final open in [..._editor.files]) {
      if (!mounted || !_editor.files.contains(open)) return;
      if (open.readOnly) continue;
      final path = p.normalize(open.path);
      if (onlyPaths != null && !onlyPaths.contains(path)) continue;
      final file = File(open.path);
      if (!await file.exists()) continue;
      if (!open.dirty) {
        await _editor.reloadFromDisk(open);
        continue;
      }
      if (!await _editor.differsFromDisk(open)) continue;
      if (!mounted || !_editor.files.contains(open)) return;
      if (await _askPrefersDiskVersion(open)) {
        await _editor.reloadFromDisk(open, force: true);
      }
    }
  }

  /// 磁盘上的版本与用户未保存的修改冲突时问一句。
  ///
  /// 返回 true 表示用户选择载入磁盘上的版本；false 表示保留自己的修改。
  /// 对话框一次只开一个：同一轮里多个脏标签排队询问。
  Future<bool> _askPrefersDiskVersion(OpenFile open) async {
    if (_diskPromptOpen) return false;
    _diskPromptOpen = true;
    try {
      final takeDisk = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          key: const ValueKey('editor-disk-conflict'),
          title: const Text('Agent 改写了这个文件'),
          content: Text(
            '「${open.name}」在编辑器里还有未保存的修改。'
            '要保留你的修改，还是载入 Agent 的版本？',
          ),
          actions: [
            TextButton(
              key: const ValueKey('editor-disk-keep-mine'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('保留我的修改'),
            ),
            FilledButton(
              key: const ValueKey('editor-disk-take-agent'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('载入 Agent 的版本'),
            ),
          ],
        ),
      );
      return takeDisk ?? false;
    } finally {
      _diskPromptOpen = false;
    }
  }

  /// 文件被删除后处理它的标签页。
  ///
  /// 干净缓冲直接关掉；有未保存修改的缓冲保留并提示，免得把用户敲的内容
  /// 跟着删除动作一起丢掉。
  void _closeTabsRemovedOnDisk(String absolutePath) {
    final target = p.normalize(absolutePath);
    final dirty = _editor.files.where(
      (open) =>
          (p.equals(p.normalize(open.path), target) ||
              p.isWithin(target, p.normalize(open.path))) &&
          open.dirty,
    );
    if (dirty.isNotEmpty) {
      _showSnack('文件已被删除，未保存的修改仍保留在编辑器里');
      return;
    }
    _editor.closePathsUnder(target);
  }

  /// 点开 Agent 写入的文件。
  ///
  /// 先在编辑器里打开，再让编辑器列成为可见内容；宽屏右栏本来就在，不动它。
  Future<void> _openAgentFile(String relativePath) async {
    final abs = p.isAbsolute(relativePath)
        ? relativePath
        : p.join(widget.project.path, relativePath);
    if (!await File(abs).exists()) {
      _showSnack('文件已被删除：$relativePath');
      return;
    }
    final error = await _editor.openPath(abs);
    if (!mounted) return;
    if (error != null) {
      _showSnack(error);
      return;
    }
    _showEditorPane();
  }

  /// 让编辑器列成为可见内容。
  ///
  /// 窄屏与中屏切主体分段；宽屏右栏与编辑器本来并排，只关抽屉。
  /// [recheckDisk] 为假时不重新对磁盘：从文件树点文件是用户主动打开，
  /// 不需要额外读盘，也就不会抢在用户新敲的字前面。
  void _showEditorPane({bool recheckDisk = true}) {
    final host = _agentHost;
    final layout = layoutOf(MediaQuery.sizeOf(context).width);
    if (layout == WorkbenchLayout.narrow) _closeDrawer();
    if (host != null && layout != WorkbenchLayout.wide) {
      host.state.showMainPane(MainPane.editor);
    }
    if (host != null) _lastMainPane = host.state.mainPane;
    // 宽屏右栏不收起，但用户此刻在编辑器里干活：快捷栏跟着换成编辑器动作。
    _focusEditorPane();
    if (recheckDisk) unawaited(_recheckOpenTabsFromDisk());
  }

  /// 文件树里点开文件后：关抽屉并把内容区切回编辑器。
  void _onTreeFileOpened() {
    _showEditorPane(recheckDisk: false);
    _largeScreen?.closeCompactSidebar();
  }

  /// 展开 Agent 面板：宽屏展开右栏，中屏与窄屏切到 Agent 分段。
  ///
  /// 同时是「第一次展开」，运行时就从这里开始解析。
  void _showAgentPanel() {
    final host = _agentHost;
    if (host == null) return;
    host.activate();
    final layout = layoutOf(MediaQuery.sizeOf(context).width);
    if (layout == WorkbenchLayout.wide) {
      host.state.setAgentPaneCollapsed(false);
    } else {
      host.state.showMainPane(MainPane.agent);
      // 记下「展开过」：窗口拉宽后直接就是展开的对话流。
      host.state.setAgentPaneCollapsed(false);
    }
  }

  void _toggleAgentPanel() {
    final host = _agentHost;
    if (host == null) return;
    if (!_agentPanelActive) {
      _showAgentPanel();
    } else if (layoutOf(MediaQuery.sizeOf(context).width) ==
        WorkbenchLayout.wide) {
      _collapseAgentPanel();
    } else {
      host.state.showMainPane(MainPane.editor);
    }
  }

  /// 收起宽屏右栏。
  void _collapseAgentPanel() {
    final host = _agentHost;
    if (host == null) return;
    host.state.setAgentPaneCollapsed(true);
  }

  /// 切侧边栏分段。窄屏同时打开抽屉。
  void _showSidebarSection(SidebarSection section) {
    final host = _agentHost;
    if (host == null) return;
    host.activate();
    setState(() => _explorerVisible = true);
    host.state.showSidebarSection(section);
    if (_isMobileEmbedded ||
        layoutOf(MediaQuery.sizeOf(context).width) == WorkbenchLayout.narrow) {
      _scaffoldKey.currentState?.openDrawer();
    }
  }

  /// 新建会话并把它放到 Agent 面板上。
  Future<void> _createAgentSession() async {
    final host = _agentHost;
    final runtime = host?.runtime;
    if (host == null || runtime == null) return;
    final meta = await runtime.sessions.create(widget.project.id);
    if (!mounted) return;
    _selectAgentSession(meta.id);
  }

  /// 停止本项目下所有运行中的会话。运行时的会话记录和草稿都保留。
  void _stopAllAgentSessions(AgentRuntime? runtime) {
    runtime?.cancelAll();
  }

  /// 点选会话：Agent 面板显示它，窄屏切分段并关抽屉。
  /// 稳定的外部会话工作页选中态。
  ///
  /// 不依赖 [HarnessHub.activeSession] 的瞬时值：打开终端路由时工作页会先
  /// detach（closeActiveSession 把 activeSession 清空），若显示条件只看
  /// activeSession，编辑器会在慢 detach 期间把工作页卸载，终端 push 被跳过、
  /// 返回也无法复开。改为由编辑器记住「正在用工作页看哪条外部会话」，只在
  /// 返回列表、换主机、选了别的会话或选了内置会话时清除。
  HarnessSessionInfo? _taskWorkSession;

  void _selectAgentSession(String sessionId) {
    final host = _agentHost;
    if (host == null) return;
    // 选内置 Agent 的会话时先摘掉外部主机视图，两个面板不会同时占着右栅。
    _taskWorkSession = null;
    unawaited(_harnessHub?.closeActiveSession());
    host.selectSession(sessionId);
    final layout = layoutOf(MediaQuery.sizeOf(context).width);
    if (layout == WorkbenchLayout.wide) {
      host.state.setAgentPaneCollapsed(false);
    } else {
      host.state.showMainPane(MainPane.agent);
      host.state.setAgentPaneCollapsed(false);
      if (layout == WorkbenchLayout.narrow) _closeDrawer();
    }
  }

  /// 宽屏右栏的收起宽度。
  static const double _agentRailWidth = 48;

  /// 宽屏上用户最后触到的面板。
  ///
  /// 宽屏两栏并排，快捷栏跟着用户正在用的那一栏换内容。窄屏只有一个分段可见，
  /// 不需要这个标记。
  bool _agentPaneTouched = false;

  void _focusEditorPane() {
    if (_agentPaneTouched) setState(() => _agentPaneTouched = false);
  }

  void _focusAgentPane() {
    if (!_agentPaneTouched) setState(() => _agentPaneTouched = true);
  }

  /// 快捷栏是否显示 agent 动作。
  ///
  /// 窄屏与中屏看分段；宽屏看用户最后触到的面板。
  bool get _quickBarAgentMode {
    final host = _agentHost;
    if (host == null) return false;
    if (layoutOf(MediaQuery.sizeOf(context).width) == WorkbenchLayout.wide) {
      return _agentPaneTouched;
    }
    return host.state.mainPane == MainPane.agent;
  }

  /// Agent 面板是否已经展开。
  bool get _agentPanelActive {
    final host = _agentHost;
    if (host == null) return false;
    if (layoutOf(MediaQuery.sizeOf(context).width) == WorkbenchLayout.wide) {
      return !host.state.agentPaneCollapsed;
    }
    return host.state.mainPane == MainPane.agent;
  }

  /// 后台待确认或失败的会话数，用于顶栏与收起竖条角标。
  int _agentBadgeCount() {
    final host = _agentHost;
    final runtime = host?.runtime;
    if (host == null || runtime == null) return 0;
    return agentBadgeCount(
      runtime,
      widget.project.id,
      foregroundSessionId: _agentPanelActive ? host.state.sessionId : null,
    );
  }

  /// 宽屏右栏：展开时是会话框，收起时只剩竖条。
  ///
  /// 收起时对话流仍在树上（只是不画），所以恢复后草稿和消息都在。
  Widget _buildAgentDockStack(
    EditorAgentHost? host, {
    required bool collapsed,
    required Widget? pane,
    required double width,
  }) {
    if (host == null) return const SizedBox.shrink();
    final hasWorkbenchChrome = _largeScreen != null || widget.embedded;
    final runtime = host.runtime;
    final content = runtime == null
        ? (pane ?? const SizedBox.shrink())
        : LoginGateScope(
            auth: widget.auth,
            child: AgentDock(
              runtime: runtime,
              state: host.state,
              onCollapse: _collapseAgentPanel,
              showCollapse: !hasWorkbenchChrome,
              onCreateSession: _createAgentSession,
              child: pane ?? const SizedBox.shrink(),
            ),
          );
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: !hasWorkbenchChrome
              ? Breakpoints.agentPaneWidth
              : width - _agentSeparatorWidth,
          child: Offstage(
            offstage: collapsed,
            child: !hasWorkbenchChrome
                ? content
                : TickerMode(
                    enabled: !collapsed,
                    child: ExcludeFocus(
                      excluding: collapsed,
                      child: ExcludeSemantics(
                        excluding: collapsed,
                        child: IgnorePointer(
                          ignoring: collapsed,
                          child: content,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        if (collapsed && !hasWorkbenchChrome)
          AgentDockRail(
            onExpand: _showAgentPanel,
            badgeCount: _agentBadgeCount(),
          ),
      ],
    );
  }

  /// 侧边栏：一个卡片外框、一个标题行，主体在文件树与会话列表之间切换。
  ///
  /// 没有 agent 时只有文件树。[FileExplorer.sections] 持有会话主体，所以外框、
  /// 标题行和分段入口都只有一套；会话段选中时标题行仍在，随时能切回文件树。
  /// 抽屉和桌面侧边栏共用这里。
  Widget _buildSidebar(BuildContext context, {VoidCallback? onFileOpened}) {
    final host = _agentHost;
    if (host == null || _largeScreen != null) {
      return _buildExplorerCard(context, onFileOpened: onFileOpened);
    }
    final runtime = host.runtime;
    Widget sectionSwitch() => AnimatedBuilder(
      animation: host.state,
      builder: (context, _) => SidebarSectionSwitch(
        section: host.state.sidebarSection,
        onChanged: _showSidebarSection,
      ),
    );
    return _buildExplorerCard(
      context,
      onFileOpened: onFileOpened,
      headerTrailing: sectionSwitch(),
      sections: FileExplorerSections(
        state: host.state,
        // 未激活时给出「会话」分段，点它才开始解析运行时；未解析好时主体
        // 显示等待，标题行和分段仍在。
        sessions: runtime == null
            ? null
            : SessionListView(
                runtime: runtime,
                state: host.state,
                projectId: widget.project.id,
                // 删会话时一并清掉它的占位项目（需求 12）。
                store: widget.store,
                onSelect: _selectAgentSession,
                onCreate: _createAgentSession,
                embedded: true,
                // 同一个卡片里接着列其它主机的会话：用户看到的是一份列表，
                // 内置 Agent 的会话仍在上面原有的位置。
                extra: _harnessHub == null
                    ? null
                    : HubSessionListSection(
                        hub: _harnessHub!,
                        cwd: widget.project.path,
                        onSelect: _openHubSession,
                      ),
              ),
        onNewSession: _createAgentSession,
        onStopAllSessions: () => _stopAllAgentSessions(runtime),
      ),
    );
  }

  /// Agent 面板本体。运行时还没解析好时显示等待或错误。
  ///
  /// 外面包 [LoginGateScope]：输入卡片的登录门控需要一个能读到登录态的
  /// 作用域，编辑器页现在是唯一的提供者。
  ///
  /// [HarnessHub] 有主机时，顶部多一条主机选择器；选中外部主机的会话后
  /// 面板换成该会话的对话/终端视图，内置 Agent 的原有面板作为默认内容
  /// 原样传下去，不重建也不改它自己的逻辑。
  Widget _buildAgentPane(EditorAgentHost host, {required bool active}) {
    final studioPane = EditorAgentPane(
      key: _agentPaneKey,
      project: widget.project,
      runtime: host.runtime,
      auth: widget.auth,
      settings: widget.settings,
      sessionId: host.state.sessionId,
      onSessionOpened: _selectAgentSession,
      error: host.error,
      onRetry: host.activate,
      composerDefaults: _composerDefaults,
      onOpenFile: _openAgentFile,
      fileExists: _agentFileExistsCallback,
      active: active,
      draft: widget.composerPrefill ?? ComposerDraft.empty,
    );
    final hub = _harnessHub;
    return LoginGateScope(
      auth: widget.auth,
      child: hub == null
          ? studioPane
          : AnimatedBuilder(
              animation: hub,
              builder: (context, _) {
                // 普通外部会话：路由到一件事工作页（真实会话对话 + 独立可见的
                // 终端动作）。显示条件看编辑器持有的稳定选中态
                // [_taskWorkSession]，不看 hub.activeSession 的瞬时值，因此终端
                // 路由打开期间（工作页先 detach、activeSession 被清空）工作页仍
                // 挂载。内置 Agent 会话与外部空态/主机条仍走 HubAgentsSurface。
                final host = hub.currentHost;
                // 用户在列表里选了另一条外部会话：跟随最新的 activeSession。
                final active = hub.activeSession;
                if (active != null &&
                    host != null &&
                    host.kind != HarnessHostKind.studio &&
                    (active.id != _taskWorkSession?.id ||
                        active.hostId != _taskWorkSession?.hostId)) {
                  _taskWorkSession = active;
                }
                // 换主机后旧选中态失效。
                final selected = _taskWorkSession;
                final showTaskWork =
                    selected != null &&
                    host != null &&
                    host.kind != HarnessHostKind.studio &&
                    host.id == selected.hostId;
                if (!showTaskWork &&
                    selected != null &&
                    (host == null || host.id != selected.hostId)) {
                  // 主机关掉或切走：清掉旧选中态，下次回到列表。
                  _taskWorkSession = null;
                }
                if (showTaskWork) {
                  return TaskWorkPage(
                    key: ValueKey(
                      'task-work-${selected.hostId}-${selected.id}',
                    ),
                    hub: hub,
                    session: selected,
                    onClose: _closeTaskWork,
                    // 工作页保留可见的主机选择与添加电脑入口。切到另一台主机后
                    // hub.selectHost 触发上面的换主机清理，回到该主机的
                    // HubAgentsSurface。
                    onAddComputer: () =>
                        openDevicesRemotePage(context, auth: widget.auth),
                    onOpenRemote: () => unawaited(_openTaskWorkRemote()),
                  );
                }
                return HubAgentsSurface(
                  hub: hub,
                  studioPane: studioPane,
                  projectRoot: widget.project.path,
                  openRemoteHost: openRemoteHarnessHost,
                  compact:
                      layoutOf(MediaQuery.sizeOf(context).width) ==
                      WorkbenchLayout.narrow,
                  onAddComputer: () =>
                      openDevicesRemotePage(context, auth: widget.auth),
                );
              },
            ),
    );
  }

  /// 打开一个外部主机的会话，并把面板切到对话流。
  Future<void> _openHubSession(HarnessSessionInfo session) async {
    final hub = _harnessHub;
    if (hub == null) return;
    final host = _agentHost;
    if (host != null) {
      // 外部会话在对话流里看；窄屏先切到 Agent 分段，宽屏展开右栏。
      host.state.showMainPane(MainPane.agent);
      host.state.setAgentPaneCollapsed(false);
    }
    // 记住正在用工作页看这条外部会话：显示条件不依赖 hub.activeSession 的
    // 瞬时值，终端路由打开期间工作页不会被卸载。
    _taskWorkSession = session;
    try {
      await hub.openSession(session);
    } on Object catch (error) {
      if (mounted) _showSnack('打不开这个会话：$error');
    }
  }

  /// 返回会话列表：清掉工作页选中态并释放当前外部会话视图（不结束会话）。
  void _closeTaskWork() {
    _taskWorkSession = null;
    final hub = _harnessHub;
    if (hub != null) unawaited(hub.closeActiveSession());
  }

  /// 工作页里点「已绑定电脑」：打开远程存储并把主机交给 hub，成功后选到
  /// 那台电脑。与 HubAgentsSurface._openRemote 同一条路径。
  Future<void> _openTaskWorkRemote() async {
    final hub = _harnessHub;
    if (hub == null) return;
    if (hub.hosts.any((host) => host.kind == HarnessHostKind.remote)) return;
    HarnessHost? host;
    try {
      host = await openRemoteHarnessHost();
    } on Object {
      host = null;
    }
    if (!mounted) {
      if (host != null) await host.dispose();
      return;
    }
    if (host == null) return;
    hub.addHost(host);
    if (hub.hostById(host.id) == null) return;
    hub.selectHost(host.id);
  }

  /// 相对项目根的路径现在是否还是一个文件。文件卡片据此决定可不可点。
  ///
  /// 同步路径绝不调用 `existsSync()`：命中缓存直接返回，未命中则发起一次
  /// 异步探测并按保守默认 `false` 返回，卡片在探测落盘后经一次 setState
  /// 重绘。这样 Agent 长对话里上百个文件链接也不会在渲染期阻塞 UI 线程。
  bool _agentFileExists(String relativePath) {
    final abs = p.isAbsolute(relativePath)
        ? relativePath
        : p.join(widget.project.path, relativePath);
    final cached = _agentFileExistsCache[abs];
    if (cached != null) return cached;
    _probeAgentFileExists(abs);
    return _agentFileExistsCache[abs] ?? false;
  }

  /// Kicks an async existence probe for [abs] if none is in flight.
  void _probeAgentFileExists(String abs) {
    if (!_agentFileExistsProbing.add(abs)) return;
    File(abs).exists().then(
      (exists) {
        _agentFileExistsProbing.remove(abs);
        if (!mounted) return;
        _agentFileExistsCache[abs] = exists;
        if (_agentFileExistsCache.length > _agentFileExistsCacheLimit) {
          _agentFileExistsCache.remove(_agentFileExistsCache.keys.first);
        }
        // Repaint only when the answer changes the default a card already drew.
        if (!exists) return;
        _agentFileExistsCallback = (path) => _agentFileExists(path);
        if (mounted) setState(() {});
      },
      onError: (_) {
        _agentFileExistsProbing.remove(abs);
        if (mounted) _agentFileExistsCache[abs] = false;
      },
    );
  }

  /// Drops cached existence answers after the files on disk may have changed.
  void _invalidateAgentFileExistsCache() {
    final hadAnswers = _agentFileExistsCache.isNotEmpty;
    _agentFileExistsCache.clear();
    _agentFileExistsProbing.clear();
    if (hadAnswers) {
      _agentFileExistsCallback = (path) => _agentFileExists(path);
    }
  }

  // ---- 编辑动作 ----

  Future<void> _saveCurrent() async {
    final open = _editor.current;
    if (open == null || open.readOnly) return;
    final error = await _saveInlineDocument(open);
    if (error != null && mounted) _showSnack(error);
  }

  Future<String?> _saveInlineDocument(OpenFile open) async {
    if (!mounted || !_editor.files.contains(open)) return '文件已关闭';
    if (open.readOnly) return '历史快照只读';
    if (_isOrphaned(open)) {
      return '项目文件夹已不可用，请另存为导出改动';
    }
    final wasDirty = open.dirty;
    final token = widget.auth.token;
    final bytes = TextCodec.byName(open.encoding).encode(open.controller.text);
    final error = await _editor.saveFile(
      open,
      bytes: bytes,
      shouldSave: () =>
          mounted && _editor.files.contains(open) && !_isOrphaned(open),
    );
    if (error != null) return error;
    if (wasDirty) {
      _manualSaveGeneration[open.path] =
          (_manualSaveGeneration[open.path] ?? 0) + 1;
      _activityTimers.remove(open.path)?.cancel();
      TaskActivityService.report(widget.auth, 'save_file');
    }
    if (_cloud != null && token != null && widget.auth.token == token) {
      final syncError = await _cloud!.pushBytes(token, open.path, bytes);
      if (mounted) setState(() => _syncError = syncError);
    }
    return null;
  }

  void _openFind() {
    final open = _editor.current;
    if (open == null) return;
    open.findController.findMode();
  }

  /// 快捷栏里的终端开关。菜单里的同一条目已并入快捷栏。
  void _toggleTerminalPanel() {
    _terminalCreated = true;
    _closeTerminalWhenIdle = false;
    final visible = _bottomPanel == _BottomPanel.terminal;
    setState(
      () => _bottomPanel = visible ? _BottomPanel.none : _BottomPanel.terminal,
    );
  }

  void _toggleBottomPanel() {
    final next = _bottomPanel == _BottomPanel.none
        ? _lastBottomPanel
        : _BottomPanel.none;
    if (next == _BottomPanel.terminal) _terminalCollapsed = false;
    _showPanel(next);
  }

  void _invokeEditorCommand(_EditorCommand command) {
    switch (command) {
      case _EditorCommand.terminal:
        if (_terminalVisible) _terminalKey.currentState?.unfocusInput();
        if (!_terminalVisible) _terminalCollapsed = false;
        _toggleTerminalPanel();
      case _EditorCommand.bottomPanel:
        _toggleBottomPanel();
      case _EditorCommand.agent:
        _toggleAgentPanel();
      case _EditorCommand.closeTab:
        if (_editor.current != null) {
          unawaited(_closeTab(_editor.currentIndex));
        }
      case _EditorCommand.nextTab:
      case _EditorCommand.previousTab:
        if (_editor.files.isEmpty) return;
        final delta = command == _EditorCommand.nextTab ? 1 : -1;
        _editor.select((_editor.currentIndex + delta) % _editor.files.length);
      case _EditorCommand.newFile:
        unawaited(_newFile());
      case _EditorCommand.run:
        if (!_runningProject && !_debugger.busy) unawaited(_runProject());
    }
  }

  Future<void> _newFile() async {
    final current = _editor.current;
    final owner = current == null ? widget.project : _gitOwnerOf(current);
    if (owner == null || !_isProjectAvailable(owner.path)) {
      _showSnack('项目文件夹已不可用');
      return;
    }
    final name = await showNewFileDialog(
      context,
      settings: widget.settings,
      projectLanguage: owner.language,
    );
    if (!mounted || name == null) return;
    if (!_isProjectAvailable(owner.path)) {
      _showSnack('项目文件夹已不可用');
      return;
    }
    final path = p.normalize(p.join(owner.path, name));
    if (p.isAbsolute(name) || !p.isWithin(owner.path, path)) {
      _showSnack('文件名必须位于当前项目内');
      return;
    }
    try {
      if (!ProjectFileAccess.isExternal(owner.path) &&
          !await Directory(owner.path).exists()) {
        if (mounted) _showSnack('项目文件夹已不可用');
        return;
      }
      if (await FileSystemEntity.type(path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        if (mounted) _showSnack('“$name”已存在');
        return;
      }
      await ProjectFileAccess.writeBytes(path, const <int>[]);
      if (!mounted) return;
      _treeRefresh.value++;
      _invalidateAgentFileExistsCache();
      final error = await _editor.openPath(
        path,
        ownerProjectName: owner.name,
        ownerProjectPath: owner.path,
        ownerProjectType: owner.type,
        shouldOpen: () => mounted && _isProjectAvailable(owner.path),
      );
      if (!mounted) return;
      if (error != null) {
        _showSnack(error);
      } else {
        _showEditorPane(recheckDisk: false);
      }
    } on FileSystemException catch (error) {
      if (mounted) _showSnack('创建失败：${error.message}');
    }
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          settings: widget.settings,
          auth: widget.auth,
          store: widget.store,
          showAi: StudioProfile.current?.offlineOnly != true,
        ),
      ),
    );
  }

  void _showGotoLineDialog() {
    final open = _editor.current;
    if (open == null) return;
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('跳转到行'),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: '行号（1 - ${open.controller.codeLines.length}）',
            prefixIcon: const Icon(Icons.pin),
          ),
          onSubmitted: (_) => Navigator.of(context).pop(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('跳转'),
          ),
        ],
      ),
    ).then((_) {
      final value = int.tryParse(controller.text);
      if (value == null || value < 1) return;
      final index = (value - 1).clamp(0, open.controller.codeLines.length - 1);
      open.controller.selection = CodeLineSelection.collapsed(
        index: index,
        offset: 0,
      );
      open.scrollController.makeVisible(
        CodeLinePosition(index: index, offset: 0),
      );
    });
  }

  void _formatCurrent() {
    if (_leaving) return;
    final open = _editor.current;
    if (open == null ||
        open.readOnly ||
        _isOrphaned(open) ||
        open.controller.isComposing) {
      return;
    }

    _FormatTicket? ticket;
    try {
      final configured = StudioProfile.current?.codeFormatter;
      if (configured == null) {
        _formatSynchronously(open);
        return;
      }
      final path = p.normalize(p.absolute(open.path));
      final provider = _applicableCodeFormatter(configured, path);
      if (provider == null) {
        _formatSynchronously(open);
        return;
      }
      if (_formatTicket != null) return;

      final projectPath = p.normalize(p.absolute(open.projectRootPath));
      final text = open.controller.text;
      final snapshot = CodeDocumentSnapshot(
        path: path,
        text: text,
        revision: open.revision,
      );
      ticket = _FormatTicket(
        generation: ++_formatGeneration,
        provider: provider,
        file: open,
        controller: open.controller,
        projectPath: projectPath,
        snapshot: snapshot,
      );
      final admitted = ticket;
      admitted.listener = () => _onFormatDocumentChanged(admitted);
      open.controller.addListener(admitted.listener!);
      admitted.watchdog = Timer(
        const Duration(seconds: 120),
        () => _timeoutFormat(admitted),
      );
      _formatTicket = admitted;
      _notifyFormatChanged();

      final operation = provider.start(
        CodeFormatRequest(
          projectPath: projectPath,
          document: snapshot,
          timeout: const Duration(seconds: 120),
        ),
      );
      admitted.operation = operation;
      _observeFormatResult(admitted, operation.result);
      _observeFormatCleanup(admitted, operation.done);
      if (admitted.cancelRequested) _invokeFormatCancel(admitted);
    } on Object catch (error) {
      if (ticket != null && ticket.operation == null) {
        _retireUnstartedFormat(ticket);
      } else if (ticket?.operation != null) {
        final failed = ticket!;
        _invalidateFormatTicket(failed);
        _invokeFormatCancel(failed);
        try {
          if (!failed.cleanupObserved) {
            _observeFormatCleanup(failed, failed.operation!.done);
          }
        } on Object {
          // Keep the product lane fenced when the operation cannot confirm cleanup.
        }
      }
      _showFormatError(error);
    }
  }

  void _formatSynchronously(OpenFile open) {
    final result = CodeFormatter.format(open.name, open.controller.text);
    if (result.changed &&
        mounted &&
        !_leaving &&
        identical(_editor.current, open) &&
        _editor.files.contains(open) &&
        !open.readOnly &&
        !_isOrphaned(open) &&
        !open.controller.isComposing) {
      open.controller.text = result.text;
    }
  }

  ProductCodeFormatter? _applicableCodeFormatter(
    ProductCodeFormatter? provider,
    String normalizedPath,
  ) => provider != null && provider.supportsFile(normalizedPath)
      ? provider
      : null;

  bool _formatProviderBusyFor(OpenFile? open) {
    if (_formatTicket == null ||
        open == null ||
        open.readOnly ||
        _isOrphaned(open) ||
        open.controller.isComposing) {
      return false;
    }
    try {
      return _applicableCodeFormatter(
            StudioProfile.current?.codeFormatter,
            p.normalize(p.absolute(open.path)),
          ) !=
          null;
    } on Object {
      // Leave explicit invocation enabled to report provider applicability errors.
      return false;
    }
  }

  void _onFormatDocumentChanged(_FormatTicket ticket) {
    if (!identical(_formatTicket, ticket) || ticket.invalidated) return;
    if (ticket.controller.isComposing ||
        ticket.file.revision != ticket.snapshot.revision ||
        ticket.controller.text != ticket.snapshot.text) {
      _cancelFormatTicket(ticket);
    }
  }

  void _synchronizeFormatTicket() {
    final ticket = _formatTicket;
    if (ticket == null || ticket.invalidated) return;
    if (!identical(StudioProfile.current?.codeFormatter, ticket.provider) ||
        !identical(_editor.current, ticket.file) ||
        !_editor.files.contains(ticket.file) ||
        _isOrphaned(ticket.file) ||
        ticket.file.readOnly ||
        ticket.file.revision != ticket.snapshot.revision ||
        ticket.controller.text != ticket.snapshot.text ||
        ticket.controller.isComposing) {
      _cancelFormatTicket(ticket);
    }
  }

  void _timeoutFormat(_FormatTicket ticket) {
    if (!identical(_formatTicket, ticket) || ticket.invalidated) return;
    _invalidateFormatTicket(ticket);
    _invokeFormatCancel(ticket);
    _notifyFormatChanged();
    if (mounted && !_leaving) _showSnack('格式化已超时，正在清理');
  }

  void _cancelCurrentFormat() {
    final ticket = _formatTicket;
    if (ticket == null || ticket.invalidated) return;
    _cancelFormatTicket(ticket);
    if (mounted && !_leaving) _showSnack('已请求取消格式化');
  }

  void _cancelFormatTicket(_FormatTicket? ticket, {bool notify = true}) {
    if (ticket == null || ticket.invalidated) return;
    _invalidateFormatTicket(ticket);
    _invokeFormatCancel(ticket);
    if (notify) _notifyFormatChanged();
  }

  void _invalidateFormatTicket(_FormatTicket ticket) {
    if (ticket.invalidated) return;
    ticket.invalidated = true;
    _formatGeneration++;
    ticket.watchdog?.cancel();
    ticket.watchdog = null;
    _detachFormatListener(ticket);
  }

  void _invokeFormatCancel(_FormatTicket ticket) {
    ticket.cancelRequested = true;
    final operation = ticket.operation;
    if (operation == null || ticket.cancelInvoked) return;
    ticket.cancelInvoked = true;
    try {
      unawaited(
        operation.cancel().then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {},
        ),
      );
    } on Object {
      // The cancellation handle may report its own failure asynchronously.
    }
  }

  void _observeFormatResult(
    _FormatTicket ticket,
    Future<CodeFormatResult> result,
  ) {
    unawaited(
      result.then<void>(
        (result) {
          ticket.result = result;
          _finishFormatTicket(ticket);
        },
        onError: (Object error, StackTrace stack) {
          ticket.result = CodeFormatFailure(
            kind: CodeFormatFailureKind.failed,
            message: error.toString(),
          );
          _finishFormatTicket(ticket);
        },
      ),
    );
  }

  void _observeFormatCleanup(_FormatTicket ticket, Future<void> done) {
    ticket.cleanupObserved = true;
    unawaited(
      done.then<void>(
        (_) {
          ticket.cleanupConfirmed = true;
          ticket.watchdog?.cancel();
          ticket.watchdog = null;
          // Providers must settle result before cleanup, never apply a late result.
          if (ticket.invalidated || ticket.result == null) {
            _invalidateFormatTicket(ticket);
            _releaseFormatTicket(ticket);
          } else {
            _finishFormatTicket(ticket);
          }
        },
        onError: (Object error, StackTrace stack) {
          _cancelFormatTicket(ticket);
          // A failed cleanup fence never releases the product lane.
          _showFormatError('格式化清理未完成');
        },
      ),
    );
  }

  void _finishFormatTicket(_FormatTicket ticket) {
    if (!ticket.cleanupConfirmed || !identical(_formatTicket, ticket)) return;
    try {
      final result = ticket.result;
      if (ticket.invalidated) return;
      if (result is CodeFormatFailure) {
        if (result.kind != CodeFormatFailureKind.cancelled) {
          _showFormatError(result.message);
        }
        return;
      }
      if (result is! CodeFormatSuccess || !_canApplyFormatResult(ticket))
        return;
      final storedText = CodeLines.fromText(
        result.text,
      ).asString(ticket.controller.options.lineBreak);
      if (storedText == ticket.snapshot.text ||
          !_canApplyFormatResult(ticket)) {
        return;
      }
      // Detach before this existing undoable setter; no await after the fence.
      _releaseFormatTicket(ticket);
      ticket.controller.text = result.text;
    } on Object catch (error) {
      _showFormatError(error);
    } finally {
      _releaseFormatTicket(ticket);
    }
  }

  bool _canApplyFormatResult(_FormatTicket ticket) =>
      mounted &&
      !_leaving &&
      !ticket.invalidated &&
      identical(_formatTicket, ticket) &&
      ticket.generation == _formatGeneration &&
      ticket.cleanupConfirmed &&
      identical(StudioProfile.current?.codeFormatter, ticket.provider) &&
      identical(ticket.file.controller, ticket.controller) &&
      _editor.files.contains(ticket.file) &&
      identical(_editor.current, ticket.file) &&
      !ticket.file.readOnly &&
      !_isOrphaned(ticket.file) &&
      p.normalize(p.absolute(ticket.file.projectRootPath)) ==
          ticket.projectPath &&
      !ticket.controller.isComposing &&
      ticket.file.revision == ticket.snapshot.revision &&
      ticket.controller.text == ticket.snapshot.text;

  void _releaseFormatTicket(_FormatTicket ticket) {
    if (!ticket.cleanupConfirmed || !identical(_formatTicket, ticket)) return;
    ticket.invalidated = true;
    ticket.watchdog?.cancel();
    ticket.watchdog = null;
    _detachFormatListener(ticket);
    _formatTicket = null;
    _formatGeneration++;
    _notifyFormatChanged();
  }

  void _retireUnstartedFormat(_FormatTicket ticket) {
    ticket.invalidated = true;
    ticket.watchdog?.cancel();
    ticket.watchdog = null;
    _detachFormatListener(ticket);
    if (identical(_formatTicket, ticket)) {
      _formatTicket = null;
      _formatGeneration++;
      _notifyFormatChanged();
    }
  }

  void _detachFormatListener(_FormatTicket ticket) {
    final listener = ticket.listener;
    ticket.listener = null;
    if (listener == null) return;
    try {
      ticket.controller.removeListener(listener);
    } on Object {
      // A retired buffer may already have completed deferred disposal.
    }
  }

  void _notifyFormatChanged() {
    if (!mounted || _leaving) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_formatRebuildQueued) return;
      _formatRebuildQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _formatRebuildQueued = false;
        if (mounted && !_leaving) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  void _showFormatError(Object error) {
    if (!mounted || _leaving) return;
    final message = String.fromCharCodes(error.toString().runes.take(512));
    _showSnack('格式化失败：$message');
  }

  Future<void> _runEditorTool(String id) async {
    final open = _editor.current;
    final tool = StudioProfile.current?.editorFileTools
        .where((tool) => tool.id == id)
        .firstOrNull;
    if (_runningFileTool ||
        _runningProject ||
        _debugger.busy ||
        _terminalKey.currentState?.hasRunningWork == true ||
        open == null ||
        open.readOnly ||
        _isOrphaned(open) ||
        tool == null) {
      return;
    }
    if (!tool.extensions.contains(p.extension(open.path).toLowerCase())) return;
    setState(() => _runningFileTool = true);
    try {
      await _saveCurrent();
      if (!mounted ||
          !_editor.files.contains(open) ||
          _isOrphaned(open) ||
          open.dirty) {
        return;
      }
      final EditorFileToolResult result;
      try {
        result = await tool.run(open.path, open.projectRootPath);
      } catch (error) {
        if (mounted) _showSnack('${tool.label}失败：$error');
        return;
      }
      if (!mounted) return;
      _output.append(
        '${tool.label}${result.success ? '完成' : '失败'}\n${result.message}\n',
      );
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${tool.label}${result.success ? '完成' : '失败'}'),
          content: SingleChildScrollView(child: SelectableText(result.message)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _runningFileTool = false);
    }
  }

  bool _hasInlineDocumentEditor(OpenFile? open) {
    final profile = StudioProfile.current;
    return open != null &&
        profile?.inlineDocumentEditorFactory != null &&
        profile!.supportedFileExtensions.contains(
          p.extension(open.name).toLowerCase(),
        );
  }

  bool _inlineDocumentAvailable(OpenFile open) =>
      mounted && _editor.files.contains(open) && !_isOrphaned(open);

  InlineDocumentEditor? _inlineDocumentFor(OpenFile? open) {
    if (open == null || !_hasInlineDocumentEditor(open)) return null;
    final existing = _inlineDocuments[open];
    if (existing != null) return existing;
    final contribution = StudioProfile.current!.inlineDocumentEditorFactory!(
      InlineDocumentRequest(
        path: open.path,
        name: open.name,
        projectPath: open.projectRootPath,
        readOnly: open.readOnly,
        readEncoding: () => open.encoding,
        readDirty: () => open.dirty,
        controller: open.controller,
        focusNode: open.focusNode,
        scrollController: open.scrollController,
        findController: open.findController,
        save: () => _saveInlineDocument(open),
        openFile: (path) => _openInlineDocument(open, path),
        showProblems: () {
          if (_inlineDocumentAvailable(open)) _showPanel(_BottomPanel.problems);
        },
        showOutput: () {
          if (mounted && _editor.files.contains(open)) {
            _showPanel(_BottomPanel.output);
          }
        },
        recordOutput: (message) {
          if (mounted && _editor.files.contains(open)) _output.append(message);
        },
        isAvailable: () => _inlineDocumentAvailable(open),
        setFocusMode: (enabled) {
          if (!mounted || !_editor.files.contains(open)) return;
          setState(() {
            if (enabled) {
              _inlineFocusDocuments.add(open);
            } else {
              _inlineFocusDocuments.remove(open);
            }
          });
        },
      ),
    );
    _inlineDocuments[open] = contribution;
    _inlineSourceControllers[open] = _InlineSourceController(
      delegate: open.controller,
      readOnNewLine: () => _inlineDocuments[open]?.onSourceNewLine,
    );
    contribution.addListener(_onInlineDocumentChanged);
    return contribution;
  }

  void _onInlineDocumentChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(() {});
      return;
    }
    if (_inlineRebuildQueued) return;
    _inlineRebuildQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _inlineRebuildQueued = false;
      if (mounted) setState(() {});
    });
  }

  Future<void> _invokeInlineDocumentAction(
    OpenFile open,
    InlineDocumentAction action,
  ) async {
    if (!mounted ||
        !_editor.files.contains(open) ||
        !identical(open, _editor.current) ||
        !action.enabled) {
      return;
    }
    try {
      await action.invoke(context);
    } catch (error) {
      if (mounted) _showSnack('操作失败：$error');
    }
  }

  Future<String?> _openInlineDocument(OpenFile source, String path) async {
    if (!_inlineDocumentAvailable(source)) return '文件所属项目已不可用';
    if (path.startsWith(r'\\') || path.startsWith('//')) {
      return '请选择本机项目文件';
    }
    final uri = Uri.tryParse(path);
    if (uri != null && uri.hasScheme && uri.scheme.length > 1) {
      return '请先将文档导入本机项目';
    }
    final target = p.normalize(
      p.isAbsolute(path) ? path : p.join(source.projectRootPath, path),
    );
    final owners =
        <Project>[
          widget.project,
          ..._workspaceMembers,
          ...widget.store.projects.where((project) => !project.isCloud),
        ].where((project) => p.isWithin(project.path, target)).toList()..sort(
          (left, right) => right.path.length.compareTo(left.path.length),
        );
    if (owners.isEmpty) return '请先添加文件所属项目';
    final owner = owners.first;
    if (!_isProjectAvailable(owner.path)) return '文件所属项目不在当前工作区';
    try {
      final root = await Directory(owner.path).resolveSymbolicLinks();
      final resolved = await File(target).resolveSymbolicLinks();
      if (!p.isWithin(root, resolved)) return '文件不在项目目录内';
      if (!_inlineDocumentAvailable(source) ||
          !_isProjectAvailable(owner.path)) {
        return '文件所属项目已不可用';
      }
      return _editor.openPath(
        target,
        ownerProjectName: owner.name,
        ownerProjectPath: owner.path,
        ownerProjectType: owner.type,
        shouldOpen: () =>
            _inlineDocumentAvailable(source) && _isProjectAvailable(owner.path),
      );
    } on FileSystemException catch (error) {
      return '无法打开文件：${error.message}';
    }
  }

  Widget _buildDocumentView(BuildContext context, OpenFile open) {
    final contribution = _inlineDocumentFor(open);
    if (contribution == null) return _buildCodeView(context, open);
    return AnimatedBuilder(
      animation: contribution,
      builder: (context, _) =>
          contribution.build(context, _buildCodeView(context, open)),
    );
  }

  /// 当前文件能否交给产品自带的整页文档工具（如 Markdown 编辑/预览工作台）。
  bool _hasDocumentTool(OpenFile? open) {
    final profile = StudioProfile.current;
    if (open == null ||
        _hasInlineDocumentEditor(open) ||
        profile?.documentToolBuilder == null) {
      return false;
    }
    return profile!.supportedFileExtensions.contains(
      p.extension(open.name).toLowerCase(),
    );
  }

  void _openContentTool() {
    final open = _editor.current;
    if (open == null || _hasInlineDocumentEditor(open)) return;
    final documentTool = StudioProfile.current?.documentToolBuilder;
    if (documentTool != null && _hasDocumentTool(open)) {
      final page = documentTool(
        DocumentToolRequest(
          path: open.path,
          name: open.name,
          text: open.controller.text,
          projectPath: open.projectRootPath,
          readOnly: open.readOnly,
          save: (text) async {
            if (!mounted || !_editor.files.contains(open)) return '文件已关闭';
            if (_isOrphaned(open)) return '项目文件夹已不可用，请另存为导出改动';
            if (open.controller.text != text) {
              setState(() => open.controller.text = text);
            }
            return _editor.saveFile(
              open,
              shouldSave: () =>
                  mounted && _editor.files.contains(open) && !_isOrphaned(open),
            );
          },
        ),
      );
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
      return;
    }
    final extension = p.extension(open.name).toLowerCase();
    if (extension != '.json' &&
        extension != '.md' &&
        extension != '.markdown') {
      return;
    }
    final page = extension == '.json'
        ? JsonToolPage(
            initialText: open.controller.text,
            onApply: (value) => setState(() => open.controller.text = value),
          )
        : MarkdownToolPage(
            initialText: open.controller.text,
            onApply: (value) => setState(() => open.controller.text = value),
          );
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  /// Runs the project entry on a normal tap, or an explicit [entryOverride]
  /// (the active file captured by a long press) through the same save and
  /// runtime routing. Calls with an override must validate it first.
  ///
  /// A normal tap sends the run straight to the sibling app that owns the
  /// entry's toolchain. Nothing probes first: the probe was a real ability
  /// start, and the run sent after it was refused with error 201 whenever the
  /// sibling app had not gone back to the background yet. The start call is the
  /// honest test, and `app_missing` means the app is not installed: that answer
  /// is remembered and this run falls back to Studio's own path. Every other
  /// failure is shown to the user. One gesture never runs twice.
  Future<void> _runProject({String? entryOverride}) async {
    if (_runningProject ||
        _runningFileTool ||
        _debugger.busy ||
        _terminalKey.currentState?.hasRunningWork == true) {
      return;
    }
    // Capture the owner before any asynchronous save or tab switch. A workspace
    // can contain several projects with different entries and relative inputs.
    final active = _editor.current;
    if (active != null && _isOrphaned(active)) {
      _showSnack('项目已从工作区移除，请先通过「另存为…」导出未保存的改动');
      return;
    }
    final projectPath = active?.projectRootPath ?? widget.project.path;
    final projectName = active?.ownerProjectName ?? widget.project.name;
    final sibling = _siblingAppFor(entryOverride ?? _entryFileOf(projectPath));
    if (sibling != null) {
      final usesAndroidSnapshot = _androidSnapshotHandler != null;
      final outcome = await _runInSiblingApp(entryOverride: entryOverride);
      // The Android host owns this gesture, including its unavailable outcome.
      // Never rerun a captured-buffer request through the local disk/save path.
      if (usesAndroidSnapshot) return;
      if (!mounted || outcome == null || !outcome.appMissing) return;
      // The sibling app is not installed. Remember it so later runs and the
      // tooltip take this path at once, then run here instead of nowhere.
      InteropSiblingMemory.instance.markMissing(sibling.language);
      setState(() {});
    }
    if (!await Directory(projectPath).exists()) {
      setState(() {
        _terminalCreated = true;
        _closeTerminalWhenIdle = false;
        _terminalCollapsed = false;
        _bottomPanel = _BottomPanel.terminal;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      _terminalKey.currentState?.expand();
      _terminalKey.currentState?.appendSystem('项目文件夹已不可用，无法运行（$projectPath）');
      return;
    }
    setState(() {
      _runningProject = true;
      _terminalCreated = true;
      _closeTerminalWhenIdle = false;
      _terminalCollapsed = false;
      _bottomPanel = _BottomPanel.terminal;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final pane = _terminalKey.currentState;
    if (pane == null) {
      setState(() => _runningProject = false);
      return;
    }
    pane.expand();
    var preparing = false;
    try {
      if (pane.busy) return;
      pane.beginPreparation();
      preparing = true;
      final sources = _editor.files
          .where(
            (open) =>
                p.equals(open.projectRootPath, projectPath) &&
                !_isOrphaned(open),
          )
          .toList();
      bool ownerAvailable() =>
          mounted &&
          (active == null ||
              (_editor.files.contains(active) && !_isOrphaned(active)));
      // Resolve the within-project check asynchronously once per source. The
      // sync `shouldSave` callback below cannot await, so it reads this map;
      // resolving symlinks/stat-ing here keeps that work off the frame where
      // the user tapped Run.
      final within = <OpenFile, bool>{
        for (final open in sources)
          open: await _runSourceWithin(projectPath, open.path),
      };
      if (!mounted || !pane.mounted) return;
      if (within.values.any((ok) => !ok)) {
        pane.appendSystem('file is outside its project');
        return;
      }
      for (final open in sources) {
        final error = await _editor.saveFile(
          open,
          shouldSave: () =>
              ownerAvailable() &&
              _editor.files.contains(open) &&
              !_isOrphaned(open) &&
              (within[open] ?? false),
        );
        if (!mounted || !pane.mounted) return;
        if (error != null) {
          pane.appendSystem(error);
          return;
        }
      }
      if (!ownerAvailable() || sources.any((open) => open.dirty)) {
        pane.appendSystem('项目或源文件已更改，请确认后重新运行');
        return;
      }
      final entry = entryOverride ?? RunnerService.findEntry(projectPath);
      if (entry == null) {
        final hint = StudioProfile.current?.entryFileNames;
        pane.appendSystem(
          hint == null || hint.isEmpty
              ? '未找到可运行的入口文件（index.html / main.py / Main.java 等）'
              : '未找到可运行的入口文件（${hint.join(' / ')}）',
        );
        return;
      }
      if (!await _runSourceWithin(projectPath, entry)) {
        pane.appendSystem('entry file is outside its project');
        return;
      }
      final ext = p.extension(entry).toLowerCase();
      // Without a language runner (SQLab has one), .sql goes to cloud MySQL.
      if (ext == '.sql' &&
          StudioProfile.current?.runner == null &&
          StudioProfile.current?.offlineOnly != true) {
        pane.finishPreparation();
        await pane.runCloudSql(entry);
        return;
      }
      if (pane.onlineSelected && ext != '.html' && ext != '.htm') {
        pane.finishPreparation();
        await pane.runOnlineProject(projectPath, entry);
        return;
      }

      if (ext == '.html' || ext == '.htm') {
        // Detach and stop the previous preview before starting a replacement so
        // no stale session or debug listener survives.
        await _stopPreview();
        if (!ownerAvailable()) return;
        WebPreviewSession? server;
        try {
          server =
              await (StudioProfile.current?.webPreviewFactory?.call(
                    projectPath,
                  ) ??
                  LocalWebServer.start(projectPath));
          if (!mounted) {
            _previewServer = server;
            await _stopPreview();
            return;
          }
          _previewServer = server;
          // The factory owns the configured document root and default entry.
          // Only an explicit active-file run asks it to resolve another file.
          final String targetUrl;
          if (entryOverride != null) {
            if (server is! WebFilePreviewSession) {
              throw StateError('preview does not support individual files');
            }
            targetUrl = server.urlForFile(entryOverride);
          } else {
            targetUrl = server.url;
          }
          if (mounted) setState(() {});
          // The same actual browser messages feed the retained Debug Console.
          // 页面 console 日志转发到终端面板（Web 调试）。
          _debugSub = server.debugStream.listen((line) {
            _previewConsole.append('$line\n');
            _terminalKey.currentState?.appendDebug(line);
          });
          await RunnerService.openUrl(targetUrl);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('预览服务已启动：$targetUrl'),
                action: SnackBarAction(
                  label: '复制地址',
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: targetUrl)),
                ),
              ),
            );
          }
        } catch (error) {
          // A failed stop retains its real listener for Ports/close to retry.
          Object? cleanupError;
          if (server != null && identical(_previewServer, server)) {
            try {
              await _stopPreview();
            } catch (failure) {
              cleanupError = failure;
            }
          }
          if (mounted) {
            _showSnack(
              '${error is SocketException ? '启动预览服务失败：${error.message}' : error}'
              '${cleanupError == null ? '' : '；预览清理失败，请从 Ports 重试：$cleanupError'}',
            );
          }
        }
        return;
      }

      _output.append('运行 · $projectName/${p.basename(entry)}\n');
      final result = await RunnerService.runProject(
        projectPath: projectPath,
        entryFile: entry,
      );
      if (!mounted || !pane.mounted) {
        await result?.cancel?.call();
        await result?.managedProcess?.cancel();
        result?.process?.kill();
        return;
      }
      pane.finishPreparation();
      final hint = result?.hint;
      if (hint != null) {
        pane.appendSystem(hint);
        _output.append('$hint\n');
        if (StudioProfile.current?.offlineOnly != true &&
            OnlineProgram.supports(entry)) {
          await pane.runOnlineProject(projectPath, entry);
        }
        return;
      }
      // 应用内运行时（语言 App 注入）：直接接管输出流。
      final stdout = result?.stdout;
      final stderr = result?.stderr;
      final exitCode = result?.exitCode;
      if (result != null &&
          stdout != null &&
          stderr != null &&
          exitCode != null) {
        final code = await pane.attachOutput(
          title: result.title,
          stdout: stdout,
          stderr: stderr,
          exitCode: exitCode,
          cancel: result.cancel,
          onOutput: _recordProgramOutput,
          onExit: _recordProgramExit,
        );
        if (code == kProgramNotRunExitCode &&
            mounted &&
            pane.mounted &&
            StudioProfile.current?.offlineOnly != true &&
            OnlineProgram.supports(entry)) {
          pane.appendSystem('本地运行时不可用，转入在线运行');
          await pane.runOnlineProject(projectPath, entry);
        }
        unawaited(
          LocalStatsService.instance.recordRun(
            succeeded: code == 0,
            project: projectName,
          ),
        );
        unawaited(
          LocalAuditService.instance.record(
            kind: LocalAuditKind.run,
            action: '运行 ${p.basename(entry)}',
            project: projectName,
            path: entry,
            detail: '退出码 $code',
          ),
        );
        return;
      }
      final managedProcess = result?.managedProcess;
      if (managedProcess != null) {
        pane.attachManagedProcess(
          result!.title,
          managedProcess,
          onOutput: _recordProgramOutput,
          onExit: _recordProgramExit,
        );
        return;
      }
      final process = result?.process;
      if (process != null) {
        pane.attachProcess(
          result!.title,
          process,
          onOutput: _recordProgramOutput,
          onExit: _recordProgramExit,
        );
      }
    } catch (error) {
      if (mounted && pane.mounted) pane.appendSystem('cannot execute: $error');
    } finally {
      if (pane.mounted && preparing) pane.finishPreparation();
      if (mounted) setState(() => _runningProject = false);
    }
  }

  /// Long press on Run: run the file that is active when the gesture fires.
  ///
  /// Validation happens before any save so an invalid or deleted active file
  /// never gets recreated and never falls back to the project entry. A valid
  /// file reuses the same save and runtime routing as [_runProject].
  Future<void> _runActiveFile() async {
    if (_runningProject || _debugger.busy) return;
    final open = _editor.current;
    final reason = await _activeFileRunError(open);
    if (reason != null) {
      setState(() {
        _terminalCreated = true;
        _closeTerminalWhenIdle = false;
        _terminalCollapsed = false;
        _bottomPanel = _BottomPanel.terminal;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      _terminalKey.currentState?.expand();
      _terminalKey.currentState?.appendSystem(reason);
      return;
    }
    await _runProject(entryOverride: p.normalize(p.absolute(open!.path)));
  }

  /// Returns a short English reason when [open] cannot be run directly, or
  /// null when the selected file can be handed to the project runner.
  Future<String?> _activeFileRunError(OpenFile? open) async {
    if (open == null) return 'no active file to run';
    if (open.readOnly) return 'active file is read-only';
    if (_isOrphaned(open)) return 'project folder is no longer available';
    if (!await Directory(open.projectRootPath).exists()) {
      return 'project folder is no longer available';
    }
    final profile = StudioProfile.current;
    final ext = p.extension(open.name).toLowerCase();
    final supported = profile?.supportedFileExtensions ?? const <String>[];
    if (supported.isNotEmpty && !supported.contains(ext)) {
      return '${ext.isEmpty ? 'file' : ext} is not runnable here';
    }
    final root = p.normalize(p.absolute(open.projectRootPath));
    final path = p.normalize(p.absolute(open.path));
    if (!p.isWithin(root, path)) return 'active file is outside the project';
    if (!await File(path).exists()) return 'active file no longer exists';
    if (!await _runSourceWithin(root, path)) {
      return 'active file is outside the project';
    }
    return null;
  }

  Future<bool> _runSourceWithin(String projectPath, String path) async {
    final root = p.normalize(p.absolute(projectPath));
    final source = p.normalize(p.absolute(path));
    if (!p.isWithin(root, source)) return false;
    try {
      // Await every filesystem call: resolving a symlink or stat-ing a type on
      // Windows NTFS / under an antivirus scan stalls the UI isolate, which is
      // exactly the freeze the run button must not cause.
      final physicalRoot = await Directory(root).resolveSymbolicLinks();
      final physicalSource =
          await FileSystemEntity.type(source) == FileSystemEntityType.notFound
          ? p.join(
              await File(source).parent.resolveSymbolicLinks(),
              p.basename(source),
            )
          : await File(source).resolveSymbolicLinks();
      return p.isWithin(physicalRoot, physicalSource);
    } on FileSystemException {
      return false;
    }
  }

  Future<void> _openOnlineTerminal() async {
    setState(() {
      _terminalCreated = true;
      _closeTerminalWhenIdle = false;
      _terminalCollapsed = false;
      _bottomPanel = _BottomPanel.terminal;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (mounted) await _terminalKey.currentState?.showOnline();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _onDebuggerChanged() {
    if (!mounted) return;
    setState(() {});
    final token = _debugger.snapshot?.pauseToken;
    if (token == null || token == _shownPause) return;
    _shownPause = token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _debugger.snapshot?.pauseToken != token) return;
      final frame = _debugger.selectedFrame;
      if (frame?.location != null) unawaited(_debugger.navigate(frame!));
    });
  }

  void _onAnalysisChanged() {
    if (_analysis.pending ||
        ((StudioProfile.current?.productKey ??
                    StudioProductCatalog.qfliStudioKey) ==
                StudioProductCatalog.qfliStudioKey &&
            _analysis.analyzer == null)) {
      return;
    }
    final identity =
        _analysis.unavailableReason ??
        (_analysis.checked ? _analysis.problems : null);
    if (identity == null || identical(identity, _loggedAnalysis)) return;
    _loggedAnalysis = identity;
    final reason = _analysis.unavailableReason;
    _output.append(
      reason == null
          ? '检查 · ${_editor.current?.name ?? ""} · ${_analysis.problems.length} 个问题\n'
          : '检查不可用 · $reason\n',
    );
    for (final problem in _analysis.problems.take(50)) {
      _output.append('${_analysis.location(problem)} · ${problem.message}\n');
    }
    if (_analysis.problems.length > 50) _output.append('其余问题请查看 Problems\n');
  }

  void _recordProgramOutput(String text, bool isError) {
    _output.append('${isError ? "[stderr] " : ""}$text\n');
  }

  void _recordProgramExit(int code) => _output.append('退出码 $code\n');

  /// Tooltip for the Run button.
  ///
  /// The label names the sibling app that owns the entry file's toolchain, so
  /// the user can see where the button will run the project before pressing
  /// it. The name comes from the static target map on purpose: probing here
  /// would start the sibling app in the foreground on every project open,
  /// which reads as a crash to the user. An app this session already found
  /// missing is never named, because the button would then promise a run in an
  /// app that is not installed.
  String get _runButtonTooltip {
    final target = _interopTargetFor(
      _entryFileOf(_editor.current?.projectRootPath ?? widget.project.path),
    );
    final product = target?.productName;
    if (product == null ||
        (_androidSnapshotHandler == null &&
            InteropSiblingMemory.instance.isMissing(target!.language))) {
      return '运行（长按运行当前文件）';
    }
    return '运行（在 $product 中，长按运行当前文件）';
  }

  /// The device app that owns this project's toolchain, or null when none does.
  ///
  /// The entry file decides: a project can hold several files and only one of
  /// them names a toolchain. An entry that matches no receiver must produce no
  /// menu item, because an action that can only fail is worse than none.
  InteropTarget? _interopTargetFor(String? entryFile) {
    if (entryFile == null ||
        (_androidSnapshotHandler == null &&
            StudioProfile.current?.interopRunner == null)) {
      return null;
    }
    return InteropTargets.forEntryFile(entryFile);
  }

  /// Entry file of [projectPath], or null when the project has none.
  String? _entryFileOf(String projectPath) {
    final entry = RunnerService.findEntry(projectPath);
    return entry == null ? null : p.normalize(p.absolute(entry));
  }

  /// The sibling app a normal Run sends [entryFile] to, without asking it.
  ///
  /// The decision is static: the entry file names the toolchain, and the start
  /// call reports a missing app as `app_missing`. No probe runs here on
  /// purpose. The probe is a real ability start: it pulls the sibling app to the
  /// foreground, which pushes Studio into the background, and a background
  /// application may not start another application's UI ability — the run sent
  /// right after the probe was refused with error 201 whenever the sibling app
  /// had not exited yet.
  InteropTarget? _siblingAppFor(String? entryFile) {
    final runner = StudioProfile.current?.interopRunner;
    if (_androidSnapshotHandler == null &&
        (runner == null || !runner.isSupported)) {
      return null;
    }
    final target = _interopTargetFor(entryFile);
    if (target == null) return null;
    if (_androidSnapshotHandler == null &&
        InteropSiblingMemory.instance.isMissing(target.language)) {
      return null;
    }
    return target;
  }

  InteropSnapshotHandler? get _androidSnapshotHandler =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android
      ? widget.androidSnapshotHandler
      : null;

  /// Compiles and runs the open project inside the sibling app that owns the
  /// toolchain, and reports how the dialog ended.
  ///
  /// Legacy missing-app results allow the caller's existing local fallback.
  /// A configured Android host owns the whole gesture and does not fall back.
  /// Both routes show the reported install hint when nothing was installed.
  Future<InteropRunOutcome?> _runInSiblingApp({String? entryOverride}) async {
    final runner = StudioProfile.current?.interopRunner;
    final snapshotHandler = _androidSnapshotHandler;
    if (runner == null && snapshotHandler == null) return null;
    if (_leaving) return null;
    if (_runningProject ||
        _runningFileTool ||
        _debugger.busy ||
        _terminalKey.currentState?.hasRunningWork == true) {
      _showSnack('请先停止当前运行任务');
      return null;
    }
    final active = _editor.current;
    if (active != null && _isOrphaned(active)) {
      _showSnack('项目已从工作区移除，请先通过「另存为…」导出未保存的改动');
      return null;
    }
    final projectPath = active?.projectRootPath ?? widget.project.path;
    if (!await Directory(projectPath).exists()) {
      _showSnack('项目文件夹已不可用（$projectPath）');
      return null;
    }
    if (snapshotHandler == null) {
      // The legacy payload is built from disk, so refuse unsaved buffers.
      final unsaved = _editor.files
          .where((open) => p.equals(open.projectRootPath, projectPath))
          .where((open) => open.dirty)
          .toList();
      if (unsaved.isNotEmpty) {
        _showSnack('请先保存 ${unsaved.length} 个未保存的文件');
        return null;
      }
    }
    final entry = snapshotHandler != null && entryOverride != null
        ? entryOverride
        : _entryFileOf(projectPath);
    final target = _interopTargetFor(entry);
    if (entry == null || target == null) {
      _showSnack('没有支持该项目入口的配套应用');
      return null;
    }
    // An explicit request from the menu runs even without a probe: probing
    // would pull the sibling app to the foreground and get the real start
    // refused with error 201. A missing app is reported by the start itself.
    final InteropRunOutcome? outcome;
    if (snapshotHandler != null) {
      // Capture every selected-project overlay before the first await. The
      // immutable bytes stay tied to this gesture when later edits/tabs change.
      setState(() => _runningProject = true);
      try {
        final snapshot = captureInteropProjectSnapshot(
          projectRoot: projectPath,
          entry: entry,
          openFiles: _editor.files,
        );
        outcome = await snapshotHandler(
          context: context,
          snapshot: snapshot,
          language: target.language,
        );
      } on Object catch (error) {
        final message = String.fromCharCodes(error.toString().runes.take(512));
        _showSnack('跨应用运行失败：$message');
        return null;
      } finally {
        // This latch covers the editor gesture, not native lease ownership.
        if (mounted) setState(() => _runningProject = false);
      }
    } else {
      outcome = await showInteropRunDialog(
        context: context,
        projectRoot: projectPath,
        language: target.language,
        entryFile: entry,
        runner: runner,
      );
    }
    if (!mounted || outcome == null) return null;
    if (outcome.appMissing) {
      _showSnack(outcome.diagnostic ?? '配套应用未安装，无法在本机编译运行。');
      return outcome;
    }
    _output.append(
      '跨应用运行 · ${p.basename(entry)} · ${target.productName} · 退出码 ${outcome.exitCode}\n',
    );
    unawaited(
      LocalStatsService.instance.recordRun(
        succeeded: outcome.exitCode == 0,
        project: active?.ownerProjectName ?? widget.project.name,
      ),
    );
    return outcome;
  }

  bool get _canRunBackground {
    final runner = StudioProfile.current?.backgroundInteropRunner;
    if (!isOhosPlatform || runner == null || !runner.isSupported) {
      return false;
    }
    final entry = _entryFileOf(
      _editor.current?.projectRootPath ?? widget.project.path,
    );
    return entry != null && p.extension(entry).toLowerCase() == '.java';
  }

  /// Explicit experiment: owns a terminal session without changing normal Run.
  Future<void> _runInBackgroundSiblingApp() async {
    final runner = StudioProfile.current?.backgroundInteropRunner;
    if (runner == null || !_canRunBackground) return;
    if (_runningProject ||
        _runningFileTool ||
        _debugger.busy ||
        _terminalKey.currentState?.hasRunningWork == true) {
      _showSnack('请先停止当前运行任务');
      return;
    }
    final active = _editor.current;
    if (active != null && _isOrphaned(active)) {
      _showSnack('项目已移除，请先导出未保存的改动');
      return;
    }
    final projectPath = active?.projectRootPath ?? widget.project.path;
    final entry = _entryFileOf(projectPath);
    if (!await Directory(projectPath).exists() ||
        entry == null ||
        !await _runSourceWithin(projectPath, entry)) {
      _showSnack('项目入口已不可用');
      return;
    }
    bool hasUnsavedFiles() => _editor.files.any(
      (open) => p.equals(open.projectRootPath, projectPath) && open.dirty,
    );
    if (hasUnsavedFiles()) {
      _showSnack('请先保存项目中的文件');
      return;
    }
    setState(() {
      _runningProject = true;
      _terminalCreated = true;
      _closeTerminalWhenIdle = false;
      _terminalCollapsed = false;
      _bottomPanel = _BottomPanel.terminal;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final pane = _terminalKey.currentState;
    if (pane == null) {
      setState(() => _runningProject = false);
      return;
    }
    try {
      if (pane.busy) return;
      pane.showLocal();
      pane.beginPreparation('后台运行（实验）· 无感调用验证中');
      if (hasUnsavedFiles() || (active != null && _isOrphaned(active))) {
        pane.appendSystem('项目或源文件已更改，请确认后重新运行');
        return;
      }
      final run = await runner.run(
        projectRoot: projectPath,
        language: 'java',
        entryFile: entry,
      );
      if (!mounted || !pane.mounted) {
        await run.cancel?.call();
        return;
      }
      pane.finishPreparation();
      final code = await pane.attachOutput(
        title: '后台运行（实验）· ${p.basename(entry)}',
        stdout: run.stdout,
        stderr: run.stderr,
        exitCode: run.exitCode,
        cancel: run.cancel,
        onOutput: _recordProgramOutput,
        onExit: _recordProgramExit,
      );
      unawaited(
        LocalStatsService.instance.recordRun(
          succeeded: code == 0,
          project: active?.ownerProjectName ?? widget.project.name,
        ),
      );
    } catch (error) {
      if (mounted && pane.mounted) pane.appendSystem('后台运行失败：$error');
    } finally {
      if (pane.mounted) pane.finishPreparation();
      if (mounted) setState(() => _runningProject = false);
    }
  }

  /// Runs the project in the online terminal instead of a sibling app.
  ///
  /// The menu keeps this next to the cross-app entry so a user who does not
  /// want the run to leave Studio has one obvious alternative, and so the
  /// normal Run path never looks like it silently changed target.
  Future<void> _runProjectOnline() async {
    if (_runningProject ||
        _runningFileTool ||
        _debugger.busy ||
        _terminalKey.currentState?.hasRunningWork == true) {
      _showSnack('请先停止当前运行任务');
      return;
    }
    final projectPath = _editor.current?.projectRootPath ?? widget.project.path;
    final entry = _entryFileOf(projectPath);
    if (entry == null) {
      _showSnack('未找到可运行的入口文件');
      return;
    }
    setState(() {
      _terminalCreated = true;
      _closeTerminalWhenIdle = false;
      _terminalCollapsed = false;
      _bottomPanel = _BottomPanel.terminal;
    });
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final pane = _terminalKey.currentState;
    if (pane == null) return;
    pane.expand();
    await pane.runOnlineProject(projectPath, entry);
  }

  Future<void> _startDebug(bool stopOnEntry) async {
    final active = _editor.current;
    if (active != null && _isOrphaned(active)) {
      _showSnack('项目已从工作区移除，请先通过「另存为…」导出未保存的改动');
      return;
    }
    if (_runningProject ||
        _runningFileTool ||
        _terminalKey.currentState?.hasRunningWork == true) {
      _showSnack('请先停止当前运行任务');
      return;
    }
    await _debugger.start(stopOnEntry: stopOnEntry);
  }

  void _showPanel(_BottomPanel panel) {
    _terminalKey.currentState?.unfocusInput();
    setState(() {
      _bottomPanel = panel;
      if (panel == _BottomPanel.terminal) {
        _terminalCreated = true;
        _closeTerminalWhenIdle = false;
      }
    });
  }

  Future<void> _stopPreview() {
    final pending = _stoppingPreview;
    if (pending != null) return pending;
    final server = _previewServer;
    if (server == null) return Future<void>.value();
    return _stoppingPreview = () async {
      try {
        await server.stop();
        if (identical(_previewServer, server)) {
          await _debugSub?.cancel();
          _debugSub = null;
          _previewServer = null;
        }
        if (mounted) setState(() {});
      } finally {
        _stoppingPreview = null;
      }
    }();
  }

  Widget _buildActivityPanel() {
    void close() => _showPanel(_BottomPanel.none);
    return switch (_bottomPanel) {
      _BottomPanel.debug => EditorDebugPanel(
        debug: _debugger,
        runBusy:
            _runningProject ||
            _runningFileTool ||
            _terminalKey.currentState?.hasRunningWork == true,
        onStart: _startDebug,
        onClose: close,
      ),
      _BottomPanel.output => EditorOutputPanel(
        output: _output,
        debug: _debugger,
        onClose: close,
      ),
      _BottomPanel.debugConsole => EditorDebugConsolePanel(
        previewConsole: _previewConsole,
        debug: _debugger,
        onClose: close,
      ),
      _BottomPanel.ports => EditorPortsPanel(
        preview: _previewServer,
        onStop: _stopPreview,
        onClose: close,
      ),
      _ => const SizedBox.shrink(),
    };
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= _wideBreakpoint;
    final wideAgentPane =
        layoutOf(MediaQuery.sizeOf(context).width) == WorkbenchLayout.wide;
    // 窄屏用原撤销按钮的位置切换面板。
    // 标题保留原宽度。
    final undoInMenu = _largeScreen != null || (_agentHost != null && !wide);
    final editorVisible = wideAgentPane || !_agentPanelActive;
    final focusMode = _inlineFocusDocuments.contains(_editor.current);
    final sidebarVisible = !focusMode && (_explorerVisible ?? false);
    // Android 的窗口铺到屏幕底边，导航条会压住最后一屏内容，由编辑器自己让位。
    final bottomInset = EditorBottomInset.insetOf(context);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Shortcuts(
      shortcuts: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            const SaveIntent(),
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true):
            const SaveIntent(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            const FindIntent(),
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            const FindIntent(),
        const SingleActivator(LogicalKeyboardKey.keyG, control: true):
            const GotoLineIntent(),
        const SingleActivator(LogicalKeyboardKey.keyI, control: true):
            const FormatIntent(),
        const SingleActivator(LogicalKeyboardKey.keyG, meta: true):
            const GotoLineIntent(),
        const SingleActivator(LogicalKeyboardKey.keyI, meta: true):
            const FormatIntent(),
        const SingleActivator(LogicalKeyboardKey.backquote, control: true):
            const _EditorCommandIntent(_EditorCommand.terminal),
        const SingleActivator(LogicalKeyboardKey.backquote, meta: true):
            const _EditorCommandIntent(_EditorCommand.terminal),
        if (!_terminalInputHasFocus) ...{
          const SingleActivator(LogicalKeyboardKey.keyJ, control: true):
              const _EditorCommandIntent(_EditorCommand.bottomPanel),
          const SingleActivator(LogicalKeyboardKey.keyJ, meta: true):
              const _EditorCommandIntent(_EditorCommand.bottomPanel),
          if (_agentHost != null) ...{
            const SingleActivator(LogicalKeyboardKey.keyL, control: true):
                const _EditorCommandIntent(_EditorCommand.agent),
            const SingleActivator(LogicalKeyboardKey.keyL, meta: true):
                const _EditorCommandIntent(_EditorCommand.agent),
          },
          const SingleActivator(LogicalKeyboardKey.keyW, control: true):
              const _EditorCommandIntent(_EditorCommand.closeTab),
          const SingleActivator(LogicalKeyboardKey.keyW, meta: true):
              const _EditorCommandIntent(_EditorCommand.closeTab),
        },
        const SingleActivator(LogicalKeyboardKey.tab, control: true):
            const _EditorCommandIntent(_EditorCommand.nextTab),
        const SingleActivator(
          LogicalKeyboardKey.tab,
          control: true,
          shift: true,
        ): const _EditorCommandIntent(
          _EditorCommand.previousTab,
        ),
        const SingleActivator(LogicalKeyboardKey.tab, meta: true):
            const _EditorCommandIntent(_EditorCommand.nextTab),
        const SingleActivator(LogicalKeyboardKey.tab, meta: true, shift: true):
            const _EditorCommandIntent(_EditorCommand.previousTab),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            const _EditorCommandIntent(_EditorCommand.newFile),
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
            const _EditorCommandIntent(_EditorCommand.newFile),
        const SingleActivator(LogicalKeyboardKey.f5):
            const _EditorCommandIntent(_EditorCommand.run),
      },
      child: Actions(
        actions: {
          _EditorCommandIntent: CallbackAction<_EditorCommandIntent>(
            onInvoke: (intent) {
              _invokeEditorCommand(intent.command);
              return null;
            },
          ),
          SaveIntent: CallbackAction<SaveIntent>(
            onInvoke: (_) {
              _saveCurrent();
              return null;
            },
          ),
          FindIntent: CallbackAction<FindIntent>(
            onInvoke: (_) {
              _openFind();
              return null;
            },
          ),
          GotoLineIntent: CallbackAction<GotoLineIntent>(
            onInvoke: (_) {
              _showGotoLineDialog();
              return null;
            },
          ),
          FormatIntent: CallbackAction<FormatIntent>(
            onInvoke: (_) {
              _formatCurrent();
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            key: _scaffoldKey,
            backgroundColor: _embeddedSurfaceColor(context),
            drawerScrimColor: scheme.surface,
            appBar: focusMode
                ? null
                : (_largeScreen != null || widget.embedded)
                ? PreferredSize(
                    preferredSize: Size.fromHeight(
                      LargeScreenScope.isDesktop(context) ? 40 : 48,
                    ),
                    child: _isMobileEmbedded && _largeScreen == null
                        ? _buildPhoneEmbeddedHeader(
                            editorVisible: editorVisible,
                          )
                        : ListenableBuilder(
                            listenable: _editor,
                            builder: (context, _) =>
                                _buildWorkbenchHeader(context),
                          ),
                  )
                : PreferredSize(
                    preferredSize: const Size.fromHeight(kToolbarHeight),
                    child: SelectionToolbarScope(
                      editor: _editor,
                      controllerBuilder: () => _editor.current?.controller,
                      builder: (context, controller) {
                        // 选区非空时 leading / actions 必须传 null：AppBar 的 leading
                        // 槽位是定宽的，换成 0 宽的 widget 仍会占 56px。两者归零加上
                        // titleSpacing: 0，title 槽位才等于屏幕宽度。
                        final hasSelection =
                            editorVisible &&
                            controller != null &&
                            !controller.selection.isCollapsed &&
                            controller.selectedText.isNotEmpty;
                        final selected =
                            editorVisible &&
                                (hasSelection || _pasteToolbarVisible)
                            ? controller
                            : null;
                        final inlineOpen = _editor.current;
                        final inlineEditor = _inlineDocumentFor(inlineOpen);
                        final inlineActions =
                            inlineEditor?.actions ??
                            const <InlineDocumentAction>[];
                        final inlineMenu =
                            inlineEditor?.menuActions ??
                            const <InlineDocumentAction>[];
                        return AppBar(
                          backgroundColor: selected != null
                              ? scheme.surfaceContainerHigh
                              : null,
                          systemOverlayStyle: selected != null
                              ? SystemUiOverlayStyle(
                                  statusBarColor: scheme.surfaceContainerHigh,
                                  statusBarIconBrightness:
                                      scheme.brightness == Brightness.dark
                                      ? Brightness.light
                                      : Brightness.dark,
                                  statusBarBrightness: scheme.brightness,
                                )
                              : null,
                          leading: selected != null || _largeScreen != null
                              ? null
                              : IconButton(
                                  tooltip: sidebarVisible ? '收起文件树' : '打开文件树',
                                  onPressed: _toggleExplorer,
                                  icon: const Icon(Icons.menu),
                                ),
                          automaticallyImplyLeading: false,
                          titleSpacing: 0,
                          title: selected != null
                              ? SelectionToolbarBar(
                                  controller: selected,
                                  pasteOnly: !hasSelection,
                                  onDismiss: _pasteToolbarVisible
                                      ? () => setState(
                                          () => _pasteToolbarVisible = false,
                                        )
                                      : null,
                                )
                              : _buildProjectTitle(context, scheme),
                          actions: selected != null
                              ? null
                              : [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (_agentHost case final host?)
                                        AgentEntryButton(
                                          host: host,
                                          active: _agentPanelActive,
                                          switchesPane: !wideAgentPane,
                                          onPressed: _toggleAgentPanel,
                                          shortcut: _largeScreen == null
                                              ? null
                                              : shortcutLabel('Ctrl+L'),
                                        ),
                                      if (_largeScreen == null &&
                                          widget.onMinimize != null)
                                        IconButton(
                                          tooltip: '暂时收起编辑器',
                                          onPressed: widget.onMinimize,
                                          icon: const Icon(Icons.minimize),
                                        ),
                                      if (!undoInMenu)
                                        IconButton(
                                          tooltip: '撤销 (Ctrl+Z)',
                                          onPressed: _editor.current == null
                                              ? null
                                              : _undoCurrent,
                                          icon: const Icon(Icons.undo),
                                        ),
                                      if (inlineEditor != null)
                                        for (final action in inlineActions)
                                          IconButton(
                                            key: ValueKey(
                                              'inline-action-${action.id}',
                                            ),
                                            tooltip: action.label,
                                            onPressed: action.enabled
                                                ? () => unawaited(
                                                    _invokeInlineDocumentAction(
                                                      inlineOpen!,
                                                      action,
                                                    ),
                                                  )
                                                : null,
                                            icon: Icon(action.icon),
                                          )
                                      else if (_hasDocumentTool(
                                        _editor.current,
                                      ))
                                        IconButton(
                                          tooltip: '编辑与预览',
                                          onPressed: _openContentTool,
                                          icon: const Icon(
                                            Icons.chrome_reader_mode_outlined,
                                          ),
                                        )
                                      else
                                        // One gesture owner: a normal tap runs the
                                        // configured project entry, a long press runs
                                        // the file that is active when it fires.
                                        Tooltip(
                                          message: _largeScreen == null
                                              ? _runButtonTooltip
                                              : '$_runButtonTooltip (${shortcutLabel('F5')})',
                                          child: Semantics(
                                            button: true,
                                            enabled:
                                                !_runningProject &&
                                                !_debugger.busy,
                                            child: InkResponse(
                                              onTap:
                                                  _runningProject ||
                                                      _debugger.busy
                                                  ? null
                                                  : _runProject,
                                              onLongPress:
                                                  _runningProject ||
                                                      _debugger.busy
                                                  ? null
                                                  : _runActiveFile,
                                              canRequestFocus:
                                                  !_runningProject &&
                                                  !_debugger.busy,
                                              radius: 24,
                                              child: SizedBox.square(
                                                dimension:
                                                    kMinInteractiveDimension,
                                                child: Icon(
                                                  Icons.play_arrow,
                                                  color:
                                                      _runningProject ||
                                                          _debugger.busy
                                                      ? Theme.of(
                                                          context,
                                                        ).disabledColor
                                                      : null,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      PopupMenuButton<String>(
                                        tooltip: '更多',
                                        icon: const Icon(Icons.more_vert),
                                        onSelected: (value) {
                                          if (value.startsWith('inline:')) {
                                            final id = value.substring(7);
                                            for (final action in inlineMenu) {
                                              if (action.id == id &&
                                                  inlineOpen != null) {
                                                unawaited(
                                                  _invokeInlineDocumentAction(
                                                    inlineOpen,
                                                    action,
                                                  ),
                                                );
                                                break;
                                              }
                                            }
                                            return;
                                          }
                                          if (value.startsWith('file_tool:')) {
                                            unawaited(
                                              _runEditorTool(
                                                value.substring(10),
                                              ),
                                            );
                                            return;
                                          }
                                          if (value.startsWith('workbench:')) {
                                            final id = value.substring(10);
                                            for (final action
                                                in _workbenchMenuActions(
                                                  context,
                                                )) {
                                              if (action.id == id) {
                                                action.onPressed?.call();
                                                break;
                                              }
                                            }
                                            return;
                                          }
                                          if (value.startsWith('quick:')) {
                                            final id = value.substring(6);
                                            for (final action
                                                in _quickBarFallbackActions(
                                                  context,
                                                )) {
                                              if (action.id == id) {
                                                action.onPressed?.call();
                                                break;
                                              }
                                            }
                                            return;
                                          }
                                          switch (value) {
                                            case 'recover_orphan':
                                              unawaited(_recoverOrphanedFile());
                                            case 'interop_run':
                                              unawaited(_runInSiblingApp());
                                            case 'interop_background_run':
                                              unawaited(
                                                _runInBackgroundSiblingApp(),
                                              );
                                            case 'run_online':
                                              unawaited(_runProjectOnline());
                                          }
                                        },
                                        itemBuilder: (context) => [
                                          if (_largeScreen != null) ...[
                                            for (final action
                                                in _workbenchMenuActions(
                                                  context,
                                                ))
                                              PopupMenuItem<String>(
                                                key: ValueKey(
                                                  'workbench-menu-${action.id}',
                                                ),
                                                value: 'workbench:${action.id}',
                                                enabled:
                                                    action.onPressed != null,
                                                child: Row(
                                                  children: [
                                                    Icon(action.icon, size: 20),
                                                    const SizedBox(width: 12),
                                                    Flexible(
                                                      child: Text(
                                                        action.tooltip,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            const PopupMenuDivider(),
                                          ],
                                          for (final action in inlineMenu)
                                            PopupMenuItem<String>(
                                              key: ValueKey(
                                                'inline-menu-${action.id}',
                                              ),
                                              value: 'inline:${action.id}',
                                              enabled: action.enabled,
                                              child: Row(
                                                children: [
                                                  Icon(action.icon, size: 20),
                                                  const SizedBox(width: 12),
                                                  Flexible(
                                                    child: Text(action.label),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (inlineMenu.isNotEmpty)
                                            const PopupMenuDivider(),
                                          for (final tool
                                              in StudioProfile
                                                      .current
                                                      ?.editorFileTools ??
                                                  const <EditorFileTool>[])
                                            if (tool.extensions.contains(
                                              p
                                                  .extension(
                                                    _editor.current?.name ?? '',
                                                  )
                                                  .toLowerCase(),
                                            ))
                                              PopupMenuItem(
                                                value: 'file_tool:${tool.id}',
                                                enabled:
                                                    !_runningFileTool &&
                                                    _editor.current?.readOnly !=
                                                        true,
                                                child: Row(
                                                  children: [
                                                    Icon(tool.icon, size: 20),
                                                    const SizedBox(width: 12),
                                                    Flexible(
                                                      child: Text(tool.label),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          if (_editor.current != null &&
                                              _isOrphaned(_editor.current!))
                                            const PopupMenuItem(
                                              value: 'recover_orphan',
                                              child: Row(
                                                children: [
                                                  Icon(
                                                    Icons.save_as_outlined,
                                                    size: 20,
                                                  ),
                                                  SizedBox(width: 12),
                                                  Flexible(
                                                    child: Text('另存为…（项目不可用）'),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (_canRunBackground)
                                            PopupMenuItem(
                                              value: 'interop_background_run',
                                              enabled:
                                                  !_runningProject &&
                                                  !_runningFileTool &&
                                                  !_debugger.busy &&
                                                  _terminalKey
                                                          .currentState
                                                          ?.hasRunningWork !=
                                                      true,
                                              child: const Row(
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .notifications_outlined,
                                                    size: 20,
                                                  ),
                                                  SizedBox(width: 12),
                                                  Flexible(
                                                    child: Text('后台运行（实验）'),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (_interopTargetFor(
                                                _entryFileOf(
                                                  _editor
                                                          .current
                                                          ?.projectRootPath ??
                                                      widget.project.path,
                                                ),
                                              )
                                              case final interopTarget?)
                                            PopupMenuItem(
                                              value: 'interop_run',
                                              enabled:
                                                  !_runningProject &&
                                                  !_debugger.busy,
                                              child: Row(
                                                children: [
                                                  const Icon(
                                                    Icons
                                                        .developer_board_outlined,
                                                    size: 20,
                                                  ),
                                                  const SizedBox(width: 12),
                                                  Flexible(
                                                    child: Text(
                                                      '运行（${interopTarget.productName}）',
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          if (_interopTargetFor(
                                                _entryFileOf(
                                                  _editor
                                                          .current
                                                          ?.projectRootPath ??
                                                      widget.project.path,
                                                ),
                                              ) !=
                                              null)
                                            PopupMenuItem(
                                              value: 'run_online',
                                              enabled:
                                                  !_runningProject &&
                                                  !_debugger.busy &&
                                                  StudioProfile
                                                          .current
                                                          ?.offlineOnly !=
                                                      true,
                                              child: const Row(
                                                children: [
                                                  Icon(
                                                    Icons.cloud_outlined,
                                                    size: 20,
                                                  ),
                                                  SizedBox(width: 12),
                                                  Flexible(
                                                    child: Text('改用在线终端运行'),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          // 矮窗口下快捷栏让位，这一批动作回到菜单，一个都不丢。
                                          if (_largeScreen == null &&
                                              !focusMode &&
                                              !_quickBarFits(context)) ...[
                                            const PopupMenuDivider(),
                                            for (final action
                                                in _quickBarFallbackActions(
                                                  context,
                                                ))
                                              PopupMenuItem<String>(
                                                key: ValueKey(
                                                  'quick-fallback-${action.id}',
                                                ),
                                                value: 'quick:${action.id}',
                                                child: Row(
                                                  children: [
                                                    Icon(action.icon, size: 20),
                                                    const SizedBox(width: 12),
                                                    Flexible(
                                                      child: Text(
                                                        action.tooltip,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ],
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                  ),
                                ],
                        );
                      },
                    ),
                  ),
            // A phone on its side is wide too, but has no sidebar here.
            drawer:
                (wide && !_isMobileEmbedded) ||
                    focusMode ||
                    _usesDesktopWorkbenchChrome
                ? null
                : Drawer(
                    width: _sidebarWidth + _cardMargin * 2,
                    elevation: 0,
                    shape: const RoundedRectangleBorder(),
                    backgroundColor: scheme.surface,
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.all(_cardMargin),
                        child: _buildSidebar(
                          context,
                          onFileOpened: _onTreeFileOpened,
                        ),
                      ),
                    ),
                  ),
            body: LayoutBuilder(
              builder: (context, constraints) {
                final bodyHeight = constraints.maxHeight;
                final collapsedPanelHeight =
                    bodyHeight < TerminalPanelMetrics.collapsedTotalHeight
                    ? bodyHeight
                    : TerminalPanelMetrics.collapsedTotalHeight;
                // Leave a usable editor area: never let the panel exceed 70%, and
                // never compress the editor body below its minimum so the code
                // view can still lay out (re_editor asserts on a zero height).
                const minEditorHeight = 140.0;
                final seventyPercent = (bodyHeight * 0.7).toDouble();
                final heightLimited = bodyHeight - minEditorHeight;
                final ceiling = seventyPercent < heightLimited
                    ? seventyPercent
                    : heightLimited;
                final maxPanelHeight = ceiling
                    .clamp(collapsedPanelHeight, bodyHeight)
                    .toDouble();
                // The AI panel keeps its own pre-existing geometry: a 36 px
                // collapsed header and its original 112 px compact threshold,
                // independent of the terminal's metrics.
                const aiCollapsedHeight = 36.0;
                final aiCompact = maxPanelHeight < 112;
                // The terminal is compact (header only) when the viewport cannot
                // offer at least its minimum expanded height.
                final compactByHeight =
                    maxPanelHeight < TerminalPanelMetrics.minExpandedHeight;
                // Protection: never collapse to the header-only layout while the
                // prompt input holds focus.
                //
                // Opening the soft keyboard shrinks the body, which can push
                // `maxPanelHeight` under the threshold. Collapsing then would
                // hide the very input the user is typing into behind the
                // keyboard — a visible, focused, zero-height field. Skipping the
                // compact state instead compresses the transcript (and the
                // editor), so the prompt row always stays on screen.
                //
                // This is a direct statement of the invariant ("a focused input
                // must never be hidden") and therefore safer than recomputing
                // the threshold from a keyboard-free height, which only works if
                // the inset accounting stays in sync with the Scaffold's.
                final compactPanel = compactByHeight && !_terminalInputHasFocus;
                // While dragging, the displayed height follows the raw gesture;
                // otherwise it is the preserved preference clamped to the
                // current viewport.
                final effectivePreferred =
                    _terminalDragHeight ?? _terminalHeight;
                // The lower bound must never exceed the upper one: with the
                // keyboard up, `maxPanelHeight` can fall below the preferred
                // minimum (that is exactly the case the protection above keeps
                // non-compact). Clamping to an inverted range throws, so the
                // floor collapses to `maxPanelHeight` in that window and the
                // prompt row simply gets whatever height remains.
                final minPanelHeight =
                    maxPanelHeight < TerminalPanelMetrics.minExpandedHeight
                    ? maxPanelHeight
                    : TerminalPanelMetrics.minExpandedHeight;
                final terminalPanelHeight = _terminalCollapsed || compactPanel
                    ? collapsedPanelHeight
                    : effectivePreferred
                          .clamp(minPanelHeight, maxPanelHeight)
                          .toDouble();
                final aiPanelHeight = _aiCollapsed || aiCompact
                    ? aiCollapsedHeight
                    : 320.0.clamp(aiCollapsedHeight, maxPanelHeight).toDouble();
                return ListenableBuilder(
                  listenable: _editor,
                  builder: (context, _) {
                    _syncTabControllerIfNeeded();
                    // Wide layout: the file tree owns one horizontal slot and the
                    // full body height, and the editor's bottom panels live
                    // inside the right-hand column. A panel therefore cannot
                    // stretch underneath the sidebar.
                    //
                    // The plain `Column` below does not need overflow handling:
                    // every panel height is clamped to `maxPanelHeight`, which
                    // already reserves `minEditorHeight` for the editor, and at
                    // most one panel is visible at a time. The terminal stays
                    // `Offstage` while another panel is selected, and the rest
                    // are keyed off `_bottomPanel`.
                    final layout = layoutOf(MediaQuery.sizeOf(context).width);
                    final hasWorkbenchChrome =
                        _largeScreen != null || widget.embedded;
                    final agentHost = _agentHost;
                    final agentEnabled = agentHost != null && !focusMode;
                    final agentCollapsed =
                        agentHost?.state.agentPaneCollapsed ?? true;
                    final agentVisible =
                        agentEnabled &&
                        (layout == WorkbenchLayout.wide
                            ? !agentCollapsed
                            : agentHost.state.mainPane == MainPane.agent);
                    // Keep the preference while fitting a center narrowed by
                    // the shell sidebar. The source view must retain room.
                    final agentWidth = !hasWorkbenchChrome
                        ? Breakpoints.agentPaneWidth
                        : _agentPaneWidth.clamp(
                            0.0,
                            (constraints.maxWidth - 240).clamp(
                              _agentSeparatorWidth,
                              720.0,
                            ),
                          );
                    final agentPane = agentEnabled
                        ? _buildAgentPane(agentHost, active: agentVisible)
                        : null;
                    final body = Row(
                      key: const ValueKey('editor-body-wide'),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (wide &&
                            !focusMode &&
                            _largeScreen == null &&
                            !widget.embedded)
                          ClipRect(
                            child: AnimatedAlign(
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.centerLeft,
                              widthFactor: sidebarVisible ? 1.0 : 0.0,
                              child: Padding(
                                padding: const EdgeInsets.all(_cardMargin),
                                child: SizedBox(
                                  key: const ValueKey('editor-sidebar-slot'),
                                  width: _sidebarWidth,
                                  child: _buildSidebar(
                                    context,
                                    onFileOpened: _onTreeFileOpened,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Expanded(
                          child: Listener(
                            behavior: HitTestBehavior.translucent,
                            onPointerDown: (_) => _focusEditorPane(),
                            child: KeyedSubtree(
                              key: _editorColumnKey,
                              child: Column(
                                key: const ValueKey('editor-right-column'),
                                children: [
                                  Expanded(
                                    child: _buildEditorArea(
                                      context,
                                      keyboardOpen: keyboardOpen,
                                    ),
                                  ),
                                  if (_terminalCreated)
                                    Offstage(
                                      // Hide the terminal entirely when the body
                                      // cannot host both a useful terminal and the
                                      // editor's minimum, so the code view never
                                      // collapses to zero height.
                                      //
                                      // Never while the prompt holds focus: hiding
                                      // it would detach the caret's element and
                                      // close the keyboard the user is typing on.
                                      // In that window the editor gives up height
                                      // instead (the `Expanded` above shrinks),
                                      // which is the lesser loss.
                                      offstage:
                                          _bottomPanel !=
                                              _BottomPanel.terminal ||
                                          (!_terminalInputHasFocus &&
                                              bodyHeight -
                                                      (bodyHeight <
                                                              TerminalPanelMetrics
                                                                  .collapsedTotalHeight
                                                          ? bodyHeight
                                                          : TerminalPanelMetrics
                                                                .collapsedTotalHeight) <
                                                  minEditorHeight),
                                      child: _buildTerminalPanel(
                                        terminalPanelHeight:
                                            terminalPanelHeight,
                                        maxPanelHeight: maxPanelHeight,
                                        collapsedPanelHeight:
                                            collapsedPanelHeight,
                                        compactPanel: compactPanel,
                                      ),
                                    ),
                                  if ({
                                        _BottomPanel.debug,
                                        _BottomPanel.output,
                                        _BottomPanel.debugConsole,
                                        _BottomPanel.ports,
                                      }.contains(_bottomPanel) &&
                                      bodyHeight >= minEditorHeight + 96)
                                    SizedBox(
                                      height: maxPanelHeight
                                          .clamp(96.0, 300.0)
                                          .toDouble(),
                                      child: _buildActivityPanel(),
                                    ),
                                  if (_bottomPanel == _BottomPanel.problems &&
                                      bodyHeight >= minEditorHeight + 48)
                                    SizedBox(
                                      height: maxPanelHeight
                                          .clamp(48.0, 240.0)
                                          .toDouble(),
                                      child: EditorProblemsPanel(
                                        analysis: _analysis,
                                        onClose: () => setState(
                                          () =>
                                              _bottomPanel = _BottomPanel.none,
                                        ),
                                      ),
                                    ),
                                  if (_bottomPanel == _BottomPanel.ai &&
                                      bodyHeight >= 36)
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      height: aiPanelHeight,
                                      child: AiPanel(
                                        projectPath: widget.project.path,
                                        projectName: widget.project.name,
                                        language: widget.project.language,
                                        settings: widget.settings,
                                        auth: widget.auth,
                                        compact: aiCompact,
                                        onCollapseChanged: (collapsed) {
                                          if (mounted) {
                                            setState(
                                              () => _aiCollapsed = collapsed,
                                            );
                                          }
                                        },
                                        onClose: () {
                                          if (mounted) {
                                            setState(() {
                                              _bottomPanel = _BottomPanel.none;
                                              _aiCollapsed = false;
                                            });
                                          }
                                        },
                                        onFileCreated: (path) {
                                          _editor.openPath(path);
                                        },
                                        // 只有来自配对电脑的项目才给同步入口：普通
                                        // 本地项目与云端项目都不该看到指向电脑的按钮。
                                        // 产品开关（deviceSyncEnabled）由 AiPanel 自己再把一道。
                                        onDeviceSync:
                                            DeviceSyncLauncher.canSync(
                                              widget.project,
                                            )
                                            ? _syncFromComputer
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (agentEnabled && layout == WorkbenchLayout.wide) ...[
                          if (hasWorkbenchChrome && !agentCollapsed)
                            _buildAgentResizeHandle(context, agentWidth),
                          SizedBox(
                            key: const ValueKey('workbench-agent-pane'),
                            width: agentCollapsed
                                ? (!hasWorkbenchChrome ? _agentRailWidth : 0)
                                : (!hasWorkbenchChrome
                                      ? Breakpoints.agentPaneWidth
                                      : agentWidth - _agentSeparatorWidth),
                            child: Listener(
                              behavior: HitTestBehavior.translucent,
                              onPointerDown: (_) => _focusAgentPane(),
                              child: _buildAgentDockStack(
                                agentHost,
                                collapsed: agentCollapsed,
                                pane: agentPane,
                                width: agentWidth,
                              ),
                            ),
                          ),
                        ],
                      ],
                    );
                    // 矮窗口下先让出可选镶边：顶栏 56 之后已经不够编辑器的最小高度时，
                    // 快捷栏整个不画（与标签栏、符号栏、状态栏的让位规则一致）。
                    // 25 dp 的条要的就是 25 dp，不再按 36 dp 留位置。
                    final showQuickBar =
                        !_usesDesktopWorkbenchChrome &&
                        !focusMode &&
                        !keyboardOpen &&
                        bodyHeight >=
                            minEditorHeight +
                                (_isMobileEmbedded
                                    ? EditorQuickBar.touchHeight
                                    : EditorQuickBar.height) +
                                _quickBarSlack;
                    final pane = agentEnabled && layout != WorkbenchLayout.wide
                        ? AgentPaneSwitcher(
                            state: agentHost.state,
                            editor: body,
                            agent: agentPane!,
                          )
                        : body;
                    // 快捷栏在顶栏与标签栏之间；Body 铺到屏幕底边，Android 的
                    // 导航条由 EditorBottomInset 让开，终端面板、输入卡片和底部
                    // 面板跟着一起上移。
                    //
                    // 嵌在手机项目页里时，快捷栏放到最底下；Agent 的那几个动作
                    // 在上面那一行，占文件标签的位置。
                    return EditorBottomInset(
                      inset: bottomInset,
                      child: Column(
                        key: const ValueKey('editor-pane-with-quick-bar'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (showQuickBar && !_isMobileEmbedded)
                            _buildQuickBar(context),
                          Expanded(
                            key: const ValueKey('editor-pane-body'),
                            child: pane,
                          ),
                          if (showQuickBar &&
                              _isMobileEmbedded &&
                              !_quickBarAgentMode)
                            _buildQuickBar(context),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 防止在 build 外的监听回调中漏同步（不在 build 期间 setState）。
  void _syncTabControllerIfNeeded() {
    final count = _editor.files.length;
    if (_tabController == null && count > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tabController == null && _editor.files.isNotEmpty) {
          _syncTabController();
        }
      });
    }
  }

  /// The embedded terminal panel. Owns the authoritative collapsed state and
  /// the continuous resize gesture. Height animation is disabled while the user
  /// is actively dragging so the panel tracks the pointer without lag.
  Widget _buildTerminalPanel({
    required double terminalPanelHeight,
    required double maxPanelHeight,
    required double collapsedPanelHeight,
    required bool compactPanel,
  }) {
    final pane = TerminalPane(
      key: _terminalKey,
      workingDirectory: widget.project.path,
      auth: widget.auth,
      projectLanguage: widget.project.language,
      onlineEnabled: StudioProfile.current?.offlineOnly != true,
      executionBlocked: _debugger.busy || _runningFileTool,
      isExecutionBlocked: () => _debugger.busy || _runningFileTool,
      onRunningWorkChanged: (running) {
        if (!mounted) return;
        setState(() {
          if (!running && _closeTerminalWhenIdle) {
            _terminalCreated = false;
            _closeTerminalWhenIdle = false;
          }
        });
      },
      compact: compactPanel,
      collapsed: _terminalCollapsed,
      onCollapseChanged: (collapsed) {
        if (!mounted) return;
        setState(() {
          _terminalCollapsed = collapsed;
          if (!collapsed) {
            // A fresh expand carries the last user-preferred height back in.
            _terminalDragHeight = null;
          }
        });
      },
      onResizeStart: () {
        if (!mounted) return;
        setState(() {
          _draggingTerminal = true;
          _terminalDragAnchor = _terminalCollapsed
              ? collapsedPanelHeight
              : terminalPanelHeight;
          _terminalDragTotal = _terminalDragAnchor;
          _terminalDragHeight = _terminalDragAnchor;
          // A resize gesture must not pop the soft keyboard.
          _terminalKey.currentState?.unfocusInput();
        });
      },
      onResizeDelta: (delta) {
        if (!mounted) return;
        setState(() {
          // Accumulate the raw displacement unclamped so many small steps can
          // cross the collapse threshold or grow past the minimum.
          final anchor = _terminalDragAnchor > 0
              ? _terminalDragAnchor
              : (_terminalCollapsed
                    ? collapsedPanelHeight
                    : terminalPanelHeight);
          _terminalDragAnchor = anchor;
          _terminalDragTotal += delta;
          final next = _terminalDragTotal;
          if (next < TerminalPanelMetrics.collapseThreshold) {
            // Below the threshold the panel is collapsed to its header.
            _terminalCollapsed = true;
            _terminalDragHeight = collapsedPanelHeight;
            return;
          }
          _terminalCollapsed = false;
          final minExpanded =
              maxPanelHeight < TerminalPanelMetrics.minExpandedHeight
              ? maxPanelHeight
              : TerminalPanelMetrics.minExpandedHeight;
          // Clamp only the displayed drag height; the raw total keeps moving so
          // a drag can continue through the clamped band without stalling.
          _terminalDragHeight = next
              .clamp(minExpanded, maxPanelHeight)
              .toDouble();
        });
      },
      onResizeEnd: () {
        if (!mounted) return;
        setState(() {
          _draggingTerminal = false;
          // Commit the final expanded height as the preserved preference; a
          // collapsed end keeps the previous preferred height intact.
          final committed = _terminalDragHeight;
          if (!_terminalCollapsed && committed != null) {
            _terminalHeight = committed;
          }
          _terminalDragHeight = null;
        });
      },
      // Touching the terminal re-opens it and puts the caret in the prompt.
      // Expand first: the editor owns `_terminalCollapsed`, and focusing an
      // input that is still collapsed (zero height) would be lost.
      onActivated: () {
        EditorPageDiag.diag(
          'EditorPage.onActivated collapsed-before=$_terminalCollapsed '
          'visible=$_terminalVisible focusBefore='
          '${FocusManager.instance.primaryFocus?.debugLabel}',
        );
        if (!mounted) return;
        final needsExpand = _terminalCollapsed;
        if (!needsExpand) {
          // Already open: just make sure the caret is in the prompt.
          _terminalKey.currentState?.requestInputFocus();
          return;
        }
        setState(() {
          _terminalCollapsed = false;
          // A fresh expand carries the last user-preferred height back in.
          _terminalDragHeight = null;
        });
        // Focus after the expanded layout is on screen, otherwise the focus
        // request lands on a zero-height input and is dropped.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _terminalKey.currentState?.requestInputFocus();
        });
      },
      // Track the prompt's focus so `build` can refuse to collapse the panel to
      // its header-only layout while the user is typing.
      onInputFocusChanged: (focused) {
        if (!mounted || focused == _terminalInputHasFocus) return;
        setState(() => _terminalInputHasFocus = focused);
      },
      onClose: () {
        if (mounted) {
          final busy = _terminalKey.currentState?.hasRunningWork == true;
          setState(() {
            _bottomPanel = _BottomPanel.none;
            _terminalCollapsed = false;
            _terminalCreated = busy;
            _closeTerminalWhenIdle = busy;
            _terminalDragHeight = null;
            _draggingTerminal = false;
            _terminalInputHasFocus = false;
          });
        }
      },
    );

    // During an active drag (or once collapsed to the header), skip the height
    // animation entirely so the panel follows the pointer without a 150ms lag.
    // Skip the height animation when dragging, collapsed, or compact: an
    // animated transition through a tiny height briefly starves the editor body
    // (re_editor asserts on a zero-height line-number column).
    //
    // Also skip it while the prompt holds focus: the keyboard is then shrinking
    // the body every frame, and animating the panel toward its new height would
    // transiently overshoot the available space and overflow the body Column.
    if (_draggingTerminal ||
        _terminalCollapsed ||
        compactPanel ||
        _terminalInputHasFocus) {
      return SizedBox(height: terminalPanelHeight, child: pane);
    }
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      height: terminalPanelHeight,
      child: pane,
    );
  }

  bool _sharingArchive = false;

  Future<void> _shareArchiveEntry(Project owner, String path) async {
    if (_sharingArchive) return;
    _sharingArchive = true;
    final labels = StudioLocalizations.of(context);
    final auth = widget.auth;
    final token = auth.token;
    final accountId = auth.user?.id;
    var invalidated = false;
    void authChanged() => invalidated = true;
    if (owner.isCloud) auth.addListener(authChanged);
    bool current() =>
        mounted &&
        (!owner.isCloud ||
            !invalidated && auth.token == token && auth.user?.id == accountId);
    final actions = owner.isCloud
        ? CloudProjectActions(auth: auth, store: widget.store)
        : null;
    try {
      final result = await ArchiveShareService.shareSelection(
        owner,
        selectedPath: path,
        token: token,
        accountId: accountId,
        cloudActions: actions,
      );
      if (!mounted || !current()) return;
      if (result.status == ArchiveShareStatus.unsupported) {
        final save = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(labels.shareUnsupportedTitle),
            content: Text(labels.shareUnsupportedMessage),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(labels.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(labels.saveZip),
              ),
            ],
          ),
        );
        if (save != true || !current()) return;
        final target = await PickerService.saveDocument(
          suggestedName: p.basename(result.path),
        );
        if (target == null || !current()) return;
        if (target.isLocalFile) {
          if (!p.equals(p.absolute(result.path), p.absolute(target.path!))) {
            await File(result.path).copy(target.path!);
          }
        } else if (target.uri != null) {
          final bytes = await File(result.path).readAsBytes();
          if (!current()) return;
          await PickerService.writeUri(target.uri!, bytes);
        }
      }
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(labels.projectShareFailed)));
      }
    } finally {
      if (owner.isCloud) auth.removeListener(authChanged);
      actions?.dispose();
      _sharingArchive = false;
    }
  }

  /// 文件树卡片：外观（圆角 + 细描边、无阴影）由 [FileExplorer] 自绘。
  Widget _buildExplorerCard(
    BuildContext context, {
    VoidCallback? onFileOpened,
    Widget? headerTrailing,
    FileExplorerSections? sections,
  }) {
    return FileExplorer(
      largeScreen: _largeScreen != null,
      outlined: _largeScreen == null,
      headerTrailing: headerTrailing,
      sections: sections,
      refreshSignal: _treeRefresh,
      project: widget.project,
      editor: _editor,
      store: widget.store,
      settings: widget.settings,
      onFileOpened: onFileOpened,
      onShareEntry: _shareArchiveEntry,
      workspace: _workspace,
      workspaceMembers: _workspaceMembers,
      workspaceStore: widget.workspaceStore,
      onWorkspaceChanged: _onWorkspaceChanged,
      onProjectSelected: (project) {
        final select = widget.onProjectSelected;
        if (select != null) {
          select(project);
          return;
        }
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => EditorPage(
              project: project,
              auth: widget.auth,
              store: widget.store,
              settings: widget.settings,
              workspaceStore: widget.workspaceStore,
              agentEnabled: widget.agentEnabled,
            ),
          ),
        );
      },
      onEntryDeleted: _cloud == null
          ? null
          : (path) async {
              final token = widget.auth.token;
              if (token == null) return;
              final error = await _cloud!.pushDelete(token, path);
              if (mounted) setState(() => _syncError = error);
            },
    );
  }

  double get _agentSeparatorWidth =>
      LargeScreenScope.isDesktop(context) ? 8.0 : 48.0;

  Widget _buildAgentResizeHandle(BuildContext context, double displayedWidth) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      key: const ValueKey('agent-pane-resize-handle'),
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () => setState(() {
        _agentDragWidth = null;
        _agentPaneWidth = Breakpoints.agentPaneWidth;
      }),
      // A shell-constrained pane may be narrower than its saved preference.
      // Start at the visible separator, not at that hidden preferred width.
      onHorizontalDragStart: (_) => _agentDragWidth = displayedWidth,
      onHorizontalDragUpdate: (details) => setState(() {
        _agentPaneWidth =
            ((_agentDragWidth ?? displayedWidth) - details.delta.dx).clamp(
              320.0,
              720.0,
            );
        _agentDragWidth = _agentPaneWidth;
      }),
      onHorizontalDragEnd: (_) => _agentDragWidth = null,
      onHorizontalDragCancel: () => _agentDragWidth = null,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: SizedBox(
          width: _agentSeparatorWidth,
          child: Center(
            child: Container(width: 1, color: scheme.outlineVariant),
          ),
        ),
      ),
    );
  }

  /// The phone has no menu beside the selected text. As in the full-screen
  /// editor, select all, cut, copy and paste take the title row instead.
  Widget _buildPhoneEmbeddedHeader({required bool editorVisible}) {
    // One instance for both listeners: moving the caret rebuilds the scope
    // below, never the file tabs.
    final header = ListenableBuilder(
      listenable: _editor,
      builder: (context, _) => _buildWorkbenchHeader(context),
    );
    return SelectionToolbarScope(
      editor: _editor,
      controllerBuilder: () => _editor.current?.controller,
      builder: (context, controller) {
        final hasSelection =
            controller != null &&
            !controller.selection.isCollapsed &&
            controller.selectedText.isNotEmpty;
        if (controller == null ||
            !editorVisible ||
            !(hasSelection || _pasteToolbarVisible)) {
          return header;
        }
        return Material(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: SelectionToolbarBar(
            controller: controller,
            pasteOnly: !hasSelection,
            onDismiss: _pasteToolbarVisible
                ? () => setState(() => _pasteToolbarVisible = false)
                : null,
          ),
        );
      },
    );
  }

  Widget _buildWorkbenchHeader(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final open = _editor.current;
    final height = LargeScreenScope.isDesktop(context) ? 40.0 : 48.0;
    // The phone's file tabs need the width more than the buttons do.
    final buttonSize = _isMobileEmbedded
        ? const Size(42, 48)
        : Size.square(LargeScreenScope.isDesktop(context) ? 32 : 48);
    final headerBg = _isMobileEmbedded
        ? _embeddedSurfaceColor(context)
        : widget.embedded && tokens != null
        ? tokens.panel
        : scheme.surfaceContainer;
    final content = SizedBox(
      key: const ValueKey('workbench-editor-title-bar'),
      height: height,
      child: DecoratedBox(
        decoration: widget.embedded && tokens != null
            ? BoxDecoration(
                border: Border(bottom: BorderSide(color: tokens.line)),
              )
            : const BoxDecoration(),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              minimumSize: buttonSize,
              maximumSize: buttonSize,
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
            ),
          ),
          child: Row(
            children: [
              if (_isMobileEmbedded)
                IconButton(
                  key: const ValueKey('embedded-editor-drawer'),
                  tooltip: '文件树',
                  onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  icon: const Icon(Icons.menu),
                ),
              Expanded(child: _buildWorkbenchTitle(context)),
              Tooltip(
                message: '$_runButtonTooltip (${shortcutLabel('F5')})',
                child: GestureDetector(
                  onLongPress: _runningProject || _debugger.busy
                      ? null
                      : _runActiveFile,
                  child: IconButton(
                    key: const ValueKey('workbench-editor-run'),
                    onPressed: _runningProject || _debugger.busy
                        ? null
                        : _runProject,
                    icon: const Icon(Icons.play_arrow),
                  ),
                ),
              ),
              if (_agentHost case final host?)
                AgentEntryButton(
                  host: host,
                  active: _agentPanelActive,
                  switchesPane:
                      layoutOf(MediaQuery.sizeOf(context).width) !=
                      WorkbenchLayout.wide,
                  onPressed: _toggleAgentPanel,
                  shortcut: shortcutLabel('Ctrl+L'),
                ),
              _buildWorkbenchMore(context, open),
              if (LargeScreenScope.isDesktop(context) || widget.embedded)
                const SizedBox(width: 4),
            ],
          ),
        ),
      ),
    );
    return Material(
      color: headerBg,
      child: widget.embedded
          ? content
          : SafeArea(bottom: false, child: content),
    );
  }

  SingleActivator _menuShortcut(LogicalKeyboardKey key) =>
      SingleActivator(key, control: !Platform.isMacOS, meta: Platform.isMacOS);

  MenuItemButton _workbenchMenuItem({
    required String id,
    required String label,
    required IconData icon,
    VoidCallback? onPressed,
    MenuSerializableShortcut? shortcut,
  }) => MenuItemButton(
    key: ValueKey(id),
    shortcut: shortcut,
    onPressed: onPressed,
    style: ButtonStyle(
      minimumSize: WidgetStatePropertyAll(
        Size(0, LargeScreenScope.isDesktop(context) ? 32 : 48),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 12),
      ),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
    ),
    leadingIcon: Icon(icon, size: 18),
    child: Text(label),
  );

  Widget _buildWorkbenchMore(BuildContext context, OpenFile? open) {
    const editing = {'save', 'undo', 'find', 'goto', 'format', 'cancel_format'};
    const workspace = {'git', 'cloud_pull', 'online_terminal'};
    final actions = _workbenchMenuActions(context);
    final host = _agentHost;
    final runtime = host?.runtime;
    final inline = _inlineDocumentFor(open);
    final shortcuts = {
      'save': LogicalKeyboardKey.keyS,
      'undo': LogicalKeyboardKey.keyZ,
      'find': LogicalKeyboardKey.keyF,
      'goto': LogicalKeyboardKey.keyG,
      'format': LogicalKeyboardKey.keyI,
    };
    MenuItemButton actionItem(EditorQuickBarAction action) =>
        _workbenchMenuItem(
          id: 'workbench-menu-${action.id}',
          label: action.tooltip.replaceFirst(RegExp(r' \([^)]*\)$'), ''),
          icon: action.icon,
          shortcut: shortcuts.containsKey(action.id)
              ? _menuShortcut(shortcuts[action.id]!)
              : null,
          onPressed: action.onPressed,
        );
    return MenuAnchor(
      menuChildren: [
        _workbenchMenuItem(
          id: 'workbench-menu-new-file',
          label: '新建文件',
          icon: Icons.note_add_outlined,
          shortcut: _menuShortcut(LogicalKeyboardKey.keyN),
          onPressed: () => unawaited(_newFile()),
        ),
        for (final action in actions)
          if (editing.contains(action.id)) actionItem(action),
        const Divider(),
        for (final action in actions)
          if (!editing.contains(action.id) &&
              !workspace.contains(action.id) &&
              action.id != 'close_editor')
            actionItem(action),
        if (_hasDocumentTool(open) &&
            !actions.any((action) => action.id == 'content_tool'))
          _workbenchMenuItem(
            id: 'workbench-menu-document-tool',
            label: '编辑与预览',
            icon: Icons.chrome_reader_mode_outlined,
            onPressed: _openContentTool,
          ),
        for (final action in [...?inline?.actions, ...?inline?.menuActions])
          _workbenchMenuItem(
            id: 'inline-menu-${action.id}',
            label: action.label,
            icon: action.icon,
            onPressed: action.enabled && open != null
                ? () => unawaited(_invokeInlineDocumentAction(open, action))
                : null,
          ),
        for (final tool
            in StudioProfile.current?.editorFileTools ??
                const <EditorFileTool>[])
          if (tool.extensions.contains(
            p.extension(open?.name ?? '').toLowerCase(),
          ))
            _workbenchMenuItem(
              id: 'workbench-file-tool-${tool.id}',
              label: tool.label,
              icon: tool.icon,
              onPressed: !_runningFileTool && open?.readOnly != true
                  ? () => unawaited(_runEditorTool(tool.id))
                  : null,
            ),
        if (open != null && _isOrphaned(open))
          _workbenchMenuItem(
            id: 'workbench-menu-recover',
            label: '另存为…（项目不可用）',
            icon: Icons.save_as_outlined,
            onPressed: () => unawaited(_recoverOrphanedFile()),
          ),
        const Divider(),
        for (final action in actions)
          if (workspace.contains(action.id)) actionItem(action),
        // The quick bar folds while typing and in a low window. Its terminal,
        // output and settings stay within reach here, and so do the problems
        // of the status line.
        if (_isMobileEmbedded) ...[
          for (final action in _quickBarEditorActions(context))
            if (!actions.any((known) => known.id == action.id))
              actionItem(action),
          if (editorChecksOffered(_analysis))
            _workbenchMenuItem(
              id: 'workbench-menu-problems',
              label: '问题',
              icon: Icons.rule,
              onPressed: _openProblemsPanel,
            ),
        ],
        if (_canRunBackground)
          _workbenchMenuItem(
            id: 'workbench-menu-background-run',
            label: '后台运行（实验）',
            icon: Icons.notifications_outlined,
            onPressed:
                !_runningProject &&
                    !_runningFileTool &&
                    !_debugger.busy &&
                    _terminalKey.currentState?.hasRunningWork != true
                ? () => unawaited(_runInBackgroundSiblingApp())
                : null,
          ),
        if (_interopTargetFor(
              _entryFileOf(open?.projectRootPath ?? widget.project.path),
            )
            case final target?) ...[
          _workbenchMenuItem(
            id: 'workbench-menu-interop-run',
            label: '运行（${target.productName}）',
            icon: Icons.developer_board_outlined,
            onPressed: !_runningProject && !_debugger.busy
                ? () => unawaited(_runInSiblingApp())
                : null,
          ),
          _workbenchMenuItem(
            id: 'workbench-menu-run-online',
            label: '改用在线终端运行',
            icon: Icons.cloud_outlined,
            onPressed:
                !_runningProject &&
                    !_debugger.busy &&
                    StudioProfile.current?.offlineOnly != true
                ? () => unawaited(_runProjectOnline())
                : null,
          ),
        ],
        if (host != null) ...[
          const Divider(),
          // Sessions live in the shell, and connection retry lives in the pane.
          // Keep the quick bar's remaining Agent commands reachable here.
          for (final id in ['agent-new-session', 'agent-stop'])
            ListenableBuilder(
              listenable: Listenable.merge([
                host,
                if (runtime != null) ...[runtime.sessions, runtime.liveChanges],
              ]),
              builder: (context, _) => actionItem(
                _quickBarAgentActions().singleWhere(
                  (action) => action.id == id,
                ),
              ),
            ),
        ],
        if (actions.any((action) => action.id == 'close_editor')) ...[
          const Divider(),
          for (final action in actions)
            if (action.id == 'close_editor') actionItem(action),
        ],
      ],
      builder: (context, controller, child) => IconButton(
        key: const ValueKey('workbench-editor-more'),
        tooltip: '更多',
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
        icon: const Icon(Icons.more_vert),
      ),
    );
  }

  Widget _buildWorkbenchTitle(BuildContext context) {
    final tokens = Theme.of(context).extension<QfliTokens>();
    if (_isMobileEmbedded) {
      if (_quickBarAgentMode) return _buildQuickBar(context);
      final current = _editor.current;
      if (_tabController != null &&
          _editor.files.isNotEmpty &&
          widget.settings.showEditorTabs) {
        return TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          padding: EdgeInsets.zero,
          labelPadding: const EdgeInsets.symmetric(horizontal: 12),
          dividerColor: Colors.transparent,
          indicatorSize: TabBarIndicatorSize.tab,
          // With the 2dp indicator it fills the row down to its hairline.
          tabs: [
            for (final file in _editor.files)
              _buildTab(context, file, height: 46),
          ],
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          current == null ? '未打开文件' : current.tabLabel(widget.project.name),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: current == null ? tokens?.mute : tokens?.ink,
          ),
        ),
      );
    }
    if (_tabController == null || _editor.files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Text(
          widget.embedded ? '未打开文件' : '编辑器',
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: widget.embedded ? tokens?.mute : null,
          ),
        ),
      );
    }
    // TabBar reserves 2dp below each child even with a custom indicator.
    // A 38dp viewport therefore leaves the IDE tab itself exactly 36dp.
    return SizedBox(
      height: 38,
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: EdgeInsets.zero,
        labelPadding: EdgeInsets.zero,
        dividerColor: Colors.transparent,
        indicator: const BoxDecoration(),
        tabs: [for (final file in _editor.files) _buildTab(context, file)],
      ),
    );
  }

  Widget _buildWorkbenchTab(BuildContext context, OpenFile open) =>
      _WorkbenchEditorTab(
        key: ObjectKey(open),
        file: open,
        label: open.tabLabel(widget.project.name),
        icon: open.timeLabel != null ? Icons.history : _iconFor(open.name),
        selected: identical(open, _editor.current),
        embedded: widget.embedded,
        onSelect: () => _editor.select(_editor.files.indexOf(open)),
        onClose: () => unawaited(_handleTabMenuAction(open, 'close_this')),
        menuChildren: [
          for (final (id, label, icon) in const [
            ('share', '分享文件', Icons.share_outlined),
            ('copy_name', '复制文件名', Icons.copy_outlined),
            ('close_this', '关闭当前标签', Icons.close),
            ('close_others', '关闭其他标签', Icons.tab_unselected),
            ('close_all', '关闭所有标签', Icons.clear_all),
          ]) ...[
            if (id == 'close_this') const Divider(),
            _workbenchMenuItem(
              id: 'workbench-tab-menu-$id',
              label: label,
              icon: icon,
              shortcut: id == 'close_this'
                  ? _menuShortcut(LogicalKeyboardKey.keyW)
                  : null,
              onPressed: () => unawaited(_handleTabMenuAction(open, id)),
            ),
          ],
        ],
      );

  Widget _buildProjectTitle(BuildContext context, ColorScheme scheme) {
    // AppBar 的 titleSpacing 为 0，这里补回标题原本的 16px 起始间距。
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          Text(
            _workspace == null
                ? _currentFileSubtitle()
                : '工作区「${_workspace!.name}」 · ${_currentFileSubtitle()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  /// Whether the open file shows the status line when there is room for it.
  bool get _statusLineOffered {
    final open = _editor.current;
    return open != null && (_inlineDocumentFor(open)?.showCoreStatus ?? true);
  }

  /// 顶栏与文件标签栏之间的快捷功能栏；手机项目页里在最底下。
  ///
  /// 内容与菜单共用同一批动作和同一套开关（离线档位、平台、产品密钥），
  /// 所以搬过来的动作不会在某一种档位下冒出来或消失。
  Widget _buildQuickBar(BuildContext context) {
    final host = _agentHost;
    final runtime = host?.runtime;
    return AnimatedBuilder(
      // 会话的开始 / 结束、后台角标、当前文件都会改变快捷栏的内容与可用状态，
      // 所以栏自己盯运行时，不靠外层重建。
      animation: Listenable.merge([
        _editor,
        if (runtime != null) runtime.liveChanges,
        if (runtime != null) runtime.sessions,
      ]),
      builder: (context, _) => EditorQuickBar(
        agentMode: _quickBarAgentMode,
        editorActions: _quickBarEditorActions(context),
        agentActions: _quickBarAgentActions(),
        touch: _isMobileEmbedded,
        // Under the status line it needs no line of its own.
        borderTop:
            !_quickBarAgentMode &&
            (_bottomPanel != _BottomPanel.none || !_statusLineOffered),
      ),
    );
  }

  /// Workbench menus reuse action enablement, not the phone fallback list.
  List<EditorQuickBarAction> _workbenchMenuActions(BuildContext context) {
    const ids = {
      'undo',
      'save',
      'find',
      'goto',
      'format',
      'cancel_format',
      'content_tool',
      'minimap',
      'git',
      'cloud_pull',
      'online_terminal',
      'close_editor',
    };
    final shortcuts = {
      'undo': 'Ctrl+Z',
      'save': 'Ctrl+S',
      'find': 'Ctrl+F',
      'goto': 'Ctrl+G',
      'format': 'Ctrl+I',
    };
    return [
      for (final action in _quickBarEditorActions(context))
        if (ids.contains(action.id))
          EditorQuickBarAction(
            id: action.id,
            icon: action.icon,
            tooltip: shortcuts.containsKey(action.id)
                ? action.tooltip.replaceAll(
                    shortcuts[action.id]!,
                    shortcutLabel(shortcuts[action.id]!),
                  )
                : action.tooltip,
            onPressed: action.onPressed,
            active: action.active,
          ),
    ];
  }

  Widget _buildWorkbenchPanels() {
    final scheme = Theme.of(context).colorScheme;
    const panels = [
      (_BottomPanel.terminal, Icons.terminal_outlined, '终端'),
      (_BottomPanel.output, Icons.output, '输出'),
      (_BottomPanel.problems, Icons.warning_amber_outlined, '问题'),
      (_BottomPanel.debug, Icons.bug_report_outlined, '调试'),
      (_BottomPanel.debugConsole, Icons.data_object, '调试控制台'),
      (_BottomPanel.ports, Icons.router_outlined, '端口'),
    ];
    return Row(
      key: const ValueKey('workbench-panel-buttons'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (panel, icon, label) in panels)
          IconButton(
            key: ValueKey('workbench-panel-${panel.name}'),
            tooltip: panel == _BottomPanel.terminal
                ? '$label (${shortcutLabel('Ctrl+`')})'
                : _bottomPanel == panel
                ? '$label (${shortcutLabel('Ctrl+J')})'
                : label,
            constraints: BoxConstraints.tightFor(
              width: LargeScreenScope.isDesktop(context) ? 28 : 48,
              height: LargeScreenScope.isDesktop(context) ? 24 : 48,
            ),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.standard,
            ),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.standard,
            iconSize: 16,
            color: _bottomPanel == panel
                ? scheme.primary
                : scheme.onSurfaceVariant,
            onPressed: () {
              if (panel == _BottomPanel.terminal) {
                if (_terminalVisible) _terminalKey.currentState?.unfocusInput();
                if (!_terminalVisible) _terminalCollapsed = false;
                _toggleTerminalPanel();
              } else {
                _showPanel(_bottomPanel == panel ? _BottomPanel.none : panel);
              }
            },
            icon: Icon(icon),
          ),
      ],
    );
  }

  /// 快捷栏没有空间时（矮窗口），同一批动作回到「更多」菜单。
  List<EditorQuickBarAction> _quickBarFallbackActions(BuildContext context) {
    if (_largeScreen != null) return const [];
    final agentMode = _quickBarAgentMode;
    final actions = agentMode
        ? _quickBarAgentActions()
        : _quickBarEditorActions(context);
    return [
      for (final action in actions)
        if (action.onPressed != null) action,
    ];
  }

  /// 快捷栏能不能画：矮窗口先让出可选镶边，与标签栏、符号栏的规则一致。
  bool _quickBarFits(BuildContext context) {
    final bodyHeight = MediaQuery.sizeOf(context).height - kToolbarHeight;
    return bodyHeight >=
        _minEditorHeightForQuickBar + EditorQuickBar.height + _quickBarSlack;
  }

  static const double _minEditorHeightForQuickBar = 140;

  /// 快捷栏之上与之下各留一点余量，免得贴着边框画。
  static const double _quickBarSlack = 8;

  List<EditorQuickBarAction> _quickBarEditorActions(BuildContext context) {
    final host = _agentHost;
    final open = _editor.current;
    final extension = p.extension(open?.name ?? '').toLowerCase();
    final panelOpen = {
      _BottomPanel.output,
      _BottomPanel.debug,
      _BottomPanel.debugConsole,
      _BottomPanel.ports,
    }.contains(_bottomPanel);
    return EditorQuickBarSource(
      offlineOnly: StudioProfile.current?.offlineOnly == true,
      hasDocument: open != null,
      readOnly: open?.readOnly == true,
      brokenProject: open != null && _isOrphaned(open),
      undoInMenu:
          _largeScreen != null ||
          _isMobileEmbedded ||
          (host != null && MediaQuery.sizeOf(context).width < _wideBreakpoint),
      minimapVisible: widget.settings.minimap,
      terminalVisible: _terminalVisible,
      contentPanelOpen: panelOpen,
      aiPanelOpen: _bottomPanel == _BottomPanel.ai || _agentPanelActive,
      isCloudProject: widget.project.isCloud,
      contentToolAvailable:
          _inlineDocumentFor(open) == null &&
          const {'.json', '.md', '.markdown'}.contains(extension),
      canCloseEditor: widget.onClose != null,
      onUndo: _undoCurrent,
      onSave: _saveCurrent,
      onFind: _openFind,
      onGoto: _showGotoLineDialog,
      onFormat: _formatProviderBusyFor(open) ? null : _formatCurrent,
      onCancelFormat: _formatTicket != null && !_formatTicket!.cancelRequested
          ? _cancelCurrentFormat
          : null,
      onContentTool: _openContentTool,
      onToggleMinimap: () =>
          widget.settings.setMinimap(!widget.settings.minimap),
      onTerminal: _toggleTerminalPanel,
      onOutput: () => _showPanel(_BottomPanel.output),
      onDebug: () => _showPanel(_BottomPanel.debug),
      onDebugConsole: () => _showPanel(_BottomPanel.debugConsole),
      onPorts: () => _showPanel(_BottomPanel.ports),
      onGit: _openGit,
      onCloudPull: _pullFromCloud,
      onOnlineTerminal: () => unawaited(_openOnlineTerminal()),
      onSettings: _openSettings,
      onAi: () {
        // 有 agent 运行时应用内只有一个 AI 入口，快捷栏也开它。
        if (host != null) {
          _showAgentPanel();
        } else {
          final visible = _bottomPanel == _BottomPanel.ai;
          setState(
            () => _bottomPanel = visible ? _BottomPanel.none : _BottomPanel.ai,
          );
        }
      },
      onCloseEditor: () => unawaited(_closeEditor()),
    ).build();
  }

  List<EditorQuickBarAction> _quickBarAgentActions() {
    final host = _agentHost;
    final runtime = host?.runtime;
    final running =
        runtime != null &&
        runtime.sessions.sessionsOf(widget.project.id).any((meta) {
          final status = runtime.statusOf(meta.id);
          return status == AgentLiveStatus.queued ||
              status == AgentLiveStatus.running;
        });
    return EditorQuickBarAgentSource(
      hasRuntime: runtime != null,
      running: running,
      failedToLoad: host?.error != null,
      badgeCount: _agentBadgeCount(),
      onNewSession: () => unawaited(_createAgentSession()),
      onSessions: () => _showSidebarSection(SidebarSection.sessions),
      onStopAll: () => _stopAllAgentSessions(runtime),
      onRetry: host?.activate,
    ).build();
  }

  Widget _buildEditorArea(BuildContext context, {required bool keyboardOpen}) {
    final scheme = Theme.of(context).colorScheme;
    final open = _editor.current;
    if (open == null || _tabController == null) {
      final empty = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.note_add_outlined,
              size: 64,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              '在左侧选择要编辑的文件',
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
      if (_largeScreen != null || widget.embedded) {
        return Column(
          children: [
            Expanded(child: _buildWorkbenchEmpty(context)),
            _buildWorkbenchStatus(context, null),
          ],
        );
      }
      return empty;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        // Fixed chrome (tab bar + symbols bar + status bar) must never starve
        // the code view: re_editor asserts when its height reaches zero. Shed
        // optional chrome as the available height shrinks.
        final available = constraints.maxHeight;
        final contribution = _inlineDocumentFor(open);
        final focused = _inlineFocusDocuments.contains(open);
        final isPhoneLayout = !_usesDesktopWorkbenchChrome;
        final showTabs =
            isPhoneLayout &&
            // Inside the project page the tabs sit in the editor's top row.
            !_isMobileEmbedded &&
            !focused &&
            widget.settings.showEditorTabs &&
            available >= 220;
        final showSymbols =
            !focused &&
            (isPhoneLayout
                // A large shell's own Scaffold takes the keyboard height, so
                // its narrow layout cannot tell when the keyboard is up.
                ? keyboardOpen || _largeScreen != null
                : widget.settings.largeScreenSymbolBar) &&
            available >= 160 &&
            (contribution?.showCoreSymbols ?? true);
        final showStatus =
            !focused &&
            !(isPhoneLayout && keyboardOpen) &&
            available >= 110 &&
            (contribution?.showCoreStatus ?? true);
        final document = _editor.files.length <= 1
            ? _buildDocumentView(context, open)
            : TabBarView(
                controller: _tabController,
                children: [
                  for (final file in _editor.files)
                    TickerMode(
                      key: ObjectKey(file),
                      enabled: identical(file, open),
                      child: _codeViews.putIfAbsent(
                        file,
                        () => RetainedPage(
                          child: _buildDocumentView(context, file),
                        ),
                      ),
                    ),
                ],
              );
        return Column(
          children: [
            if (showTabs) _buildTabBar(context),
            Expanded(
              key: const ValueKey('editor-document-slot'),
              child: EditorHeaderFoldOnScroll(child: document),
            ),
            if (showSymbols)
              _withProblemsWhileTyping(
                SymbolsBar(
                  language:
                      languageForFileName(
                        open.name,
                        ownerType: open.projectType,
                      ).isNotEmpty
                      ? languageForFileName(
                          open.name,
                          ownerType: open.projectType,
                        )
                      : widget.project.language,
                  controller: open.controller,
                  symbols: _symbolsFor(open),
                  onSymbolsEdited: (tokens) {
                    final lang =
                        languageForFileName(
                          open.name,
                          ownerType: open.projectType,
                        ).isNotEmpty
                        ? languageForFileName(
                            open.name,
                            ownerType: open.projectType,
                          )
                        : widget.project.language;
                    widget.settings.setSymbolBar(lang, tokens.join(' '));
                    setState(() {});
                  },
                ),
              ),
            if (showStatus) _buildStatusBar(context, open),
          ],
        );
      },
    );
  }

  /// The phone's status line steps aside for the symbols. Found problems keep
  /// a place at the start of their bar instead of a bar of their own.
  Widget _withProblemsWhileTyping(Widget symbols) {
    if (!_isMobileEmbedded || !editorChecksOffered(_analysis)) return symbols;
    return ListenableBuilder(
      listenable: _analysis,
      child: symbols,
      builder: (context, child) {
        final scheme = Theme.of(context).colorScheme;
        return Row(
          children: [
            if (_analysis.problems.isNotEmpty)
              Container(
                height: 44,
                padding: const EdgeInsets.only(left: 4),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  border: Border(top: BorderSide(color: scheme.outlineVariant)),
                ),
                child: Center(
                  child: EditorProblemsChip(
                    analysis: _analysis,
                    onOpenProblems: _openProblemsPanel,
                  ),
                ),
              ),
            Expanded(child: child!),
          ],
        );
      },
    );
  }

  Widget _buildTabBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
      ),
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        tabs: [for (final file in _editor.files) _buildTab(context, file)],
      ),
    );
  }

  Widget _buildTab(BuildContext context, OpenFile open, {double height = 44}) {
    if (_largeScreen != null) return _buildWorkbenchTab(context, open);
    final scheme = Theme.of(context).colorScheme;
    final tab = Tab(
      height: height,
      child: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              open.timeLabel != null ? Icons.history : _iconFor(open.name),
              size: 16,
              color: scheme.primary,
            ),
            const SizedBox(width: 8),
            Text(open.tabLabel(widget.project.name)),
            const SizedBox(width: 8),
            if (open.dirty)
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primary,
                ),
              )
            else
              _buildTabCloseButton(open, scheme),
          ],
        ),
      ),
    );
    // 长按 / 右键：标签操作菜单。
    return GestureDetector(
      onLongPressStart: (details) => _showTabMenu(open, details.globalPosition),
      onSecondaryTapUp: (details) => _showTabMenu(open, details.globalPosition),
      child: tab,
    );
  }

  Widget _buildTabCloseButton(OpenFile open, ColorScheme scheme) {
    final button = GestureDetector(
      onTap: () => _closeTab(_editor.files.indexOf(open)),
      child: Icon(Icons.close, size: 15, color: scheme.onSurfaceVariant),
    );
    return _largeScreen == null
        ? button
        : Tooltip(message: '关闭标签 (${shortcutLabel('Ctrl+W')})', child: button);
  }

  Future<void> _showTabMenu(OpenFile open, Offset position) async {
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx + 1,
        position.dy + 1,
      ),
      items: const [
        PopupMenuItem(value: 'share', child: Text('分享文件')),
        PopupMenuItem(value: 'copy_name', child: Text('复制文件名')),
        PopupMenuDivider(),
        PopupMenuItem(value: 'close_this', child: Text('关闭当前标签')),
        PopupMenuItem(value: 'close_others', child: Text('关闭其他标签')),
        PopupMenuItem(value: 'close_all', child: Text('关闭所有标签')),
      ],
    );
    if (!mounted || action == null) return;
    await _handleTabMenuAction(open, action);
  }

  Future<void> _handleTabMenuAction(OpenFile open, String action) async {
    final index = _editor.files.indexOf(open);
    if (index < 0) return;
    switch (action) {
      case 'share':
        final shared = await ShareService.shareText(
          title: open.name,
          text: open.controller.text,
        );
        if (!shared && mounted) {
          copyWithToast(context, '【${open.name}】\n${open.controller.text}');
        }
      case 'copy_name':
        copyWithToast(context, open.name);
      case 'close_this':
        await _closeTab(index);
      case 'close_others':
        if (await _confirmDiscardDirty(except: open)) {
          _editor.closeAll(keep: open);
        }
      case 'close_all':
        if (await _confirmDiscardDirty()) {
          _editor.closeAll();
        }
    }
  }

  /// 批量关闭前确认未保存内容。
  Future<bool> _confirmDiscardDirty({OpenFile? except}) async {
    final dirty = _editor.files
        .where((f) => f.dirty && (except == null || !identical(f, except)))
        .toList();
    if (dirty.isEmpty) return true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('有未保存的更改'),
        content: Text('${dirty.length} 个文件未保存，丢弃并继续吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('丢弃'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _closeTab(int index) async {
    final open = _editor.files[index];
    if (open.dirty) {
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('未保存的更改'),
          content: Text('“${open.name}”有未保存的更改，保存后再关闭吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop('cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop('discard'),
              child: const Text('不保存'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop('save'),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (!mounted || action == null || action == 'cancel') return;
      if (action == 'save') {
        final error = await _editor.saveFile(
          open,
          shouldSave: () =>
              mounted && _editor.files.contains(open) && !_isOrphaned(open),
        );
        if (!mounted) return;
        if (error != null) {
          _showSnack(error);
          return;
        }
      }
    }
    final currentIndex = _editor.files.indexOf(open);
    if (currentIndex >= 0) _editor.closeAt(currentIndex);
  }

  Widget _buildCodeView(BuildContext context, OpenFile open) {
    // Fires once per newly built code view: the point at which the entry file is
    // actually on screen and the user can type.
    OpenPerformance.mark('code view built (interactive)');
    final scheme = Theme.of(context).colorScheme;
    final contribution = _inlineDocumentFor(open);
    final sourceTextStyle = contribution?.sourceTextStyle;
    final textStyle = sourceTextStyle ?? widget.settings.editorTextStyle;
    final fontSize = sourceTextStyle?.fontSize ?? _fontSize;
    final theme = contribution?.sourceHighlightEnabled == false
        ? null
        : HighlightThemes.themeFor(
            context,
            open.name,
            null,
            settings: widget.settings,
            ownerType: open.projectType,
          );
    final source = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Listener(
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: _handlePointerUp,
            onPointerCancel: _handlePointerUp,
            child: CodeEditor(
              controller: _inlineSourceControllers[open] ?? open.controller,
              focusNode: open.focusNode,
              toolbarController: _largeScreen == null
                  ? null
                  : _selectionMenus.putIfAbsent(
                      open,
                      () => _WorkbenchSelectionToolbarController(
                        readOnly: open.readOnly,
                      ),
                    ),
              scrollController: open.scrollController,
              findController: open.findController,
              shortcutsActivatorsBuilder: _PageCodeShortcuts(
                hasAgent: _agentHost != null,
              ),
              shortcutOverrideActions: {
                ...editorShortcutOverrides(open.controller),
                ...?contribution?.shortcutOverrideActions,
              },
              style: CodeEditorStyle(
                fontSize: fontSize,
                fontFamily: textStyle.fontFamily,
                fontFamilyFallback: textStyle.fontFamilyFallback,
                fontWeight: textStyle.fontWeight,
                fontStyle: textStyle.fontStyle,
                fontHeight: textStyle.height,
                backgroundColor:
                    widget.embedded &&
                        (theme == null ||
                            HighlightThemes.matchesAppSurface(
                              context,
                              widget.settings,
                            ))
                    ? (_embeddedSurfaceColor(context) ??
                          theme?.theme['root']?.backgroundColor ??
                          scheme.surface)
                    : (theme?.theme['root']?.backgroundColor ?? scheme.surface),
                textColor: theme?.theme['root']?.color ?? scheme.onSurface,
                cursorColor:
                    HighlightThemes.editorColor(
                      widget.settings,
                      'editorCursor.foreground',
                    ) ??
                    scheme.primary,
                selectionColor:
                    HighlightThemes.editorColor(
                      widget.settings,
                      'editor.selectionBackground',
                    ) ??
                    scheme.primary.withValues(alpha: 0.25),
                highlightColor: scheme.primaryContainer.withValues(alpha: 0.4),
                cursorLineColor:
                    HighlightThemes.editorColor(
                      widget.settings,
                      'editor.lineHighlightBackground',
                    ) ??
                    scheme.surfaceContainerHighest,
                chunkIndicatorColor: scheme.outlineVariant,
                codeTheme: theme,
              ),
              wordWrap: false,
              autofocus: false,
              readOnly: open.readOnly,
              indicatorBuilder:
                  (context, editingController, chunkController, notifier) {
                    return Row(
                      children: [
                        if (_debugger.debugger != null && !open.readOnly)
                          EditorDebugGutter(
                            debug: _debugger,
                            file: open,
                            notifier: notifier,
                          ),
                        if (open.diagnostics case final diagnostics?)
                          EditorDiagnosticGutter(
                            diagnostics: diagnostics,
                            notifier: notifier,
                          ),
                        DefaultCodeLineNumber(
                          controller: editingController,
                          notifier: notifier,
                          minNumberCount: 1,
                          textStyle: textStyle.copyWith(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: 0.55,
                            ),
                            fontSize: fontSize,
                          ),
                          focusedTextStyle: textStyle.copyWith(
                            color: scheme.primary,
                            fontSize: fontSize,
                          ),
                        ),
                        DefaultCodeChunkIndicator(
                          width: 18,
                          controller: chunkController,
                          notifier: notifier,
                        ),
                      ],
                    );
                  },
              findBuilder: (context, controller, readOnly) =>
                  EditorFindReplacePanel(
                    controller: controller,
                    readOnly: readOnly,
                  ),
            ),
          ),
        ),
        VerticalDivider(width: 1, thickness: 1, color: scheme.outlineVariant),
        if (widget.settings.minimap)
          CodeMinimap(
            controller: open.controller,
            scrollController: open.scrollController,
          ),
      ],
    );
    if (_largeScreen != null) return source;
    return EditorProblemsBar(
      analysis: _analysis,
      onOpenProblems: _openProblemsPanel,
      showStatus: !_isMobileEmbedded,
      child: source,
    );
  }

  Future<void> _showEncodingDialog(OpenFile open) async {
    final index = _editor.currentIndex;
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('文件编码'),
        content: Text(
          '当前：${open.encoding}\n'
          '选择新编码后文件将以该编码重新打开，下次保存时写盘也使用它。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
        // 按钮区与内容间距 ≥16（间距表）。
        actionsPadding: const EdgeInsets.only(top: 16, bottom: 8),
        actions: [
          for (final name in TextCodec.names)
            ListTile(
              dense: true,
              title: Text(name),
              trailing: open.encoding == name ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop(name),
            ),
        ],
      ),
    );
    if (picked == null || picked == open.encoding || !mounted) return;
    final error = await _editor.reopenWithEncoding(index, picked);
    if (!mounted) return;
    if (error != null) _showSnack(error);
  }

  /// 当前文件的快捷符号集：用户自定义优先，否则按语言默认。
  List<String> _symbolsFor(OpenFile open) {
    final lang =
        languageForFileName(open.name, ownerType: open.projectType).isNotEmpty
        ? languageForFileName(open.name, ownerType: open.projectType)
        : widget.project.language;
    final custom = widget.settings.symbolBars[lang];
    if (custom != null) {
      final value = custom.trim();
      if (value.isEmpty) return const [];
      return value.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    }
    return kDefaultSymbolSets[lang] ??
        const [';', ':', '(', ')', '[', ']', '"', "'", '=', '<', '>'];
  }

  Widget _buildWorkbenchEmpty(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            key: const ValueKey('workbench-editor-empty'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('开始编辑', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 16),
              for (final (id, label, shortcut, icon, action) in [
                (
                  'new',
                  '新建文件',
                  'Ctrl+N',
                  Icons.note_add_outlined,
                  () => unawaited(_newFile()),
                ),
                (
                  'explorer',
                  '打开资源管理器',
                  'Ctrl+Shift+E',
                  Icons.folder_outlined,
                  _toggleExplorer,
                ),
                if (_agentHost != null)
                  (
                    'agent',
                    'Agent',
                    'Ctrl+L',
                    Icons.smart_toy_outlined,
                    _toggleAgentPanel,
                  ),
                (
                  'terminal',
                  '终端',
                  'Ctrl+`',
                  Icons.terminal_outlined,
                  () => _invokeEditorCommand(_EditorCommand.terminal),
                ),
              ])
                TextButton(
                  key: ValueKey('workbench-empty-$id'),
                  onPressed: action,
                  style: TextButton.styleFrom(
                    minimumSize: Size(
                      0,
                      LargeScreenScope.isDesktop(context) ? 36 : 48,
                    ),
                    foregroundColor: scheme.onSurfaceVariant,
                    alignment: Alignment.centerLeft,
                  ),
                  child: Row(
                    children: [
                      Icon(icon, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Text(label)),
                      Text(shortcutLabel(shortcut)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWorkbenchStatus(BuildContext context, OpenFile? open) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final height = (LargeScreenScope.isDesktop(context) || widget.embedded)
        ? 24.0
        : 48.0;
    final root = open?.projectRootPath ?? widget.project.path;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _analysis,
        if (open != null) open.controller,
      ]),
      builder: (context, _) => Material(
        color: widget.embedded && tokens != null
            ? tokens.panel
            : scheme.surfaceContainerLow,
        child: SizedBox(
          key: const ValueKey('workbench-editor-status'),
          height: height,
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: widget.embedded && tokens != null
                      ? tokens.line
                      : scheme.outlineVariant,
                ),
              ),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                Widget statusText(String value) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    value,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                );
                final selection = open?.controller.selection;
                return Row(
                  children: [
                    Flexible(
                      child: FutureBuilder<String?>(
                        key: ValueKey(root),
                        future: _branchLabels.putIfAbsent(
                          root,
                          () => readProjectGitBranch(root),
                        ),
                        builder: (context, snapshot) => Tooltip(
                          message: snapshot.data ?? '无 Git 分支',
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Row(
                              key: const ValueKey('workbench-status-branch'),
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.account_tree_outlined,
                                  size: 14,
                                ),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    snapshot.data ?? '—',
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    Tooltip(
                      message:
                          _analysis.unavailableReason ??
                          (_analysis.pending
                              ? '正在检查…'
                              : '问题 ${_analysis.problems.length}'),
                      child: SizedBox(
                        key: const ValueKey('workbench-status-problems'),
                        height: height,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.warning_amber_outlined, size: 14),
                            statusText(
                              _analysis.unavailableReason != null ||
                                      !_analysis.checked
                                  ? '—'
                                  : '${_analysis.problems.length}',
                            ),
                          ],
                        ),
                      ),
                    ),
                    const Spacer(),
                    SizedBox(
                      width: (constraints.maxWidth * 0.48).clamp(
                        0.0,
                        LargeScreenScope.isDesktop(context) ? 168.0 : 288.0,
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _buildWorkbenchPanels(),
                      ),
                    ),
                    if (selection != null && constraints.maxWidth >= 440)
                      statusText(
                        '行 ${selection.extentIndex + 1}, 列 ${selection.extentOffset + 1}',
                      ),
                    if (open != null && constraints.maxWidth >= 540)
                      InkWell(
                        key: const ValueKey('workbench-status-encoding'),
                        mouseCursor: SystemMouseCursors.click,
                        onTap: () => _showEncodingDialog(open),
                        child: SizedBox(
                          height: height,
                          child: Center(child: statusText(open.encoding)),
                        ),
                      ),
                    if (open != null && constraints.maxWidth >= 640)
                      statusText(
                        languageForFileName(
                          open.name,
                          ownerType: open.projectType,
                        ),
                      ),
                    if (widget.project.isCloud)
                      Tooltip(
                        message:
                            _syncError ??
                            switch (_syncState) {
                              SyncState.syncing => '正在同步',
                              SyncState.synced => '已同步',
                              SyncState.offline => '同步离线',
                              SyncState.idle => '云端项目',
                            },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Icon(
                            _syncState == SyncState.offline
                                ? Icons.cloud_off_outlined
                                : Icons.cloud_outlined,
                            size: 14,
                            color: _syncState == SyncState.offline
                                ? scheme.error
                                : scheme.primary,
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusBar(BuildContext context, OpenFile open) {
    if (_largeScreen != null) return _buildWorkbenchStatus(context, open);
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([open.controller, widget.settings]),
      builder: (context, _) {
        final selection = open.controller.selection;
        final line = selection.extentIndex + 1;
        final column = selection.extentOffset + 1;
        final totalLines = open.controller.codeLines.length;
        String modifiedLabel = '';
        final modified = open.modifiedAt;
        if (modified != null) {
          final now = DateTime.now();
          final m = modified;
          modifiedLabel =
              (m.year == now.year && m.month == now.month && m.day == now.day)
              ? '修改于 ${m.hour.toString().padLeft(2, '0')}:${m.minute.toString().padLeft(2, '0')}'
              : '修改于 ${m.month}/${m.day}';
        }
        return Container(
          key: const ValueKey('editor-status-bar'),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            // In the phone's project page it reads as one block with the
            // quick bar right below it.
            color: _isMobileEmbedded
                ? _embeddedSurfaceColor(context)
                : scheme.surfaceContainerLow,
            border: Border(top: BorderSide(color: scheme.outlineVariant)),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                if (_isMobileEmbedded && editorChecksOffered(_analysis))
                  EditorProblemsChip(
                    analysis: _analysis,
                    onOpenProblems: _openProblemsPanel,
                  ),
                // 编码 chip：点击弹出编码选择，重新解码文件（保存时应用）。
                InkWell(
                  borderRadius: QfliTokens.radiusAll,
                  onTap: () => _showEncodingDialog(open),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.abc_outlined,
                          size: 13,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          open.encoding,
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: scheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                if (constraints.maxWidth >= 520 &&
                    modifiedLabel.isNotEmpty) ...[
                  Text(
                    modifiedLabel,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Flexible(
                  child: Text(
                    '第 $line 行，第 $column 列 · 共 $totalLines 行',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (widget.project.isCloud) ...[
                  const SizedBox(width: 12),
                  Icon(
                    switch (_syncState) {
                      SyncState.syncing => Icons.cloud_sync_outlined,
                      SyncState.synced => Icons.cloud_done_outlined,
                      SyncState.offline => Icons.cloud_off_outlined,
                      SyncState.idle => Icons.cloud_outlined,
                    },
                    size: 14,
                    color: switch (_syncState) {
                      SyncState.offline => scheme.error,
                      _ => scheme.primary,
                    },
                  ),
                  if (_syncError != null) ...[
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        _syncError!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: scheme.error),
                      ),
                    ),
                  ],
                ],
                if (_largeScreen != null) ...[
                  const Spacer(),
                  SizedBox(
                    width: (constraints.maxWidth * 0.55).clamp(0.0, 168.0),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: _buildWorkbenchPanels(),
                    ),
                  ),
                ],
                if (open.dirty &&
                    !widget.project.isCloud &&
                    (_largeScreen == null || constraints.maxWidth >= 400)) ...[
                  const SizedBox(width: 12),
                  Text(
                    '未保存',
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: scheme.primary),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  IconData _iconFor(String fileName) {
    final ext = p.extension(fileName).toLowerCase();
    return switch (ext) {
      '.dart' => Icons.flutter_dash,
      '.json' => Icons.data_object,
      '.html' || '.htm' => Icons.web_outlined,
      '.md' || '.txt' => Icons.article_outlined,
      _ => Icons.code_outlined,
    };
  }
}

/// Workbench-only tabs own hover/focus state without rebuilding the code view.
class _WorkbenchEditorTab extends StatefulWidget {
  const _WorkbenchEditorTab({
    super.key,
    required this.file,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onSelect,
    required this.onClose,
    required this.menuChildren,
    this.embedded = false,
  });

  final OpenFile file;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onClose;
  final List<Widget> menuChildren;
  final bool embedded;

  @override
  State<_WorkbenchEditorTab> createState() => _WorkbenchEditorTabState();
}

class _WorkbenchEditorTabState extends State<_WorkbenchEditorTab> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = Theme.of(context).extension<QfliTokens>();
    final activeBg = widget.embedded && tokens != null
        ? tokens.card
        : scheme.surface;
    final inactiveBg = widget.embedded && tokens != null
        ? tokens.panel
        : scheme.surfaceContainer;
    final accent = widget.embedded && tokens != null
        ? tokens.brand
        : scheme.primary;
    final showClose =
        _hovered || _focused || (widget.selected && !widget.file.dirty);
    return MenuAnchor(
      menuChildren: widget.menuChildren,
      builder: (context, controller, child) => GestureDetector(
        onSecondaryTapUp: (details) =>
            controller.open(position: details.localPosition),
        onLongPressStart: (details) =>
            controller.open(position: details.localPosition),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Material(
            key: ValueKey('workbench-tab-${widget.file.path}'),
            color: widget.selected ? activeBg : inactiveBg,
            child: InkWell(
              onTap: widget.onSelect,
              onFocusChange: (value) => setState(() => _focused = value),
              mouseCursor: SystemMouseCursors.click,
              hoverColor: scheme.onSurface.withValues(alpha: 0.08),
              highlightColor: scheme.onSurface.withValues(alpha: 0.10),
              focusColor: scheme.onSurface.withValues(alpha: 0.10),
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      width: 2,
                      color: widget.selected ? accent : inactiveBg,
                    ),
                    left: BorderSide(
                      color: _focused
                          ? accent
                          : (widget.selected ? activeBg : inactiveBg),
                    ),
                    right: BorderSide(
                      color: _focused
                          ? accent
                          : (widget.selected ? activeBg : inactiveBg),
                    ),
                    top: BorderSide(
                      color: _focused
                          ? accent
                          : (widget.selected ? activeBg : inactiveBg),
                    ),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(widget.icon, size: 16, color: scheme.onSurfaceVariant),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox.square(
                      dimension: 20,
                      child: showClose
                          ? Tooltip(
                              message: '关闭标签 (${shortcutLabel('Ctrl+W')})',
                              child: InkWell(
                                key: ValueKey(
                                  'workbench-tab-close-${widget.file.path}',
                                ),
                                onTap: widget.onClose,
                                mouseCursor: SystemMouseCursors.click,
                                child: Icon(
                                  Icons.close,
                                  size: 15,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            )
                          : widget.file.dirty
                          ? Center(
                              child: Container(
                                key: ValueKey(
                                  'workbench-tab-dirty-${widget.file.path}',
                                ),
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            )
                          : null,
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

/// One private page lane, retained through cancellation until actual cleanup.
class _FormatTicket {
  _FormatTicket({
    required this.generation,
    required this.provider,
    required this.file,
    required this.controller,
    required this.projectPath,
    required this.snapshot,
  });

  final int generation;
  final ProductCodeFormatter provider;
  final OpenFile file;
  final CodeLineEditingController controller;
  final String projectPath;
  final CodeDocumentSnapshot snapshot;
  CodeFormatOperation? operation;
  CodeFormatResult? result;
  Timer? watchdog;
  VoidCallback? listener;
  bool invalidated = false;
  bool cancelRequested = false;
  bool cancelInvoked = false;
  bool cleanupObserved = false;
  bool cleanupConfirmed = false;
}

/// re_editor's mobile controller force-unwraps renderRect, which is null for
/// desktop right clicks. This controller accepts both anchor representations.
class _WorkbenchSelectionToolbarController
    implements SelectionToolbarController {
  _WorkbenchSelectionToolbarController({required this.readOnly});

  final bool readOnly;
  ValueNotifier<bool>? _visibility;
  late final ContextMenuController _menu = ContextMenuController(
    onRemove: _detachVisibility,
  );

  void _detachVisibility() {
    _visibility?.removeListener(_onVisibilityChanged);
    _visibility = null;
  }

  void _onVisibilityChanged() {
    if (_visibility?.value == false) _menu.remove();
  }

  @override
  void hide(BuildContext context) {
    _menu.remove();
    _detachVisibility();
  }

  @override
  void show({
    required BuildContext context,
    required CodeLineEditingController controller,
    required TextSelectionToolbarAnchors anchors,
    Rect? renderRect,
    required LayerLink layerLink,
    required ValueNotifier<bool> visibility,
  }) {
    hide(context);
    if (!visibility.value) return;
    _visibility = visibility;
    visibility.addListener(_onVisibilityChanged);
    final anchor = anchors.primaryAnchor;
    _menu.show(
      context: context,
      contextMenuBuilder: (_) => InheritedTheme.captureAll(
        context,
        TapRegion(
          groupId: CodeEditor,
          onTapOutside: (_) => _menu.remove(),
          child: TextSelectionToolbar(
            key: const ValueKey('workbench-selection-menu'),
            anchorAbove: anchor,
            anchorBelow: anchors.secondaryAnchor ?? anchor,
            children: [
              for (final (label, keys, action) in [
                ('全选', 'Ctrl+A', controller.selectAll),
                if (!readOnly) ('剪切', 'Ctrl+X', controller.cut),
                ('复制', 'Ctrl+C', controller.copy),
                if (!readOnly) ('粘贴', 'Ctrl+V', controller.paste),
              ])
                Tooltip(
                  message: '$label (${shortcutLabel(keys)})',
                  child: TextButton(
                    onPressed: () {
                      action();
                      _menu.remove();
                    },
                    child: Text(label),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
