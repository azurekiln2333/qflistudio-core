import 'package:flutter/material.dart';

import '../harness/harness_host.dart';
import '../layout/app_form_factor.dart';
import '../models/project.dart';
import '../services/app_paths.dart';
import '../layout/breakpoints.dart';
import '../workbench/local_copy.dart';
import 'workbench_chrome.dart';

enum ExplorerPage { projects, files }

/// 项目工作区的三种呈现：纯对话、纯代码、对话与代码并排。
///
/// 取值与右栏（t1b）共享，两处必须一致。
enum ProjectWorkspaceMode { conversation, code, split }

/// Presentation state only. Project, editor and Agent lifetimes remain with
/// their existing owners. Resizing never replaces this controller.
class LargeScreenController extends ChangeNotifier {
  static const double minSidebarWidth = 220;
  static const double maxSidebarWidth = 480;
  static const double defaultSidebarWidth = Breakpoints.sidebarExpandedWidth;

  WorkbenchActivity _activity = WorkbenchActivity.explorer;
  ExplorerPage _explorerPage = ExplorerPage.projects;
  bool _sidebarVisible = true;
  bool _compact = false;
  bool _disposed = false;
  bool _scheduled = false;
  double _sidebarWidth = defaultSidebarWidth;
  Object? _activeEditor;
  final Map<Object, WidgetBuilder> _files = {};
  WidgetBuilder? _centerOverlay;

  WorkbenchActivity get activity => _activity;
  ExplorerPage get explorerPage => _explorerPage;
  bool get sidebarVisible => _sidebarVisible;
  bool get compact => _compact;
  double get sidebarWidth => _sidebarWidth;

  /// 首页已经读到的本机状态（项目 id → 状态），给左栏收藏行尾的「没推送」
  /// 数用。单独一个通知源：状态一批批回来时不带着整个外壳重建。
  final ValueNotifier<Map<String, LocalCopyStatus>> localCopies = ValueNotifier(
    const {},
  );

  Object? _projectActionsOwner;
  VoidCallback? _createProject;
  VoidCallback? _openFolder;
  VoidCallback? _scanProjects;
  VoidCallback? _cloneRepository;
  ValueChanged<Project>? _openRecent;

  // The retained project panel owns the existing dialog/clone lifetimes.
  // Binding callbacks during its build does not notify or rebuild editors.
  void bindProjectActions(
    Object owner, {
    required VoidCallback create,
    required VoidCallback openFolder,
    VoidCallback? scanProjects,
    required VoidCallback clone,
    required ValueChanged<Project> openRecent,
  }) {
    _projectActionsOwner = owner;
    _createProject = create;
    _openFolder = openFolder;
    _scanProjects = scanProjects;
    _cloneRepository = clone;
    _openRecent = openRecent;
  }

  void unbindProjectActions(Object owner) {
    if (!identical(owner, _projectActionsOwner)) return;
    _projectActionsOwner = null;
    _createProject = _openFolder = _scanProjects = _cloneRepository = null;
    _openRecent = null;
  }

  void createProject() => _createProject?.call();
  void openFolder() => _openFolder?.call();
  void scanProjects() => _scanProjects?.call();
  void cloneRepository() => _cloneRepository?.call();
  void openRecent(Project project) => _openRecent?.call(project);

  Project? _activeProject;
  Project? _workbenchProject;
  HarnessSessionInfo? _selectedProjectSession;
  // t1h 右栏对话态记忆：每个项目各自记住右栏停在哪（卡片态还是某个
  // 会话的对话态）。挂在 t9 的选中态上：setActiveProject /
  // openProjectWorkbench 切换前把当前选中存回旧项目，切后从新项目读回。
  final Map<String, HarnessSessionInfo> _projectSessionSelections = {};
  ProjectWorkspaceMode _projectWorkspaceMode =
      ProjectWorkspaceMode.conversation;
  Object? _projectFileOpenerOwner;
  ValueChanged<String>? _projectFileOpener;

  /// 当前工作区落在哪个项目上。只读状态由控制器持有，生命周期仍在原
  /// 有 owner 手里。项目工作台默认落在「代码」页签，由 shell 恢复同一
  /// 个保活编辑器；会话 Master-Detail 仍共享同一选中项目。
  Project? get activeProject => _activeProject;
  Project? get workbenchProject => _workbenchProject;

