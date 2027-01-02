import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../chat/composer_draft.dart';
import '../models/project.dart';
import '../harness/harness_session_target.dart';
import '../harness/hub/harness_hub.dart';
import '../services/studio_profile.dart';
import '../store/auth_store.dart';
import '../store/project_store.dart';
import '../store/settings_store.dart';
import '../theme/qfli_motion.dart';
import '../workspace/saved_workspace.dart';
import '../workspace/workspace_store.dart';
import 'editor_page.dart';
export 'editor_page.dart' show EmbeddedEditorPresentation;
import 'retained_editor_restore_control.dart';

/// Opens a live project, or resumes its existing editor. Hosted opens finish
/// immediately; standalone callers keep the ordinary Navigator route lifetime.
///
/// Passing [workspace] opens a saved workspace session; it is keyed separately
/// from a standalone open of the same project so the two never share tabs.
///
/// [harnessSession] names one session to select on the editor's first frame;
/// [harnessHub] lets a caller that already owns a hub (the Home Agents tab)
/// hand it over instead of building a second one.
Future<void> openEditorPage(
  BuildContext context, {
  required Project project,
  required AuthStore auth,
  required ProjectStore store,
  required SettingsStore settings,
  String? initialOpenPath,
  SavedWorkspace? workspace,
  List<Project>? workspaceProjects,
  WorkspaceStore? workspaceStore,
  bool revealAgentPane = false,
  HarnessSessionTarget? harnessSession,
  HarnessHub? harnessHub,
  ComposerDraft? composerPrefill,
}) async {
  final controller = RetainedEditorScope.maybeOf(context);
  if (controller != null) {
    controller.open(
      project: project,
      auth: auth,
      store: store,
      settings: settings,
      initialOpenPath: initialOpenPath,
      workspace: workspace,
      workspaceProjects: workspaceProjects,
      workspaceStore: workspaceStore,
      revealAgentPane: revealAgentPane,
      harnessSession: harnessSession,
      harnessHub: harnessHub,
      composerPrefill: composerPrefill,
    );
    return;
  }
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => EditorPage(
        project: project,
        auth: auth,
        store: store,
        settings: settings,
        initialOpenPath: initialOpenPath,
        workspace: workspace,
        workspaceMembers: workspaceProjects ?? const [],
        workspaceStore: workspaceStore,
        agentPaneRequest: revealAgentPane ? 1 : 0,
        initialHarnessSession: harnessSession,
        harnessHub: harnessHub,
        composerPrefill: composerPrefill,
        ownsHarnessHub: false,
        // agent 是否嵌入由宿主按产品策略决定，见 design.md §11.2。
        agentEnabled: StudioProfile.current?.offlineOnly != true,
      ),
    ),
  );
}

class RetainedEditorScope extends InheritedNotifier<RetainedEditorController> {
  const RetainedEditorScope({
    super.key,
    required RetainedEditorController controller,
    required super.child,
  }) : super(notifier: controller);

  static RetainedEditorController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RetainedEditorScope>()
      ?.notifier;
}

/// Shows [project]'s page with its editor in 「代码」. Returns false when it
/// can't, and the editor then opens over the whole app.
typedef ProjectPageOpener = bool Function(Project project);

/// Owns mounted editor lifetimes, independently of the Home route stack.
class RetainedEditorController extends ChangeNotifier {
  RetainedEditorController() {
    _rootObserver = _RootEditorObserver(this);
  }

  late final _RootEditorObserver _rootObserver;
  NavigatorObserver get navigatorObserver => _rootObserver;
  final _sessions = <String, _EditorSession>{};
  String? _active;
  String? _lastActive;
  bool _handlingBack = false;
  bool _selectingProject = false;
  bool _rootRouteUpdateScheduled = false;
  bool _disposed = false;

  bool get isVisible => _active != null;
  bool _rootBackHandling = true;
  _RetainedEditorHostState? _overlayHost;
  _RetainedEditorHostState? _embeddedHost;

