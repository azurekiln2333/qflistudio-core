// HerdrHost: every Herdr agent pane on this computer, as a HarnessHub host.
//
// Herdr is a separate local host rather than part of StudioMux because its
// panes outlive Studio: the user's terminals, their scrollback and their agents
// all live in Herdr's server. Studio therefore never owns these sessions — it
// lists them, attaches a view, and can close a pane only after explicit user
// confirmation.
//
// Status refresh is wait-driven, not a tight poll: while any agent is working the
// loop blocks in `herdr agent wait` (which returns when that agent leaves the
// working state), and an idle environment only needs a slow safety refresh.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../i18n/herdr_lookup_localizations.dart';
import '../harness_host.dart';
import '../pty/harness_pty.dart';
import 'herdr_cli.dart';
import 'herdr_exact_transcript.dart';
import 'herdr_models.dart';
import 'herdr_platform.dart';
import 'herdr_session.dart';
import 'herdr_terminal.dart';
import 'herdr_workspace_models.dart';

typedef HerdrExactTranscriptOpener =
    Future<LocalTranscriptSessionHandle?> Function({
      required HarnessSessionSource source,
      required HarnessSessionInfo info,
    });

/// What the Agents UI shows when Herdr is not installed.
@immutable
class HerdrInstallHint {
  const HerdrInstallHint({
    required this.title,
    required this.message,
    this.url = 'https://herdr.dev',
    this.resolvedPath,
  });

  final String title;
  final String message;
  final String url;

  /// Path Studio did find, when the executable exists but cannot run.
  final String? resolvedPath;
}