  /// 当前项目下选中的会话。右栏与主区共享这一个选中态。
  HarnessSessionInfo? get selectedProjectSession => _selectedProjectSession;

  /// 项目工作区的呈现模式。会话 Master-Detail 默认纯对话；打开项目工作
  /// 台时由 [openProjectWorkbench] 落到「代码」。
  ProjectWorkspaceMode get projectWorkspaceMode => _projectWorkspaceMode;

  void setActiveProject(Project? project) {
    if (identical(project, _activeProject)) return;
    _rememberSessionSelection();
    _activeProject = project;
    _workbenchProject = project;
    _restoreSessionSelection();
    notifyListeners();
  }

  /// Opens the project workbench on the default 「事情」 tab.
  void openProjectWorkbench(Project project) {
    _rememberSessionSelection();
    _activity = WorkbenchActivity.explorer;
    _explorerPage = ExplorerPage.projects;
    _workbenchProject = project;
    _activeProject = project;
    _selectedProjectSession = null;
    _projectWorkspaceMode = ProjectWorkspaceMode.conversation;
    _sidebarVisible = true;
    _restoreSessionSelection();
    notifyListeners();
  }

  /// 切换前把当前项目的右栏选中存回记忆表（t1h）。
  void _rememberSessionSelection() {
    final oldId = _activeProject?.id;
    if (oldId == null) return;
    final session = _selectedProjectSession;
    if (session == null) {
      _projectSessionSelections.remove(oldId);
    } else {
      _projectSessionSelections[oldId] = session;
    }
  }

  /// 切换后从新项目的记忆表读回右栏选中；没有则回到卡片态（t1h）。
  void _restoreSessionSelection() {
    final id = _activeProject?.id;
    _selectedProjectSession = id == null ? null : _projectSessionSelections[id];
  }

  /// 右栏「⤢ 放大到中间」：把会话切进打开中的项目工作台中间主区。
  void selectProjectSession(HarnessSessionInfo? session) {
    if (identical(session, _selectedProjectSession)) return;
    _selectedProjectSession = session;
    if (session != null) {
      _projectWorkspaceMode = ProjectWorkspaceMode.conversation;
    }
    notifyListeners();
  }

  void clearSelectedProjectSession() {
    if (_selectedProjectSession == null) return;
    _selectedProjectSession = null;
    notifyListeners();
  }

  void setProjectWorkspaceMode(ProjectWorkspaceMode mode) {
    if (mode == _projectWorkspaceMode) return;
    _projectWorkspaceMode = mode;
    notifyListeners();
  }

  /// 绑定真正会打开文件的那位（编辑器宿主）。绑定时 [openProjectFile]
  /// 只切模式；解绑后调用不再转发。
  void bindProjectFileOpener(Object owner, ValueChanged<String> onOpenFile) {
    _projectFileOpenerOwner = owner;
    _projectFileOpener = onOpenFile;
  }

  void unbindProjectFileOpener(Object owner) {
    if (!identical(owner, _projectFileOpenerOwner)) return;
    _projectFileOpenerOwner = null;
    _projectFileOpener = null;
  }

  /// 打开项目里的一个文件：纯对话模式切到纯代码，并排模式保持并排，
  /// 然后把路径转给绑定的 opener。
  void openProjectFile(String path) {
    if (_projectWorkspaceMode == ProjectWorkspaceMode.conversation) {
      _projectWorkspaceMode = ProjectWorkspaceMode.code;
      if (!_disposed) notifyListeners();
    }
    _projectFileOpener?.call(path);
  }

  Object? get activeEditor => _activeEditor;
  Map<Object, WidgetBuilder> get filePanels => Map.unmodifiable(_files);

  /// 中央区域临时显示的内容，例如没有项目可落的 Agent 会话。
  ///
  /// 不为空时中央显示它，编辑器宿主保留在后台。打开任何项目都会清掉它。
  WidgetBuilder? get centerOverlay => _centerOverlay;

  void showCenterOverlay(WidgetBuilder builder) {
    _centerOverlay = builder;
    if (!showsWorkspace) _activity = WorkbenchActivity.agents;
    closeCompactSidebar();
    notifyListeners();
  }

  void closeCenterOverlay() {
    if (_centerOverlay == null) return;
    _centerOverlay = null;
    notifyListeners();
  }

