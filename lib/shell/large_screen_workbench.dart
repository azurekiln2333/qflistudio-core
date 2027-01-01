import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../content/asset_content_repository.dart';
import '../content/content_repository.dart';
import '../chat/composer_draft.dart';
import '../editor/retained_editor_host.dart';
import '../harness/harness_host.dart';
import '../harness/herdr/herdr_host.dart';
import '../harness/hub/agents_index.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/hub/harness_hub_scope.dart';
import '../harness/hub/harness_hosts.dart';
import '../harness/ui/agent_session_details_page.dart';
import '../harness/ui/agents_entry.dart';
import '../harness/ui/home_agents_tab.dart';
import '../harness/agent_status_order.dart';
import '../i18n/studio_localizations.dart';
import '../layout/app_form_factor.dart';
import '../layout/breakpoints.dart';
import '../models/cloud_project.dart';
import '../models/project.dart';
import '../pages/home_page.dart';
import '../pages/local_content_pages.dart';
import '../pages/profile_page.dart';
import '../pages/quick_tools_page.dart';
import '../pages/settings_page.dart';
import '../pages/terminax_terminal_page.dart';
import '../services/app_paths.dart';
import '../services/cloud_project_actions.dart';
import '../services/desktop_folder_drop.dart';
import '../services/example_code_store.dart';
import '../services/herdr_project_sync_bridge.dart';
import '../services/path_key.dart';
import '../services/studio_profile.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import '../workbench/cloud_sync_snapshot.dart';
import 'command_bar.dart';
import 'command_field.dart';
import 'desktop_pane_layout.dart';
import 'large_screen_controller.dart';
import 'project_entry_resolver.dart';
import 'project_workbench_view.dart';
import 'shortcut_label.dart';
import 'side_stack.dart';
import 'workbench_chrome.dart';
import 'workbench_herdr_workspace_view.dart';
import 'workbench_sidebar.dart';
import 'workbench_theme.dart';
import 'window_title_bar.dart';

/// One route for project selection and editing on desktop/tablet. Editors stay
/// in their existing retained host; only the surrounding presentation differs.
///
/// Layout follows the owner's reorder directive (2026-12-28): a single 208
/// wide left column (项目、会话、工具、教程、收藏、设置、我的), a top title bar
/// with a persistent centred command field, the project home table in the
/// main area, and a 292 wide right SideStack. Window widths follow design.md's
/// four bands (drawer <720, icons 720–1100, labels 1100–1280, side stack
/// 1280+).
class LargeScreenWorkbench extends StatefulWidget {
  const LargeScreenWorkbench({
    super.key,
    required this.editors,
    required this.store,
    required this.auth,
    required this.settings,
    this.formFactor,
    this.titleBarCenter,
    @visibleForTesting this.folderDropChannel,
  });

  final RetainedEditorController editors;
  final ProjectStore store;
  final AuthStore auth;
  final SettingsStore settings;
  final AppFormFactor? formFactor;

  /// 桌面自绘标题栏的中间槽位，由接线方放搜索 / 命令输入框。
  /// 仅桌面平台生效；null 时中间是空白拖动区。
  final Widget? titleBarCenter;

  @visibleForTesting
  final MethodChannel? folderDropChannel;

  @override
  State<LargeScreenWorkbench> createState() => _LargeScreenWorkbenchState();
}

