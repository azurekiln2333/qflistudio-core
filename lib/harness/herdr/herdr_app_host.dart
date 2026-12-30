// HerdrAppHost: every Herdr App (`herdr-core`) terminal on this computer, as
// a HarnessHub host.
//
// The Herdr App sits beside the legacy Herdr TUI: both can be installed at
// once, each host discovers its own binary, and the UI tells them apart by
// label (`Herdr App` vs `Herdr TUI`). Studio never owns these terminals — the
// user's panes live in the Herdr App server — so it lists them, attaches a
// snapshot view, and kills one only after explicit user confirmation.
//
// Refresh is wait-driven like the TUI host: while any terminal is working the
// loop blocks in `herdr-core wait <address>`; an idle environment only needs
// a slow safety refresh.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../harness_host.dart';
import 'herdr_app_cli.dart';
import 'herdr_app_models.dart';
import 'herdr_app_platform.dart';
import 'herdr_cli.dart';
import 'herdr_terminal.dart';

/// What the Agents UI shows when the Herdr App is not installed.
@immutable
class HerdrAppInstallHint {
  const HerdrAppInstallHint({
    required this.title,
    required this.message,
    this.resolvedPath,
  });

  final String title;
  final String message;

  /// Path Studio did find, when the executable exists but cannot run.
  final String? resolvedPath;
}