  bool get showsWorkspace => switch (_activity) {
    WorkbenchActivity.explorer || WorkbenchActivity.agents => true,
    _ => false,
  };

  void select(WorkbenchActivity next, {bool toggle = true}) {
    final same = next == _activity;
    _activity = next;
    if (showsWorkspace) {
      _sidebarVisible = same && toggle ? !_sidebarVisible : true;
    }
    notifyListeners();
  }

  void showWorkspace() {
    if (showsWorkspace) return;
    _activity = WorkbenchActivity.explorer;
    notifyListeners();
  }

  void toggleSidebar() {
    if (!showsWorkspace) {
      _activity = WorkbenchActivity.explorer;
      _sidebarVisible = true;
    } else {
      _sidebarVisible = !_sidebarVisible;
    }
    notifyListeners();
  }

  void showProjects() {
    _activity = WorkbenchActivity.explorer;
    _explorerPage = ExplorerPage.projects;
    _workbenchProject = null;
    _activeProject = null;
    _selectedProjectSession = null;
    _sidebarVisible = true;
    notifyListeners();
  }

  void showFiles() {
    // An editor registers its tree on the following frame. Opening a project
    // may request this page before the panel is registered.
    _activity = WorkbenchActivity.explorer;
    _explorerPage = ExplorerPage.files;
    _sidebarVisible = true;
    notifyListeners();
  }

  void closeCompactSidebar() {
    if (!_compact || !_sidebarVisible) return;
    _sidebarVisible = false;
    notifyListeners();
  }

  /// Updates the retained sidebar width without changing the current page.
  void setSidebarWidth(double width) {
    if (!width.isFinite) return;
    final next = width.clamp(minSidebarWidth, maxSidebarWidth).toDouble();
    if ((next - _sidebarWidth).abs() < 0.1) return;
    _sidebarWidth = next;
    notifyListeners();
  }

  /// Restores the IDE default width after a double-click on the divider.
  void resetSidebarWidth() {
    if (_sidebarWidth == defaultSidebarWidth) return;
    _sidebarWidth = defaultSidebarWidth;
    notifyListeners();
  }

  // Layout information is sampled by the owner during build. It does not
  // notify or affect device-family selection.
  void setCompact(bool value) {
    // The narrow layout closes its drawer through the same flag. Widening the
    // window or turning a tablet must bring the sidebar back.
    if (_compact && !value) _sidebarVisible = true;
    _compact = value;
  }

  void registerFiles(Object owner, WidgetBuilder builder) {
    if (identical(_files[owner], builder)) return;
    _files[owner] = builder;
    _notifyAfterFrame();
  }

  void activateFiles(Object? owner) {
    if (_activeEditor == owner) return;
    _activeEditor = owner;
    _notifyAfterFrame();
  }

  void refreshFiles() => _notifyAfterFrame();

  void unregisterFiles(Object owner) {
    _files.remove(owner);
    if (_activeEditor == owner) {
      _activeEditor = null;
      _explorerPage = ExplorerPage.projects;
    }
    _notifyAfterFrame();
  }

  void _notifyAfterFrame() {
    if (_scheduled || _disposed) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_projectActionsOwner case final owner?) unbindProjectActions(owner);
    if (_projectFileOpenerOwner case final owner?) {
      unbindProjectFileOpener(owner);
    }
    _files.clear();
    localCopies.dispose();
    super.dispose();
  }
}

/// Deliberately not an InheritedNotifier: changing the sidebar must not rebuild
/// the editor tree or its runtime. Only chrome and panel owners subscribe.
class LargeScreenScope extends InheritedWidget {
  const LargeScreenScope({
    super.key,
    required this.controller,
    this.formFactor,
    required super.child,
  });

  final LargeScreenController controller;
  final AppFormFactor? formFactor;

  /// Uses the resolved device family, including deterministic app overrides.
  /// Bare module fixtures retain their native platform default.
  static bool isDesktop(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<LargeScreenScope>();
    return scope?.formFactor == null
        ? AppPaths.isDesktop
        : scope!.formFactor == AppFormFactor.desktop;
  }

  static LargeScreenController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LargeScreenScope>()
      ?.controller;

  @override
  bool updateShouldNotify(LargeScreenScope oldWidget) =>
      oldWidget.controller != controller || oldWidget.formFactor != formFactor;
}
