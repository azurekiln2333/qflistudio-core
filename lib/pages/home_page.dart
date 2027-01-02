import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../chat/composer_draft.dart';
import '../content/asset_content_repository.dart';
import '../content/content_repository.dart';
import '../editor/retained_editor_host.dart';
import '../github/github_auth_controller.dart';
import '../github/github_models.dart';
import '../github/github_scope.dart';
import '../github/github_project_links.dart';
import '../harness/harness_host.dart';
import '../harness/harness_session_target.dart';
import '../harness/hub/agents_index.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/hub/harness_hub_scope.dart';
import '../harness/hub/harness_hosts.dart';
import '../harness/ui/agent_session_details_page.dart';
import '../harness/ui/agents_entry.dart';
import '../harness/ui/home_agents_tab.dart';
import '../models/project.dart';
import '../config/api_config.dart';
import '../services/cloud_project_actions.dart';
import '../services/archive_share_service.dart';
import '../services/app_paths.dart';
import '../services/api_client.dart';
import '../services/cloud_sync_service.dart';
import '../git/git_backend.dart';
import '../services/example_code_store.dart';
import '../services/git_clone_service.dart';
import '../services/project_templates.dart';
import '../services/path_key.dart';
import '../services/picker_service.dart';
import '../services/project_zip_service.dart';
import '../services/studio_profile.dart';
import '../services/task_activity_service.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../theme/qfli_tokens.dart';
import '../theme/qfli_motion.dart';
import '../workbench/account_project_store.dart';
import '../workbench/local_copy.dart';
import '../workbench/local_copy_sizes.dart';
import '../workbench/project_origin_labels.dart';
import '../widgets/home_project_filters.dart';
import '../widgets/home_project_swipe.dart';
import '../widgets/home_scope_bar.dart';
import '../widgets/material_symbols.dart';
import '../widgets/project_activity_sections.dart';
import '../theme/qfli_glass.dart';
import '../theme/qfli_glass_enabled_builder.dart';
import '../widgets/collapsed_search_field.dart';
import 'git/git_clone_dialog.dart';
import 'git/github_repository_list.dart';
import 'home_project_tabs.dart';
import 'local_content_pages.dart';
import 'project_open_page.dart';
import 'quick_tools_page.dart';
import 'terminax_terminal_page.dart';
import '../i18n/studio_localizations.dart';
import 'community/post_list_page.dart';
import '../widgets/home_git_clone_tasks.dart';
import '../widgets/project_card.dart';
import '../widgets/project_card_action.dart';
import '../widgets/project_detail_sheet.dart';
import '../widgets/project_dialogs.dart';
import '../widgets/project_icon_picker.dart';
import '../widgets/project_list_view.dart';
import '../widgets/retained_page.dart';
import '../widgets/scan_projects_dialog.dart';
import 'profile_page.dart';
import '../services/local_audit_service.dart';
import '../editor/open_performance.dart';
import '../services/local_stats_service.dart';
import '../workspace/saved_workspace.dart';
import '../workspace/saved_workspaces_tab.dart';
import '../workspace/workspace_store.dart';
import '../shell/desktop_home_view.dart';
import '../shell/desktop_project_table.dart';
import '../shell/project_workbench_view.dart';
import '../services/file_service.dart';
import '../shell/side_stack.dart';
import '../shell/large_screen_controller.dart';
import '../workspace/workspace_dialogs.dart';
import '../workspace/workspace_member_editor.dart';
import '../workspace/workspace_picker_sheet.dart';