  /// The one host that builds the editors. While the phone's project page is
  /// open there are two hosts. The editors move between them in a single
  /// frame, under their global keys, so unsaved text and terminals survive.
  _RetainedEditorHostState? _mountedHost;
  bool _hostUpdateScheduled = false;

  final _embedded = ValueNotifier<bool>(false);
  final _presentation = ValueNotifier<EmbeddedEditorPresentation>(
    EmbeddedEditorPresentation.desktop,
  );

  /// Whether an embedded [RetainedEditorHost] (e.g. inside [ProjectOpenPage]
  /// or [LargeScreenWorkbench]) currently owns rendering of live editor layers.
  bool get hasEmbeddedHost => _embeddedHost != null;

  void _attachHost(_RetainedEditorHostState host) {
    if (host.widget.embedded) {
      _embeddedHost = host;
      if (identical(_overlayHost, host)) _overlayHost = null;
    } else {
      _overlayHost = host;
      if (identical(_embeddedHost, host)) _embeddedHost = null;
    }
    _updateMountedHost();
  }

  void _detachHost(_RetainedEditorHostState host) {
    if (identical(_embeddedHost, host)) _embeddedHost = null;
    if (identical(_overlayHost, host)) _overlayHost = null;
    if (_embeddedHost == null && _overlayHost == null) _mountedHost = null;
    _updateMountedHost();
  }