class _LargeScreenWorkbenchState extends State<LargeScreenWorkbench>
    with SingleTickerProviderStateMixin {
  final _layout = LargeScreenController();
  // 左右两栏拖宽（所有者第 13 条）：左 180–320 默认 208，右 260–420 默认
  // 292，主区保底 640，宽度存进 settings。
  final _paneLayout = DesktopPaneLayout();
  final _examples = ExampleCodeStore();
  final _pages = <WorkbenchActivity, Widget>{};
  final _scaffold = GlobalKey<ScaffoldMessengerState>();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _commandFocus = FocusNode();
  ContentRepository? _content;
  HarnessHub? _agents;
  CloudProjectActions? _cloudActions;
  HerdrProjectSyncBridge? _projectSyncBridge;
  DesktopFolderDrop? _drop;
  String? _resumeSession;
  String? _visibleSession;
  final _editorHostKey = GlobalKey();
  // 1280+ 默认展开右栏；用户收起后换成顶部栏按钮叫回。
  bool _sideStackVisible = true;
  // 右栏展开/收起动画：1 展开、0 收起，收起动画播完才卸载槽位。
  late final AnimationController _sideStackAnim = AnimationController(
    vsync: this,
    value: _sideStackVisible ? 1 : 0,
  );
  // 1100–1280 或右栏收起时，顶部栏按钮控制浮层面板开关。
  bool _sideStackOverlayOpen = false;
  // 工作台当前页签（外壳侧的最新镜像）：代码页签的异步文件解析完成时，
  // 用户可能已经切走，用它挡住过期打开。
  ProjectWorkbenchMode _workbenchMode = ProjectWorkbenchMode.conversation;
  // _center 的继承数据缓存：输入键全部相同时复用同一 MediaQueryData /
  // ThemeData 实例，切侧栏、store 通知、右栏动画都不再向保活页发继承
  // 变更通知。
  MediaQueryData? _centerMediaParent;
  Size? _centerMediaSize;
  MediaQueryData? _centerMediaQueryData;
  ThemeData? _centerThemeParent;
  bool? _centerThemeUseSheet;
  Color? _centerThemeSheetColor;
  double? _centerThemeSnackBarWidth;
  ThemeData? _centerThemeData;

  @override
  void initState() {
    super.initState();
    widget.editors.setRootBackHandling(false);
    widget.editors.addListener(_editorsChanged);
    _paneLayout.attachStore(widget.settings);
    // 项目文件打开以 t9（#35）的绑定为准。
    _layout.bindProjectFileOpener(this, _openProjectWorkbenchFile);
    _page(WorkbenchActivity.explorer);
    _layout.setActiveProject(widget.editors.activeProject);
    if (Platform.isWindows || widget.folderDropChannel != null) {
      _drop = DesktopFolderDrop(
        store: widget.store,
        channel: widget.folderDropChannel,
        onOpen: (project) async {
          if (!mounted) return;
          _openProjectWorkbench(project);
        },
        onError: _showError,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_drop?.start());
      });
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    _scaffold.currentState?.showSnackBar(SnackBar(content: Text(message)));
  }

  void _editorsChanged() {
    if (!mounted) return;
    final session = widget.editors.activeSessionKey;
    final activeProject = widget.editors.activeProject;
    // 项目态判断：activeProject != null（右侧栏换分支/文件卡）。
    // While staying inside the Explorer project workbench, minimizing the
    // embedded editor for 「事情」「备份」「在哪跑」 must keep the workbench
    // mounted instead of clearing workbenchProject; explicit closes clear it
    // below via _layout.showProjects().
    if (activeProject != null ||
        !_layout.showsWorkspace ||
        _layout.workbenchProject == null) {
      _layout.setActiveProject(activeProject);
    }
    // Popup notifications are not project opens. Keep a conversation overlay
    // until a session actually changes or an explicit open clears it.
    if (session == _visibleSession) return;
    final previous = _visibleSession;
    _visibleSession = session;
    if (session == null) {
      _layout.activateFiles(null);
      // An explicit close removes the previous retained session; minimizing
      // keeps it available. Only the former returns to the project table.
      final closed =
          previous != null &&
          !widget.editors.sessionInfos.any((info) => info.key == previous);
      if (closed && _layout.workbenchProject != null) {
        _layout.showProjects();
      }
      return;
    }
    _resumeSession = null;
    _layout.closeCenterOverlay();
    _layout.showFiles();
  }

  void _select(WorkbenchActivity activity, {bool toggle = true}) {
    final wasWorkspace = _layout.showsWorkspace;
    final same = _layout.activity == activity;
    // Switching away from an overlay (e.g. clicking 项目/工具/设置) must clear
    // the stale overlay instead of leaving it stuck over the newly chosen tab.
    if (activity != WorkbenchActivity.agents) {
      _layout.closeCenterOverlay();
    }
    // An open SideStack overlay is dismissed by a left-rail switch too: leaving
    // its Positioned.fill scrim mounted over the new page swallows every tap
    // there while the rail itself stays clickable (a "frozen" main area).
    if (!same) _closeSideStackOverlay();
    // Clicking 项目 again while an editor or project workbench is open
    // returns cleanly to the desktop project home table.
    if (same &&
        activity == WorkbenchActivity.explorer &&
        (widget.editors.isVisible || _layout.workbenchProject != null)) {
      _closeSideStackOverlay();
      _resumeSession = widget.editors.activeSessionKey;
      widget.editors.minimize();
      _layout.showProjects();
      return;
    }
    _layout.select(activity, toggle: toggle);
    if (wasWorkspace && !_layout.showsWorkspace) {
      _resumeSession = widget.editors.activeSessionKey;
      widget.editors.minimize();
    } else if (!wasWorkspace && activity == WorkbenchActivity.explorer) {
      final session = _resumeSession;
      if (session != null) {
        widget.editors.resumeSession(session);
        _layout.select(activity, toggle: false);
      }
    }
  }

  void _toggleSidebar() {
    if (_layout.compact) {
      final scaffold = _scaffoldKey.currentState;
      if (scaffold != null) {
        if (scaffold.isDrawerOpen) {
          scaffold.closeDrawer();
        } else {
          scaffold.openDrawer();
        }
      }
      return;
    }
    if (!_layout.showsWorkspace) {
      _select(WorkbenchActivity.explorer, toggle: false);
    } else {
      _layout.toggleSidebar();
    }
  }

  void _toggleCommandBar() {
    // Ctrl K focuses the always-on command field instead of opening a
    // detached palette. The field owns its own result overlay.
    _commandFocus.requestFocus();
  }

  void _toggleSideStack() {
    final expanding = !_sideStackVisible;
    setState(() {
      _sideStackVisible = expanding;
      if (expanding) _sideStackOverlayOpen = false;
    });
    // 展开 280ms、收起 200ms（减弱动态下各自塌成 100ms 淡入淡出）。
    final duration = QfliMotion.duration(
      context,
      expanding ? QfliMotion.enter : QfliMotion.exit,
    );
    _sideStackAnim
      ..duration = duration
      ..reverseDuration = duration;
    if (expanding) {
      _sideStackAnim.forward();
    } else {
      _sideStackAnim.reverse();
    }
  }

  void _toggleSideStackOverlay() {
    setState(() => _sideStackOverlayOpen = !_sideStackOverlayOpen);
  }

  void _closeSideStackOverlay() {
    if (_sideStackOverlayOpen) {
      setState(() => _sideStackOverlayOpen = false);
    }
  }

  void _openProjectFileFromSideStackOverlay(String path) {
    _closeSideStackOverlay();
    _layout.openProjectFile(path);
  }

  /// The seven entries listed in an empty command bar. Each routes to the
  /// real workbench entry; there is no placeholder action.
  List<CommandBarAction> _commandBarActions(BuildContext context) {
    final l = StudioLocalizations.of(context);
    final offline = StudioProfile.current?.offlineOnly == true;
    void to(WorkbenchActivity activity) => _select(activity, toggle: false);
    return [
      CommandBarAction(
        id: 'create',
        icon: MaterialSymbols.add,
        label: l.createProject,
        hint: shortcutLabel('Ctrl Shift N'),
        onRun: _layout.createProject,
      ),
      CommandBarAction(
        id: 'open-folder',
        icon: MaterialSymbols.folderOpen,
        label: l.isEnglish ? 'Open folder' : '打开文件夹',
        hint: shortcutLabel('Ctrl O'),
        onRun: _layout.openFolder,
      ),
      CommandBarAction(
        id: 'scan-projects',
        icon: MaterialSymbols.manageSearch,
        label: l.isEnglish ? 'Scan projects' : '扫描项目',
        onRun: _layout.scanProjects,
      ),
      if (!offline)
        CommandBarAction(
          id: 'clone',
          icon: MaterialSymbols.cloudDownload,
          label: l.isEnglish ? 'Clone repository' : '克隆仓库',
          hint: shortcutLabel('Ctrl Shift G'),
          onRun: _layout.cloneRepository,
        ),
      CommandBarAction(
        id: 'sessions',
        icon: MaterialSymbols.forum,
        label: l.agentsTitle,
        hint: shortcutLabel('Ctrl Shift A'),
        onRun: () => to(WorkbenchActivity.agents),
      ),
      CommandBarAction(
        id: 'tools',
        icon: MaterialSymbols.construction,
        label: l.tools,
        onRun: () => to(WorkbenchActivity.tools),
      ),
      CommandBarAction(
        id: 'tutorial',
        icon: MaterialSymbols.menuBook,
        label: l.tutorial,
        onRun: () => to(WorkbenchActivity.tutorial),
      ),
      CommandBarAction(
        id: 'settings',
        icon: MaterialSymbols.settings,
        label: l.isEnglish ? 'Settings' : '设置',
        hint: shortcutLabel('Ctrl ,'),
        onRun: () => to(WorkbenchActivity.settings),
      ),
    ];
  }

  Project? get _activeProject =>
      _layout.activeProject ?? widget.editors.activeProject;

  /// 右栏收成右上角一个按钮浮层：1100–1280，1280+ 被用户收起后，
  /// 以及打开项目时的 720–1099 窄桌面窗口。
  bool _sideStackOverlayFor(double windowWidth) {
    if (windowWidth < Breakpoints.sidebarPersistent) return false;
    if (windowWidth < Breakpoints.threePane) {
      return _activeProject != null;
    }
    return windowWidth < Breakpoints.sidebarExpanded || !_sideStackVisible;
  }

  Widget _agentsPanel() {
    final hub = _agentsHub();
    // ListenableBuilder 订阅 _layout：面板被 `_retain` 切到后台时 activity 变
    // 化会重建这里，把 isActive=false 传给 HomeAgentsTab，它随即暂停 hub 的
    // 主机订阅，不在隐藏时继续轮询。返回的组件实例保持同一类型与键，
    // HomeAgentsTab 的 State（订阅、快照、搜索词）跨切换保留。
    return ListenableBuilder(
      listenable: _layout,
      builder: (context, _) {
        final active = _layout.activity == WorkbenchActivity.agents;
        return HomeAgentsTab(
          auth: widget.auth,
          store: widget.store,
          settings: widget.settings,
          harnessHub: hub,
          isActive: active,
          onOpenHerdrWorkspace: hub.hosts.any((host) => host is HerdrHost)
              ? () => _openHerdrWorkspace(hub)
              : null,
          onOpenSession: (row) => unawaited(
            openAgentSession(
              context,
              row: row,
              auth: widget.auth,
              store: widget.store,
              settings: widget.settings,
              harnessHub: hub,
            ),
          ),
          onOpenDetails: (row) => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => AgentSessionDetailsPage(row: row),
            ),
          ),
        );
      },
    );
  }

  void _openSideStackSession(
    BuildContext context,
    HarnessHub hub,
    HarnessSessionInfo session,
  ) {
    // 「⤢ 放大到中间」：会话属于当前打开的项目工作台时，切到中间主区的
    // 「事情/对话流」展示，不再另开会话页面。
    final workbenchProject = _layout.workbenchProject;
    if (workbenchProject != null &&
        ProjectWorkbenchView.sessionInProject(
          workbenchProject.path,
          session.cwd,
        )) {
      _closeSideStackOverlay();
      _layout.selectProjectSession(session);
      return;
    }
    final host = hub.hostById(session.hostId);
    if (host == null) return;
    final device = harnessDeviceOf(host);
    final row = AgentsIndexRow(
      session: session,
      hostKind: host.kind,
      hostLabel: agentsHostLabel(
        kind: host.kind,
        hostLabel: host.label,
        device: device,
      ),
      device: device,
    );
    _closeSideStackOverlay();
    unawaited(
      openAgentSession(
        context,
        row: row,
        auth: widget.auth,
        store: widget.store,
        settings: widget.settings,
        harnessHub: hub,
      ),
    );
  }

  /// The shared HarnessHub behind both the Agents panel and the right-hand
  /// SideStack's real 「在跑 / 在哪跑」 cards. One hub, one connection per host.
  HarnessHub _agentsHub() {
    final hub = _agents ??= HarnessHub(
      hosts: HarnessHosts.build(
        HubHostContext(
          auth: widget.auth,
          projectStore: widget.store,
          settings: widget.settings,
          projectRoot: '',
          desktop: AppPaths.isDesktop,
        ),
      ),
      desktop: AppPaths.isDesktop,
      hostBuildError: HarnessHosts.lastBuildError,
    );
    // 项目 ↔ Agent 双向同步：Herdr / 本机出现带 cwd 的新会话时把其项目根
    // 自动登记进总项目表（只读不写原目录）。与 hub 同生命周期。
    (_projectSyncBridge ??= HerdrProjectSyncBridge(
      hub: hub,
      store: widget.store,
    )).start();
    return hub;
  }

  /// 右栏「远端与同步」卡的云同步数据源：只读缓存拼快照，不发网络请求。
  CloudProjectActions _cloud() => _cloudActions ??= CloudProjectActions(
    auth: widget.auth,
    store: widget.store,
  );

  /// 云同步缓存的变更通知源：只有当前打开的是云项目才建（没云项目时
  /// 右栏用不到，省一个常驻监听）。
  Listenable? get _sideCloudSyncListenable =>
      _layout.activeProject?.isCloud == true ? _cloud() : null;

  /// 云项目同步状态快照（给右栏的只读数据）：会话可用性、缓存阶段、最后
  /// 同步时间来自 CloudCacheService 的内存缓存；「有本地改动未上传」来自
  /// CloudWorkspaceActivity 的进程内 dirty/pending 标记；「云端有更新」
  /// 缓存数据里没有可靠来源，传 null（卡片不显示这个状态）。
  CloudSyncSnapshot? _cloudSyncSnapshotOf(Project project) {
    if (!project.isCloud) return null;
    final actions = _cloud();
    final status = actions.status(project);
    final scope = actions.scope;
    final cloudId = project.cloudId;
    final online = actions.available;
    var localChanges = false;
    if (scope != null && cloudId != null) {
      final key = CloudWorkspaceActivity.key(scope, cloudId);
      localChanges =
          CloudWorkspaceActivity.dirty(key) ||
          CloudWorkspaceActivity.pending(key);
    }
    return CloudSyncSnapshot(
      online: online,
      phase: status.phase,
      localChanges: localChanges,
      cloudHasNewer: null,
      cachedAt: status.cachedAt,
      error: status.error,
    );
  }

  void _openHerdrWorkspace(HarnessHub hub) {
    HerdrHost? host;
    for (final candidate in hub.hosts) {
      if (candidate is HerdrHost) {
        host = candidate;
        break;
      }
    }
    if (host == null) return;
    final target = host;
    _layout.showCenterOverlay(
      (_) => WorkbenchHerdrWorkspaceView(
        key: ObjectKey(target),
        host: target,
        hub: hub,
        onClose: _layout.closeCenterOverlay,
      ),
    );
  }

  Widget _page(WorkbenchActivity activity) => _pages.putIfAbsent(
    activity,
    () => switch (activity) {
      WorkbenchActivity.explorer => HomeTab(
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
        harnessHub: _agentsHub(),
        embedded: true,
        showAgentsScope: false,
        onOpenProfile: () => _select(WorkbenchActivity.profile),
      ),
      WorkbenchActivity.agents => _agentsPanel(),
      WorkbenchActivity.profile => ProfileTab(
        auth: widget.auth,
        settings: widget.settings,
        store: widget.store,
      ),
      WorkbenchActivity.settings => SettingsPage(
        auth: widget.auth,
        settings: widget.settings,
        store: widget.store,
        showAi: StudioProfile.current?.offlineOnly != true,
      ),
      WorkbenchActivity.tools => FunctionsTab(
        store: widget.store,
        toolsTabBuilder: StudioProfile.current?.toolsTabBuilder,
        onOpenTerminal: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => TerminaxTerminalPage(store: widget.store),
          ),
        ),
        onOpenContentTool: StudioProfile.current?.toolsPageBuilder == null
            ? null
            : () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => ContentToolsPage(store: widget.store),
                ),
              ),
      ),
      WorkbenchActivity.tutorial => _tutorialPage(),
    },
  );

  Widget _tutorialPage() {
    final profile = StudioProfile.current;
    if (profile?.offlineOnly == true ||
        profile?.contentRepositoryFactory != null) {
      _content ??=
          profile?.contentRepositoryFactory?.call() ?? AssetContentRepository();
      return TutorialCenterPage(
        language: profile?.id ?? '',
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
        examples: _examples,
        repository: _content,
      );
    }
    return TutorialsTab(auth: widget.auth);
  }

  Widget _buildRetainedEditorHost({required bool embedded}) =>
      RetainedEditorHost(
        key: _editorHostKey,
        controller: widget.editors,
        showRestoreControl: false,
        embedded: embedded,
        child: const SizedBox.shrink(),
      );

  void _openProjectWorkbench(Project project) {
    final activeProject = widget.editors.activeProject;
    if (widget.editors.isVisible &&
        (_layout.workbenchProject == null ||
            activeProject == null ||
            !_sameProjectPath(activeProject, project))) {
      widget.editors.minimize();
    }
    _layout.closeCenterOverlay();
    _layout.openProjectWorkbench(project);
  }

  void _handleCommandSubmit(String value) {
    final text = value.trim();
    if (text.isEmpty) return;
    if (StudioProfile.current?.offlineOnly == true) return;
    final activeProject =
        _layout.workbenchProject ?? widget.editors.activeProject;
    if (activeProject != null) {
      if (_layout.workbenchProject == null) {
        _layout.openProjectWorkbench(activeProject);
      }
      _layout.closeCenterOverlay();
      _startProjectWorkbenchConversation(text);
      return;
    }
    _select(WorkbenchActivity.agents, toggle: false);
  }

  void _closeProjectWorkbench() {
    _closeSideStackOverlay();
    widget.editors.minimize();
    _layout.showProjects();
  }

  /// Explorer main area: the project table stays mounted offstage while the
  /// project workbench is open, so returning keeps its scroll and resolvers.
  ///
  /// On desktop (`!compact`), the single kept-alive [RetainedEditorHost] is
  /// embedded directly inside [ProjectWorkbenchView]'s 「代码」 tab content area
  /// so the outer project header and tabs remain persistently visible.
  /// On mobile (`compact`) or when opened directly without a workbench project,
  /// [RetainedEditorHost] covers the center area for full-screen editing.
  ///
  /// [cornerButton] says that the shell floats its side panel button over the
  /// top right corner, so the project page keeps that corner free.
  Widget _explorerMain({required bool compact, required bool cornerButton}) =>
      ListenableBuilder(
        listenable: Listenable.merge([_layout, widget.editors]),
        builder: (context, _) {
          final project = _layout.workbenchProject;
          final home = _page(WorkbenchActivity.explorer);
          final embedEditor = project != null && !compact;
          return Stack(
            fit: StackFit.expand,
            children: [
              _retain(
                key: const ValueKey('workbench-project-home'),
                visible: project == null && !widget.editors.isVisible,
                child: home,
              ),
              if (project != null)
                ProjectWorkbenchView(
                  project: project,
                  hub: _agentsHub(),
                  expandSession: _layout.selectedProjectSession,
                  embeddedEditorHost: embedEditor
                      ? _buildRetainedEditorHost(embedded: true)
                      : null,
                  editorActive: widget.editors.isVisible,
                  topBarInset: cornerButton && !widget.editors.isVisible
                      ? SideStackOverlay.buttonRoom
                      : 0,
                  onBackProjects: _closeProjectWorkbench,
                  onOpenFile: _layout.openProjectFile,
                  onOpenEditor: () => unawaited(_openProjectWorkbenchCode()),
                  onModeChanged: (mode) => _projectWorkbenchModeChanged(mode),
                  onStartConversation: (text) =>
                      _startProjectWorkbenchConversation(text),
                ),
              if (!embedEditor)
                IgnorePointer(
                  ignoring: !widget.editors.isVisible,
                  child: _buildRetainedEditorHost(embedded: false),
                ),
            ],
          );
        },
      );

  void _projectWorkbenchModeChanged(ProjectWorkbenchMode mode) {
    _workbenchMode = mode;
    if (mode != ProjectWorkbenchMode.code && widget.editors.isVisible) {
      // 「事情」「备份」「在哪跑」 keep the single retained editor minimized so
      // the project workbench remains visible; opening the editor or a file
      // later resumes the same retained host.
      widget.editors.minimize();
    }
  }

  /// 「代码」页签：该项目已有保活会话（含以它为主项目的工作区会话）就恢复
  /// 同一个键，绝不新建第二个 EditorPage；否则按最近记录 → README → 项目
  /// 入口/首个源码文件解析出首个真实文件再打开，不出现空白占位页。
  Future<void> _openProjectWorkbenchCode() async {
    final project = _layout.workbenchProject;
    if (project == null) return;
    final retainedKey = _retainedSessionKeyFor(project);
    if (retainedKey != null) {
      widget.editors.resumeSession(retainedKey);
      _layout.showFiles();
      return;
    }
    final initialPath = await resolveProjectEntryFile(project.path);
    if (!mounted || _workbenchMode != ProjectWorkbenchMode.code) return;
    final current = _layout.workbenchProject;
    if (current == null || current.id != project.id) return;
    _openProjectWorkbenchEditor(initialOpenPath: initialPath);
  }

  /// 与 home_page 旧打开路径同一条规则：该项目（含作为工作区主项目）已有
  /// 保活会话时恢复它，当前活跃的会话优先。
  String? _retainedSessionKeyFor(Project project) {
    final sessions = widget.editors.sessionInfos
        .where((session) => _sameProjectPath(session.project, project))
        .toList();
    if (sessions.isEmpty) return null;
    final active = widget.editors.activeSessionKey;
    for (final session in sessions) {
      if (session.key == active) return session.key;
    }
    return sessions.first.key;
  }

  static bool _sameProjectPath(Project a, Project b) {
    final first = p.normalize(p.absolute(a.path));
    final second = p.normalize(p.absolute(b.path));
    return Platform.isWindows
        ? first.toLowerCase() == second.toLowerCase()
        : first == second;
  }

  void _openProjectWorkbenchFile(String path) {
    _openProjectWorkbenchEditor(initialOpenPath: path);
  }

  void _startProjectWorkbenchConversation(String text) {
    _openProjectWorkbenchEditor(
      revealAgentPane: true,
      composerPrefill: text.trim().isEmpty
          ? null
          : ComposerDraft(text: text.trim()),
    );
  }

  void _openProjectWorkbenchEditor({
    String? initialOpenPath,
    bool revealAgentPane = false,
    ComposerDraft? composerPrefill,
  }) {
    final project = _layout.workbenchProject;
    if (project == null) return;
    widget.editors.open(
      project: project,
      auth: widget.auth,
      store: widget.store,
      settings: widget.settings,
      initialOpenPath: initialOpenPath,
      revealAgentPane: revealAgentPane,
      composerPrefill: composerPrefill,
      harnessHub: _agentsHub(),
    );
    _layout.showFiles();
  }

  @override
  void dispose() {
    _drop?.dispose();
    _sideStackAnim.dispose();
    _layout.unbindProjectFileOpener(this);
    widget.editors.removeListener(_editorsChanged);
    widget.editors.setRootBackHandling(true);
    _projectSyncBridge?.dispose();
    _agents?.dispose();
    _cloudActions?.dispose();
    _examples.dispose();
    _commandFocus.dispose();
    _pages.clear();
    _paneLayout.dispose();
    _layout.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final formFactor =
        widget.formFactor ??
        (AppPaths.isDesktop ? AppFormFactor.desktop : AppFormFactor.tablet);
    final workbenchTheme = WorkbenchTheme.from(
      Theme.of(context),
      formFactor: formFactor,
    );
    // 外壳子树只建一次：主题变化时 Theme 重建，child 引用不变就不会
    // 连带重建整棵外壳。
    final shell = LargeScreenScope(
      controller: _layout,
      formFactor: formFactor,
      child: Shortcuts(
        shortcuts: {
          _shortcut(LogicalKeyboardKey.keyN, shift: true):
              const _ProjectCommandIntent(_ProjectCommand.create),
          _shortcut(LogicalKeyboardKey.keyO): const _ProjectCommandIntent(
            _ProjectCommand.openFolder,
          ),
          if (StudioProfile.current?.offlineOnly != true)
            _shortcut(LogicalKeyboardKey.keyG, shift: true):
                const _ProjectCommandIntent(_ProjectCommand.clone),
          _shortcut(LogicalKeyboardKey.keyB): const _ToggleSidebarIntent(),
          _shortcut(LogicalKeyboardKey.keyK): const _ToggleCommandBarIntent(),
          _shortcut(LogicalKeyboardKey.keyE, shift: true):
              const _SelectActivityIntent(WorkbenchActivity.explorer),
          _shortcut(LogicalKeyboardKey.keyA, shift: true):
              const _SelectActivityIntent(WorkbenchActivity.agents),
          _shortcut(LogicalKeyboardKey.comma): const _SelectActivityIntent(
            WorkbenchActivity.settings,
          ),
        },
        child: Actions(
          actions: {
            _ProjectCommandIntent: CallbackAction<_ProjectCommandIntent>(
              onInvoke: (intent) {
                switch (intent.command) {
                  case _ProjectCommand.create:
                    _layout.createProject();
                  case _ProjectCommand.openFolder:
                    _layout.openFolder();
                  case _ProjectCommand.clone:
                    _layout.cloneRepository();
                }
                return null;
              },
            ),
            _ToggleSidebarIntent: CallbackAction<_ToggleSidebarIntent>(
              onInvoke: (_) {
                _toggleSidebar();
                return null;
              },
            ),
            _ToggleCommandBarIntent: CallbackAction<_ToggleCommandBarIntent>(
              onInvoke: (_) {
                _toggleCommandBar();
                return null;
              },
            ),
            _SelectActivityIntent: CallbackAction<_SelectActivityIntent>(
              onInvoke: (intent) {
                _select(intent.activity, toggle: false);
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: HarnessHubScope(
              hub: _agentsHub(),
              child: RetainedEditorScope(
                controller: widget.editors,
                // 桌面磨砂已停用（t15）：根背景始终是不透明桌面底色。
                child: Builder(
                  builder: (context) => LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final compact = width < Breakpoints.sidebarPersistent;
                      _layout.setCompact(compact);
                      return ListenableBuilder(
                        listenable: Listenable.merge([
                          _layout,
                          _paneLayout,
                          widget.store,
                        ]),
                        builder: (context, _) => _withTitleBar(
                          context,
                          width,
                          SafeArea(child: _body(width, compact)),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([widget.editors, _layout]),
      builder: (context, child) => PopScope(
        canPop: !widget.editors.isVisible && _layout.showsWorkspace,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (!_layout.showsWorkspace) {
            _select(WorkbenchActivity.explorer, toggle: false);
          } else {
            unawaited(widget.editors.handleBack());
          }
        },
        child: child!,
      ),
      child: Theme(
        data: workbenchTheme,
        // 桌面磨砂已停用：只把深浅色同步给原生窗口（material: 'none'）。
        child: WindowBackdropSync(
          frosted: false,
          dark: workbenchTheme.brightness == Brightness.dark,
          child: DesktopWindowPlacementSync(
            settings: widget.settings,
            enabled: _isDesktopFormFactor,
            child: shell,
          ),
        ),
      ),
    );
  }

  SingleActivator _shortcut(LogicalKeyboardKey key, {bool shift = false}) =>
      SingleActivator(
        key,
        control: !Platform.isMacOS,
        meta: Platform.isMacOS,
        shift: shift,
      );

  bool get _isDesktopFormFactor =>
      (widget.formFactor ??
          (AppPaths.isDesktop
              ? AppFormFactor.desktop
              : AppFormFactor.tablet)) ==
      AppFormFactor.desktop;

  /// 标题栏左段的宽：跟下面左栏同宽，输入框才在左栏右边那一段里居中。
  double _leadingWidthFor(double width) {
    if (!_layout.sidebarVisible || width < Breakpoints.sidebarPersistent) {
      return 0;
    }
    if (width < Breakpoints.threePane) return railWidthOf(width);
    _paneLayout.applyWindowWidth(width, notify: false);
    return _paneLayout.leftWidth;
  }

  /// 桌面平台在内容上面加一行自绘标题栏；其他平台原样返回。
  Widget _withTitleBar(BuildContext context, double width, Widget child) {
    if (!_isDesktopFormFactor) return child;
    final showOverlayButton = _sideStackOverlayFor(width);
    return Column(
      children: [
        WindowTitleBar(
          leadingWidth: _leadingWidthFor(width),
          center:
              widget.titleBarCenter ??
              CommandField(
                focusNode: _commandFocus,
                settings: widget.settings,
                projects: widget.store.projects
                    .where((project) => !project.isCloud)
                    .toList(),
                actions: _commandBarActions(context),
                onOpenProject: _openProjectWorkbench,
                onSubmit: _handleCommandSubmit,
              ),
          trailingAction: showOverlayButton
              ? SideStackOverlayButton(
                  hub: _agentsHub(),
                  active:
                      width < Breakpoints.sidebarExpanded &&
                      _sideStackOverlayOpen,
                  onPressed: width >= Breakpoints.sidebarExpanded
                      ? _toggleSideStack
                      : _toggleSideStackOverlay,
                )
              : null,
        ),
        Expanded(child: child),
      ],
    );
  }

  Widget _body(double width, bool compact) {
    final workspace = _layout.showsWorkspace;
    // 窗口宽度喂给拖宽控制：先缩右、再缩左、再按四档收起。
    _paneLayout.applyWindowWidth(width, notify: false);
    final sidebarVisible = _layout.sidebarVisible;
    final railWidth = sidebarVisible ? railWidthOf(width) : 0.0;
    // 展开带字档（1100+）用用户拖的左栏宽并放分隔线；图标条、收起态与抽屉不拖。
    final railExpanded =
        !compact && sidebarVisible && width >= Breakpoints.threePane;
    final leftWidth = !sidebarVisible
        ? 0.0
        : (railExpanded ? _paneLayout.leftWidth : railWidth);
    final sideStackOverlay = _sideStackOverlayFor(width);
    final rightWidth = _paneLayout.rightWidth;
    _page(_layout.activity);
    final hub = _agentsHub();

    final sidebar = ListenableBuilder(
      listenable: Listenable.merge([
        widget.auth,
        widget.store,
        hub,
        _layout.localCopies,
      ]),
      builder: (context, _) {
        final user = widget.auth.user;
        final avatar = user?.avatarUrl ?? '';
        final localProjects = widget.store.projects
            .where((project) => !project.isCloud)
            .toList();
        final favorites = localProjects
            .where((project) => project.favorite)
            .toList();
        // 项目态的「切换项目」列表：当前项目 + 收藏，去重，组内按最近打开。
        // 主页态（无打开项目）为空，侧栏回退显示收藏列表。左栏不放 Agents
        // 列表（与会话页重复）。
        // 项目页停在「事情」「备份」「在哪跑」时编辑器收在后台，也算项目态。
        final activeProject =
            widget.editors.activeProject ??
            (workspace ? _layout.workbenchProject : null);
        final projectList = activeProject == null
            ? const <Project>[]
            : _switchProjects(activeProject, localProjects);
        // 「会话」徽标：等你（醒目）/ 工作中（普通），0 不显示。
        final counts = statusCounts(hub.allSessions);
        return WorkbenchSidebar(
          selected: _layout.activity,
          onSelected: (activity) {
            if (compact) _scaffoldKey.currentState?.closeDrawer();
            _select(activity, toggle: false);
          },
          favorites: favorites,
          onOpenFavorite: (project) {
            if (compact) _scaffoldKey.currentState?.closeDrawer();
            _openProjectFromSidebar(project);
          },
          accountLabel: user?.nickname,
          avatarImage: avatar.isEmpty ? null : NetworkImage(avatar),
          projectCount: localProjects.length,
          sessionCount: hub.allSessions.length,
          width: compact ? Breakpoints.sidebarExpandedWidth : leftWidth,
          showBrand: compact || !_isDesktopFormFactor,
          sessionsBadge: SidebarSessionsBadge(
            working: counts.working,
            waiting: counts.waiting,
          ),
          projectList: projectList,
          currentProjectId: activeProject?.id,
          projectSessions: _latestSessionStatuses(
            projectList.isEmpty ? favorites : projectList,
            hub.allSessions,
          ),
          unpushedCounts: {
            for (final MapEntry(:key, :value)
                in _layout.localCopies.value.entries)
              if ((value.unpushed ?? 0) > 0) key: value.unpushed!,
          },
          onOpenProject: (project) {
            if (compact) _scaffoldKey.currentState?.closeDrawer();
            _openProjectFromSidebar(project);
          },
        );
      },
    );

    final mainArea = AnimatedBuilder(
      animation: _sideStackAnim,
      builder: (context, _) {
        final rawT = _sideStackAnim.value;
        final reduced = QfliMotion.reduceMotionOf(context);
        final t = QfliMotion.curve(context, QfliMotion.move).transform(rawT);
        // 1280+ 常驻档才有右栏槽位；展开/收起动画期间保持挂载，收起动画
        // 播完（rawT 归零）才卸载，槽位外的点击自然不被拦截。
        final inSideBand = width >= Breakpoints.sidebarExpanded;
        final showSlot = inSideBand && (_sideStackVisible || rawT > 0);
        // 减弱动态：不移动，只淡入淡出，宽度保持满档直到动画结束。
        final widthT = reduced ? (rawT <= 0 ? 0.0 : 1.0) : t;
        final inset = inSideBand ? rightWidth * widthT : 0.0;
        return Stack(
          children: [
            Positioned.fill(
              key: const ValueKey('workbench-center'),
              right: inset,
              child: _center(
                workspace,
                compact: compact,
                cornerButton: sideStackOverlay && !_isDesktopFormFactor,
                sideStackFraction: inSideBand ? widthT : 0.0,
              ),
            ),
            if (showSlot)
              Positioned(
                key: const ValueKey('workbench-side-stack-slot'),
                right: 0,
                top: 0,
                bottom: 0,
                width: rightWidth,
                child: t >= 0.999
                    ? SideStack(
                        visible: true,
                        onToggle: _toggleSideStack,
                        hub: hub,
                        onOpenSession: (session) =>
                            _openSideStackSession(context, hub, session),
                        project: _activeProject,
                        onOpenProjectFile: _layout.openProjectFile,
                        selectedProjectSession: _layout.selectedProjectSession,
                        onSelectProjectSession: _layout.selectProjectSession,
                        cloudSyncStatusOf: _cloudSyncSnapshotOf,
                        cloudSyncListenable: _sideCloudSyncListenable,
                      )
                    : ClipRect(
                        child: Transform.translate(
                          offset: Offset(
                            reduced ? 0 : rightWidth * 0.35 * (1 - t),
                            0,
                          ),
                          child: Opacity(
                            opacity: t.clamp(0.0, 1.0),
                            child: SideStack(
                              visible: true,
                              onToggle: _toggleSideStack,
                              hub: hub,
                              onOpenSession: (session) =>
                                  _openSideStackSession(context, hub, session),
                              project: _activeProject,
                              onOpenProjectFile: _layout.openProjectFile,
                              selectedProjectSession:
                                  _layout.selectedProjectSession,
                              onSelectProjectSession:
                                  _layout.selectProjectSession,
                              cloudSyncStatusOf: _cloudSyncSnapshotOf,
                              cloudSyncListenable: _sideCloudSyncListenable,
                            ),
                          ),
                        ),
                      ),
              ),
            // 右栏与主区之间的分隔线：向左拖右栏变宽。只在常驻档渲染；
            // 叠在右栏上面，缝两边各一半都能抓住。
            if (showSlot)
              Positioned(
                key: const ValueKey('workbench-side-divider'),
                right: inset - Breakpoints.paneDividerHitWidth / 2,
                top: 0,
                bottom: 0,
                child: PaneDivider(
                  onDragBy: (dx) => _paneLayout.dragRightBy(-dx),
                  onReset: _paneLayout.resetRight,
                ),
              ),
            // 1100–1280 或右栏收起时：桌面版由顶部标题栏按钮呼出浮层面板，不压住
            // 主区「说件事」按钮；平板无自绘标题栏，沿用内置右上角按钮（编辑器
            // 展开时让位，避免遮挡编辑器右上角「更多」菜单）。
            if (sideStackOverlay &&
                !_isDesktopFormFactor &&
                !widget.editors.isVisible)
              Positioned.fill(
                key: const ValueKey('workbench-side-stack-overlay'),
                child: SideStackOverlay(
                  hub: hub,
                  onOpenSession: (session) =>
                      _openSideStackSession(context, hub, session),
                  project: _activeProject,
                  onOpenProjectFile: _layout.openProjectFile,
                  selectedProjectSession: _layout.selectedProjectSession,
                  onSelectProjectSession: _layout.selectProjectSession,
                  cloudSyncStatusOf: _cloudSyncSnapshotOf,
                  cloudSyncListenable: _sideCloudSyncListenable,
                ),
              ),
            if (sideStackOverlay &&
                _isDesktopFormFactor &&
                _sideStackOverlayOpen) ...[
              Positioned.fill(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 0, end: 1),
                  duration: QfliMotion.duration(context, QfliMotion.swap),
                  builder: (context, value, _) => GestureDetector(
                    onTap: _closeSideStackOverlay,
                    child: ColoredBox(
                      color: Theme.of(
                        context,
                      ).colorScheme.scrim.withValues(alpha: 0.14 * value),
                    ),
                  ),
                ),
              ),
              Positioned(
                key: SideStackOverlay.panelKey,
                top: 0,
                right: 0,
                bottom: 0,
                width: SideStack.width,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(begin: 1, end: 0),
                  duration: QfliMotion.duration(context, QfliMotion.enter),
                  curve: QfliMotion.curve(context, QfliMotion.enterCurve),
                  builder: (context, value, child) => Transform.translate(
                    offset: Offset(value * 28, 0),
                    child: Opacity(opacity: 1 - value, child: child),
                  ),
                  child: SideStack(
                    visible: true,
                    onToggle: _closeSideStackOverlay,
                    hub: hub,
                    onOpenSession: (session) =>
                        _openSideStackSession(context, hub, session),
                    project: _activeProject,
                    onOpenProjectFile: _openProjectFileFromSideStackOverlay,
                    selectedProjectSession: _layout.selectedProjectSession,
                    onSelectProjectSession: _layout.selectProjectSession,
                    cloudSyncStatusOf: _cloudSyncSnapshotOf,
                    cloudSyncListenable: _sideCloudSyncListenable,
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );

    if (compact) {
      return Scaffold(
        key: _scaffoldKey,
        drawer: Drawer(child: sidebar),
        body: mainArea,
      );
    }
    // 分隔线盖在两栏的接缝上，不占宽度：主区卡片紧贴左栏右边开始
    // （preview 左栏 208，卡片从 208 起）。
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sidebarVisible && leftWidth > 0)
              SizedBox(width: leftWidth, child: sidebar),
            Expanded(child: mainArea),
          ],
        ),
        // 左栏与主区之间的分隔线：只在展开带字档渲染，图标条和抽屉不拖。
        if (railExpanded)
          Positioned(
            key: const ValueKey('workbench-rail-divider'),
            left: leftWidth - Breakpoints.paneDividerHitWidth / 2,
            top: 0,
            bottom: 0,
            child: PaneDivider(
              onDragBy: _paneLayout.dragLeftBy,
              onReset: _paneLayout.resetLeft,
            ),
          ),
      ],
    );
  }

  /// 每个项目最近一条会话的状态，跟项目表「在做的事」同一套匹配：目录归一
  /// 化后相等，取更新时间最新的。
  static Map<String, HarnessSessionStatus> _latestSessionStatuses(
    List<Project> projects,
    Iterable<HarnessSessionInfo> sessions,
  ) {
    if (projects.isEmpty) return const {};
    final latest = <String, HarnessSessionInfo>{};
    for (final session in sessions) {
      final cwd = session.cwd;
      if (cwd == null || cwd.isEmpty) continue;
      final key = canonicalPathKey(cwd);
      final existing = latest[key];
      final at = session.updatedAt;
      final existingAt = existing?.updatedAt;
      if (existing == null ||
          (at != null && (existingAt == null || at.isAfter(existingAt)))) {
        latest[key] = session;
      }
    }
    return {
      for (final project in projects)
        if (latest[canonicalPathKey(project.path)] case final session?)
          project.id: session.status,
    };
  }

  /// 项目态「切换项目」列表：当前置顶，其余按 lastOpenedAt 去重排序，
  /// 最多 8 个（用户原话「收藏/最近」，本地项目都有 lastOpenedAt，全部
  /// 参与排序）。
  static List<Project> _switchProjects(
    Project activeProject,
    List<Project> localProjects,
  ) {
    final rest =
        localProjects
            .where((project) => project.id != activeProject.id)
            .toList()
          ..sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    return [activeProject, ...rest.take(7)];
  }

  void _openProjectFromSidebar(Project project) {
    _openProjectWorkbench(project);
  }

  /// _center 的 MediaQueryData：父数据与尺寸都没变时复用同一实例，
  /// 保活页收不到 MediaQuery 的继承变更通知。
  MediaQueryData _centerMediaQueryFor(MediaQueryData parent, Size size) {
    if (_centerMediaQueryData == null ||
        _centerMediaParent != parent ||
        _centerMediaSize != size) {
      _centerMediaParent = parent;
      _centerMediaSize = size;
      _centerMediaQueryData = parent.copyWith(size: size);
    }
    return _centerMediaQueryData!;
  }

  /// _center 的 ThemeData：父主题、面板形态、面板色与 snack 宽度都没变时
  /// 复用同一实例，保活页收不到 Theme 的继承变更通知。
  ThemeData _centerThemeFor(
    ThemeData parent, {
    required bool useSheet,
    required Color sheetColor,
    required double snackBarWidth,
  }) {
    if (_centerThemeData == null ||
        _centerThemeParent != parent ||
        _centerThemeUseSheet != useSheet ||
        _centerThemeSheetColor != sheetColor ||
        _centerThemeSnackBarWidth != snackBarWidth) {
      _centerThemeParent = parent;
      _centerThemeUseSheet = useSheet;
      _centerThemeSheetColor = sheetColor;
      _centerThemeSnackBarWidth = snackBarWidth;
      _centerThemeData = parent.copyWith(
        scaffoldBackgroundColor: useSheet
            ? sheetColor
            : parent.scaffoldBackgroundColor,
        appBarTheme: parent.appBarTheme.copyWith(
          backgroundColor: useSheet
              ? sheetColor
              : parent.appBarTheme.backgroundColor,
        ),
        snackBarTheme: parent.snackBarTheme.copyWith(width: snackBarWidth),
      );
    }
    return _centerThemeData!;
  }

  Widget _center(
    bool workspace, {
    required bool compact,
    required bool cornerButton,
    required double sideStackFraction,
  }) => LayoutBuilder(
    builder: (context, constraints) {
      final tokens = Theme.of(context).extension<QfliTokens>();
      final parentTheme = Theme.of(context);
      final parentMedia = MediaQuery.of(context);
      final sheetColor =
          tokens?.card ?? parentTheme.colorScheme.surfaceContainerLow;
      final useSheet = _isDesktopFormFactor && !compact && tokens != null;
      final snackBarWidth = (constraints.maxWidth - 32)
          .clamp(0.0, 480.0)
          .toDouble();
      final scaffold = MediaQuery(
        data: _centerMediaQueryFor(parentMedia, constraints.biggest),
        child: Theme(
          data: _centerThemeFor(
            parentTheme,
            useSheet: useSheet,
            sheetColor: sheetColor,
            snackBarWidth: snackBarWidth,
          ),
          child: ScaffoldMessenger(
            key: _scaffold,
            child: Scaffold(
              key: const ValueKey('workbench-center-scaffold'),
              body: Stack(
                fit: StackFit.expand,
                children: [
                  // 编辑器宿主只在「项目」工作区显示；选中会话、工具等其他活动
                  // 时隐藏，让对应面板露出。
                  _retain(
                    key: const ValueKey('workbench-editor-host'),
                    visible:
                        workspace &&
                        _layout.activity == WorkbenchActivity.explorer &&
                        _layout.centerOverlay == null,
                    child: _explorerMain(
                      compact: compact,
                      cornerButton: cornerButton,
                    ),
                  ),
                  for (final entry in _pages.entries)
                    if (entry.key != WorkbenchActivity.explorer)
                      _retain(
                        key: ValueKey(entry.key),
                        visible: entry.key == _layout.activity,
                        child: entry.value,
                      ),
                  if (_layout.centerOverlay case final overlay?)
                    _retain(
                      key: const ValueKey('workbench-center-overlay'),
                      visible: workspace,
                      child: Builder(builder: overlay),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!useSheet) return scaffold;
      // 桌面主区统一套一层顶部圆角卡片（.sheet，圆角全 app 只有 8 一个数），
      // 所有页面共享同一轮廓。右栏展开/收起动画期间右边距随宽度同步变化，
      // 不闪跳。保持不透明。
      // 圆角外面那一小块和右边距要自己铺桌面底色，不然会透出窗口底。
      return ColoredBox(
        color: tokens.bgDesktop,
        child: Container(
          margin: EdgeInsets.only(right: 12 * (1 - sideStackFraction)),
          decoration: BoxDecoration(
            color: sheetColor,
            borderRadius: QfliTokens.radiusTop,
            border: Border.all(color: tokens.line, width: 0.75),
          ),
          clipBehavior: Clip.antiAlias,
          child: scaffold,
        ),
      );
    },
  );

  Widget _retain({Key? key, required bool visible, required Widget child}) =>
      Offstage(
        key: key,
        offstage: !visible,
        child: RepaintBoundary(
          child: TickerMode(
            enabled: visible,
            child: ExcludeFocus(
              excluding: !visible,
              child: ExcludeSemantics(
                excluding: !visible,
                child: IgnorePointer(
                  ignoring: !visible,
                  child: _AnimatedReveal(visible: visible, child: child),
                ),
              ),
            ),
          ),
        ),
      );
}

enum _ProjectCommand { create, openFolder, clone }

class _ProjectCommandIntent extends Intent {
  const _ProjectCommandIntent(this.command);
  final _ProjectCommand command;
}

class _ToggleSidebarIntent extends Intent {
  const _ToggleSidebarIntent();
}

class _ToggleCommandBarIntent extends Intent {
  const _ToggleCommandBarIntent();
}

class _SelectActivityIntent extends Intent {
  const _SelectActivityIntent(this.activity);
  final WorkbenchActivity activity;
}

/// 切换侧栏页签时给刚显露的页面播一次 120ms 轻淡入，保留后台页面状态不变。
class _AnimatedReveal extends StatefulWidget {
  const _AnimatedReveal({required this.visible, required this.child});

  final bool visible;
  final Widget child;

  @override
  State<_AnimatedReveal> createState() => _AnimatedRevealState();
}

class _AnimatedRevealState extends State<_AnimatedReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  );

  @override
  void didUpdateWidget(covariant _AnimatedReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && !oldWidget.visible) {
      _controller.duration = QfliMotion.duration(context, QfliMotion.swap);
      _controller.forward(from: 0);
    } else if (!widget.visible && oldWidget.visible) {
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curve = QfliMotion.curve(context, QfliMotion.move);
    final reduced = QfliMotion.reduceMotionOf(context);
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = curve.transform(_controller.value);
        return Opacity(
          opacity: t.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: reduced || t >= 0.999
                ? Offset.zero
                : Offset(0, (1 - t) * 4),
            child: child,
          ),
        );
      },
    );
  }
}