/// 应用外壳：功能、教程、示例和个人页均为独立页面。
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    required this.store,
    required this.auth,
    required this.settings,
    this.workspaceStore,
  });

  final ProjectStore store;
  final AuthStore auth;
  final SettingsStore settings;

  /// Optional workspace store. Tests inject a per-fixture store so the shared
  /// `WorkspaceStore.instance` `_pending` queue never leaks across scenes;
  /// production leaves this null and [HomeTab] uses the singleton.
  final WorkspaceStore? workspaceStore;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _currentIndex = ValueNotifier<int>(0);
  final _examples = ExampleCodeStore();

  ContentRepository? _contentRepository;

  // Tutorial and example tabs share one lazy asset load and parse.
  ContentRepository get _sharedContentRepository => _contentRepository ??=
      StudioProfile.current?.contentRepositoryFactory?.call() ??
      AssetContentRepository();
  late final PageController _pageController;
  final Map<int, Widget> _pages = {};
  late Widget _pageView;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _pageView = _createPageView();
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store ||
        oldWidget.auth != widget.auth ||
        oldWidget.settings != widget.settings) {
      _pages.clear();
      _pageView = _createPageView();
    }
  }

  Widget _createPageView() => PageView.builder(
    key: const ValueKey('home-page-view'),
    controller: _pageController,
    // Four pages: home, tools, content and profile. Tutorials and example code
    // share one page (R6), so the separate example destination is gone; the
    // remaining pages keep their old indexes.
    itemCount: 4,
    onPageChanged: (index) => _currentIndex.value = index,
    itemBuilder: (context, index) => _pages.putIfAbsent(index, () {
      final profile = StudioProfile.current;
      return RetainedPage(
        key: ValueKey('home-page-$index'),
        child: ValueListenableBuilder<int>(
          valueListenable: _currentIndex,
          child: _buildPage(
            this.context,
            index,
            // Content tabs fall back to their local variants when the product
            // has a bundled content source, and for every offline-only product.
            // A networked product still ships its own catalog and must read it
            // from assets rather than from the server.
            profile?.offlineOnly == true ||
                profile?.contentRepositoryFactory != null,
            profile,
          ),
          builder: (context, selected, child) =>
              TickerMode(enabled: selected == index, child: child!),
        ),
      );
    }),
  );

  @override
  void dispose() {
    _pageController.dispose();
    _currentIndex.dispose();
    _examples.dispose();
    super.dispose();
  }

  void _selectPage(int index) {
    if (!_pageController.hasClients) return;
    final page = _pageController.page ?? _currentIndex.value.toDouble();
    if ((page - index).abs() < 0.001) return;
    if ((page - index).abs() > 1) {
      _pageController.jumpToPage(index);
      return;
    }
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final extendedRail = MediaQuery.sizeOf(context).width >= 1200;
    final destinations = [
      NavigationDestination(
        icon: const SymbolIcon(MaterialSymbols.gridView),
        selectedIcon: const SymbolIcon(MaterialSymbols.gridViewFill),
        label: l10n.homeNavProjects,
      ),
      NavigationDestination(
        icon: const SymbolIcon(MaterialSymbols.construction),
        selectedIcon: const SymbolIcon(MaterialSymbols.constructionFill),
        label: l10n.tools,
      ),
      NavigationDestination(
        icon: const SymbolIcon(MaterialSymbols.menuBook),
        selectedIcon: const SymbolIcon(MaterialSymbols.menuBookFill),
        label: l10n.tutorial,
      ),
      // Tutorials and example code are one page; there is no separate example
      // destination any more (R6).
      // The profile page is always offered, including for offline-only products.
      // It used to be replaced by the examples tab under `isOffline`, which made
      // the account/settings entry unreachable; the page itself now hides its
      // networked sections when `offlineOnly` is set.
      NavigationDestination(
        icon: const SymbolIcon(MaterialSymbols.person),
        selectedIcon: const SymbolIcon(MaterialSymbols.personFill),
        label: l10n.profile,
      ),
    ];
    return QfliGlassEnabledBuilder(
      settings: widget.settings,
      builder: (context, enabled) {
        final useGlass = enabled && (ModalRoute.isCurrentOf(context) ?? true);
        return BackdropGroup(
          child: _HomeGlass(
            enabled: useGlass,
            child: Scaffold(
              extendBody: !wide && useGlass,
              body: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide) ...[
                    ValueListenableBuilder<int>(
                      valueListenable: _currentIndex,
                      builder: (context, selected, _) => NavigationRail(
                        selectedIndex: selected,
                        onDestinationSelected: _selectPage,
                        extended: extendedRail,
                        labelType: extendedRail
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.all,
                        groupAlignment: -0.7,
                        destinations: [
                          for (final destination in destinations)
                            NavigationRailDestination(
                              icon: destination.icon,
                              selectedIcon: destination.selectedIcon,
                              label: Text(destination.label),
                            ),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1, thickness: 1),
                  ],
                  Expanded(child: _pageView),
                ],
              ),
              bottomNavigationBar: wide
                  ? null
                  : ValueListenableBuilder<int>(
                      valueListenable: _currentIndex,
                      builder: (context, selected, _) => QfliGlass(
                        role: QfliGlassRole.bar,
                        enabled: useGlass,
                        child: NavigationBar(
                          backgroundColor: Colors.transparent,
                          elevation: 0,
                          selectedIndex: selected,
                          onDestinationSelected: _selectPage,
                          destinations: destinations,
                        ),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPage(
    BuildContext context,
    int index,
    bool offline,
    StudioProfile? profile,
  ) {
    return switch (index) {
      0 => HomeTab(
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
        workspaceStore: widget.workspaceStore,
        onOpenProfile: () => _selectPage(3),
      ),
      1 => FunctionsTab(
        store: widget.store,
        toolsTabBuilder: profile?.toolsTabBuilder,
        onOpenTerminal: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TerminaxTerminalPage(store: widget.store),
          ),
        ),
        onOpenContentTool: _isContentProduct
            ? () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => ContentToolsPage(store: widget.store),
                ),
              )
            : null,
      ),
      2 =>
        offline
            ? TutorialCenterPage(
                language: profile!.id,
                store: widget.store,
                auth: widget.auth,
                settings: widget.settings,
                examples: _examples,
                repository: _sharedContentRepository,
              )
            : TutorialsTab(auth: widget.auth),
      3 => ProfileTab(
        auth: widget.auth,
        settings: widget.settings,
        store: widget.store,
      ),
      _ => const SizedBox.shrink(),
    };
  }

  bool get _isContentProduct =>
      StudioProfile.current?.toolsPageBuilder != null ||
      switch (StudioProfile.current?.productKey) {
        StudioProductCatalog.jsonKey ||
        StudioProductCatalog.noteKey ||
        StudioProductCatalog.sqlabKey => true,
        _ => false,
      };
}

/// 主页 Tab：项目列表 + 搜索 + 更多操作。
/// 项目页签：全部项目 / 历史项目 / 收藏项目，联网产品另有云端项目。
/// 页签顺序可由用户长按拖动调整，并保存在本机。
class HomeTab extends StatefulWidget {
  const HomeTab({
    super.key,
    required this.store,
    required this.auth,
    required this.settings,
    this.tabOrderStore,
    this.workspaceStore,
    this.agentsTabBuilder,
    this.harnessHub,
    this.embedded = false,
    this.showAgentsScope = true,
    this.onOpenProfile,
  });

  final ProjectStore store;
  final AuthStore auth;
  final SettingsStore settings;
  final bool embedded;
  final bool showAgentsScope;
  final VoidCallback? onOpenProfile;

  /// Where the dragged tab order is saved. The app leaves this null and uses
  /// the file-backed store; tests inject an in-memory backend.
  final HomeTabOrderStore? tabOrderStore;
  final WorkspaceStore? workspaceStore;

  /// Overrides session content without replacing Home's navigation. Called
  /// only on first selection, so navigation tests need no host or disk access.
  final WidgetBuilder? agentsTabBuilder;

  /// The hub the Agents tab and the 「说件事」 launcher share. Null in the app,
  /// which lazily builds the real one; tests inject a fake-backed hub.
  final HarnessHub? harnessHub;

  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeCloneTaskState {
  _HomeCloneTaskState({
    required this.id,
    required this.name,
    required this.cancellation,
  });

  final int id;
  final String name;
  final GitCloneCancellation cancellation;
  GitCloneProgress progress = const GitCloneProgress(
    stage: GitCloneStage.preparing,
  );
  bool cancelling = false;
}

/// 手机端首页的两段：项目 / 工作区。screens.md 第 1 节。
enum _HomeSegment { projects, workspaces }

enum _DesktopQuickFilter { none, unpushed, notBackedUp, notDownloaded, fork }

/// 主页 Tab 的状态：项目列表 + 搜索 + 更多操作 + 可拖动的项目页签。
class _HomeTabState extends State<HomeTab>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  WorkspaceStore get _workspaces =>
      widget.workspaceStore ?? WorkspaceStore.instance;
  final _searchController = TextEditingController();
  final _searchButtonFocus = FocusNode();
  bool _searchOpen = false;
  String _query = '';
  String _languageFilter = '';

  bool _scrolled = false;
  late final _glassFade = AnimationController(
    vsync: this,
    duration: QfliMotion.enter,
    reverseDuration: QfliMotion.exit,
  );
  AccountProjectStore? _accountProjects;

  void _bindAccountProjects() {
    _accountProjects?.dispose();
    final scope = _cloudActions.scope;
    _accountProjects = scope == null ? null : AccountProjectStore(scope: scope);
    final store = _accountProjects;
    if (store != null) unawaited(store.load());
  }

  int _gitRefreshRevision = 0;
  RetainedEditorController? _retainedEditor;
  LargeScreenController? _workbenchLayout;
  LocalCopyResolver? _localCopies;
  final LocalCopySizes _localCopySizes = LocalCopySizes();

  /// 手机筛选条里「没推送、没备份」这些状态筛选，跟「全部」那页共用。
  final HomeProjectFilterController _statusFilters =
      HomeProjectFilterController();

  /// 把本机状态交给外壳：左栏收藏行尾的「没推送」数用同一份数据。
  void _shareLocalCopies() {
    final statuses = _localCopies?.statuses;
    if (!mounted || statuses == null) return;
    _workbenchLayout?.localCopies.value = statuses;
  }

  /// Keeps exactly one persistent [LocalCopyResolver] for the whole page.
  ///
  /// The resolver is never rebuilt for filter, sort or lastOpenedAt order
  /// changes: it always receives the full unfiltered project list and
  /// updates incrementally, so inspected statuses survive. Creating or
  /// updating it here is build-safe: neither path notifies listeners
  /// synchronously.
  void _ensureLocalCopies() {
    final revision = _gitRefreshRevision;
    final snapshot = List<Project>.unmodifiable(widget.store.projects);
    final resolver = _localCopies;
    if (resolver == null) {
      _localCopies = LocalCopyResolver(
        projects: snapshot,
        revision: revision,
        cloudActions: _cloudActions,
      )..addListener(_shareLocalCopies);
      return;
    }
    // 每次重画都会走到这里；清单和代次都没变就别打断正在读的那一批。
    if (resolver.revision == revision &&
        listEquals(resolver.projects, snapshot)) {
      return;
    }
    resolver.updateProjects(snapshot, revision: revision);
  }

  /// 手机清单：本机状态和大小在后台读，读到了就重画这一页。
  Widget _withLocalCopies(Widget Function(BuildContext context) builder) {
    _ensureLocalCopies();
    return ListenableBuilder(
      listenable: Listenable.merge([_localCopies, _localCopySizes]),
      builder: (context, _) {
        _localCopySizes.update(
          widget.store.projects,
          _localCopies!.statuses,
          revision: _gitRefreshRevision,
        );
        return builder(context);
      },
    );
  }

  bool _retainedEditorVisible = false;
  String? _archiveBusyLabel;
  final Map<int, _HomeCloneTaskState> _cloneTasks = {};
  int _nextCloneTaskId = 0;
  late bool _loggedIn;
  Future<void>? _refreshRequest;
  // R3/R8: one C-owned observable handles all account-scoped cloud mutations.
  late CloudProjectActions _cloudActions;
  String? _accountIdentity;
  String? _accountToken;
  int _authSessionGeneration = 0;
  int _homeGeneration = 0;

  /// 首次打开 Agents 时建，之后保活：订阅与快照不用每次重建。
  Widget? _agentsTab;

  // TabBarView can wrap pages in index-keyed semantics nodes. Reparent the
  // retained Agents state when drag sorting moves it to another page slot.
  final _agentsPageKey = GlobalKey();
  final _githubPageKey = GlobalKey();
  GitHubAuthController? _github;
  bool _githubVisited = false;
  bool _githubLinksLoaded = false;
  final _githubLinks = GitHubProjectLinks();
  final _openingRepositories = <int>{};
  List<ProjectScope> _completeOrder = [];

  bool get _githubConnected =>
      _github != null &&
      (_github!.hasConnection ||
          _github!.status == GitHubAuthStatus.authenticated);

  List<ProjectScope> get _availableScopes =>
      defaultProjectScopes(
            StudioProfile.current,
            githubConnected: _githubConnected,
            showAgents: widget.showAgentsScope,
          )
          .where((scope) => widget.embedded || scope != ProjectScope.workspace)
          .toList();

  List<ProjectScope> get _allScopes => defaultProjectScopes(
    StudioProfile.current,
    githubConnected:
        _githubConnected ||
        _completeOrder.contains(ProjectScope.github) ||
        _tabOrderStore.order.contains(ProjectScope.github),
  );

  /// 首页持有的 hub。跳转时交给编辑器，避免同一台电脑开两条连接。
  HarnessHub? _agentsHub;

  /// The hub the Agents tab and the 「说件事」 launcher share. An injected
  /// [HomeTab.harnessHub] wins (tests); otherwise the real one is built once.
  HarnessHub _ensureAgentsHub() {
    final injected = widget.harnessHub;
    if (injected != null) return injected;
    return _agentsHub ??= HarnessHub(
      hosts: HarnessHosts.build(
        HubHostContext(
          auth: widget.auth,
          projectStore: widget.store,
          settings: widget.settings,
          // 首页没有打开的项目：内置 Agent 主机不在这里装配。
          projectRoot: '',
          desktop: AppPaths.isDesktop,
        ),
      ),
      desktop: AppPaths.isDesktop,
      hostBuildError: HarnessHosts.lastBuildError,
    );
  }

  // Capture the live AuthStore revision, not only its delayed notification.
  // The pair also invalidates work when this Home swaps its auth/store objects.
  ({int home, int session}) get _accountGeneration =>
      (home: _homeGeneration, session: widget.auth.sessionGeneration);
  final Set<String> _deletingCloudProjects = {};
  late final HomeTabOrderStore _tabOrderStore =
      widget.tabOrderStore ?? HomeTabOrderStore();

  /// Scopes this product offers, in default order.
  late List<ProjectScope> _orderedScopes = _availableScopes;
  late TabController _projectTabs = TabController(
    length: _orderedScopes.length,
    vsync: this,
  );

  _HomeSegment _segment = _HomeSegment.projects;
  bool _segmentChosen = false;
  // 电脑首页的「项目 / 工作区」切换（screens.md §1/§1.1）。默认停在上次看的
  // 那个，沿用 HomeTabOrderStore.workspaceSelected 存。
  bool _desktopProjectsMode = true;
  bool _desktopModeChosen = false;
  _DesktopQuickFilter _desktopFilter = _DesktopQuickFilter.none;
  ProjectSortField _desktopSortField = ProjectSortField.recent;
  bool _desktopSortAscending = false;
  final ProjectSelectionController _selection = ProjectSelectionController();
  bool get _workspaceOffered =>
      !widget.embedded &&
      (StudioProfile.current?.supportsSavedWorkspaces ?? true);
  bool get _inWorkspace =>
      _workspaceOffered && _segment == _HomeSegment.workspaces;

  void _selectSegment(_HomeSegment segment) {
    if (!_workspaceOffered || segment == _segment) return;
    _segmentChosen = true;
    _selection.cancel();
    setState(() {
      _segment = segment;
      if (_searchOpen || _query.isNotEmpty) {
        _searchOpen = false;
        _query = '';
        _searchController.clear();
      }
    });
    unawaited(_tabOrderStore.saveWorkspaceSelected(_inWorkspace));
  }

  int _scopeIndex = 0;

  bool get _isGitHubScopeActive =>
      !_inWorkspace &&
      _orderedScopes.isNotEmpty &&
      _orderedScopes[_projectTabs.index.clamp(0, _orderedScopes.length - 1)] ==
          ProjectScope.github;

  void _onScopeChanged() {
    if (_scopeIndex == _projectTabs.index) return;
    _scopeIndex = _projectTabs.index;
    if (_selection.selection.active) _selection.cancel();
    if (_searchOpen || _query.isNotEmpty) {
      setState(() {
        _searchOpen = false;
        _query = '';
        _searchController.clear();
      });
    }
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loggedIn = widget.auth.isLoggedIn;
    _accountIdentity = widget.auth.user?.id;
    _accountToken = widget.auth.token;
    _authSessionGeneration = widget.auth.sessionGeneration;
    _cloudActions = CloudProjectActions(auth: widget.auth, store: widget.store)
      ..addListener(_onCloudChanged);
    widget.auth.addListener(_onAuthChanged);
    _projectTabs.addListener(_onScopeChanged);
    _bindAccountProjects();
    if (_loggedIn && StudioProfile.current?.offlineOnly != true) {
      unawaited(TaskActivityService.instance.refreshIfDue(widget.auth));
      unawaited(_inspectCloudCaches());
    }
  }

  /// 右下角的「说件事」：平时带字，清单往下滚就收成一个图标（preview .fab）。
  Widget _buildSayButton(BuildContext context) => ListenableBuilder(
    listenable: _glassFade,
    builder: (context, _) => FloatingActionButton.extended(
      key: const ValueKey('home-say-fab'),
      tooltip: '说件事',
      onPressed: () => _saySheet(context),
      isExtended: !_scrolled,
      extendedPadding: _scrolled
          ? const EdgeInsets.symmetric(horizontal: 17)
          : const EdgeInsets.only(left: 18, right: 20),
      extendedIconLabelSpacing: 11,
      extendedTextStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
      ),
      icon: const SymbolIcon(MaterialSymbols.addComment, size: 24),
      label: const Text('说件事'),
    ),
  );

  /// 玻璃开关 = 已滚动 && 没有弹层在前。滚动中不改模糊参数，这里只
  bool _onScrollNotification(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    final scrolled = metrics.extentBefore > 0;
    if (scrolled == _scrolled) return false;
    _scrolled = scrolled;
    if (QfliMotion.reduceMotionOf(context)) {
      _glassFade.value = scrolled ? 1 : 0;
    } else if (scrolled) {
      _glassFade.forward();
    } else {
      _glassFade.reverse();
    }
    return false;
  }

  /// A folder's mere existence never marks a cache complete.
  Future<void> _inspectCloudCaches() async {
    final generation = _accountGeneration;
    final actions = _cloudActions;
    for (final project in actions.projects) {
      if (!mounted || generation != _accountGeneration) return;
      try {
        await actions.inspect(project);
      } catch (_) {
        // C retains an observable failed/notCached status. One corrupt manifest
        // must not prevent inspecting the remaining project cards.
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final github = GitHubScope.maybeOf(context);
    if (!identical(github, _github)) {
      _github = github;
      _githubVisited = false;
    }
    _applyTabOrder(_completeOrder);
    final retainedEditor = RetainedEditorScope.maybeOf(context);
    if (!identical(_retainedEditor, retainedEditor)) {
      _retainedEditor?.removeListener(_onRetainedEditorChanged);
      _retainedEditor?.unbindProjectPage(this);
      final wasVisible = _retainedEditorVisible;
      _retainedEditor = retainedEditor;
      _retainedEditorVisible = retainedEditor?.isVisible ?? false;
      retainedEditor?.addListener(_onRetainedEditorChanged);
      if (wasVisible && !_retainedEditorVisible) _gitRefreshRevision++;
    }
    if (_opensProjectPages) {
      retainedEditor?.bindProjectPage(this, _showProjectOfEditor);
    }
    _applySavedTabOrderIfReady();
  }

  void _onRetainedEditorChanged() {
    final visible = _retainedEditor?.isVisible ?? false;
    final returnedHome = _retainedEditorVisible && !visible;
    _retainedEditorVisible = visible;
    if (!mounted) return;
    if (returnedHome) {
      setState(() => _gitRefreshRevision++);
    } else if (widget.embedded && LargeScreenScope.maybeOf(context) != null) {
      setState(() {});
    }
  }

  /// Reads the saved tab order once, as soon as the store can read without a
  /// storage probe.
  ///
  /// A normal start resolves its storage location during bootstrap, so the order
  /// is applied shortly after the first frame. When the location is not resolved
  /// yet (widget tests, or a platform still probing) the read is skipped: it
  /// would start a probe this frame has no reason to wait for, and the order is
  /// read on the first drag instead.
  void _applySavedTabOrderIfReady() {
    if (_savedTabOrderRequested || !_tabOrderStore.canReadNow) return;
    _savedTabOrderRequested = true;
    unawaited(_applySavedTabOrder());
  }

  bool _savedTabOrderRequested = false;

  /// Applies the saved tab order once the store has read it. A product whose
  /// scopes change still gets a valid bar: missing scopes are appended and
  /// unknown saved identifiers are dropped. Also restores the last segment
  /// (projects / workspaces) the user was on.
  Future<void> _applySavedTabOrder() async {
    _savedTabOrderRequested = true;
    await _tabOrderStore.load();
    if (!mounted) return;
    final saved = _tabOrderStore.order;
    if (saved.isNotEmpty) _applyTabOrder(saved);
    if (_workspaceOffered &&
        !_segmentChosen &&
        _tabOrderStore.workspaceSelected) {
      setState(() => _segment = _HomeSegment.workspaces);
    }
    // 电脑首页记住上次看的「项目 / 工作区」。
    if (widget.embedded && !_desktopModeChosen) {
      setState(() => _desktopProjectsMode = !_tabOrderStore.workspaceSelected);
    }
  }

  /// 电脑首页切换「项目 / 工作区」。
  void _setDesktopProjectsMode(bool projectsMode) {
    if (projectsMode == _desktopProjectsMode) return;
    _desktopModeChosen = true;
    setState(() => _desktopProjectsMode = projectsMode);
    unawaited(_tabOrderStore.saveWorkspaceSelected(!projectsMode));
  }

  /// Re-derives the rendered order from [saved] and the scopes the product
  /// offers right now. Keeps the selected scope selected when it still exists.
  void _applyTabOrder(List<ProjectScope> saved) {
    _completeOrder = resolveProjectScopes(saved, _allScopes);
    final ordered = resolveProjectScopes(_completeOrder, _availableScopes);
    final selected = _orderedScopes.isEmpty
        ? ProjectScope.all
        : _orderedScopes[_projectTabs.index.clamp(
            0,
            _orderedScopes.length - 1,
          )];
    _setTabOrder(ordered, selected);
  }

  void _setTabOrder(List<ProjectScope> ordered, ProjectScope selected) {
    if (listEquals(ordered, _orderedScopes)) return;
    final previousController = _projectTabs;
    final nextIndex = ordered.indexOf(selected);
    setState(() {
      _orderedScopes = ordered;
      if (nextIndex < 0 && (_searchOpen || _query.isNotEmpty)) {
        _searchOpen = false;
        _query = '';
        _searchController.clear();
      }
      // A new controller lets TabBarView apply the new pages and selection
      // together. Changing the old controller's index starts a page animation
      // against the previous order before the rebuilt children arrive.
      _projectTabs = TabController(
        length: ordered.length,
        initialIndex: nextIndex < 0
            ? ordered.indexOf(ProjectScope.history)
            : nextIndex,
        vsync: this,
      )..addListener(_onScopeChanged);
    });
    _scopeIndex = _projectTabs.index;
    previousController.dispose();
  }

  @override
  void didUpdateWidget(covariant HomeTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showAgentsScope != widget.showAgentsScope) {
      _applyTabOrder(_completeOrder);
    }
    if (oldWidget.auth != widget.auth || oldWidget.store != widget.store) {
      oldWidget.auth.removeListener(_onAuthChanged);
      _cloudActions.removeListener(_onCloudChanged);
      _cloudActions.dispose();
      _homeGeneration++;
      _accountIdentity = widget.auth.user?.id;
      _accountToken = widget.auth.token;
      _authSessionGeneration = widget.auth.sessionGeneration;
      _refreshRequest = null;
      _deletingCloudProjects.clear();
      _cloudActions = CloudProjectActions(
        auth: widget.auth,
        store: widget.store,
      )..addListener(_onCloudChanged);
      _bindAccountProjects();
      widget.auth.addListener(_onAuthChanged);
      _loggedIn = widget.auth.isLoggedIn;
    }
  }

  void _onCloudChanged() {
    if (mounted) setState(() {});
  }

  void _onAuthChanged() {
    final loggedIn = widget.auth.isLoggedIn;
    final becameLoggedIn = loggedIn && !_loggedIn;
    final identity = widget.auth.user?.id;
    final token = widget.auth.token;
    final sessionGeneration = widget.auth.sessionGeneration;
    if (identity != _accountIdentity ||
        token != _accountToken ||
        sessionGeneration != _authSessionGeneration) {
      _homeGeneration++;
      _accountIdentity = identity;
      _accountToken = token;
      _authSessionGeneration = sessionGeneration;
      _bindAccountProjects();
      _refreshRequest = null;
      _deletingCloudProjects.clear();
      if (loggedIn && StudioProfile.current?.offlineOnly != true) {
        unawaited(_inspectCloudCaches());
      }
    }
    if (!mounted) return;
    setState(() => _loggedIn = loggedIn);
    if (becameLoggedIn && StudioProfile.current?.offlineOnly != true) {
      unawaited(TaskActivityService.instance.refreshIfDue(widget.auth));
    }
  }

  @override
  void dispose() {
    for (final task in _cloneTasks.values) {
      task.cancellation.cancel();
    }
    _workbenchLayout?.unbindProjectActions(this);
    _localCopies?.dispose();
    _localCopySizes.dispose();
    _retainedEditor?.removeListener(_onRetainedEditorChanged);
    _retainedEditor?.unbindProjectPage(this);
    _homeGeneration++;
    _cloudActions.removeListener(_onCloudChanged);
    _cloudActions.dispose();
    widget.auth.removeListener(_onAuthChanged);
    _searchController.dispose();
    _searchButtonFocus.dispose();
    _selection.dispose();
    _statusFilters.dispose();
    _accountProjects?.dispose();
    _glassFade.dispose();
    _projectTabs.dispose();
    // 注入的 hub（widget.harnessHub）归调用方释放；只有自己建的才在这里放。
    if (widget.harnessHub == null) {
      _agentsHub?.dispose();
    }
    _agentsHub = null;
    super.dispose();
  }

  void _openSearch() {
    setState(() {
      _selection.cancel();
      _searchOpen = true;
      _query = '';
      _languageFilter = '';
      _searchController.clear();
    });
  }

  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _query = '';
      _searchController.clear();
    });
    // The expanded field is unmounted with the search. Return focus to the
    // button that opened it so the system back gesture (and the close arrow)
    // leaves keyboard and screen-reader focus on a real control. The button is
    // only rebuilt after this frame, so the request waits for it to mount.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchButtonFocus.requestFocus();
    });
  }

  /// 只允许在本机项目目录里发起会话。
  Future<void> _saySheet(
    BuildContext context, {
    Project? initialProject,
  }) async {
    final locals = widget.store.projects
        .where((project) => !project.isCloud)
        .toList();
    if (locals.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('先有一个项目'),
          content: const Text('说件事要在一个项目里干。先新建或打开一个项目，再让 AI 上手。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop();
                unawaited(_createFromCurrentScope(context));
              },
              child: Text(StudioLocalizations.of(context).createProject),
            ),
          ],
        ),
      );
      return;
    }
    final hub = _ensureAgentsHub();
    var launchMenu = hub.launchMenu();
    Project selected = locals.contains(initialProject)
        ? initialProject!
        : locals.first;
    String? providerId;
    final useGlass = _HomeGlass.of(context);
    final launched = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return QfliGlass(
          role: QfliGlassRole.overlay,
          enabled: useGlass,
          borderRadius: QfliTokens.radiusTop,
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              final bottomInset = MediaQuery.viewInsetsOf(sheetContext).bottom;
              return SafeArea(
                child: SingleChildScrollView(
                  key: const ValueKey('home-say-sheet'),
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        '说件事',
                        style: Theme.of(sheetContext).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<Project>(
                        initialValue: selected,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '在哪个项目里干',
                          border: OutlineInputBorder(
                            borderRadius: QfliTokens.radiusAll,
                          ),
                        ),
                        items: [
                          for (final project in locals)
                            DropdownMenuItem(
                              value: project,
                              child: Text(
                                project.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (project) {
                          if (project != null) {
                            setSheetState(() => selected = project);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '谁来做',
                        style: Theme.of(sheetContext).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 4),
                      FutureBuilder<List<HarnessProviderInfo>>(
                        future: launchMenu,
                        builder: (context, snapshot) {
                          final providers =
                              snapshot.data ?? const <HarnessProviderInfo>[];
                          if (snapshot.connectionState !=
                              ConnectionState.done) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }
                          if (!providers.any(
                            (provider) => provider.available,
                          )) {
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final provider in providers)
                                  ListTile(
                                    enabled: false,
                                    title: Text(provider.label),
                                    subtitle: const Text('未安装'),
                                  ),
                                Text(
                                  snapshot.hasError ? '无法读取可用的助手' : '当前没有可用的助手',
                                ),
                                TextButton(
                                  onPressed: () => setSheetState(() {
                                    providerId = null;
                                    launchMenu = hub.launchMenu();
                                  }),
                                  child: const Text('重试'),
                                ),
                              ],
                            );
                          }
                          // 默认选中第一个可用的；赋值发生在这个 builder 里，
                          // 「开始」按钮也在同一个 builder 里，同一帧重建，
                          // 不会出现按钮还在禁用态的瞬间。
                          providerId ??= providers
                              .firstWhere((entry) => entry.available)
                              .id;
                          return RadioGroup<String>(
                            groupValue: providerId!,
                            onChanged: (value) =>
                                setSheetState(() => providerId = value),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (final provider in providers)
                                  RadioListTile<String>(
                                    title: Text(provider.label),
                                    subtitle: provider.available
                                        ? null
                                        : const Text('未安装'),
                                    value: provider.id,
                                    enabled: provider.available,
                                  ),
                                const SizedBox(height: 8),
                                FilledButton(
                                  onPressed: providerId == null
                                      ? null
                                      : () => Navigator.of(
                                          sheetContext,
                                        ).pop(true),
                                  child: const Text('开始'),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
    if (launched != true || providerId == null || !context.mounted) return;
    try {
      final handle = await hub.launch(
        HarnessLaunchRequest(providerId: providerId!, cwd: selected.path),
      );
      if (!context.mounted) return;
      await openEditorPage(
        context,
        project: selected,
        auth: widget.auth,
        store: widget.store,
        settings: widget.settings,
        revealAgentPane: true,
        harnessSession: HarnessSessionTarget(
          hostId: handle.info.hostId,
          sessionId: handle.info.id,
        ),
        harnessHub: hub,
      );
    } on Object catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('启动失败：$error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.embedded && LargeScreenScope.maybeOf(context) != null) {
      return _workbenchProjects(context);
    }
    final l10n = StudioLocalizations.of(context);
    final editorVisible =
        RetainedEditorScope.maybeOf(context)?.isVisible ?? false;
    return ListenableBuilder(
      listenable: _selection,
      builder: (context, child) => PopScope(
        canPop: editorVisible || (!_searchOpen && !_selection.selection.active),
        onPopInvokedWithResult: (didPop, _) {
          if (didPop || editorVisible) return;
          if (_selection.selection.active) {
            _selection.cancel();
          } else if (_searchOpen) {
            _closeSearch();
          }
        },
        child: Scaffold(
          appBar: _buildGlassAppBar(context, l10n),
          floatingActionButton:
              _searchOpen || widget.embedded || _selection.selection.active
              ? null
              : _buildSayButton(context),
          extendBody: true,
          body: child,
        ),
      ),
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final taskPanelHeight = (constraints.maxHeight * 0.35)
                .clamp(0.0, HomeGitCloneTasks.defaultMaxHeight)
                .toDouble();
            return Column(
              children: [
                if (_refreshRequest != null)
                  const LinearProgressIndicator(minHeight: 2),
                if (_archiveBusyLabel != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _archiveBusyLabel!,
                            key: const ValueKey('project-archive-progress'),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (_github?.status == GitHubAuthStatus.error &&
                    _github?.errorStatusCode == 401 &&
                    StudioProfile.current?.offlineOnly != true)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.isEnglish
                                ? 'GitHub sign-in expired'
                                : 'GitHub 登录过期了',
                          ),
                        ),
                        TextButton(
                          onPressed: _openGitHubProfile,
                          child: Text(l10n.isEnglish ? 'Sign in' : '重新登录'),
                        ),
                      ],
                    ),
                  ),
                HomeGitCloneTasks(
                  maxHeight: taskPanelHeight,
                  tasks: [
                    for (final task in _cloneTasks.values)
                      HomeGitCloneTask(
                        id: task.id,
                        name: task.name,
                        progress: task.progress,
                        cancelling: task.cancelling,
                        onCancel: () => _cancelClone(task.id),
                      ),
                  ],
                ),
                Expanded(
                  child: ListenableBuilder(
                    listenable: widget.store,
                    builder: (context, _) {
                      if (!_searchOpen &&
                          !_inWorkspace &&
                          widget.store.loading &&
                          widget.store.projects.isEmpty) {
                        return const _InitialProjects();
                      }
                      if (_searchOpen) {
                        // 工作区段的搜索：切到工作区时，搜索按工作区名和
                        // 成员名找（screens.md §1.1）。不换成项目清单，
                        // 留在工作区页，把查询传下去。
                        if (_segment == _HomeSegment.workspaces &&
                            _workspaceOffered) {
                          return SavedWorkspacesTab(
                            workspaceStore: _workspaces,
                            key: const ValueKey('home-search-workspaces'),
                            store: widget.store,
                            auth: widget.auth,
                            settings: widget.settings,
                            searchQuery: _query,
                          );
                        }
                        if (_isGitHubScopeActive && _github != null) {
                          return _buildGitHubRepositoryList(
                            _github!,
                            key: const ValueKey('home-search-github'),
                            searchQuery: _query,
                          );
                        }
                        return _withLocalCopies(
                          (context) => _buildProjectList(
                            context,
                            scope: ProjectScope.all,
                            keyword: _query,
                          ),
                        );
                      }
                      return Column(
                        children: [
                          _buildSegmentSwitcher(context),
                          if (!_inWorkspace) _buildScopeTabBar(context, l10n),
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Offstage(
                                  offstage: _inWorkspace,
                                  child: TickerMode(
                                    enabled: !_inWorkspace,
                                    child: TabBarView(
                                      controller: _projectTabs,
                                      children: [
                                        for (final scope in _orderedScopes)
                                          _buildScopePage(context, scope),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_inWorkspace)
                                  _buildScopePage(
                                    context,
                                    ProjectScope.workspace,
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _workbenchProjects(BuildContext context) {
    final layout = LargeScreenScope.maybeOf(context)!;
    _workbenchLayout = layout;
    // All project command entry points share Home's existing scope-aware flow.
    layout.bindProjectActions(
      this,
      create: () => unawaited(_createFromCurrentScope(context)),
      openFolder: () => unawaited(_addExistingProject()),
      scanProjects: () => unawaited(_scanProjects()),
      clone: () => unawaited(_cloneRepository()),
      openRecent: (project) => unawaited(_openProject(context, project)),
    );
    return ListenableBuilder(
      listenable: Listenable.merge([widget.store, _projectTabs]),
      builder: (context, _) {
        final scope = _orderedScopes[_projectTabs.index];
        var projects = _projectsFor(scope);
        final query = _query.trim().toLowerCase();
        if (query.isNotEmpty) {
          projects = projects
              .where(
                (project) =>
                    project.name.toLowerCase().contains(query) ||
                    project.path.toLowerCase().contains(query),
              )
              .toList();
        }
        if (_languageFilter.isNotEmpty) {
          projects = projects
              .where((project) => project.language == _languageFilter)
              .toList();
        }
        // Resolve real on-this-computer state for the 「这台电脑」 column once
        // per project set + refresh revision. The resolver owns the background
        // LocalCopyInspector pass and the cloud cache listen; the table only
        // reads the already-resolved map. Missing ids leave the column blank.
        // One persistent resolver: filtering, sorting and opening a project
        // update it in place instead of rebuilding and re-inspecting.
        _ensureLocalCopies();
        final current = _retainedEditor?.activeProject;
        final opened = _retainedEditor?.sessionInfos;
        final l10n = StudioLocalizations.of(context);
        final hub = _ensureAgentsHub();
        final openedIds = <String>{
          for (final session in opened ?? const []) session.project.id,
        };
        return ListenableBuilder(
          listenable: Listenable.merge([
            if (_localCopies case final resolver?) resolver,
            _localCopySizes,
            if (_accountProjects case final store?) store,
            if (_github case final github?) github,
            _workspaces,
          ]),
          builder: (context, _) {
            // Before the first background inspect lands the column stays
            // blank, matching an unresolved (missing-id) status.
            final statuses =
                _localCopies?.statuses ?? const <String, LocalCopyStatus>{};
            _localCopySizes.update(
              widget.store.projects,
              statuses,
              revision: _gitRefreshRevision,
            );
            final sizes = _localCopySizes.sizes;
            final origins = projectOriginFacts(
              projects: projects,
              statuses: statuses,
              accountStore: _accountProjects,
              repositories: _github?.repositories ?? const [],
            );
            final sortedProjects = _sortDesktopProjects(
              projects,
              statuses: statuses,
              sizes: sizes,
            );
            final visibleProjects = switch (_desktopFilter) {
              _DesktopQuickFilter.none => sortedProjects,
              _DesktopQuickFilter.unpushed => [
                for (final project in sortedProjects)
                  if ((statuses[project.id]?.unpushed ?? 0) > 0) project,
              ],
              _DesktopQuickFilter.notBackedUp => [
                for (final project in sortedProjects)
                  if (origins[project.id]?.backedUp == false) project,
              ],
              _DesktopQuickFilter.fork => [
                for (final project in sortedProjects)
                  if (origins[project.id]?.isFork ?? false) project,
              ],
              _DesktopQuickFilter.notDownloaded => [
                for (final project in sortedProjects)
                  if (statuses[project.id]?.phase ==
                      LocalCopyPhase.notDownloaded)
                    project,
              ],
            };
            return DesktopHomeView(
              projectsMode: _desktopProjectsMode,
              onModeChanged: _setDesktopProjectsMode,
              projects: visibleProjects,
              statuses: statuses,
              hub: hub,
              currentId: current?.id,
              openedIds: openedIds,
              onOpenProject: (project) =>
                  unawaited(_openProject(context, project)),
              projectMenuBuilder: (project) =>
                  _desktopProjectMenu(project, l10n),
              workspaces: _workspaces.workspaces,
              onOpenWorkspace: (workspace) =>
                  unawaited(_openDesktopWorkspace(workspace)),
              workspaceMenuBuilder: (workspace) =>
                  _desktopWorkspaceMenu(workspace),
              onSay: () => unawaited(_saySheet(this.context)),
              onCreateProject: () =>
                  unawaited(_createFromCurrentScope(context)),
              onOpenFolder: () => unawaited(_addExistingProject()),
              onScanProjects: () => unawaited(_scanProjects()),
              onCloneRepository: StudioProfile.current?.offlineOnly == true
                  ? null
                  : () => unawaited(_cloneRepository()),
              onCreateWorkspace: () => unawaited(_createDesktopWorkspace()),
              onOpenSession: (session) =>
                  unawaited(_openDesktopSession(hub, session)),
              onOpenSessionDetails: (session) =>
                  _openDesktopSessionDetails(hub, session),
              onDownloadProject: (project) => unawaited(_cacheProject(project)),
              onPushProject: (project) =>
                  unawaited(_openProject(context, project)),
              filterChips: _desktopFilterChips(l10n),
              titleActions: [_desktopFilterMenu(l10n)],
              sizes: sizes,
              backupLabels: {
                for (final MapEntry(:key, :value) in origins.entries)
                  if (value.label case final label?) key: label,
              },
              sortField: _desktopSortField,
              sortAscending: _desktopSortAscending,
              onSort: _onDesktopSort,
            );
          },
        );
      },
    );
  }

  void _onDesktopSort(ProjectSortField field) {
    setState(() {
      if (_desktopSortField == field) {
        _desktopSortAscending = !_desktopSortAscending;
      } else {
        _desktopSortField = field;
        _desktopSortAscending = field != ProjectSortField.recent;
      }
    });
  }

  List<Project> _sortDesktopProjects(
    List<Project> projects, {
    required Map<String, LocalCopyStatus> statuses,
    required Map<String, int> sizes,
  }) => sortDesktopProjects(
    projects,
    field: _desktopSortField,
    ascending: _desktopSortAscending,
    statuses: statuses,
    sizes: sizes,
  );

  /// 电脑首页「项目」态的项目菜单：打开、收藏、在文件管理器显示、导出、
  /// 分享、云端缓存、删除，与 HomeTab 现有的菜单同一套动作。
  List<Widget> _desktopProjectMenu(Project project, StudioLocalizations l) => [
    MenuItemButton(
      onPressed: () => unawaited(_openProject(context, project)),
      child: Text(l.isEnglish ? 'Open' : '打开'),
    ),
    MenuItemButton(
      onPressed: () => unawaited(_openWorkbenchDetails(context, project)),
      child: Text(l.isEnglish ? 'Details' : '详情'),
    ),
    MenuItemButton(
      onPressed: () => widget.store.setFavorite(project, !project.favorite),
      child: Text(
        project.favorite
            ? (l.isEnglish ? 'Unfavorite' : '取消收藏')
            : l.favoriteProjects,
      ),
    ),
    MenuItemButton(
      onPressed: () => unawaited(_pickProjectIcon(project)),
      child: Text(l.isEnglish ? 'Choose icon' : '设置图标'),
    ),
    if (project.iconPath?.trim().isNotEmpty ?? false)
      MenuItemButton(
        onPressed: () => unawaited(_resetProjectIcon(project)),
        child: Text(l.isEnglish ? 'Reset icon' : '恢复默认图标'),
      ),
    if (AppPaths.isDesktop && !project.isCloud)
      MenuItemButton(
        onPressed: () =>
            unawaited(FileService.revealInFileManager(project.path)),
        child: Text(l.isEnglish ? 'Show in file manager' : '在资源管理器中显示'),
      ),
    if (!project.isCloud)
      MenuItemButton(
        onPressed: () => unawaited(_exportProjectArchive(project)),
        child: Text(l.isEnglish ? 'Export project' : '压缩导出项目'),
      ),
    MenuItemButton(
      onPressed: !project.isCloud || !_cloudActions.isBusy(project)
          ? () => unawaited(_shareProject(project))
          : null,
      child: Text(l.shareProjectZip),
    ),
    if (project.isCloud) ...[
      MenuItemButton(
        onPressed: !_cloudActions.isBusy(project)
            ? () => unawaited(_cacheProject(project))
            : null,
        child: Text(l.updateProjectCache),
      ),
      MenuItemButton(
        onPressed: !_cloudActions.isBusy(project)
            ? () => unawaited(_clearProjectCache(project))
            : null,
        child: Text(l.clearProjectCache),
      ),
    ],
    const Divider(),
    MenuItemButton(
      onPressed:
          !project.isCloud ||
              (!_cloudActions.isBusy(project) &&
                  !_deletingCloudProjects.contains(project.id))
          ? () => unawaited(_deleteProject(context, project))
          : null,
      child: Text(l.isEnglish ? 'Delete' : '删除'),
    ),
  ];

  /// 电脑首页筛选条：无边框扁平芯片（照参考图 reference/desktop-home.png），
  /// 顺序全部、收藏、没推送、没备份、没下载、复刻来的。全部 / 收藏映射到
  /// 现有 scope，其余基于真实的本机状态与账号清单。按语言和排序在旁边的
  /// 菜单里（[_desktopFilterMenu]）。
  List<Widget> _desktopFilterChips(StudioLocalizations l) {
    final tokens = qfliTokens(context);
    final scope = _orderedScopes[_projectTabs.index];
    final swapDuration = QfliMotion.duration(context, QfliMotion.swap);
    final swapCurve = QfliMotion.curve(context, QfliMotion.move);
    Widget pill({
      required String label,
      required bool selected,
      required VoidCallback onTap,
    }) {
      return Padding(
        padding: const EdgeInsets.only(right: 2),
        child: AnimatedContainer(
          duration: swapDuration,
          curve: swapCurve,
          height: 30,
          decoration: BoxDecoration(
            // 照 preview .flt .on：选中态用浅底 sunk + 深字 ink，不抢主按钮薄荷色。
            color: selected ? tokens.sunk : Colors.transparent,
            borderRadius: QfliTokens.radiusAll,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: QfliTokens.radiusAll,
              hoverColor: selected ? Colors.transparent : tokens.sunk,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: selected ? tokens.ink : tokens.mute,
                        fontSize: 13.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    void selectScope(
      ProjectScope target, {
      _DesktopQuickFilter quick = _DesktopQuickFilter.none,
    }) {
      final index = _orderedScopes.indexOf(target);
      if (index >= 0) {
        _projectTabs.index = index;
      }
      setState(() => _desktopFilter = quick);
    }

    Widget quickPill(String label, _DesktopQuickFilter quick) => pill(
      label: label,
      selected: _desktopFilter == quick,
      onTap: () => selectScope(
        ProjectScope.all,
        quick: _desktopFilter == quick ? _DesktopQuickFilter.none : quick,
      ),
    );

    return [
      pill(
        label: l.isEnglish ? 'All' : '全部',
        // 打开时停在「历史」，那也是全部项目，只是按最近排。
        selected:
            (scope == ProjectScope.all || scope == ProjectScope.history) &&
            _desktopFilter == _DesktopQuickFilter.none,
        onTap: () => selectScope(ProjectScope.all),
      ),
      pill(
        label: l.isEnglish ? 'Favorites' : '收藏',
        selected:
            scope == ProjectScope.favorite &&
            _desktopFilter == _DesktopQuickFilter.none,
        onTap: () => selectScope(ProjectScope.favorite),
      ),
      quickPill(l.isEnglish ? 'Unpushed' : '没推送', _DesktopQuickFilter.unpushed),
      quickPill(
        l.isEnglish ? 'Not backed up' : '没备份',
        _DesktopQuickFilter.notBackedUp,
      ),
      quickPill(
        l.isEnglish ? 'Not downloaded' : '没下载',
        _DesktopQuickFilter.notDownloaded,
      ),
      quickPill(l.isEnglish ? 'Forks' : '复刻来的', _DesktopQuickFilter.fork),
    ];
  }

  /// 标题行右侧的「筛选与排序」：按语言筛选、按哪个字段排、升序还是降序。
  /// 预览图上没有这几个入口，收进一个图标按钮；正在用某个条件时按钮带底色。
  Widget _desktopFilterMenu(StudioLocalizations l) {
    final tokens = qfliTokens(context);
    String sortLabel(ProjectSortField field) => switch (field) {
      ProjectSortField.recent => l.isEnglish ? 'Recent' : '最近',
      ProjectSortField.name => l.isEnglish ? 'Name' : '名称',
      ProjectSortField.path => l.isEnglish ? 'Path' : '路径',
      ProjectSortField.size => l.isEnglish ? 'Size' : '大小',
      ProjectSortField.branch => l.isEnglish ? 'Branch' : '分支',
    };
    Widget check(bool on) => SizedBox.square(
      dimension: 16,
      child: on ? const SymbolIcon(MaterialSymbols.check, size: 16) : null,
    );
    final active =
        _languageFilter.isNotEmpty ||
        _desktopSortField != ProjectSortField.recent ||
        _desktopSortAscending;
    return MenuAnchor(
      key: const ValueKey('desktop-home-filter-menu'),
      menuChildren: [
        SubmenuButton(
          key: const ValueKey('desktop-home-filter-language'),
          leadingIcon: check(_languageFilter.isNotEmpty),
          menuChildren: [
            MenuItemButton(
              leadingIcon: check(_languageFilter.isEmpty),
              onPressed: () => setState(() => _languageFilter = ''),
              child: Text(l.allLanguages),
            ),
            for (final language in _languageChips)
              MenuItemButton(
                leadingIcon: check(_languageFilter == language),
                onPressed: () => setState(() => _languageFilter = language),
                child: Text(language),
              ),
          ],
          child: Text(
            _languageFilter.isEmpty
                ? (l.isEnglish ? 'Language' : '按语言')
                : _languageFilter,
          ),
        ),
        const Divider(),
        for (final field in ProjectSortField.values)
          MenuItemButton(
            key: ValueKey('desktop-home-sort-${field.name}'),
            leadingIcon: check(_desktopSortField == field),
            onPressed: () {
              if (_desktopSortField != field) _onDesktopSort(field);
            },
            child: Text(
              l.isEnglish
                  ? 'Sort by ${sortLabel(field).toLowerCase()}'
                  : '按${sortLabel(field)}排序',
            ),
          ),
        const Divider(),
        for (final ascending in const [true, false])
          MenuItemButton(
            key: ValueKey(
              'desktop-home-sort-${ascending ? 'ascending' : 'descending'}',
            ),
            leadingIcon: check(_desktopSortAscending == ascending),
            onPressed: () {
              if (_desktopSortAscending != ascending) {
                _onDesktopSort(_desktopSortField);
              }
            },
            child: Text(
              ascending
                  ? (l.isEnglish ? 'Ascending' : '升序')
                  : (l.isEnglish ? 'Descending' : '降序'),
            ),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: l.isEnglish ? 'Filter and sort' : '筛选与排序',
        child: SizedBox.square(
          dimension: 32,
          child: Material(
            color: active ? tokens.sunk : Colors.transparent,
            borderRadius: QfliTokens.radiusAll,
            child: InkWell(
              key: const ValueKey('desktop-home-filter-button'),
              borderRadius: QfliTokens.radiusAll,
              hoverColor: tokens.sunk,
              onTap: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              child: Center(
                child: SymbolIcon(
                  MaterialSymbols.filterList,
                  size: 18,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 电脑首页「工作区」态的菜单：打开、改名、加减成员、设主项目、删除，
  /// 沿用 WorkspaceStore 的公开方法与既有确认对话框。
  List<Widget> _desktopWorkspaceMenu(SavedWorkspace workspace) => [
    MenuItemButton(
      onPressed: () => unawaited(_openDesktopWorkspace(workspace)),
      child: const Text('打开'),
    ),
    MenuItemButton(
      onPressed: () => unawaited(_renameDesktopWorkspace(workspace)),
      child: const Text('改名'),
    ),
    MenuItemButton(
      onPressed: () => unawaited(_editDesktopWorkspaceMembers(workspace)),
      child: const Text('加减成员'),
    ),
    MenuItemButton(
      onPressed: () => unawaited(_setDesktopWorkspacePrimary(workspace)),
      child: const Text('设主项目'),
    ),
    const Divider(),
    MenuItemButton(
      onPressed: () => unawaited(_deleteDesktopWorkspace(workspace)),
      child: const Text('删除工作区'),
    ),
  ];

  /// 打开工作区：解析成员，有成员找不到或没下载时给出与 SavedWorkspacesTab
  /// 一致的处理，能打开就经 openEditorPage 进同一个编辑器。
  Future<void> _openDesktopWorkspace(SavedWorkspace workspace) async {
    if (!_workspaces.loaded) await _workspaces.load();
    if (!mounted) return;
    final latest = _workspaces.byId(workspace.id);
    if (latest == null) {
      await _workspaces.load(force: true);
      return;
    }
    final resolution = await _workspaces.resolve(latest, widget.store);
    if (!mounted) return;
    if (resolution.isEmpty) return;
    final primary = resolution.primary;
    if (primary == null) return;
    widget.store.touch(primary);
    await openEditorPage(
      context,
      project: primary,
      auth: widget.auth,
      store: widget.store,
      settings: widget.settings,
      workspace: latest,
      workspaceProjects: resolution.projects,
      workspaceStore: widget.workspaceStore,
    );
  }

  Future<void> _renameDesktopWorkspace(SavedWorkspace workspace) async {
    final controller = TextEditingController(text: workspace.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('改名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(labelText: '工作区名称'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    await _workspaces.rename(workspace.id, name);
  }

  Future<void> _editDesktopWorkspaceMembers(SavedWorkspace workspace) async {
    if (!_workspaces.loaded) await _workspaces.load();
    if (!mounted) return;
    final latest = _workspaces.byId(workspace.id);
    if (latest == null) return;
    final result = await showWorkspaceMemberEditor(
      context,
      workspace: latest,
      projects: widget.store.projects,
    );
    if (result == null || result.isEmpty || !mounted) return;
    if (result.added.isNotEmpty) {
      final additions = [
        for (final project in widget.store.projects)
          if (result.added.any(
            (path) => workspacePathKey(path) == workspacePathKey(project.path),
          ))
            project,
      ];
      await _workspaces.addMembers(latest.id, additions);
    }
    if (result.removed.isNotEmpty) {
      await _workspaces.removeMembers(latest.id, result.removed);
    }
  }

  Future<void> _setDesktopWorkspacePrimary(SavedWorkspace workspace) async {
    final chosen = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('设为主项目'),
        children: [
          for (final member in workspace.members)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, member.path),
              child: Row(
                children: [
                  if (member.primary)
                    Icon(
                      Icons.star,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  else
                    const SizedBox(width: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await _workspaces.setPrimary(workspace.id, chosen);
  }

  Future<void> _deleteDesktopWorkspace(SavedWorkspace workspace) async {
    if (!await confirmWorkspaceDelete(context, workspace)) return;
    if (!mounted) return;
    await _workspaces.remove(workspace.id);
  }

  /// 工作区态标题行的「新建工作区」：勾本地项目、起名、保存。
  Future<void> _createDesktopWorkspace() async {
    final localProjects = [
      for (final project in widget.store.projects)
        if (!project.isCloud) project,
    ];
    if (localProjects.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('还没有本地项目可加入工作区')));
      return;
    }
    final result = await showWorkspacePickerSheet(
      context,
      projects: localProjects,
    );
    if (result == null || !mounted) return;
    final saved = await _workspaces.save(
      name: result.name,
      members: result.projects,
      primary: result.projects.first,
    );
    if (!mounted) return;
    if (saved.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(saved.error!)));
    }
  }

  /// 「等你」卡片「去处理」：回到对应会话。
  Future<void> _openDesktopSession(
    HarnessHub hub,
    HarnessSessionInfo session,
  ) async {
    final row = _agentsIndexRow(hub, session);
    if (row == null) return;
    await openAgentSession(
      context,
      row: row,
      auth: widget.auth,
      store: widget.store,
      settings: widget.settings,
      harnessHub: hub,
    );
  }

  void _openDesktopSessionDetails(HarnessHub hub, HarnessSessionInfo session) {
    final row = _agentsIndexRow(hub, session);
    if (row == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AgentSessionDetailsPage(row: row),
      ),
    );
  }

  AgentsIndexRow? _agentsIndexRow(HarnessHub hub, HarnessSessionInfo session) {
    final host = hub.hostById(session.hostId);
    if (host == null) return null;
    final device = harnessDeviceOf(host);
    return AgentsIndexRow(
      session: session,
      hostKind: host.kind,
      hostLabel: agentsHostLabel(
        kind: host.kind,
        hostLabel: host.label,
        device: device,
      ),
      device: device,
    );
  }

  Widget _buildScopePage(BuildContext context, ProjectScope scope) {
    final key = ValueKey('home-scope-page-${scope.name}');
    return switch (scope) {
      ProjectScope.github => KeyedSubtree(
        key: key,
        child: RetainedPage(
          key: _githubPageKey,
          child: ListenableBuilder(
            listenable: _projectTabs,
            builder: (context, _) {
              if (!_githubVisited &&
                  _orderedScopes[_projectTabs.index] != ProjectScope.github) {
                return const SizedBox.shrink();
              }
              _githubVisited = true;
              if (!_githubLinksLoaded) {
                _githubLinksLoaded = true;
                unawaited(
                  _githubLinks.load().then((_) {
                    if (mounted) setState(() {});
                  }),
                );
              }
              final github = _github;
              if (github == null) return const SizedBox.shrink();
              return _buildGitHubRepositoryList(
                github,
                searchQuery: _isGitHubScopeActive ? _query : '',
              );
            },
          ),
        ),
      ),
      ProjectScope.agents => KeyedSubtree(
        key: key,
        child: RetainedPage(
          key: _agentsPageKey,
          child: ListenableBuilder(
            listenable: _projectTabs,
            builder: (context, _) {
              // TabBarView may mount an adjacent page before it is selected.
              // Do not connect hosts until the user actually opens Agents.
              if (_agentsTab == null &&
                  _orderedScopes[_projectTabs.index] != ProjectScope.agents) {
                return const SizedBox.shrink();
              }
              // Search temporarily removes the pager. Session callbacks must
              // retain Home's context, which survives that replacement.
              return _agentsTab ??=
                  widget.agentsTabBuilder?.call(this.context) ??
                  _buildAgentsTab(this.context);
            },
          ),
        ),
      ),
      ProjectScope.workspace => SavedWorkspacesTab(
        workspaceStore: _workspaces,
        key: key,
        store: widget.store,
        auth: widget.auth,
        settings: widget.settings,
        // 工作区段的搜索：顶栏搜索框的同一串文本，按工作区名与成员名过滤
        //（screens.md §1.1 搜索）。空串显示全部。
        searchQuery: _query,
      ),
      _ => KeyedSubtree(
        key: key,
        child: _withLocalCopies(
          (context) => _buildProjectList(context, scope: scope),
        ),
      ),
    };
  }

  /// 建首页 Agents 标签。
  ///
  /// hub 由首页持有：跳转时交给编辑器，同一台电脑只开一条连接。
  /// 已绑定电脑是异步打开存储的，由标签自己在打开时补接，这里只给个接线口。
  Widget _buildAgentsTab(BuildContext context) {
    final hub = _ensureAgentsHub();
    return HomeAgentsTab(
      auth: widget.auth,
      store: widget.store,
      settings: widget.settings,
      harnessHub: hub,
      onOpenSession: (row) => openAgentSession(
        context,
        row: row,
        auth: widget.auth,
        store: widget.store,
        settings: widget.settings,
        harnessHub: hub,
      ),
      onOpenDetails: (row) => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AgentSessionDetailsPage(row: row),
        ),
      ),
    );
  }

  /// 标题栏只在列表滚动后显示玻璃底。
  PreferredSizeWidget _buildGlassAppBar(
    BuildContext context,
    StudioLocalizations l10n,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
    );
    final toolbarHeight = _searchOpen
        ? collapsedSearchToolbarHeight(context)
        : kToolbarHeight;
    final appBar = AppBar(
      toolbarHeight: _searchOpen ? toolbarHeight : null,
      titleSpacing: _searchOpen ? 0 : null,
      systemOverlayStyle: overlayStyle,
      leading: _searchOpen
          ? IconButton(
              tooltip: l10n.exitSearch,
              icon: Icon(Icons.arrow_back, semanticLabel: l10n.exitSearch),
              onPressed: _closeSearch,
            )
          : null,
      automaticallyImplyLeading: false,
      centerTitle: false,
      // 玻璃底色由 QfliGlass 提供，AppBar 本身透明，不叠第二份底。
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      title: _searchOpen
          ? _buildSearchField()
          : Text(
              widget.embedded
                  ? l10n.allProjects
                  : StudioProfile.current?.appTitle ?? 'QFLIStudioN',
              key: const ValueKey('home-title'),
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                color: qfliTokens(context).runningText,
                fontWeight: FontWeight.w600,
              ),
            ),
      actions: _searchOpen
          ? [
              IconButton(
                key: const ValueKey('home-search-close'),
                onPressed: _closeSearch,
                tooltip: l10n.exitSearch,
                icon: Icon(Icons.close, semanticLabel: l10n.exitSearch),
              ),
            ]
          : [
              CollapsedSearchButton(
                tooltip: l10n.searchProjects,
                onPressed: _openSearch,
                focusNode: _searchButtonFocus,
              ),
              _buildActionsMenu(context, l10n),
              const SizedBox(width: 8),
            ],
    );
    return PreferredSize(
      preferredSize: Size.fromHeight(toolbarHeight),
      child: AnimatedBuilder(
        animation: _glassFade,
        child: appBar,
        builder: (context, child) => QfliGlass(
          role: QfliGlassRole.bar,
          enabled: _HomeGlass.of(context) && _glassFade.value > 0,
          showTopBorder: false,
          // 不能用玻璃的机器上标题栏保持页面底色：下面的切换和筛选条也是
          // 页面底色，单给标题栏换一档颜色会断成两截。
          opacity: _HomeGlass.of(context) ? _glassFade.value : 0,
          child: child!,
        ),
      ),
    );
  }

  /// 右上角菜单。玻璃顶栏与普通顶栏共用这份菜单，两个 build 路径不复制。
  Widget _buildActionsMenu(BuildContext context, StudioLocalizations l10n) {
    Project? firstLocal() {
      if (_inWorkspace) return null;
      final scope = _orderedScopes[_projectTabs.index];
      return _projectsFor(scope)
          .where(
            (p) =>
                !p.isCloud &&
                (scope != ProjectScope.all ||
                    _languageFilter.isEmpty ||
                    p.language == _languageFilter),
          )
          .firstOrNull;
    }

    return PopupMenuButton<String>(
      key: const ValueKey('home-actions-menu'),
      tooltip: l10n.more,
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        switch (value) {
          case 'add_existing':
            unawaited(_addExistingProject());
          case 'scan_projects':
            unawaited(_scanProjects());
          case 'remove_missing':
            _removeMissingProjects(context);
          case 'import_project':
            unawaited(_importProjectArchive());
          case 'clone_repository':
            unawaited(_cloneRepository());
          case 'create_project':
            unawaited(_createFromCurrentScope(context));
          case 'refresh_projects':
            // 刷新当前停留的 scope；与下拉刷新同一条路径。
            unawaited(
              _refreshProjects(
                _inWorkspace
                    ? ProjectScope.workspace
                    : _orderedScopes[_projectTabs.index],
              ),
            );
          case 'choose_projects':
            // 进入多选：ProjectSelection.enter 需要一个真实项目
            // 才激活选择模式。选当前 scope 第一个本地项目；云项
            // 目永不可选。列表出现「已选 N 个 / 合成工作区」条。
            final project = firstLocal();
            if (project != null) _selection.enter(project);
          case 'reorder_hint':
            _showReorderHint(context);
        }
      },
      itemBuilder: (context) => [
        // 新建项目原来在右下角主按钮；主按钮改成「说件事」后
        // 挪进菜单，入口不丢（screens.md 导航节）。
        PopupMenuItem(
          value: 'create_project',
          child: Row(
            children: [
              const Icon(Icons.create_new_folder_outlined, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.createProject)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'import_project',
          enabled: _archiveBusyLabel == null,
          child: const Row(
            children: [
              Icon(Icons.unarchive_outlined, size: 20),
              SizedBox(width: 12),
              Flexible(child: Text('导入项目（.qsz）')),
            ],
          ),
        ),
        if (StudioProfile.current?.offlineOnly != true)
          PopupMenuItem(
            value: 'clone_repository',
            enabled: _archiveBusyLabel == null,
            child: const Row(
              children: [
                Icon(Icons.cloud_download_outlined, size: 20),
                SizedBox(width: 12),
                Flexible(child: Text('克隆 Git 仓库')),
              ],
            ),
          ),
        if (AppPaths.isDesktop) ...[
          PopupMenuItem(
            value: 'add_existing',
            child: Row(
              children: [
                Icon(Icons.folder_open_outlined, size: 20),
                SizedBox(width: 12),
                // 窄视口（以及系统字体放大）下菜单文字会超宽，
                // 用 Flexible 包住让它们换行，而不是溢出报错。
                Flexible(child: Text(l10n.addExistingProject)),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'scan_projects',
            child: Row(
              children: [
                const Icon(Icons.manage_search_outlined, size: 20),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(l10n.isEnglish ? 'Scan projects' : '扫描项目'),
                ),
              ],
            ),
          ),
        ],
        PopupMenuItem(
          value: 'remove_missing',
          child: Row(
            children: [
              Icon(Icons.folder_delete_outlined, size: 20),
              SizedBox(width: 12),
              Flexible(child: Text(l10n.removeMissingProjects)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        // 多选合成工作区。手机端项目列表才有效；工作区段显示时
        // 禁用（工作区本身不是可选中的项目行）。
        PopupMenuItem(
          value: 'choose_projects',
          enabled: firstLocal() != null,
          child: Row(
            children: [
              const Icon(Icons.check_circle_outline, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.isEnglish ? 'Select' : '选择')),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'refresh_projects',
          child: Row(
            children: [
              const Icon(Icons.refresh, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.refresh)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'reorder_hint',
          enabled: _segment == _HomeSegment.projects,
          child: Row(
            children: [
              const Icon(Icons.swap_vert, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.isEnglish ? 'Reorder tabs' : '排序页签')),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSegmentSwitcher(BuildContext context) {
    if (!_workspaceOffered) return const SizedBox.shrink();
    final l10n = StudioLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: SizedBox(
        width: double.infinity,
        child: SegmentedButton<_HomeSegment>(
          key: const ValueKey('home-segment-switcher'),
          segments: [
            ButtonSegment(
              value: _HomeSegment.projects,
              label: Text(l10n.isEnglish ? 'Projects' : '项目'),
              icon: const Icon(Icons.folder_outlined, size: 18),
            ),
            ButtonSegment(
              value: _HomeSegment.workspaces,
              label: Text(l10n.isEnglish ? 'Workspaces' : '工作区'),
              icon: const Icon(Icons.workspaces_outlined, size: 18),
            ),
          ],
          selected: {_segment},
          onSelectionChanged: (selection) => _selectSegment(selection.first),
          showSelectedIcon: false,
        ),
      ),
    );
  }

  /// 筛选条。名字照预览图用短的：默认按最近排的那页叫「全部」，带语言筛选
  /// 的那页叫「按语言」（没有语言可选的产品叫「按名称」，它本来就按名称排）。
  Widget _buildScopeTabBar(BuildContext context, StudioLocalizations l10n) {
    final byLanguage =
        (StudioProfile.current?.showHomeTabs ?? true) &&
        _languageChips.isNotEmpty;
    String labelOf(ProjectScope scope) => switch (scope) {
      ProjectScope.all =>
        byLanguage ? l10n.homeScopeByLanguage : l10n.homeScopeByName,
      ProjectScope.history => l10n.homeScopeAll,
      ProjectScope.favorite => l10n.homeScopeFavorites,
      ProjectScope.workspace => '工作区',
      ProjectScope.cloud => l10n.homeScopeCloud,
      ProjectScope.agents => l10n.agentsTab,
      ProjectScope.github => 'GitHub',
    };
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: HomeScopeBar(
        controller: _projectTabs,
        scopes: _orderedScopes,
        labelOf: labelOf,
        filters: _statusFilters,
        onReorder: (from, to) => unawaited(_dropScopeTab(from, to)),
      ),
    );
  }

  /// Completes a drag reorder: moves the rendered order and saves it.
  ///
  /// The selected scope stays selected, so its index moves with it rather than
  /// jumping to whatever tab now occupies the old position. Dropping a tab
  /// before the selected one shifts the selection, so the index is recomputed
  /// from the scope that was selected before the move.
  Future<void> _dropScopeTab(int oldIndex, int newIndex) async {
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || oldIndex >= _orderedScopes.length) return;
    if (newIndex < 0 || newIndex >= _orderedScopes.length) return;
    final previous = List<ProjectScope>.of(_orderedScopes);
    final selected = previous[_projectTabs.index];
    final ordered = List<ProjectScope>.of(previous);
    // Remove first so `newIndex` is read against the shortened list, which is
    // what dropping on the target's slot means for both drag directions.
    final moved = ordered.removeAt(oldIndex);
    ordered.insert(newIndex, moved);
    _setTabOrder(ordered, selected);
    // The saved order may not have been read yet: the first frame must not wait
    // on a file read, so it is fetched here, where it is actually needed.
    await _tabOrderStore.load();
    if (!mounted) return;
    final merged = mergeProjectScopeOrder(
      previous: previous,
      applied: _tabOrderStore.order.isEmpty ? _allScopes : _tabOrderStore.order,
      next: ordered,
      available: _allScopes,
      moved: previous[oldIndex],
    );
    _completeOrder = merged;
    unawaited(_tabOrderStore.save(merged));
  }

  Widget _buildGitHubRepositoryList(
    GitHubAuthController github, {
    Key? key,
    String searchQuery = '',
  }) => GitHubRepositoryList(
    key: key,
    controller: github,
    searchQuery: searchQuery,
    onOpenRepository: _openGitHubRepository,
    onConnect: _openGitHubProfile,
    isCloned: (repo) =>
        _githubLinks.projectFor(repo, widget.store.projects) != null,
    actionLabel: (repo) =>
        _githubLinks.projectFor(repo, widget.store.projects) == null
        ? '克隆'
        : '打开',
  );

  /// The expanded search bar.
  ///
  /// Uses the shared [CollapsedSearchField] so Home and the tutorial page show
  /// the same field. The filter itself is unchanged: [_query] is still matched
  /// against project names and paths in [_buildProjectList].
  Widget _buildSearchField() {
    final l10n = StudioLocalizations.of(context);
    return CollapsedSearchField(
      fieldKey: const ValueKey('home-project-search-field'),
      controller: _searchController,
      label: _isGitHubScopeActive ? l10n.githubSearch : l10n.searchProjectHint,
      clearTooltip: l10n.clear,
      clearIcon: Icons.clear,
      onChanged: (value) => setState(() => _query = value),
      // Escape closes the search the same way the close arrow and the system
      // back gesture do: clear the query, restore the list, return focus.
      onEscape: _closeSearch,
    );
  }

  /// 按页签取项目列表。
  List<Project> _projectsFor(ProjectScope scope) {
    // R3/R8: the shared registry may retain other accounts and legacy mirrors.
    // Only C's current-account projection is allowed to render cloud cards.
    final all = <Project>[
      ...widget.store.projects.where((project) => !project.isCloud),
      if (StudioProfile.current?.offlineOnly != true) ..._cloudActions.projects,
    ]..sort((a, b) => b.lastOpenedAt.compareTo(a.lastOpenedAt));
    switch (scope) {
      case ProjectScope.all:
        final list = [
          ...all,
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return list;
      case ProjectScope.history:
        return [...all];
      case ProjectScope.favorite:
        return all.where((p) => p.favorite).toList();
      case ProjectScope.workspace:
      case ProjectScope.agents:
      case ProjectScope.github:
        return const [];
      case ProjectScope.cloud:
        return all.where((p) => p.isCloud).toList();
    }
  }

  /// 语言筛选芯片的候选：语言专属 App 只列出自己那一门语言。
  List<String> get _languageChips {
    final profile = StudioProfile.current;
    final source = ProjectLanguages.all.where((l) => l != '空项目');
    if (profile == null) return source.toList(growable: false);
    return profile.filterLanguages(source);
  }

  Widget _buildProjectList(
    BuildContext context, {
    required ProjectScope scope,
    String keyword = '',
  }) {
    var projects = _projectsFor(scope);
    final searching = keyword.isNotEmpty;
    if (searching) {
      final k = keyword.trim().toLowerCase();
      projects = projects
          .where(
            (p) =>
                p.name.toLowerCase().contains(k) ||
                p.path.toLowerCase().contains(k),
          )
          .toList();
    }
    if (scope == ProjectScope.all) {
      final languages = _languageChips;
      if (_languageFilter.isNotEmpty) {
        projects = projects
            .where((p) => p.language == _languageFilter)
            .toList();
      }
      final body = projects.isEmpty
          ? _emptyScrollable(
              searching || _languageFilter.isNotEmpty
                  ? _EmptySearchResult(
                      onCreate: keyword.trim().isEmpty
                          ? null
                          : () => _createProject(
                              context,
                              initialName: keyword.trim(),
                            ),
                    )
                  : _EmptyState(
                      onCreate: () => _createProject(context),
                      onOpen: _addExistingProject,
                      onConnect:
                          StudioProfile.current?.offlineOnly == true ||
                              _github == null
                          ? null
                          : _openGitHubProfile,
                    ),
            )
          : _buildGridOrList(context, projects);
      return Column(
        children: [
          if ((StudioProfile.current?.showHomeTabs ?? true) &&
              languages.isNotEmpty)
            ProjectFilterChips(
              languages: languages,
              selected: _languageFilter,
              onSelected: (value) => setState(() {
                _languageFilter = _languageFilter == value ? '' : value;
              }),
            ),
          Expanded(child: _refreshable(scope, body)),
        ],
      );
    }
    if (projects.isEmpty) {
      final empty = switch (scope) {
        ProjectScope.favorite => _buildSimpleEmpty(
          context,
          Icons.star_border_outlined,
          StudioLocalizations.of(context).favoriteProjects,
          StudioLocalizations.of(context).favoriteProjectHint,
        ),
        ProjectScope.cloud => _buildSimpleEmpty(
          context,
          Icons.cloud_outlined,
          StudioLocalizations.of(context).cloudProjects,
          StudioLocalizations.of(context).cloudProjectHintFab,
        ),
        _ =>
          searching
              ? const _EmptySearchResult()
              : _EmptyState(
                  onCreate: () => _createProject(context),
                  onOpen: _addExistingProject,
                  onConnect:
                      StudioProfile.current?.offlineOnly == true ||
                          _github == null
                      ? null
                      : _openGitHubProfile,
                ),
      };
      return _refreshable(scope, _emptyScrollable(empty));
    }
    if (scope == ProjectScope.history && !widget.embedded) {
      return HomeProjectFilters(
        projects: projects,
        revision: _gitRefreshRevision,
        auth: widget.auth,
        github: _github,
        cloudActions: _cloudActions,
        accountStore: _accountProjects,
        statuses: _localCopies?.statuses,
        controller: _statusFilters,
        builder: (context, filtered) => _refreshable(
          scope,
          _buildGridOrList(
            context,
            filtered,
            showActivity: filtered.length == projects.length,
          ),
        ),
      );
    }
    return _refreshable(scope, _buildGridOrList(context, projects));
  }

  Widget _refreshable(ProjectScope scope, Widget child) =>
      RefreshIndicator(onRefresh: () => _refreshProjects(scope), child: child);

  Widget _emptyScrollable(Widget child) => CustomScrollView(
    physics: const AlwaysScrollableScrollPhysics(),
    slivers: [
      SliverFillRemaining(
        hasScrollBody: false,
        child: Padding(padding: const EdgeInsets.all(24), child: child),
      ),
    ],
  );

  Future<void> _refreshProjects(ProjectScope scope) async {
    final pending = _refreshRequest;
    if (pending != null) return pending;
    final request = _reloadProjects(scope);
    setState(() {
      _refreshRequest = request;
    });
    try {
      await request;
    } finally {
      if (mounted && identical(_refreshRequest, request)) {
        setState(() => _refreshRequest = null);
      }
    }
  }

  Future<void> _reloadProjects(ProjectScope scope) async {
    final generation = _accountGeneration;
    final actions = _cloudActions;
    try {
      await widget.store.refresh();
      if (scope == ProjectScope.workspace) {
        await _workspaces.load(force: true);
      }
      if (!mounted || generation != _accountGeneration) return;
      setState(() => _gitRefreshRevision++);
      if (StudioProfile.current?.offlineOnly == true || !actions.available) {
        return;
      }
      if (scope != ProjectScope.cloud &&
          scope != ProjectScope.all &&
          scope != ProjectScope.history)
        return;
      // R3: C owns list generations, scoped merging and deletion tombstones.
      // Never merge an independent cloud response here after a delete.
      await actions.refresh();
    } catch (error) {
      if (!mounted || generation != _accountGeneration) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is ApiException
                ? StudioLocalizations.of(
                    context,
                  ).cloudRefreshFailed(error.message)
                : StudioLocalizations.of(context).refreshProjectsFailed,
          ),
        ),
      );
    }
  }

  Widget _buildSimpleEmpty(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
  ) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _homeActivity(
    HarnessHub hub,
    List<Project> projects, {
    required int otherCount,
  }) {
    AgentsIndexRow? resolve(HarnessSessionInfo session) {
      final host = hub.hostById(session.hostId);
      if (host == null) return null;
      final device = harnessDeviceOf(host);
      return AgentsIndexRow(
        session: session,
        hostKind: host.kind,
        hostLabel: agentsHostLabel(
          kind: host.kind,
          hostLabel: host.label,
          device: device,
        ),
        device: device,
      );
    }

    return ProjectActivitySections(
      hub: hub,
      projects: projects,
      otherCount: otherCount,
      onOpenSession: (session) {
        final row = resolve(session);
        if (row == null) return;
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
      },
      onOpenDetails: (session) {
        final row = resolve(session);
        if (row == null) return;
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AgentSessionDetailsPage(row: row),
          ),
        );
      },
    );
  }

  Widget _buildGridOrList(
    BuildContext context,
    List<Project> projects, {
    bool showActivity = false,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth > 720;
        const padding = EdgeInsets.fromLTRB(12, 8, 12, 96);
        if (wide) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          // R8: make room for snapshot state/time/count/bytes on cloud cards.
          final hasCloud = projects.any((project) => project.isCloud);
          final itemExtent =
              ((hasCloud ? 54 : 44) + (hasCloud ? 104 : 68) * scale)
                  .clamp(hasCloud ? 158.0 : 112.0, hasCloud ? 320.0 : 244.0)
                  .toDouble();
          // 宽屏网格与窄屏共用同一个 ProjectSelectionController：菜单「选择」、
          // 键盘/长按、这里的选择条永远指向同一份选择。网格卡仍用项目行
          // 的八动作与视觉，只多出选择态。Esc 退出选择。
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (_selection.selection.active) _selection.cancel();
              },
            },
            child: ListenableBuilder(
              listenable: _selection,
              builder: (context, _) {
                final selection = _selection.selection;
                return Column(
                  children: [
                    if (selection.active) _buildWideSelectionBar(projects),
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1360),
                          child: GridView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: padding,
                            gridDelegate:
                                SliverGridDelegateWithMaxCrossAxisExtent(
                                  maxCrossAxisExtent: 420,
                                  mainAxisSpacing: 8,
                                  crossAxisSpacing: 8,
                                  mainAxisExtent: itemExtent,
                                ),
                            itemCount: projects.length,
                            itemBuilder: (context, i) {
                              final project = projects[i];
                              return _buildSelectableCard(
                                context,
                                project,
                                selectionMode: selection.active,
                                selected: selection.selects(project),
                                onToggleSelect: project.isCloud
                                    ? null
                                    : () => _selection.toggle(project),
                                onLongPress: () => _selection.enter(project),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        }
        if (!showActivity || !widget.showAgentsScope) {
          return _buildPhoneList(projects);
        }
        // hub 要等用户开过 Agents 或「说件事」才有，它有了筛选条会重画。
        return ListenableBuilder(
          listenable: _projectTabs,
          builder: (context, _) {
            final hub = widget.harnessHub ?? _agentsHub;
            if (hub == null) return _buildPhoneList(projects);
            return ListenableBuilder(
              listenable: hub,
              builder: (context, _) {
                final split = projectActivityOf(hub);
                if (split.isEmpty) return _buildPhoneList(projects);
                // 已经在「等你」「在跑」里的项目，「其他」不再重复列。
                final active = activeProjectIds(split, projects);
                final others = [
                  for (final project in projects)
                    if (!active.contains(project.id)) project,
                ];
                return _buildPhoneList(
                  others,
                  header: _homeActivity(
                    hub,
                    projects,
                    otherCount: others.length,
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildPhoneList(List<Project> projects, {Widget? header}) =>
      ProjectListView(
        workspaceStore: _workspaces,
        header: header,
        projects: projects,
        selectionController: _selection,
        itemBuilder:
            (
              context,
              project, {
              required selectionMode,
              required selected,
              required onToggleSelect,
              required onLongPress,
            }) => _buildSelectableCard(
              context,
              project,
              home: true,
              selectionMode: selectionMode,
              selected: selected,
              onToggleSelect: onToggleSelect,
              onLongPress: onLongPress,
            ),
      );

  /// 宽屏网格的选择条：已选 N 个、合成工作区、取消。与窄屏 ProjectListView
  /// 的顶条同一份选择，同一份合成。
  Widget _buildWideSelectionBar(List<Project> projects) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selection.mergeableProjects(projects);
    return Material(
      color: scheme.surfaceContainerLow,
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                '已选 ${selected.length} 个',
                key: const ValueKey('project-selection-count'),
              ),
            ),
            TextButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => unawaited(_mergeWideSelection(selected)),
              child: Text(
                StudioLocalizations.of(context).isEnglish ? 'Merge' : '合成工作区',
              ),
            ),
            TextButton(
              onPressed: _selection.cancel,
              child: Text(StudioLocalizations.of(context).cancel),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }

  /// 宽屏与窄屏共用 saveProjectSelection。保存成功后
  /// 退出选择态。
  Future<void> _mergeWideSelection(List<Project> selected) async {
    final saved = await saveProjectSelection(context, _workspaces, selected);
    if (mounted && saved) _selection.cancel();
  }

  /// 保留项目操作，长按进入多选。
  Widget _buildSelectableCard(
    BuildContext context,
    Project project, {
    required bool selectionMode,
    required bool selected,
    required VoidCallback? onToggleSelect,
    required VoidCallback onLongPress,
    bool home = false,
  }) {
    final cache = project.isCloud ? _cloudActions.status(project) : null;
    final size = _localCopySizes.sizes[project.id] ?? cache?.bytes ?? 0;
    final card = ProjectCard(
      project: project,
      home: home,
      copyStatus: cache == null
          ? _localCopies?.statuses[project.id]
          : LocalCopyInspector.fromCloudCache(cache),
      sizeLabel: size > 0 ? formatDesktopProjectSize(size) : null,
      onPush: () => unawaited(
        _openProject(context, project, phoneTab: ProjectWorkbenchTab.code),
      ),
      gitRefreshRevision: _gitRefreshRevision,
      selectionMode: selectionMode,
      selected: selected,
      onToggleSelect: onToggleSelect,
      onLongPress: onLongPress,
      onOpen: () => _openProject(context, project),
      onRemove: () => _deleteProject(context, project),
      onToggleFavorite: (value) => widget.store.setFavorite(project, value),
      onChangeIcon: () => unawaited(_pickProjectIcon(project)),
      onResetIcon: () => unawaited(_resetProjectIcon(project)),
      onExport: project.isCloud
          ? null
          : () => unawaited(_exportProjectArchive(project)),
      // R5/R6: sharing ZIP does not replace import-compatible .qsz export.
      onShare: () => unawaited(_shareProject(project)),
      // R8: snapshot state is observable and independent of directory existence.
      cacheStatus: cache,
      cloudBusy:
          project.isCloud &&
          (_cloudActions.isBusy(project) ||
              _deletingCloudProjects.contains(project.id)),
      onCache: project.isCloud ? () => unawaited(_cacheProject(project)) : null,
      onClearCache: project.isCloud
          ? () => unawaited(_clearProjectCache(project))
          : null,
    );
    if (selectionMode ||
        project.isCloud ||
        widget.embedded ||
        MediaQuery.sizeOf(context).width > 720)
      return card;
    return HomeProjectSwipe(
      key: ValueKey('home-swipe-${project.id}'),
      favorite: project.favorite,
      onFavorite: () =>
          unawaited(widget.store.setFavorite(project, !project.favorite)),
      onSay: () => unawaited(_saySheet(this.context, initialProject: project)),
      child: card,
    );
  }

  /// 「排序页签」菜单项的说明：页签排序靠长按筛选条拖动，没有单独的弹窗。
  /// 菜单项给一句指引，不假装有一个不存在的排序对话框。
  void _showReorderHint(BuildContext context) {
    final l10n = StudioLocalizations.of(context);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          l10n.isEnglish
              ? 'Long-press a filter tab above and drag to reorder.'
              : '长按上面的筛选页签，拖动即可排序。',
        ),
      ),
    );
  }

  bool _sameProjectPath(Project a, Project b) {
    final first = p.normalize(p.absolute(a.path));
    final second = p.normalize(p.absolute(b.path));
    return Platform.isWindows
        ? first.toLowerCase() == second.toLowerCase()
        : first == second;
  }

  /// Opens the project detail sheet for the workbench table's 空格 / detail
  /// entry. The sheet reuses the same eight real actions as the row menu, so
  /// no second menu is written. 进项目 opens the same editor as a row tap.
  Future<void> _openWorkbenchDetails(
    BuildContext context,
    Project project,
  ) async {
    final l10n = StudioLocalizations.of(context);
    final result = await showProjectDetailSheet(
      context,
      project: project,
      actions: [
        PopupMenuItem(
          value: ProjectCardAction.favorite,
          child: Row(
            children: [
              Icon(
                project.favorite
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                size: 20,
              ),
              const SizedBox(width: 12),
              Text(project.favorite ? '取消收藏' : '收藏'),
            ],
          ),
        ),
        PopupMenuItem(
          value: ProjectCardAction.changeIcon,
          child: Row(
            children: [
              const Icon(Icons.image_outlined, size: 20),
              const SizedBox(width: 12),
              Text(l10n.isEnglish ? 'Choose icon' : '设置图标'),
            ],
          ),
        ),
        if (project.iconPath?.trim().isNotEmpty ?? false)
          PopupMenuItem(
            value: ProjectCardAction.resetIcon,
            child: Row(
              children: [
                const Icon(Icons.restart_alt_rounded, size: 20),
                const SizedBox(width: 12),
                Text(l10n.isEnglish ? 'Reset icon' : '恢复默认图标'),
              ],
            ),
          ),
        PopupMenuItem(
          value: ProjectCardAction.open,
          child: Row(
            children: [
              Icon(Icons.open_in_new, size: 20),
              SizedBox(width: 12),
              Text(l10n.isEnglish ? 'Open project' : '打开项目'),
            ],
          ),
        ),
        if (AppPaths.isDesktop && !project.isCloud)
          PopupMenuItem(
            value: ProjectCardAction.reveal,
            child: Row(
              children: [
                Icon(Icons.launch_outlined, size: 20),
                SizedBox(width: 12),
                Text(l10n.isEnglish ? 'Show in file manager' : '在资源管理器中显示'),
              ],
            ),
          ),
        if (!project.isCloud)
          PopupMenuItem(
            value: ProjectCardAction.export,
            child: Row(
              children: [
                Icon(Icons.archive_outlined, size: 20),
                SizedBox(width: 12),
                Text(l10n.isEnglish ? 'Export project' : '压缩导出项目'),
              ],
            ),
          ),
        PopupMenuItem(
          value: ProjectCardAction.share,
          enabled: !project.isCloud || !_cloudActions.isBusy(project),
          child: Row(
            children: [
              const Icon(Icons.share_outlined, size: 20),
              const SizedBox(width: 12),
              Flexible(child: Text(l10n.shareProjectZip)),
            ],
          ),
        ),
        if (project.isCloud) ...[
          PopupMenuItem(
            value: ProjectCardAction.cache,
            enabled: !_cloudActions.isBusy(project),
            child: Row(
              children: [
                const Icon(Icons.download_outlined, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(l10n.updateProjectCache)),
              ],
            ),
          ),
          PopupMenuItem(
            value: ProjectCardAction.clearCache,
            enabled: !_cloudActions.isBusy(project),
            child: Row(
              children: [
                const Icon(Icons.cleaning_services_outlined, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text(l10n.clearProjectCache)),
              ],
            ),
          ),
        ],
        PopupMenuItem(
          value: ProjectCardAction.remove,
          enabled:
              !project.isCloud ||
              (!_cloudActions.isBusy(project) &&
                  !_deletingCloudProjects.contains(project.id)),
          child: Row(
            children: [
              Icon(Icons.delete_outline, size: 20),
              SizedBox(width: 12),
              Text(l10n.isEnglish ? 'Delete' : '删除'),
            ],
          ),
        ),
      ],
    );
    if (!mounted || result == null || result == ProjectCardAction.detail) {
      return;
    }
    switch (result) {
      case ProjectCardAction.open:
        unawaited(_openProject(context, project));
      case ProjectCardAction.reveal:
        unawaited(FileService.revealInFileManager(project.path));
      case ProjectCardAction.remove:
        unawaited(_deleteProject(context, project));
      case ProjectCardAction.favorite:
        await widget.store.setFavorite(project, !project.favorite);
      case ProjectCardAction.changeIcon:
        await _pickProjectIcon(project);
      case ProjectCardAction.resetIcon:
        await _resetProjectIcon(project);
      case ProjectCardAction.export:
        unawaited(_exportProjectArchive(project));
      case ProjectCardAction.share:
        unawaited(_shareProject(project));
      case ProjectCardAction.cache:
        unawaited(_cacheProject(project));
      case ProjectCardAction.clearCache:
        unawaited(_clearProjectCache(project));
      case ProjectCardAction.detail:
        break;
    }
  }

  Future<void> _pickProjectIcon(Project project) async {
    try {
      final path = await pickProjectIconPath(project);
      if (path == null || path.trim().isEmpty) return;
      await widget.store.setIconPath(project, path);
    } catch (e) {
      if (!mounted) return;
      final l10n = StudioLocalizations.of(context);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            l10n.isEnglish ? 'Failed to set icon: $e' : '设置图标失败：$e',
          ),
        ),
      );
    }
  }

  Future<void> _resetProjectIcon(Project project) async {
    await widget.store.setIconPath(project, null);
  }

  // R5/R6: capture the account generation before download/ZIP/native handoff.
  Future<void> _shareProject(Project project) async {
    if (_archiveBusyLabel != null) return;
    final l10n = StudioLocalizations.of(context);
    final generation = _accountGeneration;
    final token = widget.auth.token;
    final accountId = widget.auth.user?.id;
    final actions = _cloudActions;
    bool current() =>
        mounted &&
        (!project.isCloud ||
            generation == _accountGeneration &&
                widget.auth.token == token &&
                widget.auth.user?.id == accountId);
    if (project.isCloud && (token == null || accountId == null)) return;
    setState(
      () => _archiveBusyLabel = project.isCloud
          ? l10n.preparingCloudShare
          : l10n.preparingProjectShare,
    );
    try {
      final result = await ArchiveShareService.shareProject(
        project,
        token: project.isCloud ? token : null,
        accountId: project.isCloud ? accountId : null,
        cloudActions: project.isCloud ? actions : null,
      );
      if (!mounted || !current()) return;
      if (result.status == ArchiveShareStatus.shared) {
        _showArchiveMessage(l10n.projectShareHandedOff);
        return;
      }
      // Unsupported is not success. Keep the finished ZIP and let the user save
      // that exact archive instead of downloading/compressing a second time.
      final save = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l10n.shareUnsupportedTitle),
          content: Text(l10n.shareUnsupportedMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.saveZip),
            ),
          ],
        ),
      );
      if (save != true || !current()) return;
      final location = await PickerService.saveDocument(
        suggestedName: p.basename(result.path),
      );
      if (location == null || !current()) return;
      final path = location.path;
      if (path != null && path.isNotEmpty) {
        // Write exactly the path confirmed by the system picker. Do not append an
        // extension and accidentally overwrite an unconfirmed sibling file.
        if (!p.equals(p.absolute(path), p.absolute(result.path))) {
          await File(result.path).copy(path);
        }
      } else if (location.uri case final uri? when uri.isNotEmpty) {
        final bytes = await File(result.path).readAsBytes();
        if (!current()) return;
        await PickerService.writeUri(uri, bytes);
      } else {
        throw const FileSystemException('No writable destination');
      }
      if (current()) _showArchiveMessage(l10n.zipSaved);
    } catch (_) {
      if (current()) _showArchiveMessage(l10n.projectShareFailed);
    } finally {
      if (mounted) setState(() => _archiveBusyLabel = null);
    }
  }

  // R8: cache/clear are distinct operations, never remote delete aliases.
  Future<void> _cacheProject(Project project) async {
    final generation = _accountGeneration;
    try {
      await _cloudActions.cacheProject(project);
    } catch (_) {
      if (mounted && generation == _accountGeneration) {
        _showArchiveMessage(StudioLocalizations.of(context).cacheActionFailed);
      }
    }
  }

  Future<void> _clearProjectCache(Project project) async {
    final generation = _accountGeneration;
    final actions = _cloudActions;
    final l10n = StudioLocalizations.of(context);
    final confirmed = await showClearCloudCacheConfirm(context, project);
    if (!confirmed || !mounted || generation != _accountGeneration) return;
    try {
      await actions.clearCache(project);
      if (mounted && generation == _accountGeneration) {
        _showArchiveMessage(l10n.cacheCleared);
      }
    } catch (_) {
      if (mounted && generation == _accountGeneration) {
        _showArchiveMessage(l10n.cacheActionFailed);
      }
    }
  }

  // R3: do not promise local recycle-bin recovery for permanent remote deletion.
  Future<void> _deleteCloudProject(Project project) async {
    if (_deletingCloudProjects.contains(project.id)) return;
    final generation = _accountGeneration;
    final actions = _cloudActions;
    final l10n = StudioLocalizations.of(context);
    // Reserve before the dialog so repeated taps cannot open duplicate deletes.
    setState(() => _deletingCloudProjects.add(project.id));
    try {
      final confirmed = await showDeleteCloudProjectConfirm(context, project);
      if (!confirmed || !mounted || generation != _accountGeneration) return;
      final result = await actions.deleteProject(project);
      if (!mounted || generation != _accountGeneration) return;
      _showArchiveMessage(
        !result.remoteDeleted
            ? l10n.cloudDeleteFailed
            : result.cleanupError != null
            ? l10n.cloudDeleteCleanupWarning
            : l10n.cloudDeleteSucceeded(project.name),
      );
    } catch (_) {
      if (mounted && generation == _accountGeneration) {
        _showArchiveMessage(l10n.cloudDeleteFailed);
      }
    } finally {
      if (mounted && generation == _accountGeneration) {
        setState(() => _deletingCloudProjects.remove(project.id));
      }
    }
  }

  Future<void> _exportProjectArchive(Project project) async {
    if (_archiveBusyLabel != null) return;
    setState(() => _archiveBusyLabel = '正在选择导出位置…');
    try {
      var name = project.name
          .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
          .trim()
          .replaceAll(RegExp(r'[. ]+$'), '');
      if (name.isEmpty) name = 'project';
      final location = await PickerService.saveDocument(
        suggestedName: '$name.qsz',
      );
      if (!mounted || location == null) return;
      final path = location.path;
      final uri = location.uri;
      if ((path == null || path.isEmpty) && (uri == null || uri.isEmpty)) {
        throw const FileSystemException('系统未返回可写位置');
      }
      setState(() => _archiveBusyLabel = '正在压缩并导出项目…');
      if (path != null && path.isNotEmpty) {
        final needsExtension = !path.toLowerCase().endsWith('.qsz');
        final destination = needsExtension ? '$path.qsz' : path;
        // The picker confirms overwriting only the path the user selected.
        // An extension added here must not silently overwrite another file.
        if (needsExtension && await File(destination).exists()) {
          throw const FileSystemException('目标文件已存在，请直接选择 .qsz 文件并确认覆盖，或更换名称');
        }
        if (!mounted) return;
        await ProjectZipService.exportToFile(project, destination);
      } else {
        final bytes = await ProjectZipService.exportProject(project);
        if (!mounted) return;
        await PickerService.writeUri(uri!, bytes);
      }
      _showArchiveMessage('已导出项目「${project.name}」');
    } on Object catch (error) {
      _showArchiveMessage('导出失败：$error');
    } finally {
      if (mounted) setState(() => _archiveBusyLabel = null);
    }
  }

  Future<void> _importProjectArchive() async {
    if (_archiveBusyLabel != null) return;
    setState(() => _archiveBusyLabel = '正在选择项目压缩包…');
    try {
      final picked = await PickerService.pickDocument(
        extensions: const ['qsz'],
      );
      if (!mounted || picked == null) return;
      final path = picked.path;
      final uri = picked.uri;
      final name = picked.name ?? (path == null ? null : p.basename(path));
      if (name != null && !name.toLowerCase().endsWith('.qsz')) {
        throw const FormatException('请选择 .qsz 项目压缩包');
      }
      setState(() => _archiveBusyLabel = '正在读取并导入项目…');
      final bytes = path != null && path.isNotEmpty
          ? await File(path).readAsBytes()
          : uri != null && uri.isNotEmpty
          ? await PickerService.readUri(uri)
          : throw const FileSystemException('系统未返回可读文件');
      if (!mounted) return;
      final result = await widget.store.importProjectArchive(bytes);
      if (!mounted) return;
      if (result.error != null || result.project == null) {
        throw FormatException(result.error ?? '未能导入项目');
      }
      setState(() {
        _languageFilter = '';
        _query = '';
        _searchController.clear();
        _searchOpen = false;
      });
      if (_inWorkspace) _selectSegment(_HomeSegment.projects);
      _projectTabs.animateTo(_orderedScopes.indexOf(ProjectScope.all));
      _showArchiveMessage('已导入项目「${result.project!.name}」');
    } on Object catch (error) {
      _showArchiveMessage('导入失败：$error');
    } finally {
      if (mounted) setState(() => _archiveBusyLabel = null);
    }
  }

  Future<void> _cloneRepository() async {
    if (_archiveBusyLabel != null) return;
    final request = await showGitCloneDialog(
      context,
      desktop: AppPaths.isDesktop,
    );
    if (request == null || !mounted) return;
    await _runCloneRequest(request);
  }

  Future<void> _addExistingProject() async {
    final project = await showAddExistingDialog(context, widget.store);
    if (project != null && mounted && widget.embedded) {
      await _openProject(context, project);
    }
  }

  Future<void> _scanProjects() async {
    final imported = await showScanProjectsDialog(context, widget.store);
    if (!mounted || imported <= 0) return;
    setState(() {
      _languageFilter = '';
      _query = '';
      _searchController.clear();
      _searchOpen = false;
      _desktopProjectsMode = true;
    });
    if (_inWorkspace) _selectSegment(_HomeSegment.projects);
    _showArchiveMessage('已导入 $imported 个项目');
  }

  void _openGitHubProfile() {
    if (widget.onOpenProfile case final open?) {
      open();
      return;
    }
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ProfileTab(
            auth: widget.auth,
            settings: widget.settings,
            store: widget.store,
          ),
        ),
      ),
    );
  }

  Future<void> _openGitHubRepository(GitHubRepository repository) async {
    if (!_openingRepositories.add(repository.id)) return;
    final github = _github;
    try {
      final existing = await _githubLinks.findExisting(
        repository,
        widget.store.projects,
      );
      if (!mounted) return;
      if (existing != null) {
        await _openProject(context, existing);
        return;
      }
      if (!identical(github, _github)) return;
      final credential = await github?.freshCloneCredential();
      if (!mounted || !identical(github, _github)) return;
      if (credential == null) {
        _showArchiveMessage('GitHub 登录已过期，请重新连接。');
        return;
      }
      final request = github?.buildCloneRequest(repository);
      if (request == null) {
        _showArchiveMessage('无法克隆该 GitHub 仓库，请刷新后重试。');
        return;
      }
      final project = await _runCloneRequest(request, keepScope: true);
      if (project != null) {
        await _githubLinks.link(repository, project);
        if (mounted) setState(() {});
      }
    } on Object {
      if (mounted) _showArchiveMessage('无法打开 GitHub 项目，请重试。');
    } finally {
      _openingRepositories.remove(repository.id);
    }
  }

  Future<Project?> _runCloneRequest(
    GitCloneRequest request, {
    bool keepScope = false,
  }) async {
    if (!mounted) return null;
    final id = _nextCloneTaskId++;
    final cancellation = GitCloneCancellation();
    final task = _HomeCloneTaskState(
      id: id,
      name: request.name.trim().isNotEmpty
          ? request.name.trim()
          : cloneProjectName(request.url, ''),
      cancellation: cancellation,
    );
    setState(() => _cloneTasks[id] = task);

    final service = GitCloneService(store: widget.store);
    try {
      final outcome = await service.clone(
        request,
        cancellation: cancellation,
        onProgress: (progress) {
          if (!mounted || !identical(_cloneTasks[id], task)) return;
          setState(() => task.progress = progress);
        },
      );
      if (!mounted) return null;
      if (outcome.cancelled) {
        _showArchiveMessage('已取消克隆「${task.name}」');
        return null;
      }
      final project = outcome.project;
      if (outcome.error != null || project == null) {
        final preserved = outcome.preservedPath;
        _showArchiveMessage(
          preserved == null
              ? '「${task.name}」克隆失败：${outcome.error ?? '未知错误'}'
              : '「${task.name}」克隆已下载，但注册失败：${outcome.error}。文件保留在 $preserved',
        );
        return null;
      }
      setState(() {
        _languageFilter = '';
        _query = '';
        _searchController.clear();
        _searchOpen = false;
      });
      if (!keepScope) {
        if (_inWorkspace) _selectSegment(_HomeSegment.projects);
        _projectTabs.animateTo(_orderedScopes.indexOf(ProjectScope.all));
      }
      _showArchiveMessage('已克隆项目「${project.name}」');
      return project;
    } on Object catch (error) {
      if (mounted) _showArchiveMessage('「${task.name}」克隆失败：$error');
    } finally {
      cancellation.dispose();
      if (mounted) {
        setState(() => _cloneTasks.remove(id));
      }
    }
    return null;
  }

  void _cancelClone(int id) {
    final task = _cloneTasks[id];
    if (task == null || task.cancelling) return;
    task.cancellation.cancel();
    if (mounted) setState(() => task.cancelling = true);
  }

  void _showArchiveMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Creates what the visible tab implies.
  ///
  Future<void> _createFromCurrentScope(BuildContext context) async {
    final index = _projectTabs.index;
    final scope = index >= 0 && index < _orderedScopes.length
        ? _orderedScopes[index]
        : ProjectScope.all;
    if (_inWorkspace || scope != ProjectScope.cloud) {
      await _createProject(context);
      return;
    }
    if (!widget.auth.isLoggedIn) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(StudioLocalizations.of(context).cloudSignInRequired),
        ),
      );
      return;
    }
    await _createCloudProject(context);
  }

  Future<void> _createProject(
    BuildContext context, {
    String initialName = '',
  }) async {
    final result = await showCreateProjectDialog(
      context,
      widget.store,
      initialName: initialName,
    );
    if (result != null && context.mounted) {
      TaskActivityService.report(widget.auth, 'create_project');
      unawaited(
        LocalStatsService.instance.recordFileCreated(
          project: result.project.name,
        ),
      );
      unawaited(
        LocalAuditService.instance.record(
          kind: LocalAuditKind.create,
          action: '创建项目 ${result.project.name}',
          project: result.project.name,
          path: result.project.path,
        ),
      );
      await _openProject(
        context,
        result.project,
        initialOpenFile: result.openFile,
      );
    }
  }

  /// Opens [project]: the project workbench on a large screen, the project
  /// page on a phone, and the editor itself in the offline products.
  ///
  /// [phoneTab] is the page's first tab; unpushed commits land on 「代码」.
  Future<void> _openProject(
    BuildContext context,
    Project project, {
    String? initialOpenFile,
    ProjectWorkbenchTab phoneTab = ProjectWorkbenchTab.things,
  }) async {
    OpenPerformance.beginOpen(project.name);
    // Captured before the await below: using the context after an async gap is
    // unsafe, and awaiting the existence check is the whole point here.
    final messenger = ScaffoldMessenger.of(context);
    final l10n = StudioLocalizations.of(context);
    // `exists` instead of `existsSync`: a missing-project check must not block
    // the frame that starts the route transition. The rest of the method is
    // unchanged, including the snackbar for a missing path.
    final projectExists = project.isCloud
        ? true
        : await Directory(project.path).exists();
    OpenPerformance.mark('project path checked');
    if (!projectExists) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.missingProjectPath(project.path)),
          action: SnackBarAction(
            label: l10n.removeFromList,
            onPressed: () => widget.store.remove(project),
          ),
        ),
      );
      OpenPerformance.endOpen();
      return;
    }
    if (!mounted) return;
    widget.store.touch(project);
    TaskActivityService.report(widget.auth, 'open_project');
    unawaited(
      LocalStatsService.instance.recordProjectOpened(project: project.name),
    );
    unawaited(
      LocalAuditService.instance.record(
        kind: LocalAuditKind.open,
        action: '打开项目 ${project.name}',
        project: project.name,
        path: project.path,
      ),
    );
    if (!context.mounted) return;
    final largeScreen = widget.embedded
        ? LargeScreenScope.maybeOf(context)
        : null;
    if (largeScreen != null && initialOpenFile == null) {
      // 项目工作台：默认落在「代码」页签，工作台首帧后由外壳打开/恢复
      // 单一保活编辑器并解析首个真实文件；原来的 Agent-first 对话视图
      // 完整保留在「事情」页签。
      largeScreen.openProjectWorkbench(project);
      largeScreen.closeCenterOverlay();
      if (mounted) setState(() => _gitRefreshRevision++);
      OpenPerformance.endOpen();
      return;
    }
    if (_opensProjectPages) {
      _showProjectPage(
        context,
        project,
        tab: phoneTab,
        openFile: initialOpenFile,
      );
      OpenPerformance.endOpen();
      return;
    }
    await _openProjectEditor(
      context,
      project,
      initialOpenFile: initialOpenFile,
    );
    largeScreen?.closeCenterOverlay();
    largeScreen?.showFiles();
    if (mounted) setState(() => _gitRefreshRevision++);
    OpenPerformance.endOpen();
  }

  /// The phone has a page per project. The offline products go straight to
  /// the editor, and a large screen has its own workbench.
  bool get _opensProjectPages =>
      !widget.embedded && StudioProfile.current?.offlineOnly != true;

  /// The floating return button, a conversation from the Agents list, shared
  /// files and imported samples all land on the project's page.
  bool _showProjectOfEditor(Project project) {
    if (!mounted) return false;
    _showProjectPage(context, project, tab: ProjectWorkbenchTab.code);
    return true;
  }

  /// The project whose page is on screen, so a double tap pushes one page.
  String? _shownProjectPageId;

  /// Pushes the phone's project page. The page hosts the single retained editor
  /// inside its Code tab, and Back returns cleanly to the project list.
  void _showProjectPage(
    BuildContext context,
    Project project, {
    required ProjectWorkbenchTab tab,
    String? openFile,
  }) {
    if (_shownProjectPageId == project.id) return;
    _shownProjectPageId = project.id;
    final hub = _ensureAgentsHub();
    final closed = Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ProjectOpenPage(
          project: project,
          store: widget.store,
          hub: hub,
          initialTab: openFile == null ? tab : ProjectWorkbenchTab.code,
          initialOpenFile: openFile,
          openEditor: _openProjectEditor,
        ),
      ),
    );
    unawaited(
      closed.then((_) {
        if (_shownProjectPageId == project.id) _shownProjectPageId = null;
        if (mounted) setState(() => _gitRefreshRevision++);
      }),
    );
  }

  /// Opens or resumes the editor of [project].
  Future<void> _openProjectEditor(
    BuildContext context,
    Project project, {
    String? initialOpenFile,
    bool revealAgentPane = false,
    HarnessSessionTarget? session,
    ComposerDraft? composerPrefill,
  }) async {
    final editors = RetainedEditorScope.maybeOf(context);
    final sessions = editors?.sessionInfos
        .where((session) => _sameProjectPath(session.project, project))
        .toList();
    if (editors != null &&
        initialOpenFile == null &&
        !revealAgentPane &&
        session == null &&
        composerPrefill == null &&
        sessions != null &&
        sessions.isNotEmpty) {
      // A saved workspace can share this primary project. Resume its exact
      // retained key instead of creating a second standalone editor.
      final key = editors.activeSessionKey ?? editors.requestedSessionKey;
      final current = sessions.where((session) => session.key == key);
      editors.resumeSession(
        current.isNotEmpty ? current.first.key : sessions.first.key,
      );
    } else {
      // 打开项目时直接带上该项目正在跑的会话：共享 hub（工作台装配，见
      // HarnessHubScope）里按归一化路径找 cwd 相同的会话，优先工作中/待
      // 处理，其次空闲。找不到就不带，编辑器照常打开。
      final hub = widget.harnessHub ?? HarnessHubScope.read(context);
      final target = hub == null || revealAgentPane
          ? session
          : session ?? _sessionTargetForProject(hub, project);
      await openEditorPage(
        context,
        project: project,
        auth: widget.auth,
        store: widget.store,
        settings: widget.settings,
        initialOpenPath: initialOpenFile,
        revealAgentPane: revealAgentPane,
        harnessSession: target,
        harnessHub: hub,
        composerPrefill: composerPrefill,
      );
    }
  }

  /// 按项目找共享 hub 里的会话：cwd 归一化后与项目路径一致即命中。
  /// 优先级：工作中/待处理 > 空闲 > 已完成/未知 > 已结束；同级取最近更新。
  HarnessSessionTarget? _sessionTargetForProject(
    HarnessHub hub,
    Project project,
  ) {
    if (project.isCloud) return null;
    final key = canonicalPathKey(project.path);
    if (key.isEmpty) return null;
    final matches = [
      for (final session in hub.allSessions)
        if (session.cwd != null && canonicalPathKey(session.cwd!) == key)
          session,
    ];
    if (matches.isEmpty) return null;
    matches.sort((a, b) {
      final rank = SideStack.statusSortRank(
        a.status,
      ).compareTo(SideStack.statusSortRank(b.status));
      if (rank != 0) return rank;
      final at = a.updatedAt;
      final bt = b.updatedAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
    final best = matches.first;
    return HarnessSessionTarget(hostId: best.hostId, sessionId: best.id);
  }

  Future<void> _deleteProject(BuildContext context, Project project) async {
    if (project.isCloud) {
      await _deleteCloudProject(project);
      return;
    }
    final choice = await showDeleteProjectDialog(context, project);
    if (!choice.confirmed || !context.mounted) return;
    if (choice.deleteFiles) {
      // 压缩备份可能耗时，显示进度提示。
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          final l10n = StudioLocalizations.of(context);
          return AlertDialog(
            content: Row(
              children: [
                const CircularProgressIndicator(),
                const SizedBox(width: 20),
                Expanded(child: Text(l10n.backupAndDelete)),
              ],
            ),
          );
        },
      );
    }
    final error = await widget.store.deleteProject(
      project,
      deleteFiles: choice.deleteFiles,
    );
    if (error == null) {
      unawaited(
        LocalStatsService.instance.recordFileDeleted(
          project: project.name,
          path: project.path,
        ),
      );
      unawaited(
        LocalAuditService.instance.record(
          kind: LocalAuditKind.delete,
          action: '删除项目 ${project.name}',
          project: project.name,
          path: project.path,
        ),
      );
    }
    if (!context.mounted) return;
    if (choice.deleteFiles) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    final l10n = StudioLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          error ??
              (choice.deleteFiles
                  ? l10n.deletedProject(project.name)
                  : '已从列表移除 ${project.name}（本地文件已保留）'),
        ),
      ),
    );
  }

  /// 批量移除目录已不存在的项目记录（不涉及磁盘删除）。
  Future<void> _removeMissingProjects(BuildContext context) async {
    final missing = widget.store.projects
        .where((p) => !p.isCloud && !Directory(p.path).existsSync())
        .toList();
    if (missing.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(StudioLocalizations.of(context).noMissingProjects),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final l10n = StudioLocalizations.of(context);
        return AlertDialog(
          title: Text(l10n.removeMissingTitle),
          content: Text(
            l10n.removeMissingMessage(
              missing.length,
              missing.map((p) => '· ${p.name}').join('\n'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(l10n.remove),
            ),
          ],
        );
      },
    );
    if (confirmed == true) {
      for (final project in missing) {
        widget.store.remove(project);
      }
    }
  }

  Future<void> _createCloudProject(BuildContext context) async {
    final picked = await showDialog<(String, ProjectTemplate)>(
      context: context,
      builder: (context) {
        final l10n = StudioLocalizations.of(context);
        var template = defaultTemplate();
        final controller = TextEditingController();
        return StatefulBuilder(
          builder: (context, setState) => AlertDialog(
            title: Text(l10n.newCloudProject),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: l10n.projectName,
                    prefixIcon: Icon(Icons.cloud_upload_outlined),
                  ),
                ),
                const SizedBox(height: 16),
                DropdownMenu<ProjectTemplate>(
                  initialSelection: template,
                  expandedInsets: EdgeInsets.zero,
                  label: Text(l10n.projectType),
                  onSelected: (value) {
                    if (value != null) setState(() => template = value);
                  },
                  dropdownMenuEntries: [
                    for (final t in availableTemplates())
                      DropdownMenuEntry(
                        value: t,
                        label: t.label,
                        leadingIcon: Icon(t.icon, size: 20),
                      ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(
                  controller.text.trim().isEmpty
                      ? null
                      : (controller.text.trim(), template),
                ),
                child: Text(l10n.create),
              ),
            ],
          ),
        );
      },
    );
    if (picked == null || !context.mounted) return;
    final (name, template) = picked;
    if (RegExp(r'[\\/:*?"<>|]').hasMatch(name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(StudioLocalizations.of(context).invalidProjectName),
        ),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(StudioLocalizations.of(context).creatingCloudProject),
        duration: Duration(seconds: 1),
      ),
    );
    // R7/R8: new mirrors and registry rows use the same captured account scope.
    final generation = _accountGeneration;
    final token = widget.auth.token;
    final accountId = widget.auth.user?.id;
    if (token == null || accountId == null) return;
    final scope = CloudProjectScope(
      origin: ApiConfig.origin,
      accountId: accountId,
    );
    final session = CloudSession(
      scope: scope,
      token: token,
      isCurrent: () =>
          mounted &&
          generation == _accountGeneration &&
          widget.auth.token == token &&
          widget.auth.user?.id == accountId,
    );
    final created = await CloudSyncService.createCloudProject(
      token: token,
      name: name,
      template: template,
      scope: scope,
      session: session,
    );
    if (!context.mounted ||
        generation != _accountGeneration ||
        widget.auth.token != token ||
        widget.auth.user?.id != accountId) {
      return;
    }
    if (created.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(created.error!)));
      return;
    }
    final service = await CloudSyncService.open(
      cloudId: created.id!,
      name: name,
      scope: scope,
      session: session,
    );
    if (!context.mounted ||
        generation != _accountGeneration ||
        widget.auth.token != token ||
        widget.auth.user?.id != accountId) {
      service.dispose();
      return;
    }
    final registered = await widget.store.addCloudProject(
      name: name,
      cloudId: '${created.id}',
      cachePath: service.localPath,
      language: template.language,
      scope: scope,
      session: session,
    );
    service.dispose();
    if (!context.mounted ||
        generation != _accountGeneration ||
        widget.auth.token != token ||
        widget.auth.user?.id != accountId) {
      return;
    }
    if (registered.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(registered.error!)));
      return;
    }
    TaskActivityService.report(widget.auth, 'create_project');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(StudioLocalizations.of(context).cloudProjectCreated),
      ),
    );
  }
}

class _EmptySearchResult extends StatelessWidget {
  const _EmptySearchResult({this.onCreate});

  final VoidCallback? onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = StudioLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.search_off,
            size: 64,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 16),
          Text(l10n.noMatchingProjects, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(
            l10n.searchProjectsHint,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (onCreate != null)
            FilledButton(
              key: const ValueKey('home-create-search'),
              onPressed: onCreate,
              child: Text(
                l10n.isEnglish ? 'Create with this name' : '用这个名字新建项目',
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.onCreate,
    required this.onOpen,
    this.onConnect,
  });

  final VoidCallback onCreate;
  final VoidCallback onOpen;
  final VoidCallback? onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = StudioLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.folder_off_outlined,
            size: 72,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 16),
          Text(l10n.noProjects, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            AppPaths.isDesktop
                ? l10n.desktopCreateProjectHint
                : l10n.mobileCreateProjectHint,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: onCreate,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(l10n.createProject),
              ),
              OutlinedButton(
                onPressed: onOpen,
                child: Text(l10n.isEnglish ? 'Open local folder' : '打开本机文件夹'),
              ),
              if (onConnect != null)
                OutlinedButton(
                  onPressed: onConnect,
                  child: Text(l10n.isEnglish ? 'Connect GitHub' : '连接 GitHub'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 教程 Tab：社区教程内容（专区/标签/搜索/点赞/评论/分享）。
class TutorialsTab extends StatelessWidget {
  const TutorialsTab({super.key, required this.auth});

  final AuthStore auth;

  @override
  Widget build(BuildContext context) {
    return PostListPage(type: 'tutorial', auth: auth);
  }
}

/// 讨论 Tab：社区讨论内容。
class DiscussionTab extends StatelessWidget {
  const DiscussionTab({super.key, required this.auth});

  final AuthStore auth;

  @override
  Widget build(BuildContext context) {
    return PostListPage(type: 'discussion', auth: auth);
  }
}

/// 等待 300 毫秒仍未读到本机清单时显示五行占位。
class _InitialProjects extends StatefulWidget {
  const _InitialProjects();

  @override
  State<_InitialProjects> createState() => _InitialProjectsState();
}

class _InitialProjectsState extends State<_InitialProjects> {
  Timer? _delay;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _delay = Timer(const Duration(milliseconds: 300), () {
      setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (var i = 0; i < 5; i++)
          Container(
            key: ValueKey('home-loading-$i'),
            height: 64,
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: QfliTokens.radiusAll,
            ),
          ),
      ],
    );
  }
}

/// 首页顶栏和底部导航共用一次系统能力探测。
class _HomeGlass extends InheritedWidget {
  const _HomeGlass({required this.enabled, required super.child});

  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HomeGlass>()?.enabled ??
      false;

  @override
  bool updateShouldNotify(_HomeGlass oldWidget) => enabled != oldWidget.enabled;
}