  /// Called while widgets build, so a change of host waits for the next frame.
  void _updateMountedHost() {
    final next = _embeddedHost ?? _overlayHost;
    if (_disposed || next == null) return;
    if (_mountedHost == null || identical(_mountedHost, next)) {
      _mountIn(next);
      return;
    }
    if (_hostUpdateScheduled) return;
    _hostUpdateScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _hostUpdateScheduled = false;
      if (!_disposed) _moveToOwner();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _mountIn(_RetainedEditorHostState? host) {
    _mountedHost = host;
    if (host == null) return;
    _embedded.value = host.widget.embedded;
    _presentation.value = host.widget.embeddedPresentation;
  }

  /// Both hosts rebuild in the coming frame: one lets go, the other takes over.
  void _moveToOwner() {
    _mountIn(_embeddedHost ?? _overlayHost);
    notifyListeners();
  }

  /// Hands the editors back to the host behind the page that embeds them.
  ///
  /// Call it while that page is still mounted: a page that is gone has taken
  /// its editors, unsaved text and terminals with it.
  void releaseEmbeddedHost() {
    if (_disposed || _embeddedHost == null || _overlayHost == null) return;
    _embeddedHost = null;
    if (_active != null) {
      _sessions[_active]!.visible.value = false;
      FocusManager.instance.primaryFocus?.unfocus();
      _active = null;
      _rootObserver.setEditorVisible(false);
    }
    _moveToOwner();
  }

  /// Minimizes any active session without triggering synchronous listener
  /// notifications during widget disposal.
  void minimizeDeferred() {
    if (_disposed || !isVisible) return;
    _sessions[_active]!.visible.value = false;
    _active = null;
    _rootObserver.setEditorVisible(false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  /// Workbench editors are embedded in the root route, so they must not
  /// intercept Back on a root settings page or popup.
  void setRootBackHandling(bool enabled) {
    if (_disposed) return;
    _rootBackHandling = enabled;
    _rootObserver.setEditorVisible(isVisible);
  }

  Project? get activeProject => _sessions[_active]?.project;
  String? get activeSessionKey => _active;

  Object? _projectPageOwner;
  ProjectPageOpener? _openProjectPage;
  String? _requestedKey;

  /// The session that [_show] sent to a project page that is still opening.
  /// The page resumes exactly this one.
  String? get requestedSessionKey => _requestedKey;

  /// On a phone a project's editor lives in the project's page, which only the
  /// project list can open.
  void bindProjectPage(Object owner, ProjectPageOpener opener) {
    _projectPageOwner = owner;
    _openProjectPage = opener;
  }

  void unbindProjectPage(Object owner) {
    if (!identical(owner, _projectPageOwner)) return;
    _projectPageOwner = null;
    _openProjectPage = null;
  }

  /// Puts the session [key] on screen: in the page that embeds the editors, or
  /// by opening its project's page first. A saved workspace has several
  /// projects and no page of its own, so it keeps the whole screen.
  void _show(String key) {
    final session = _sessions[key]!;
    final openPage = _openProjectPage;
    if (openPage != null &&
        _embeddedHost == null &&
        session.workspace == null) {
      minimize();
      _requestedKey = _lastActive = key;
      if (openPage(session.project)) return;
    }
    _activate(key);
  }

  /// Restores the exact retained session, including workspace promotions.
  void resumeSession(String key) {
    if (_sessions.containsKey(key)) _show(key);
  }

  List<Project> get projects =>
      List.unmodifiable(_sessions.values.map((session) => session.project));

  /// Read-only view of the live sessions (key, project and saved workspace).
  /// Used by shell chrome and regression tests; mutations stay internal.
  List<({String key, Project project, SavedWorkspace? workspace})>
  get sessionInfos => [
    for (final entry in _sessions.entries)
      (
        key: entry.key,
        project: entry.value.project,
        workspace: entry.value.workspace,
      ),
  ];

  String _projectKey(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// Session identity is the workspace id, not its primary project path: if
  /// the primary member disappears, Home reopens the same workspace with a
  /// surviving primary and must resume the same live session (and its dirty
  /// buffers), not create a second session writing the same workspace file.
  String _resolveOpenKey(Project project, SavedWorkspace? workspace) {
    final projectKey = _projectKey(project.path);
    if (workspace != null) {
      for (final entry in _sessions.entries) {
        if (entry.value.workspace?.id == workspace.id) return entry.key;
      }
      return 'workspace:${workspace.id}:$projectKey';
    }
    final base = 'standalone:$projectKey';
    // Reuse an existing standalone session for this project. A session promoted
    // to a saved workspace is excluded so a standalone open never resumes its
    // extra members.
    final existing = _sessions[base];
    if (existing == null || existing.workspace == null) return base;
    for (final entry in _sessions.entries) {
      final session = entry.value;
      if (session.workspace == null &&
          _projectKey(session.project.path) == projectKey) {
        return entry.key;
      }
    }
    var index = 2;
    while (_sessions.containsKey('$base#$index')) {
      index++;
    }
    return '$base#$index';
  }

  void open({
    required Project project,
    required AuthStore auth,
    required ProjectStore store,
    required SettingsStore settings,
    String? initialOpenPath,
    SavedWorkspace? workspace,
    List<Project>? workspaceProjects,
    WorkspaceStore? workspaceStore,
    bool revealAgentPane = false,
    HarnessSessionTarget? harnessSession,
    HarnessHub? harnessHub,
    ComposerDraft? composerPrefill,
  }) {
    final key = _resolveOpenKey(project, workspace);
    final session = _sessions.putIfAbsent(
      key,
      () => _EditorSession(
        project,
        auth,
        store,
        settings,
        workspace: workspace,
        workspaceProjects: workspaceProjects ?? const [],
        workspaceStore: workspaceStore,
      ),
    );
    if (revealAgentPane) session.agentPaneRequest++;
    if (harnessSession != null) {
      session.harnessTarget = harnessSession;
      session.harnessRequest++;
    }
    if (harnessHub != null) session.harnessHub = harnessHub;
    if (composerPrefill != null) session.composerPrefill = composerPrefill;
    if (workspace != null) {
      // Re-opening a saved workspace re-resolves its members. The effective
      // primary may have changed (missing primary → survivor); keep the live
      // editor and its tabs, including untouched dirty buffers of survivors.
      final members = workspaceProjects ?? const <Project>[];
      var changed = false;
      if (!p.equals(session.project.path, project.path)) {
        session.project = project;
        session.workspaceRevision++;
        changed = true;
      }
      if (!identical(session.workspace, workspace) ||
          !_samePaths(session.workspaceProjects, members)) {
        session.workspace = workspace;
        session.workspaceProjects = members;
        session.workspaceRevision++;
        changed = true;
      }
      if (workspaceStore != null &&
          !identical(session.workspaceStore, workspaceStore)) {
        session.workspaceStore = workspaceStore;
        changed = true;
      }
      if (initialOpenPath != null) {
        session.initialOpenPath = initialOpenPath;
        session.openRequest++;
        changed = true;
      }
      _show(key);
      // ListenableBuilder only rebuilds on notifications; a re-resolved
      // workspace must reach EditorPage even when the session is active.
      if (changed) notifyListeners();
      return;
    }
    if (workspaceStore != null) session.workspaceStore = workspaceStore;
    if (initialOpenPath != null) {
      session.initialOpenPath = initialOpenPath;
      session.openRequest++;
    }
    _show(key);
  }

  /// Keeps a live session's identity in step with a workspace it just saved.
  ///
  /// The session key is intentionally stable so open tabs and dirty buffers
  /// survive the promotion; future standalone opens get a separate session.
  void attachWorkspace(
    String key,
    SavedWorkspace workspace,
    List<Project> members,
  ) {
    final session = _sessions[key];
    if (session == null) return;
    if (identical(session.workspace, workspace) &&
        _samePaths(session.workspaceProjects, members)) {
      return;
    }
    session.workspace = workspace;
    session.workspaceProjects = members;
    session.workspaceRevision++;
    notifyListeners();
  }

  /// Attaches a newly saved workspace to the active session (test/UI helper).
  void attachActiveWorkspace(SavedWorkspace workspace, List<Project> members) {
    final key = _active;
    if (key == null) return;
    attachWorkspace(key, workspace, members);
  }

  static bool _samePaths(List<Project> a, List<Project> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!p.equals(a[i].path, b[i].path)) return false;
    }
    return true;
  }

  void resume(Project project, {SavedWorkspace? workspace}) {
    final key = _resolveOpenKey(project, workspace);
    if (_sessions.containsKey(key)) _show(key);
  }

  void _activate(String key) {
    _requestedKey = null;
    if (_active != key) _sessions[_active]?.visible.value = false;
    FocusManager.instance.primaryFocus?.unfocus();
    _active = _lastActive = key;
    _sessions[key]!.visible.value = true;
    _rootObserver.setEditorVisible(true);
    notifyListeners();
  }

  void minimize() {
    if (!isVisible) return;
    // Capture live view state before mobile re_editor handles focus loss.
    _sessions[_active]!.visible.value = false;
    FocusManager.instance.primaryFocus?.unfocus();
    _active = null;
    _rootObserver.setEditorVisible(false);
    notifyListeners();
  }

  void _setSelectingProject(bool selecting) {
    _selectingProject = selecting;
    notifyListeners();
  }

  void _rootRouteChanged() {
    if (_disposed || _rootRouteUpdateScheduled) return;
    _rootRouteUpdateScheduled = true;
    // Navigator can report its top route while its overlay is building.
    // Rebuild the sibling host after that frame, coalescing nested popups.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rootRouteUpdateScheduled = false;
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // Only EditorPage's explicit close action calls this, after dirty-file
  // confirmation. Minimize and project switching never remove a session.
  void _close(String key) {
    FocusManager.instance.primaryFocus?.unfocus();
    _sessions.remove(key)?.visible.dispose();
    if (_active == key) _active = null;
    if (_lastActive == key) {
      _lastActive = _sessions.isEmpty ? null : _sessions.keys.last;
    }
    _rootObserver.setEditorVisible(isVisible);
    notifyListeners();
  }

  /// The workbench's root route delegates platform Back to the live editor.
  Future<void> handleBack() => _back();

  Future<void> _back() async {
    if (_handlingBack || !isVisible) return;
    _handlingBack = true;
    final key = _active;
    try {
      final navigator = _sessions[key]?.navigatorKey.currentState;
      final handled = await navigator?.maybePop() ?? false;
      if (!handled && _active == key) minimize();
    } finally {
      _handlingBack = false;
    }
  }

  /// Closes the page, dialog or file drawer on top inside the live editor.
  /// Returns false when nothing is open there.
  Future<bool> popInsideEditor() async {
    if (_handlingBack) return true;
    if (!isVisible) return false;
    _handlingBack = true;
    try {
      final navigator = _sessions[_active]?.navigatorKey.currentState;
      return await navigator?.maybePop() ?? false;
    } finally {
      _handlingBack = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _rootObserver.detach();
    for (final session in _sessions.values) {
      session.visible.dispose();
    }
    _embedded.dispose();
    _presentation.dispose();
    super.dispose();
  }
}

class _EditorSession {
  _EditorSession(
    this.project,
    this.auth,
    this.store,
    this.settings, {
    this.workspace,
    this.workspaceProjects = const [],
    this.workspaceStore,
  });

  Project project;
  final AuthStore auth;
  final ProjectStore store;
  final SettingsStore settings;
  SavedWorkspace? workspace;
  List<Project> workspaceProjects;
  WorkspaceStore? workspaceStore;
  int workspaceRevision = 0;
  final navigatorKey = GlobalKey<NavigatorState>();

  /// Keeps the whole editor layer alive when it moves to another host.
  final layerKey = GlobalKey();
  final visible = ValueNotifier<bool>(false);
  String? initialOpenPath;
  int openRequest = 0;

  /// 递增即让页面把 Agent 面板切到前台。与 [openRequest] 同一套追增语义。
  int agentPaneRequest = 0;

  /// 首帧要选中的会话。每次打开带上新的 target 都会重新选中。
  HarnessSessionTarget? harnessTarget;

  /// 与 [harnessTarget] 配对递增，页面据此重新执行选中。
  int harnessRequest = 0;

  /// 调用方提供的 hub。为空时页面自建并自己释放。
  HarnessHub? harnessHub;

  /// 首帧要填进输入卡片的附件。
  ComposerDraft? composerPrefill;

  String get label => workspace?.name ?? project.name;
}

/// Place in MaterialApp.builder, above and alongside the root Navigator.
/// Each editor's Navigator is therefore its own root for dialogs and menus.
class RetainedEditorHost extends StatefulWidget {
  const RetainedEditorHost({
    super.key,
    required this.controller,
    required this.child,
    this.showRestoreControl = true,
    this.embedded = false,
    this.embeddedPresentation = EmbeddedEditorPresentation.desktop,
  });

  final RetainedEditorController controller;
  final Widget child;
  final bool showRestoreControl;

  /// When true, hosted [EditorPage] instances render in embedded mode so they
  /// integrate cleanly inside [ProjectWorkbenchView]'s Code tab.
  final bool embedded;

  /// Controls whether embedded [EditorPage] instances use desktop streamlined
  /// chrome or mobile/compact touch chrome.
  final EmbeddedEditorPresentation embeddedPresentation;

  @override
  State<RetainedEditorHost> createState() => _RetainedEditorHostState();
}

class _RetainedEditorHostState extends State<RetainedEditorHost>
    with TickerProviderStateMixin {
  final _motions = <String, AnimationController>{};
  final _targets = <String, bool>{};
  final _editorChildren = <String, Widget>{};
  bool _reduceMotion = false;

  RetainedEditorController get controller => widget.controller;

  bool get _mountsEditors => identical(controller._mountedHost, this);

  @override
  void initState() {
    super.initState();
    controller._attachHost(this);
    controller.addListener(_syncSessions);
    _syncSessions();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      for (final entry in _motions.entries) {
        entry.value.value = _targets[entry.key] == true ? 1 : 0;
      }
    }
  }

  @override
  void didUpdateWidget(covariant RetainedEditorHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != controller) {
      oldWidget.controller.removeListener(_syncSessions);
      oldWidget.controller._detachHost(this);
      _disposeMotions();
      controller._attachHost(this);
      controller.addListener(_syncSessions);
      _syncSessions();
    } else if (oldWidget.embedded != widget.embedded ||
        oldWidget.embeddedPresentation != widget.embeddedPresentation) {
      controller._attachHost(this);
    }
  }

  void _syncSessions() {
    if (!_mountsEditors) {
      _disposeMotions();
      if (mounted) setState(() {});
      return;
    }
    for (final key in _motions.keys.toList()) {
      if (controller._sessions.containsKey(key)) continue;
      _motions.remove(key)!.dispose();
      _targets.remove(key);
      _editorChildren.remove(key);
    }
    for (final entry in controller._sessions.entries) {
      final motion = _motions.putIfAbsent(
        entry.key,
        () => AnimationController(
          vsync: this,
          duration: widget.embedded ? QfliMotion.swap : QfliMotion.check,
          reverseDuration: QfliMotion.swap,
        ),
      );
      _editorChildren.putIfAbsent(
        entry.key,
        () => _editorChild(entry.key, entry.value),
      );
      final visible = controller._active == entry.key;
      if (_targets[entry.key] == visible) continue;
      _targets[entry.key] = visible;
      if (_reduceMotion) {
        motion.value = visible ? 1 : 0;
      } else if (visible) {
        motion.forward();
      } else {
        motion.reverse();
      }
    }
    if (mounted) setState(() {});
  }

  Widget _editorChild(String key, _EditorSession session) =>
      HeroControllerScope.none(
        key: session.layerKey,
        child: NotificationListener<NavigationNotification>(
          onNotification: (_) => true,
          child: ScaffoldMessenger(
            child: Navigator(
              key: session.navigatorKey,
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => _SessionEditor(
                  controller: controller,
                  sessionKey: key,
                  session: session,
                ),
              ),
            ),
          ),
        ),
      );

  void _disposeMotions() {
    for (final motion in _motions.values) {
      motion.dispose();
    }
    _motions.clear();
    _targets.clear();
    _editorChildren.clear();
  }

  @override
  void dispose() {
    controller.removeListener(_syncSessions);
    controller._detachHost(this);
    _disposeMotions();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeHost = _mountsEditors;
    final editorVisible = activeHost && controller.isVisible;
    return RetainedEditorScope(
      controller: controller,
      child: AnimatedBuilder(
        animation: Listenable.merge(_motions.values.toList()),
        builder: (context, _) => Overlay.wrap(
          child: Stack(
            fit: StackFit.expand,
            children: [
              _retained(
                visible:
                    !editorVisible ||
                    _motions.values.any((motion) => motion.isAnimating),
                interactive: !editorVisible,
                child: widget.child,
              ),
              if (activeHost)
                // Keep the active editor above an exiting project. The keyed
                // layers and cached Navigator children keep their live identity
                // when the paint order changes.
                for (final entry in [
                  ...controller._sessions.entries.where(
                    (entry) => entry.key != controller._active,
                  ),
                  ...controller._sessions.entries.where(
                    (entry) => entry.key == controller._active,
                  ),
                ])
                  if (_motions.containsKey(entry.key) &&
                      _editorChildren.containsKey(entry.key))
                    _animatedEditor(
                      key: ValueKey(entry.key),
                      visible: controller._active == entry.key,
                      motion: _motions[entry.key]!,
                      child: _editorChildren[entry.key]!,
                    ),
              // Always mounted in a fixed keyed slot, even with no session and
              // while a root modal is open: visibility is a property of the
              // control, not of whether its slot exists. Unmounting it here is
              // what used to discard the dragged position and collapsed mode.
              SafeArea(
                child: RetainedEditorRestoreControl(
                  key: const ValueKey('retained-editor-restore-control'),
                  visible:
                      activeHost &&
                      widget.showRestoreControl &&
                      !controller.isVisible &&
                      !_motions.values.any((motion) => motion.isAnimating) &&
                      !controller._rootObserver.hasPopupRoute &&
                      controller._sessions.isNotEmpty,
                  // A root popup already covers the control; freezing input (but
                  // keeping the widget mounted) prevents barrier interception
                  // while preserving state across the modal.
                  interactive: !controller._selectingProject,
                  projectName: controller._lastActive == null
                      ? null
                      : controller._sessions[controller._lastActive!]?.label,
                  hasMultipleSessions: controller._sessions.length > 1,
                  reserveBottom: _restoreControlBottomReservation(context),
                  onRestore: () => controller._show(controller._lastActive!),
                  onSelect: (anchorContext) =>
                      unawaited(_showSessionMenu(anchorContext)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Space Home reserves below the control: navigation bar (below 900dp),
  /// then the Scaffold FAB margin and FAB height, plus a visible gap, and the
  /// on-screen keyboard when it is open.
  ///
  /// `SafeArea` above this only applies `padding` (system bars/cutouts); it
  /// ignores `viewInsets`, so the keyboard height has to be reserved here or
  /// the restore control would sit behind the keyboard with no way to reach it.
  /// The keyboard replaces the bottom bar visually, so only the larger of the
  /// two is reserved rather than summing them.
  double _restoreControlBottomReservation(BuildContext context) {
    final theme = Theme.of(context);
    final navigationHeight = MediaQuery.sizeOf(context).width < 900
        ? NavigationBarTheme.of(context).height ?? 80.0
        : 0.0;
    final defaultFabHeight = theme.useMaterial3 ? 56.0 : 48.0;
    final fabHeight =
        theme.floatingActionButtonTheme.extendedSizeConstraints
            ?.constrainHeight(defaultFabHeight) ??
        defaultFabHeight;
    const gap = 12.0;
    final homeTier =
        navigationHeight + kFloatingActionButtonMargin + fabHeight + gap;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return keyboard > homeTier ? keyboard + gap : homeTier;
  }

  Future<void> _showSessionMenu(BuildContext anchorContext) async {
    // The restore control is a sibling of the root Navigator, so its context
    // cannot be used with showMenu. Use the observed Navigator's own Overlay.
    final navigator = controller.navigatorObserver.navigator;
    final overlay = navigator?.overlay;
    if (navigator == null || overlay == null) return;
    final anchor = anchorContext.findRenderObject();
    final overlayBox = overlay.context.findRenderObject();
    if (anchor is! RenderBox || overlayBox is! RenderBox) return;
    if (!anchor.hasSize || !overlayBox.hasSize) return;
    // These render boxes are siblings. Convert through global coordinates;
    // passing overlayBox as localToGlobal's ancestor would be invalid.
    final rect = Rect.fromPoints(
      overlayBox.globalToLocal(anchor.localToGlobal(Offset.zero)),
      overlayBox.globalToLocal(
        anchor.localToGlobal(anchor.size.bottomRight(Offset.zero)),
      ),
    );
    // The host paints above the root Overlay. Hide its restore control while
    // the modal menu is open so it cannot cover items or intercept the barrier.
    controller._setSelectingProject(true);
    String? selected;
    try {
      selected = await showMenu<String>(
        context: overlay.context,
        position: RelativeRect.fromRect(rect, Offset.zero & overlayBox.size),
        items: [
          for (final entry in controller._sessions.entries)
            PopupMenuItem(value: entry.key, child: Text(entry.value.label)),
        ],
      );
    } finally {
      if (navigator.mounted) controller._setSelectingProject(false);
    }
    if (selected != null &&
        navigator.mounted &&
        controller._sessions.containsKey(selected)) {
      controller._show(selected);
    }
  }

  Widget _animatedEditor({
    required Key key,
    required bool visible,
    required AnimationController motion,
    required Widget child,
  }) {
    // Use a single monotonic curve across forward and reverse so a rapid
    // mid-flight reversal continues smoothly from the exact current offset
    // instead of jumping between asymmetric enter/exit curves.
    final curve = _reduceMotion ? Curves.linear : QfliMotion.enterCurve;
    final eased = motion.drive(CurveTween(curve: curve));
    final slideBegin = _reduceMotion
        ? Offset.zero
        : widget.embedded
        ? const Offset(0, 0.02)
        : const Offset(0, 0.035);
    return _retained(
      key: key,
      visible: visible || !motion.isDismissed,
      interactive: visible,
      child: FadeTransition(
        opacity: eased,
        child: SlideTransition(
          position: eased.drive(
            Tween<Offset>(begin: slideBegin, end: Offset.zero),
          ),
          child: child,
        ),
      ),
    );
  }

  Widget _retained({
    Key? key,
    required bool visible,
    required bool interactive,
    required Widget child,
  }) => Offstage(
    key: key,
    offstage: !visible,
    child: TickerMode(
      enabled: interactive,
      child: ExcludeFocus(
        excluding: !interactive,
        child: ExcludeSemantics(
          excluding: !interactive,
          child: IgnorePointer(ignoring: !interactive, child: child),
        ),
      ),
    ),
  );
}

// The route's builder keeps the same EditorPage state while requests change.
class _SessionEditor extends StatelessWidget {
  const _SessionEditor({
    required this.controller,
    required this.sessionKey,
    required this.session,
  });

  final RetainedEditorController controller;
  final String sessionKey;
  final _EditorSession session;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      controller,
      controller._embedded,
      controller._presentation,
    ]),
    builder: (context, child) => EditorPage(
      project: session.project,
      auth: session.auth,
      store: session.store,
      settings: session.settings,
      initialOpenPath: session.initialOpenPath,
      openRequest: session.openRequest,
      agentPaneRequest: session.agentPaneRequest,
      initialHarnessSession: session.harnessTarget,
      harnessHub: session.harnessHub,
      composerPrefill: session.composerPrefill,
      // 外来 hub 归调用方释放；自己建的由页面释放。
      ownsHarnessHub: session.harnessHub == null,
      retainedVisibility: session.visible,
      embedded: controller._embedded.value,
      embeddedPresentation: controller._presentation.value,
      workspace: session.workspace,
      workspaceMembers: session.workspaceProjects,
      workspaceStore: session.workspaceStore,
      // agent 是否嵌入由宿主按产品策略决定，见 design.md §11.2。
      agentEnabled: StudioProfile.current?.offlineOnly != true,
      onWorkspaceSaved: (workspace, members) =>
          controller.attachWorkspace(sessionKey, workspace, members),
      onProjectSelected: (project) => controller.open(
        project: project,
        auth: session.auth,
        store: session.store,
        settings: session.settings,
        workspaceStore: session.workspaceStore,
        harnessHub: session.harnessHub,
      ),
      onMinimize: controller.minimize,
      onClose: () => controller._close(sessionKey),
    ),
  );
}

class _EditorPopEntry extends PopEntry<Object?> {
  _EditorPopEntry(this.controller);

  final RetainedEditorController controller;
  @override
  final ValueNotifier<bool> canPopNotifier = ValueNotifier(true);

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop && controller.isVisible && controller._rootBackHandling) {
      unawaited(controller._back());
    }
  }
}

// A PopScope in MaterialApp.builder has no enclosing route. Register its
// equivalent on the actual top Home/content route to receive platform Back
// before that Navigator can pop a route hidden behind the active editor.
class _RootEditorObserver extends NavigatorObserver {
  _RootEditorObserver(RetainedEditorController controller)
    : _controller = controller,
      _entry = _EditorPopEntry(controller);

  final RetainedEditorController _controller;
  final _EditorPopEntry _entry;
  final _popupRoutes = <PopupRoute<dynamic>>{};
  ModalRoute<dynamic>? _route;
  bool _detached = false;

  bool get hasPopupRoute => _popupRoutes.isNotEmpty;

  void setEditorVisible(bool visible) {
    _entry.canPopNotifier.value = !visible || !_controller._rootBackHandling;
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    if (_detached) return;
    _route?.unregisterPopEntry(_entry);
    _route = topRoute is ModalRoute<dynamic> ? topRoute : null;
    _route?.registerPopEntry(_entry);
    if (topRoute is PopupRoute<dynamic> && _popupRoutes.add(topRoute)) {
      if (_popupRoutes.length == 1) _controller._rootRouteChanged();
      // A popped dialog/menu still paints and intercepts input during its exit.
      // Restore the control only after its overlay entries have been removed.
      unawaited(
        topRoute.completed.then((_) {
          if (_detached) return;
          if (_popupRoutes.remove(topRoute) && _popupRoutes.isEmpty) {
            _controller._rootRouteChanged();
          }
        }),
      );
    }
  }

  void detach() {
    _detached = true;
    _route?.unregisterPopEntry(_entry);
    _route = null;
    _popupRoutes.clear();
    _entry.canPopNotifier.dispose();
  }
}
