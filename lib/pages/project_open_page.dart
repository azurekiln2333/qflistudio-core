import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../chat/composer_draft.dart';
import '../editor/retained_editor_host.dart';
import '../git/git_branch_label.dart';
import '../harness/harness_host.dart';
import '../harness/harness_session_target.dart';
import '../harness/hub/default_harness_hosts.dart';
import '../harness/hub/harness_hub.dart';
import '../harness/hub/studio_session_index.dart';
import '../harness/studio/studio_agent_host.dart';
import '../models/project.dart';
import '../services/app_paths.dart';
import '../shell/agent_runtime_factory.dart';
import '../shell/project_workbench_view.dart';
import '../store/project_store.dart';
import '../theme/qfli_tokens.dart';
import '../vibe_coding/vibe_agent_facade.dart';

/// Opens or resumes the editor of a project, above the page that asked.
typedef ProjectEditorOpener =
    Future<void> Function(
      BuildContext context,
      Project project, {
      String? initialOpenFile,
      bool revealAgentPane,
      HarnessSessionTarget? session,
      ComposerDraft? composerPrefill,
    });

/// The phone's project page (screens.md §4): a route of its own between the
/// project list and the editor.
///
/// When a [RetainedEditorScope] is present, this page mounts an embedded
/// [RetainedEditorHost] inside [ProjectWorkbenchView]'s Code tab so the project
/// header and horizontal tab chips stay visible while editing.
class ProjectOpenPage extends StatefulWidget {
  const ProjectOpenPage({
    super.key,
    required this.project,
    required this.store,
    required this.hub,
    required this.openEditor,
    this.initialTab = ProjectWorkbenchTab.things,
    this.initialOpenFile,
    this.sessionRoot,
    this.remoteHostOpener,
  });

  final Project project;
  final ProjectStore store;

  /// Shared with the project list, which owns it.
  final HarnessHub hub;

  final ProjectEditorOpener openEditor;
  final ProjectWorkbenchTab initialTab;

  /// Optional file to open directly inside the embedded Code tab on mount.
  final String? initialOpenFile;

  /// Where the built-in Agent keeps its sessions; tests pass their own.
  final Directory? sessionRoot;

  /// Connects the paired computer; tests pass their own.
  final Future<HarnessHost?> Function()? remoteHostOpener;

  @override
  State<ProjectOpenPage> createState() => _ProjectOpenPageState();
}

class _ProjectOpenPageState extends State<ProjectOpenPage> {
  final _embeddedEditorHostKey = GlobalKey();
  late Project _project = widget.project;
  late String? _pendingInitialOpenFile = widget.initialOpenFile;
  RetainedEditorController? _editors;
  Animation<double>? _routeAnimation;
  bool _editorVisible = false;

  /// The editor was opened from 「事情」 to show a conversation.
  bool _editorFromThings = false;

  /// The project the editor showed last, unless it was a saved workspace.
  Project? _editorProject;

  String? _branch;
  List<HarnessSessionInfo> _studioSessions = const [];
  AgentRuntime? _runtime;

  @override
  void initState() {
    super.initState();
    widget.hub.listenAll();
    unawaited(_attachPairedComputer());
    unawaited(_loadBranch());
    unawaited(_loadStudioSessions());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final editors = RetainedEditorScope.maybeOf(context);
    if (!identical(editors, _editors)) {
      _editors?.setRootBackHandling(true);
      _editors = editors;
      editors?.setRootBackHandling(false);
    }
    final animation = ModalRoute.of(context)?.animation;
    if (!identical(animation, _routeAnimation)) {
      _routeAnimation?.removeStatusListener(_onRouteStatus);
      _routeAnimation = animation?..addStatusListener(_onRouteStatus);
    }
    final visible = editors?.isVisible ?? false;
    if (visible) {
      final active = editors!.sessionInfos.where(
        (session) => session.key == editors.activeSessionKey,
      );
      _editorProject = active.isEmpty || active.first.workspace != null
          ? null
          : active.first.project;
    }
    final returned = _editorVisible && !visible;
    _editorVisible = visible;
    // The editor can switch projects, and the title above it follows.
    final last = _editorProject;
    final switched = visible && last != null && last.id != _project.id;
    if (!returned && !switched) return;
    if (last != null && last.id != _project.id) {
      _project = last;
      _branch = null;
      _studioSessions = const [];
    }
    unawaited(_loadBranch());
    unawaited(_loadStudioSessions());
  }