class HerdrAppHost
    implements
        HarnessHost,
        HarnessSessionViewHost,
        HarnessSessionSubscriptionHost {
  HerdrAppHost({
    String? executablePath,
    HerdrAppCli? cli,
    HerdrAppCliRunner? runner,
    HerdrAppExecutableLocator? locator,
    this.idleRefresh = const Duration(seconds: 30),
    this.waitBudget = const Duration(seconds: 20),
    this.waitFloor = const Duration(milliseconds: 250),
  }) : _executablePath = executablePath,
       _cli = cli,
       _runner = cli == null
           ? (runner ?? HerdrAppCliRunner(explicitPath: executablePath))
           : null,
       _ownsRunner = cli == null && runner == null,
       _locator = locator ?? locateHerdrAppExecutable;

  /// Safety refresh while nothing is working. Long on purpose; a change in a
  /// terminal's state wakes the loop far sooner through `wait`.
  final Duration idleRefresh;

  /// How long one `wait` blocks before the loop re-reads the list.
  final Duration waitBudget;

  /// Floor between two `wait` attempts. `wait` can return at once (budget
  /// expired, terminal gone); without a floor the loop would spin and spawn
  /// one CLI process per turn.
  final Duration waitFloor;

  final String? _executablePath;
  HerdrAppCli? _cli;
  final HerdrAppCliRunner? _runner;
  final bool _ownsRunner;
  final HerdrAppExecutableLocator _locator;

  final ValueNotifier<HarnessHostState> _state =
      ValueNotifier<HarnessHostState>(HarnessHostState.offline);
  final StreamController<List<HarnessSessionInfo>> _sessions =
      StreamController<List<HarnessSessionInfo>>.broadcast();
  final Map<String, HerdrAppTerminalInfo> _terminals =
      <String, HerdrAppTerminalInfo>{};
  final Map<String, HerdrAppSessionHandle> _handles =
      <String, HerdrAppSessionHandle>{};
  final Map<String, Future<HarnessSessionHandle>> _opening = {};
  final Set<HerdrAppSessionHandle> _viewHandles = {};
  List<HarnessSessionInfo> _latest = const <HarnessSessionInfo>[];

  Future<HerdrAppCli?>? _initializing;
  Future<void>? _loop;
  Future<void>? _refreshing;
  Completer<void>? _wake;
  bool _disposed = false;
  bool _sessionsEnabled = true;
  String? _lastError;
  String? _version;
  HerdrAppInstallHint? _installHint;

  @override
  String get id => 'herdr_app';

  @override
  String get label => 'Herdr App';

  @override
  HarnessHostKind get kind => HarnessHostKind.local;

  @override
  ValueListenable<HarnessHostState> get state => _state;

  /// Install guidance for the UI; null once the Herdr App works.
  HerdrAppInstallHint? get installHint => _installHint;

  /// Last failure, already user-facing.
  String? get lastError => _lastError;

  /// Herdr App version found during detection.
  String? get version => _version;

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
    // The Herdr App CLI has no "create terminal" verb: terminals come from the
    // user's own Herdr App client. An empty menu is the honest answer.
    await _ensureInitialized();
    return const <HarnessProviderInfo>[];
  }

  @override
  Future<HarnessSessionHandle> open(String sessionId) {
    if (_disposed) return Future.error(StateError('Herdr App host disposed'));
    return _opening[sessionId] ??= _openCached(sessionId).whenComplete(() {
      _opening.remove(sessionId);
    });
  }

  Future<HarnessSessionHandle> _openCached(String sessionId) async {
    final cli = await _ensureInitialized();
    if (cli == null) {
      throw const HerdrException(
        HerdrFailure.unavailable,
        '这台电脑没有安装 Herdr App，无法打开该会话。',
      );
    }
    final cached = _handles[sessionId];
    if (cached != null) {
      if (!cached.isEnded) return cached;
      _handles.remove(sessionId);
      await cached.dispose();
    }

    var terminal = _terminals[sessionId];
    if (terminal == null) {
      // The list may be stale (a terminal opened after the last refresh).
      await refreshNow();
      terminal = _terminals[sessionId];
    }
    if (terminal == null) {
      throw const HerdrException(HerdrFailure.notFound, '找不到该 Herdr App 终端');
    }
    if (_disposed) throw StateError('Herdr App host disposed');
    final channel = _createTerminal(terminal);
    if (_disposed) {
      await channel.close();
      throw StateError('Herdr App host disposed');
    }
    final handle = HerdrAppSessionHandle(
      cli: cli,
      terminalInfo: terminal,
      channel: channel,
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

  /// A fresh, independently detachable view. The snapshot terminal only reads
  /// once its output is observed, so an invisible lease costs no CLI call.
  @override
  Future<HarnessSessionHandle> openView(String sessionId) async {
    final cli = await localAppClient();
    final terminal = await _readTerminalInfo(cli, sessionId);
    if (_disposed) throw StateError('Herdr App host disposed');
    final channel = _createTerminal(terminal, independent: true);
    if (_disposed) {
      await channel.close();
      throw StateError('Herdr App host disposed');
    }
    final handle = HerdrAppSessionHandle(
      cli: cli,
      terminalInfo: terminal,
      channel: channel,
      hostId: id,
      exactTarget: true,
      validateBinding: () => _validateBinding(cli, terminal),
      onChanged: refreshNow,
      onDetached: (detached) async {
        if (_viewHandles.remove(detached)) await detached.dispose();
      },
    );
    _viewHandles.add(handle);
    return handle;
  }

  /// Reads one terminal fresh, so a view binds to reality instead of a stale
  /// list row.
  Future<HerdrAppTerminalInfo> _readTerminalInfo(
    HerdrAppCli cli,
    String address,
  ) async {
    final list = await cli.terminals();
    for (final terminal in list.terminals) {
      if (terminal.address == address) return terminal;
    }
    throw const HerdrException(HerdrFailure.notFound, '找不到该 Herdr App 终端');
  }

  Future<void> _validateBinding(
    HerdrAppCli cli,
    HerdrAppTerminalInfo expected,
  ) async {
    if (_disposed) throw StateError('Herdr App host disposed');
    final current = await _readTerminalInfo(cli, expected.address);
    if (_disposed ||
        current.agent != expected.agent ||
        current.state != expected.state) {
      throw StateError(
        'Herdr App terminal changed; reopen its current session',
      );
    }
  }

  /// Adapter-only local command port. Never exposes a socket/path API to UI.
  Future<HerdrAppCli> localAppClient() async {
    if (_disposed) throw StateError('Herdr App host disposed');
    final cli = await _ensureInitialized();
    if (cli == null) {
      throw const HerdrException(HerdrFailure.unavailable, '本机 Herdr App 不可用');
    }
    return cli;
  }

  @override
  Future<HarnessSessionHandle> launch(HarnessLaunchRequest request) async {
    // No create verb exists in the Herdr App CLI contract. Say so instead of
    // returning a session nobody can see.
    throw const HerdrException(
      HerdrFailure.invalidArgument,
      'Herdr App 的终端由 Herdr App 客户端创建，Studio 只接管已有终端。',
    );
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
      // Release every owned view even when another view's terminal fails to
      // detach. No release closes the underlying terminal or real agent.
      await Future.wait<void>([
        for (final handle in handles) Future<void>.sync(handle.dispose),
      ]);
    } finally {
      try {
        await _sessions.close();
      } finally {
        _state.dispose();
        if (_ownsRunner) await _runner?.dispose();
      }
    }
  }

  // -------------------------------------------------------------------------
  // Detection
  // -------------------------------------------------------------------------

  Future<HerdrAppCli?> _ensureInitialized() {
    if (_disposed) return Future<HerdrAppCli?>.value(null);
    final cli = _cli;
    if (cli != null) return Future<HerdrAppCli?>.value(cli);
    final pending = _initializing;
    if (pending != null) return pending;
    late final Future<HerdrAppCli?> initializing;
    initializing = _initialize().whenComplete(() {
      if (identical(_initializing, initializing)) _initializing = null;
    });
    return _initializing = initializing;
  }

  Future<HerdrAppCli?> _initialize() async {
    final executable = await _locator(explicitPath: _executablePath);
    if (_disposed) return null;
    if (executable == null) {
      final explicit = _executablePath?.trim() ?? '';
      if (explicit.isNotEmpty) {
        // The user pointed at a path: saying "not installed" would send them
        // looking for a problem they have already solved once.
        _installHint = HerdrAppInstallHint(
          title: 'Herdr App 路径无效',
          message: '设置里指定的路径不能执行：$explicit。改回自动查找或换一个路径。',
          resolvedPath: explicit,
        );
        _state.value = HarnessHostState.unsupported;
        return null;
      }
      // Silent degradation: a missing Herdr App is normal on machines that
      // only have the TUI (or vice versa). No popup, just the unsupported
      // state with guidance text for the surfaces that ask for it.
      _installHint = HerdrAppInstallHint(
        title: kIsWeb ? '此平台不支持 Herdr App' : '未安装 Herdr App',
        message: kIsWeb
            ? '网页版拿不到本机的 Herdr App 进程，请用桌面版客户端。'
            : '没有找到 herdr-core。安装后刷新即可管理 Herdr App 终端。',
      );
      _state.value = HarnessHostState.unsupported;
      return null;
    }
    final runner = _runner!;
    final cli = HerdrAppCli(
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
      final running = await cli.serverRunning();
      if (_disposed) return null;
      _cli = cli;
      _version = version;
      if (!running) {
        _lastError = 'Herdr App 服务未运行。请在电脑上打开一次 Herdr App。';
        _state.value = HarnessHostState.offline;
        _installHint = HerdrAppInstallHint(
          title: 'Herdr App 服务未运行',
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
      _lastError = error.message;
      _installHint = HerdrAppInstallHint(
        title: 'Herdr App 无法使用',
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
        // 面板隐藏：不刷新、不 `wait`，只等一个唤醒信号（恢复或释放）。
        final wake = _wake = Completer<void>();
        await wake.future;
        if (identical(_wake, wake)) _wake = null;
        continue;
      }
      // The loop owns the host's liveness: one unexpected error must never
      // stop it while the host still claims to be online.
      try {
        await _refresh();
      } catch (error) {
        _lastError = '$error';
      }
      if (_disposed) return;
      if (!_sessionsEnabled) continue;
      final busy = <HerdrAppTerminalInfo>[
        for (final terminal in _terminals.values)
          if (terminal.state == HerdrAppTerminalState.live &&
              terminal.status == HerdrAppTerminalStatus.working)
            terminal,
      ];
      if (busy.isEmpty) {
        await _sleep(idleRefresh);
      } else {
        await _waitForBusy(busy);
      }
    }
  }

  /// 停/开 Herdr App 的会话刷新循环。订阅还在、已读列表不清空，只是面板隐藏
  /// 时不再刷新、不再 `wait`（每个等待都是一个 CLI 进程）；回前台立即补一次
  /// 刷新。
  @override
  void setSessionsEnabled(bool enabled) {
    if (_disposed || _sessionsEnabled == enabled) return;
    _sessionsEnabled = enabled;
    if (enabled) {
      final wake = _wake;
      if (wake != null && !wake.isCompleted) wake.complete();
    }
  }

  /// Blocks until one busy terminal leaves `working` (or the budget expires).
  ///
  /// Exactly one `wait` runs at a time: racing N waits leaves N-1 orphan
  /// processes alive until their budget runs out, and each loop iteration
  /// would add another batch.
  Future<void> _waitForBusy(List<HerdrAppTerminalInfo> busy) async {
    final cli = _cli;
    if (cli == null) {
      await _sleep(idleRefresh);
      return;
    }
    if (busy.isEmpty) return;
    await _waitQuietly(cli, busy.first);
  }

  /// One long wait that must never break the loop: a timeout, a closed
  /// terminal or a transient CLI failure all mean "refresh and try again".
  Future<void> _waitQuietly(
    HerdrAppCli cli,
    HerdrAppTerminalInfo terminal,
  ) async {
    final started = Stopwatch()..start();
    try {
      await cli.waitTerminal(terminal.address, budget: waitBudget);
    } on HerdrException {
      // Expected: the budget expired, or the terminal went away.
    }
    // A wait that came back immediately must not turn the loop into a busy
    // spin: sleep the rest of the floor before the next attempt.
    final elapsed = started.elapsed;
    if (elapsed < waitFloor) await _sleep(waitFloor - elapsed);
  }

  Future<void> _sleep(Duration duration) async {
    if (_disposed) return;
    final wake = _wake = Completer<void>();
    final tick = Completer<void>();
    final timer = Timer(duration, () {
      if (!tick.isCompleted) tick.complete();
    });
    await Future.any<void>(<Future<void>>[tick.future, wake.future]);
    timer.cancel();
    if (identical(_wake, wake)) _wake = null;
  }

  Future<void> _refresh() {
    // A user-triggered refresh can land while the loop is already reading;
    // share the in-flight read instead of spawning a second `ls`.
    return _refreshing ??= _refreshOnce().whenComplete(() {
      _refreshing = null;
    });
  }

  Future<void> _refreshOnce() async {
    final cli = await _ensureInitialized();
    if (cli == null || _disposed) return;
    try {
      final list = await cli.terminals();
      if (_disposed) return;
      _terminals
        ..clear()
        ..addEntries(
          list.terminals.map(
            (terminal) =>
                MapEntry<String, HerdrAppTerminalInfo>(
                  terminal.address,
                  terminal,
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
      } else {
        _state.value = HarnessHostState.offline;
      }
    } catch (error) {
      // A parse surprise is not a reason to kill the refresh loop: report it
      // and keep the last known list.
      if (_disposed) return;
      _lastError = '$error';
    }
  }

  void _emit() {
    if (_disposed) return;
    final infos = <HarnessSessionInfo>[
      for (final terminal in _terminals.values)
        terminal.toSessionInfo(hostId: id),
    ];
    // The server's sequence is authoritative; status/title sorting changes
    // topology.
    _latest = List<HarnessSessionInfo>.unmodifiable(infos);
    for (final entry in _handles.entries.toList()) {
      final terminal = _terminals[entry.key];
      if (terminal == null) {
        entry.value.markExited();
      } else {
        entry.value.update(terminal);
      }
    }
    for (final handle in _viewHandles.toList()) {
      final terminal = _terminals[handle.terminalInfo.address];
      if (terminal == null) {
        handle.markExited();
      } else {
        handle.update(terminal);
      }
    }
    if (!_sessions.isClosed) _sessions.add(_latest);
  }

  // -------------------------------------------------------------------------
  // Terminal creation
  // -------------------------------------------------------------------------

  HerdrTerminal _createTerminal(
    HerdrAppTerminalInfo terminal, {
    bool independent = false,
  }) {
    final cli = _cli!;
    return HerdrSnapshotTerminal(
      readPane: () async {
        if (independent) await _validateBinding(cli, terminal);
        return cli.readTerminal(terminal.address);
      },
      sendText: (text) async {
        if (independent) await _validateBinding(cli, terminal);
        await cli.sendText(terminal.address, text);
      },
      sendKeys: (keys) async {
        if (independent) await _validateBinding(cli, terminal);
        await cli.sendKeys(terminal.address, keys);
      },
      startOnListen: independent,
      onError: (error) {
        _lastError = error is HerdrException ? error.message : '$error';
      },
    )..startIfNeeded(independent: independent);
  }
}

/// One open Herdr App terminal view.
///
/// The handle owns the snapshot terminal and translates the contract verbs
/// onto herdr-core commands. It never approves anything: the Herdr App has no
/// approval API, so an agent waiting on a dialog is answered in the terminal
/// itself.
class HerdrAppSessionHandle implements HarnessSessionHandle {
  HerdrAppSessionHandle({
    required HerdrAppCli cli,
    required HerdrAppTerminalInfo terminalInfo,
    required HerdrTerminal channel,
    required Future<void> Function() onChanged,
    required Future<void> Function(HerdrAppSessionHandle handle) onDetached,
    this.hostId = 'herdr_app',
    this.exactTarget = false,
    this.validateBinding,
  }) : _cli = cli,
       _terminalInfo = terminalInfo,
       _channel = channel,
       _onChanged = onChanged,
       _onDetached = onDetached,
       _status = ValueNotifier<HarnessSessionStatus>(
         harnessStatusForHerdrApp(terminalInfo.state, terminalInfo.status),
       );

  final HerdrAppCli _cli;
  final HerdrTerminal _channel;
  final Future<void> Function() _onChanged;
  final Future<void> Function(HerdrAppSessionHandle handle) _onDetached;
  final ValueNotifier<HarnessSessionStatus> _status;

  /// Host id stamped into [HarnessSessionInfo].
  final String hostId;
  final bool exactTarget;
  final Future<void> Function()? validateBinding;
  bool _bindingChanged = false;

  HerdrAppTerminalInfo _terminalInfo;
  HarnessSessionInfo? _info;
  bool _detached = false;
  bool _stopped = false;
  bool _statusDisposed = false;

  HerdrAppTerminalInfo get terminalInfo => _terminalInfo;

  /// Whether this handle is finished (stopped or released). The host drops
  /// such a handle instead of handing a dead terminal to the next caller.
  bool get isEnded => _stopped || _detached || _bindingChanged;

  @override
  HarnessSessionInfo get info => _info ??= _terminalInfo.toSessionInfo(
    hostId: hostId,
  );

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  /// No structured transcript: the exact local readers only bind Herdr TUI
  /// pane sessions, so this view is terminal-only.
  @override
  Stream<TranscriptEvent>? get transcript => null;

  @override
  HarnessTerminalChannel? get terminal => isEnded ? null : _channel;

  /// Applies a fresher row from `herdr-core ls`.
  void update(HerdrAppTerminalInfo terminal) {
    // A stopped or detached view keeps its terminal status: the server can
    // still list the terminal until its retention expires, and reviving the
    // status would resurrect a view the user already closed.
    if (isEnded) return;
    if (_terminalInfo.agent != terminal.agent ||
        (_terminalInfo.state == HerdrAppTerminalState.live) !=
            (terminal.state == HerdrAppTerminalState.live)) {
      _bindingChanged = true;
      markExited();
      return;
    }
    _terminalInfo = terminal;
    _info = terminal.toSessionInfo(hostId: hostId);
    if (!_statusDisposed) {
      _status.value = harnessStatusForHerdrApp(terminal.state, terminal.status);
    }
  }

  /// Marks the terminal as gone (killed outside Studio).
  void markExited() {
    _bindingChanged = true;
    unawaited(_channel.close());
    if (!_statusDisposed) _status.value = HarnessSessionStatus.exited;
  }

  @override
  Future<void> sendPrompt(String text) async {
    if (text.trim().isEmpty) return;
    if (_detached || _stopped || _bindingChanged) {
      throw StateError('Herdr App view is no longer active');
    }
    await validateBinding?.call();
    if (_detached || _stopped || _bindingChanged) {
      throw StateError('Herdr App view is no longer active');
    }
    // A rejected submission is reported, never retried: the server may
    // already have written part of the input.
    await _cli.sendText(_terminalInfo.address, text);
    unawaited(_onChanged());
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    // Approvals are not representable here. Answering with keys would guess
    // which dialog is on screen, which is exactly how a wrong choice gets
    // applied silently.
    throw UnsupportedError('Herdr App 会话没有结构化审批，请在终端中直接回答。');
  }

  /// Releases the view only: the terminal and its agent keep running.
  @override
  Future<void> detach() async {
    if (_detached) return;
    _detached = true;
    try {
      await _channel.close();
    } finally {
      await _onDetached(this);
    }
  }

  /// Ends the session by killing its terminal. Callers confirm first.
  @override
  Future<void> stop() async {
    if (_stopped) return;
    if (_detached || _bindingChanged) {
      throw StateError('Herdr App view is no longer active');
    }
    await validateBinding?.call();
    if (_detached || _bindingChanged) {
      throw StateError('Herdr App view is no longer active');
    }
    await _cli.killTerminal(_terminalInfo.address);
    _stopped = true;
    try {
      await _channel.close();
    } finally {
      if (!_statusDisposed) _status.value = HarnessSessionStatus.exited;
    }
    unawaited(_onChanged());
  }

  /// Releases the view without waiting: the terminal keeps running.
  Future<void> dispose() async {
    if (_statusDisposed) return;
    _statusDisposed = true;
    try {
      if (!_detached) {
        _detached = true;
        await _channel.close();
      }
    } finally {
      _status.dispose();
    }
  }
}