class HerdrHost
    implements
        HarnessHost,
        HarnessSessionViewHost,
        HarnessSessionSubscriptionHost {
  HerdrHost({
    String? executablePath,
    HerdrCli? cli,
    HerdrCliRunner? runner,
    HarnessPtyFactory? ptyFactory,
    this.disposePtyFactory,
    HerdrExecutableLocator? locator,
    this.idleRefresh = const Duration(seconds: 30),
    this.waitBudget = const Duration(seconds: 20),
    this.waitFloor = const Duration(milliseconds: 250),
    this.attachTakeover = false,
    this.transcriptOpener,
  }) : _executablePath = executablePath,
       _cli = cli,
       _runner = cli == null
           ? (runner ?? HerdrCliRunner(explicitPath: executablePath))
           : null,
       _ownsRunner = cli == null && runner == null,
       _ptyFactory = ptyFactory,
       _locator = locator ?? locateHerdrExecutable;

  /// Safety refresh while nothing is working. Long on purpose; a change in an
  /// agent's state wakes the loop far sooner through `agent wait`.
  final Duration idleRefresh;

  /// How long one `agent wait` blocks before the loop re-reads the list.
  final Duration waitBudget;

  /// Floor between two `agent wait` attempts.
  ///
  /// `agent wait` can return at once: the budget expired, the pane went away, or
  /// the server answered with an error. Without a floor the loop would re-read
  /// the list and wait again with no pause, which pegs a core and spawns one
  /// CLI process per turn. The budget bounds staleness, this bounds the rate.
  final Duration waitFloor;

  /// Pass `--takeover` to `agent attach`. Off by default: Studio must not steal
  /// the pane from the user's own Herdr client.
  final bool attachTakeover;

  /// Exact-source local reader port, defaulting to [openExactLocalTranscript].
  /// Only missing/unsupported bindings return null. Supported read failures
  /// propagate; no reader falls back to directory/time discovery.
  final HerdrExactTranscriptOpener? transcriptOpener;

  /// Releases [ptyFactory] when this host is disposed.
  ///
  /// The factory owns the launcher and its process supervisor, so whoever
  /// created it has to be able to drop it; [HerdrHost] cannot call `dispose`
  /// itself because `HarnessPtyFactory` only promises `start`. Pass the
  /// factory's own `dispose` when the host is the only owner.
  final Future<void> Function()? disposePtyFactory;

  final String? _executablePath;
  HerdrCli? _cli;
  final HerdrCliRunner? _runner;
  final bool _ownsRunner;
  final HarnessPtyFactory? _ptyFactory;
  final HerdrExecutableLocator _locator;

  final ValueNotifier<HarnessHostState> _state =
      ValueNotifier<HarnessHostState>(HarnessHostState.offline);
  final StreamController<List<HarnessSessionInfo>> _sessions =
      StreamController<List<HarnessSessionInfo>>.broadcast();
  final Map<String, HerdrAgentInfo> _agents = <String, HerdrAgentInfo>{};
  final Map<String, HerdrSessionHandle> _handles =
      <String, HerdrSessionHandle>{};
  final Map<String, Future<HarnessSessionHandle>> _opening = {};
  final Set<HerdrSessionHandle> _viewHandles = {};
  Future<HerdrWorkspaceSnapshot>? _workspaceReading;
  List<HarnessSessionInfo> _latest = const <HarnessSessionInfo>[];
  List<HarnessProviderInfo>? _providers;

  Future<HerdrCli?>? _initializing;
  Future<void>? _loop;
  Future<void>? _refreshing;
  Completer<void>? _wake;
  bool _disposed = false;
  bool _sessionsEnabled = true;
  String? _lastError;
  String? _version;
  HerdrServerStatus? _serverStatus;
  HerdrInstallHint? _installHint;
  final Map<String, String> _workspaceLabels = <String, String>{};

  @override
  String get id => 'herdr';

  // 与 Herdr App（herdr-core）并存时界面要能区分两套：这套是旧版命令行
  // （herdr agent list / pane read），标注为 Herdr TUI。
  @override
  String get label => 'Herdr TUI';

  @override
  HarnessHostKind get kind => HarnessHostKind.local;

  @override
  ValueListenable<HarnessHostState> get state => _state;

  /// Install guidance for the UI; null once Herdr works.
  HerdrInstallHint? get installHint => _installHint;

  /// Last failure, already user-facing.
  String? get lastError => _lastError;

  /// Herdr version found during detection.
  String? get version => _version;

  /// `herdr status` snapshot from detection.
  HerdrServerStatus? get serverStatus => _serverStatus;

  /// Current session list, for a UI that mounts after the first refresh.
  List<HarnessSessionInfo> get currentSessions => _latest;

  // -------------------------------------------------------------------------
  // HarnessHost
  // -------------------------------------------------------------------------

  @override
  Stream<List<HarnessSessionInfo>> watchSessions() {
    unawaited(_ensureLoop());
    return Stream.multi((controller) {
      controller.add(_latest);
      final subscription = _sessions.stream.listen(
        controller.add,
        onError: controller.addError,
        onDone: controller.close,
      );
      controller.onCancel = subscription.cancel;
    });
  }

  @override
  Future<List<HarnessProviderInfo>> providers() async {
    final cli = await _ensureInitialized();
    if (cli == null || _disposed) return const <HarnessProviderInfo>[];
    final cached = _providers;
    final runner = _runner;
    if (cached != null && runner == null) return cached;
    final available = await runner?.availableExecutables(
      HerdrCli.agentKinds.map(
        (kind) => HerdrProviderSpec.forKind(kind).executable,
      ),
    );
    if (_disposed) return const <HarnessProviderInfo>[];
    // runner 缺席时逐个异步探测（默认探针放进后台 isolate，不卡 UI）。
    final fallbackAvailable = runner == null
        ? <String>{
            for (final kind in HerdrCli.agentKinds)
              if (await executableOnPathAsync(
                HerdrProviderSpec.forKind(kind).executable,
              ))
                HerdrProviderSpec.forKind(kind).executable,
          }
        : const <String>{};
    if (_disposed) return const <HarnessProviderInfo>[];
    // Only agent kinds: HerdrHost lists the panes Herdr reports as agents, so a
    // bare shell pane would be invisible in the list and a "new terminal" entry
    // would create a session nobody can see. `shell` is therefore not offered.
    final list = <HarnessProviderInfo>[
      for (final kind in HerdrCli.agentKinds)
        () {
          final spec = HerdrProviderSpec.forKind(kind);
          return HarnessProviderInfo(
            id: spec.id,
            label: spec.label,
            // Herdr resolves `agent start --kind`, so a missing binary here only
            // means "this PATH has not got it"; for a kind Herdr knows but we do
            // not, the executable name is a guess and must not hide the entry.
            available:
                !spec.verified ||
                (available?.contains(spec.executable) ??
                    fallbackAvailable.contains(spec.executable)),
            executable: spec.executable,
            builtIn: true,
          );
        }(),
    ];
    _providers = List<HarnessProviderInfo>.unmodifiable(list);
    return _providers!;
  }

  /// Drops the cached provider list so a newly installed agent appears without
  /// restarting Studio.
  void refreshProviders() => _providers = null;

  @override
  Future<HarnessSessionHandle> open(String sessionId) {
    if (_disposed) return Future.error(StateError('Herdr host disposed'));
    return _opening[sessionId] ??= _openCached(sessionId).whenComplete(() {
      // remove() returns this wrapper Future. Returning it from whenComplete
      // would make completion wait on itself and hang every legacy open.
      _opening.remove(sessionId);
    });
  }

  Future<HarnessSessionHandle> _openCached(String sessionId) async {
    final cli = await _ensureInitialized();
    if (cli == null) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        '这台电脑没有安装 Herdr，无法打开该会话。',
      );
    }
    final cached = _handles[sessionId];
    if (cached != null) {
      // A stopped or detached handle still exists in the map until its owner
      // releases it; returning it would show a closed terminal that swallows
      // every keystroke.
      if (!cached.isEnded) return cached;
      _handles.remove(sessionId);
      await cached.dispose();
    }

    var agent = _agents[sessionId];
    if (agent == null) {
      // The list may be stale (a pane opened after the last refresh).
      await refreshNow();
      agent = _agents[sessionId];
    }
    if (agent == null) {
      throw HerdrException(
        HerdrFailure.notFound,
        currentHerdrLookupLocalizations.herdrPaneNotFound,
      );
    }
    if (_disposed) throw StateError('Herdr host disposed');
    final terminal = await _createTerminal(agent);
    if (_disposed) {
      await terminal.close();
      throw StateError('Herdr host disposed');
    }
    final handle = HerdrSessionHandle(
      cli: cli,
      agent: agent,
      terminal: terminal,
      hostId: id,
      onChanged: refreshNow,
      onDetached: (detached) async {
        if (identical(_handles[sessionId], detached)) {
          _handles.remove(sessionId);
          detached.dispose();
        }
      },
    );
    _handles[sessionId] = handle;
    return handle;
  }

  /// A fresh, independently detachable view. Legacy open() keeps its cached
  /// handle for the retained editor. No lease owns or steals a PTY attachment.
  @override
  Future<HarnessSessionHandle> openView(String sessionId) async {
    final cli = await localWorkspaceClient();
    final agent = await cli.pane(sessionId);
    if (_disposed) throw StateError('Herdr host disposed');
    final transcript = await _openExactTranscript(agent);
    if (_disposed) {
      await _releaseTranscriptQuietly(transcript);
      throw StateError('Herdr host disposed');
    }
    final HerdrTerminal terminal;
    try {
      terminal = await _createTerminal(agent, independent: true);
    } on Object {
      await _releaseTranscriptQuietly(transcript);
      rethrow;
    }
    if (_disposed) {
      await _releaseViewResources(terminal: terminal, transcript: transcript);
      throw StateError('Herdr host disposed');
    }
    final handle = HerdrSessionHandle(
      cli: cli,
      agent: agent,
      terminal: terminal,
      hostId: id,
      exactTarget: true,
      transcriptHandle: transcript,
      validateBinding: () => _validateBinding(agent),
      onChanged: refreshNow,
      onDetached: (detached) async {
        if (_viewHandles.remove(detached)) await detached.dispose();
      },
    );
    _viewHandles.add(handle);
    return handle;
  }

  Future<LocalTranscriptSessionHandle?> _openExactTranscript(
    HerdrAgentInfo agent,
  ) async {
    final source = agent.agentSession;
    if (source == null ||
        !source.isComplete ||
        source.agent != agent.agentKind) {
      return null;
    }
    final opener = transcriptOpener ?? openExactLocalTranscript;
    final exactSource = HarnessSessionSource(
      agent: source.agent,
      kind: source.kind,
      source: source.source,
      value: source.value,
    );
    final reader = await opener(
      source: exactSource,
      info: agent.toSessionInfo(hostId: id),
    );
    if (reader == null) return null;
    try {
      await _validateBinding(agent);
      return reader;
    } on Object {
      await _releaseTranscriptQuietly(reader);
      rethrow;
    }
  }

  Future<void> _releaseViewResources({
    required HerdrTerminal terminal,
    required LocalTranscriptSessionHandle? transcript,
  }) async {
    await Future.wait<void>(<Future<void>>[
      terminal.close(),
      if (transcript != null) transcript.detach(),
    ]);
  }

  Future<void> _releaseTranscriptQuietly(
    LocalTranscriptSessionHandle? transcript,
  ) async {
    try {
      await transcript?.detach();
    } on Object {
      // Preserve the open/validation failure while still attempting release.
    }
  }

  Future<void> _validateBinding(HerdrAgentInfo expected) async {
    if (_disposed) throw StateError('Herdr host disposed');
    final cli = await localWorkspaceClient();
    final current = await cli.pane(expected.paneId);
    if (_disposed ||
        current.agentSession != expected.agentSession ||
        current.agentKind != expected.agentKind ||
        current.terminalId != expected.terminalId) {
      throw StateError(
        'Herdr pane session changed; reopen its current session',
      );
    }
  }

  /// Adapter-only local command port. Never exposes a socket/path API to UI.
  Future<HerdrCli> localWorkspaceClient() async {
    if (_disposed) throw StateError('Herdr host disposed');
    final cli = await _ensureInitialized();
    if (cli == null)
      throw const HerdrException(HerdrFailure.unavailable, '本机 Herdr 不可用');
    return cli;
  }

  Future<HerdrWorkspaceSnapshot> workspaceSnapshot() {
    if (_disposed) return Future.error(StateError('Herdr host disposed'));
    return _workspaceReading ??= _readWorkspaceSnapshot().whenComplete(
      () => _workspaceReading = null,
    );
  }

  Future<HerdrWorkspaceSnapshot> _readWorkspaceSnapshot() async {
    final cli = await localWorkspaceClient();
    final snapshot = await cli.workspaceSnapshot();
    if (_disposed) throw StateError('Herdr host disposed');
    // Metadata refresh updates existing leases only; it never opens terminals.
    final panes = {for (final pane in snapshot.panes) pane.paneId: pane};
    for (final handle in _viewHandles.toList()) {
      final pane = panes[handle.agent.paneId];
      if (pane == null) {
        handle.markExited();
      } else {
        handle.update(pane);
      }
    }
    return snapshot;
  }

  @override
  Future<HarnessSessionHandle> launch(HarnessLaunchRequest request) async {
    final cli = await _ensureInitialized();
    if (cli == null) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        '这台电脑没有安装 Herdr，无法新建会话。',
      );
    }
    if (request.providerId == 'shell') {
      // HerdrHost lists agents, and `agent list` never shows a bare shell pane:
      // a workspace created here would silently vanish from the list. Say so
      // instead of returning a session that disappears on the next refresh.
      throw const HerdrException(
        HerdrFailure.invalidArgument,
        'Herdr 只管理 agent 面板，普通终端请在“本机”主机里新建。',
      );
    }
    final title = request.title?.trim();
    final label = (title == null || title.isEmpty) ? null : title;
    // A Herdr session needs a workspace to live in; `--no-focus` keeps the
    // user's current pane focused while Studio prepares the new one.
    final paneId = await cli.createWorkspace(
      cwd: request.cwd,
      label: label,
      focus: false,
    );
    final started = await cli.startAgent(
      name: _agentNameFor(request.providerId, label),
      kind: request.providerId,
      paneId: paneId,
      args: request.args,
    );
    // Refresh first so the host cache is current, then keep the freshly started
    // agent even if the list push has not arrived yet.
    await refreshNow();
    _agents[started.paneId] = started;
    _emit();
    return open(started.paneId);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final wake = _wake;
    if (wake != null && !wake.isCompleted) wake.complete();
    final handles = {..._handles.values, ..._viewHandles}.toList();
    _handles.clear();
    _viewHandles.clear();
    try {
      // Release every owned view even when another view's terminal or reader
      // fails to detach. No release closes the underlying pane or real agent.
      await Future.wait<void>([
        for (final handle in handles) Future<void>.sync(handle.dispose),
      ]);
    } finally {
      try {
        await _sessions.close();
      } finally {
        _state.dispose();
        try {
          if (_ownsRunner) await _runner?.dispose();
        } finally {
          try {
            await disposePtyFactory?.call();
          } on Object {
            // Factory release failure must not block the host's cleanup.
          }
        }
      }
    }
  }

  // -------------------------------------------------------------------------
  // Detection
  // -------------------------------------------------------------------------

  Future<HerdrCli?> _ensureInitialized() {
    if (_disposed) return Future<HerdrCli?>.value(null);
    final cli = _cli;
    if (cli != null) return Future<HerdrCli?>.value(cli);
    final pending = _initializing;
    if (pending != null) return pending;
    late final Future<HerdrCli?> initializing;
    initializing = _initialize().whenComplete(() {
      if (identical(_initializing, initializing)) _initializing = null;
    });
    return _initializing = initializing;
  }

  Future<HerdrCli?> _initialize() async {
    final executable = await _locator(explicitPath: _executablePath);
    if (_disposed) return null;
    if (executable == null) {
      final explicit = _executablePath?.trim() ?? '';
      if (explicit.isNotEmpty) {
        // The user pointed at a path: saying "not installed" would send them
        // looking for a problem they have already solved once.
        _installHint = HerdrInstallHint(
          title: 'Herdr 路径无效',
          message: '设置里指定的路径不能执行：$explicit。改回自动查找或换一个路径。',
          resolvedPath: explicit,
        );
        _state.value = HarnessHostState.unsupported;
        return null;
      }
      _installHint = HerdrInstallHint(
        title: kIsWeb ? '此平台不支持 Herdr' : '未安装 Herdr',
        message: kIsWeb
            ? '网页版拿不到本机的 Herdr 进程，请用桌面版客户端。'
            : '没有找到 herdr。安装后刷新即可管理 Herdr 工作区、面板和 agent。'
                  '不安装也能用 Studio 自带的会话管理。',
      );
      _state.value = HarnessHostState.unsupported;
      return null;
    }
    final runner = _runner!;
    final cli = HerdrCli(
      executable: executable,
      runner: (argv, {workingDirectory, required timeout}) => runner.call(
        <String>[executable, ...argv],
        workingDirectory: workingDirectory,
        timeout: timeout,
      ),
    );
    try {
      final version = await cli.version();
      if (_disposed) return null;
      final status = await cli.serverStatus();
      if (_disposed) return null;
      _cli = cli;
      _version = version;
      _serverStatus = status;
      if (!status.serverRunning) {
        _lastError = 'Herdr 服务未运行。请在电脑上打开一次 Herdr，或在终端运行 herdr server。';
        _state.value = HarnessHostState.offline;
        _installHint = HerdrInstallHint(
          title: 'Herdr 服务未运行',
          message: _lastError!,
          resolvedPath: executable,
        );
        return cli;
      }
      _lastError = null;
      _installHint = null;
      _state.value = HarnessHostState.online;
      return cli;
    } on HerdrException catch (error) {
      if (_disposed) return null;
      _version = null;
      _serverStatus = null;
      _lastError = error.message;
      _installHint = HerdrInstallHint(
        title: 'Herdr 无法使用',
        message: error.message,
        resolvedPath: executable,
      );
      _state.value = error.failure == HerdrFailure.unavailable
          ? HarnessHostState.unsupported
          : HarnessHostState.offline;
      return null;
    }
  }

  // -------------------------------------------------------------------------
  // Refresh loop
  // -------------------------------------------------------------------------

  Future<void> _ensureLoop() {
    return _loop ??= _runLoop();
  }

  /// Wakes the loop immediately (pull-to-refresh, after an action).
  Future<void> refreshNow() async {
    if (_disposed) return;
    await _ensureInitialized();
    final wake = _wake;
    if (wake != null && !wake.isCompleted) {
      wake.complete();
    }
    await _refresh();
  }

  Future<void> _runLoop() async {
    while (!_disposed) {
      if (!_sessionsEnabled) {
        // 面板隐藏：不刷新、不 `agent wait`，只等一个唤醒信号（恢复或释放）。
        final wake = _wake = Completer<void>();
        await wake.future;
        if (identical(_wake, wake)) _wake = null;
        continue;
      }
      // The loop owns the host's liveness: one unexpected error must never stop
      // it while the host still claims to be online.
      try {
        await _refresh();
      } catch (error) {
        _lastError = '$error';
      }
      if (_disposed) return;
      if (!_sessionsEnabled) continue;
      final busy = <HerdrAgentInfo>[
        for (final agent in _agents.values)
          if (agent.status == HerdrAgentStatus.working) agent,
      ];
      if (busy.isEmpty) {
        await _sleep(idleRefresh);
      } else {
        await _waitForBusy(busy);
      }
    }
  }

  /// 停/开 Herdr 的会话刷新循环。订阅还在、已读列表不清空，只是面板隐藏时
  /// 不再刷新、不再 `agent wait`（每个等待都是一个 CLI 进程）；回前台立即补
  /// 一次刷新。
  @override
  void setSessionsEnabled(bool enabled) {
    if (_disposed || _sessionsEnabled == enabled) return;
    _sessionsEnabled = enabled;
    if (enabled) {
      // 循环可能正停在被禁用的等待里：唤醒它，它会补一次刷新。
      final wake = _wake;
      if (wake != null && !wake.isCompleted) wake.complete();
    }
  }

  /// Blocks until one busy agent leaves `working` (or the budget expires).
  ///
  /// Exactly one `agent wait` runs at a time: the CLI has no cancel verb, so
  /// racing N waits leaves N-1 orphan processes alive until their budget runs
  /// out, and each loop iteration would add another batch. One waiter plus the
  /// budget bounds staleness at [waitBudget].
  Future<void> _waitForBusy(List<HerdrAgentInfo> busy) async {
    final cli = _cli;
    if (cli == null) {
      await _sleep(idleRefresh);
      return;
    }
    if (busy.isEmpty) return;
    await _waitQuietly(cli, busy.first);
  }

  /// One long wait that must never break the loop: a timeout, a closed pane or a
  /// transient CLI failure all mean "refresh and try again".
  Future<void> _waitQuietly(HerdrCli cli, HerdrAgentInfo agent) async {
    final started = Stopwatch()..start();
    try {
      await cli.wait(
        agent.target,
        until: const <HerdrAgentStatus>[
          HerdrAgentStatus.idle,
          HerdrAgentStatus.done,
          HerdrAgentStatus.blocked,
          HerdrAgentStatus.unknown,
        ],
        budget: waitBudget,
      );
    } on HerdrException {
      // Expected: the budget expired, or the pane went away.
    }
    // A wait that came back immediately must not turn the loop into a busy
    // spin: sleep the rest of the floor before the next attempt.
    final elapsed = started.elapsed;
    if (elapsed < waitFloor) await _sleep(waitFloor - elapsed);
  }

  Future<void> _sleep(Duration duration) async {
    if (_disposed) return;
    final wake = _wake = Completer<void>();
    // A plain `Future.delayed` cannot be cancelled: after dispose it would sit
    // in the timer queue for up to [idleRefresh] and keep the isolate alive.
    // Own the timer so disposing frees it right away.
    final tick = Completer<void>();
    final timer = Timer(duration, () {
      if (!tick.isCompleted) tick.complete();
    });
    await Future.any<void>(<Future<void>>[tick.future, wake.future]);
    timer.cancel();
    if (identical(_wake, wake)) _wake = null;
  }

  Future<void> _refresh() {
    // A user-triggered refresh can land while the loop is already reading; share
    // the in-flight read instead of spawning a second `agent list`.
    return _refreshing ??= _refreshOnce().whenComplete(() {
      _refreshing = null;
    });
  }

  Future<void> _refreshOnce() async {
    final cli = await _ensureInitialized();
    if (cli == null || _disposed) return;
    try {
      final agents = await cli.agents();
      final workspaces = await _safeWorkspaces(cli);
      if (_disposed) return;
      _agents
        ..clear()
        ..addEntries(
          agents.map(
            (agent) => MapEntry<String, HerdrAgentInfo>(agent.paneId, agent),
          ),
        );
      _workspaceLabels
        ..clear()
        ..addEntries(
          workspaces.map(
            (workspace) => MapEntry<String, String>(
              workspace.workspaceId,
              workspace.label,
            ),
          ),
        );
      _lastError = null;
      if (_state.value != HarnessHostState.online) {
        _state.value = HarnessHostState.online;
        _installHint = null;
      }
      _emit();
    } on HerdrException catch (error) {
      if (_disposed) return;
      _lastError = error.message;
      if (error.failure == HerdrFailure.unavailable) {
        _state.value = HarnessHostState.unsupported;
      } else if (error.failure == HerdrFailure.serverDown) {
        _state.value = HarnessHostState.offline;
      } else {
        _state.value = HarnessHostState.offline;
      }
    } catch (error) {
      // A parse surprise is not a reason to kill the refresh loop: report it and
      // keep the last known list.
      if (_disposed) return;
      _lastError = '$error';
    }
  }

  /// Workspace labels are decoration: a failure must not hide the agents.
  Future<List<HerdrWorkspaceInfo>> _safeWorkspaces(HerdrCli cli) async {
    try {
      return await cli.workspaces();
    } on HerdrException {
      return const <HerdrWorkspaceInfo>[];
    }
  }

  void _emit() {
    if (_disposed) return;
    final infos = <HarnessSessionInfo>[
      for (final agent in _agents.values) agent.toSessionInfo(hostId: id),
    ];
    // Herdr's sequence is authoritative; status/title sorting changes topology.
    _latest = List<HarnessSessionInfo>.unmodifiable(infos);
    for (final entry in _handles.entries.toList()) {
      final agent = _agents[entry.key];
      if (agent == null) {
        entry.value.markExited();
      } else {
        entry.value.update(agent);
      }
    }
    for (final handle in _viewHandles.toList()) {
      final agent = _agents[handle.agent.paneId];
      if (agent != null) handle.update(agent);
      // agent list omits shells; only a full snapshot can mark those exited.
    }
    if (!_sessions.isClosed) _sessions.add(_latest);
  }

  // -------------------------------------------------------------------------
  // Terminal creation
  // -------------------------------------------------------------------------

  Future<HerdrTerminal> _createTerminal(
    HerdrAgentInfo agent, {
    bool independent = false,
  }) async {
    final cli = _cli!;
    final factory = _ptyFactory;
    if (factory != null && !independent) {
      try {
        final argv = <String>[
          cli.executable,
          'agent',
          'attach',
          agent.target,
          if (attachTakeover) '--takeover',
        ];
        final invocation = await _runner?.prepareInvocation(
          argv,
          workingDirectory: agent.cwd,
        );
        if (_disposed) throw StateError('Herdr host disposed');
        return await HerdrPtyTerminal.start(
          factory: factory,
          argv: invocation == null
              ? argv
              : <String>[invocation.executable, ...invocation.arguments],
          workingDirectory: invocation?.workingDirectory ?? agent.cwd,
          environment: invocation?.environment,
        );
      } on HarnessPtyException catch (error) {
        // A PTY failure must not make the session unopenable: the snapshot
        // fallback still shows the pane and can type into it.
        _lastError = error.message;
      }
    }
    return HerdrSnapshotTerminal(
      readPane: () async {
        if (independent) await _validateBinding(agent);
        // ANSI 着色：快照终端按原样重放转义序列（herdrSnapshotReplay 保留
        // ANSI），AGY/CLI 的颜色高亮才能原样到达终端。
        return cli.readPane(agent.paneId, ansi: true);
      },
      sendText: (text) async {
        if (independent) await _validateBinding(agent);
        await cli.sendText(agent.paneId, text);
      },
      sendKeys: (keys) async {
        if (independent) await _validateBinding(agent);
        await cli.sendKeys(independent ? agent.paneId : agent.target, keys);
      },
      startOnListen: independent,
      onError: (error) {
        _lastError = error is HerdrException ? error.message : '$error';
      },
    )..startIfNeeded(independent: independent);
  }

  /// A short, Herdr-legal agent name. Herdr labels are single-line and are also
  /// used as prompt targets, so control characters and dashes-out-front go away.
  static String _agentNameFor(String providerId, String? label) {
    final base = (label == null || label.trim().isEmpty)
        ? providerId
        : label.trim();
    final cleaned = base
        .replaceAll(RegExp(r'[\u0000-\u001f]'), ' ')
        .replaceAll(RegExp(r'[^A-Za-z0-9._\u4e00-\u9fff-]+'), '-')
        .replaceAll(RegExp(r'-{2,}'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final name = cleaned.isEmpty ? providerId : cleaned;
    return name.length <= 40 ? name : name.substring(0, 40);
  }
}