  /// The Navigator drops this page in the frame its pop animation ends, so the
  /// editor moves out first and keeps its unsaved text and terminals.
  void _onRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) _editors?.releaseEmbeddedHost();
  }

  /// Back closes what is open inside the editor first: a page, a dialog or the
  /// file drawer. With nothing left there a conversation returns to 「事情」,
  /// and the editor leaves the project.
  Future<void> _backFromEditor() async {
    final closed = await _editors?.popInsideEditor() ?? false;
    if (closed || !mounted) return;
    if (_editorFromThings) {
      _editors?.minimize();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_onRouteStatus);
    _editors?.minimizeDeferred();
    _editors?.setRootBackHandling(true);
    _runtime?.liveChanges.removeListener(_onRuntimeChanged);
    super.dispose();
  }

  /// The paired computer's sessions belong in 「事情」 too. One hub keeps one
  /// connection, so an already attached computer is left alone.
  Future<void> _attachPairedComputer() async {
    bool attached() =>
        widget.hub.hosts.any((host) => host.kind == HarnessHostKind.remote);
    if (attached()) return;
    HarnessHost? host;
    try {
      host = await (widget.remoteHostOpener ?? openRemoteHarnessHost)();
    } on Object {
      // Without the computer the page still has the project's own content.
      return;
    }
    if (host == null) return;
    if (!mounted || attached()) {
      await host.dispose();
      return;
    }
    widget.hub.addHost(host);
    widget.hub.listenAll();
  }

  Future<void> _loadBranch() async {
    final project = _project;
    final branch = project.isCloud
        ? null
        : await readProjectGitBranch(project.path);
    if (!mounted || project.id != _project.id || branch == _branch) return;
    setState(() => _branch = branch);
  }

  /// Lists the built-in Agent's sessions of this project from its index file.
  Future<void> _loadStudioSessions() async {
    final base = AppPaths.storageDirectoryIfResolved;
    final root =
        widget.sessionRoot ??
        (base == null ? null : Directory(p.join(base, 'agent_sessions')));
    if (root == null) return;
    final project = _project;
    _watchRuntime();
    final sessions = await StudioSessionIndex(root: root).read(
      hostId: kStudioHostId,
      cwdOf: (id) => id == project.id ? project.path : '',
      statusOf: _studioStatus,
    );
    if (!mounted || project.id != _project.id) return;
    setState(
      () => _studioSessions = [
        for (final session in sessions)
          if (session.cwd?.isNotEmpty ?? false) session,
      ],
    );
  }

  /// A saved session without a running turn is finished, not running.
  HarnessSessionStatus _studioStatus(String sessionId) {
    final runtime = _runtime;
    final status = runtime == null
        ? HarnessSessionStatus.idle
        : mapStudioLiveStatus(runtime.statusOf(sessionId));
    return status == HarnessSessionStatus.idle
        ? HarnessSessionStatus.done
        : status;
  }

  /// Follows the runtime only when something else already started it.
  void _watchRuntime() {
    final runtime = currentStudioAgentRuntime();
    if (identical(runtime, _runtime)) return;
    _runtime?.liveChanges.removeListener(_onRuntimeChanged);
    _runtime = runtime;
    runtime?.liveChanges.addListener(_onRuntimeChanged);
  }

  void _onRuntimeChanged() {
    // Under the editor nobody sees the list; coming back reads it again.
    if (!mounted || _editorVisible) return;
    setState(
      () => _studioSessions = [
        for (final session in _studioSessions)
          studioSessionWithStatus(session, _studioStatus(session.id)),
      ],
    );
  }

  void _openEditor({
    String? file,
    bool revealAgentPane = false,
    HarnessSessionTarget? session,
    ComposerDraft? composerPrefill,
  }) {
    final targetFile = file ?? _pendingInitialOpenFile;
    if (targetFile == _pendingInitialOpenFile) {
      _pendingInitialOpenFile = null;
    }
    _editorFromThings = revealAgentPane;
    unawaited(
      widget.openEditor(
        context,
        _project,
        initialOpenFile: targetFile,
        revealAgentPane: revealAgentPane,
        session: session,
        composerPrefill: composerPrefill,
      ),
    );
  }

  void _onModeChanged(ProjectWorkbenchMode mode) {
    if (mode != ProjectWorkbenchMode.code && (_editors?.isVisible ?? false)) {
      _editors?.minimize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final editors = _editors;
    final embeddedEditorHost = editors == null
        ? null
        : RetainedEditorHost(
            key: _embeddedEditorHostKey,
            controller: editors,
            showRestoreControl: false,
            embedded: true,
            embeddedPresentation: EmbeddedEditorPresentation.mobile,
            child: const SizedBox.shrink(),
          );
    return PopScope<Object?>(
      canPop: !_editorVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editorVisible) unawaited(_backFromEditor());
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          backgroundColor: tokens.bg,
          // The page itself makes room for the keyboard: the editor needs to
          // see its height to fold its bars.
          resizeToAvoidBottomInset: false,
          body: SafeArea(
            child: ListenableBuilder(
              // A rename or a new icon shows here without reopening the page.
              listenable: widget.store,
              builder: (context, _) => ProjectWorkbenchView(
                phonePage: true,
                project: _project,
                hub: widget.hub,
                branch: _branch,
                initialTab: widget.initialOpenFile != null
                    ? ProjectWorkbenchTab.code
                    : widget.initialTab,
                embeddedEditorHost: embeddedEditorHost,
                editorActive: _editorVisible,
                studioSessions: _studioSessions,
                onBackProjects: () => Navigator.of(context).pop(),
                onModeChanged: _onModeChanged,
                onOpenEditor: _openEditor,
                onOpenFile: (path) => _openEditor(file: path),
                onOpenStudioSession: (session) => _openEditor(
                  revealAgentPane: true,
                  session: HarnessSessionTarget(
                    hostId: session.hostId,
                    sessionId: session.id,
                  ),
                ),
                onStartConversation: (text) => _openEditor(
                  revealAgentPane: true,
                  composerPrefill: text.trim().isEmpty
                      ? null
                      : ComposerDraft(text: text.trim()),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
