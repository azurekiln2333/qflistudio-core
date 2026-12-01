/// 本机 harness 主机。
///
/// 桌面版把 Studio 自己启动的 PTY 会话和历史日志会话合成一个列表。手机、
/// Web 与鸿蒙没有本机 PTY，状态为 [HarnessHostState.unsupported]，界面只
/// 显示已绑定电脑与内置 Agent。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../agent_ui/models/agent_session_identity.dart';
import '../harness_host.dart';
import 'exact_local_transcript.dart';
import 'live_log_follower.dart';
import 'log_reader_factory.dart';
import 'provider_registry.dart';
import 'pty_process.dart';
import 'studio_mux.dart';
import 'transcript_log_reader.dart';

/// 一条日志会话的缓存项。
class _LogEntry {
  _LogEntry({required this.reader, required this.ref, required this.status});

  final TranscriptLogReader reader;
  final LogSessionRef ref;
  final HarnessSessionStatus status;

  HarnessSessionInfo get info => HarnessSessionInfo(
    id: ref.id,
    hostId: LocalHarnessHost.hostId,
    providerId: ref.providerId,
    title: ref.displayTitle,
    cwd: ref.workingDirectory,
    status: status,
    capabilities: const <HarnessCapability>{HarnessCapability.transcript},
    updatedAt: ref.updatedAt,
    sourceRef: ref.filePath,
    source:
        ref.source ??
        HarnessSessionSource(
          agent: ref.providerId,
          kind: 'file',
          source: 'local',
          value: ref.filePath,
        ),
  );
}

/// 本机终端会话句柄。
class _LiveSessionHandle implements HarnessSessionHandle {
  _LiveSessionHandle(
    this._session, {
    LiveLogFollower? follower,
    bool? hasTranscript,
    Future<void> Function(_LiveSessionHandle handle)? onRelease,
  }) : _follower = follower,
       _hasTranscript = hasTranscript ?? follower != null,
       _onRelease = onRelease;

  final MuxSession _session;

  /// 有可用日志时提供结构化对话，否则只有终端。
  LiveLogFollower? _follower;

  /// 这个会话是否有结构化对话（与当前是否挂着跟随器无关）。
  final bool _hasTranscript;
  final Future<void> Function(_LiveSessionHandle handle)? _onRelease;
  bool _detached = false;

  /// 重新接上一个跟随器（重新打开会话时由宿主建立）。
  void attachFollower(LiveLogFollower follower) {
    if (_detached) return;
    _follower = follower;
  }

  @override
  HarnessSessionInfo get info => HarnessSessionInfo(
    id: _session.id,
    hostId: LocalHarnessHost.hostId,
    providerId: _session.providerId,
    title: _session.title,
    cwd: _session.workingDirectory.isEmpty ? null : _session.workingDirectory,
    status: _session.status.value,
    capabilities: !_hasTranscript
        ? const <HarnessCapability>{
            HarnessCapability.terminal,
            HarnessCapability.prompt,
            HarnessCapability.stop,
          }
        : const <HarnessCapability>{
            HarnessCapability.terminal,
            HarnessCapability.transcript,
            HarnessCapability.prompt,
            HarnessCapability.stop,
          },
    updatedAt: _session.startedAt,
    sourceRef: _session.id,
  );

  @override
  ValueListenable<HarnessSessionStatus> get status => _session.status;

  @override
  Stream<TranscriptEvent>? get transcript => _follower?.events;

  @override
  HarnessTerminalChannel? get terminal => _session;

  @override
  Future<void> sendPrompt(String text) async {
    if (_detached) return;
    _session.sendLine(text);
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    if (_detached) return;
    // 终端 harness 的审批在 TUI 内完成，回复等于输入一行。
    _session.sendLine(reply.text ?? reply.choice);
  }

  /// 只释放视图。会话由 [StudioMux] 持有，进程继续运行。
  @override
  Future<void> detach() async {
    if (_detached) return;
    _detached = true;
    await _onRelease?.call(this);
  }

  @override
  Future<void> stop() async {
    // detach 只释放视图；stop 无论如何都必须结束会话，所以不能因为已经
    // detach 过就变成空操作。
    if (!_detached) {
      _detached = true;
      await _onRelease?.call(this);
    }
    await _session.stop();
  }
}

/// 历史日志会话句柄。只读，不能发送提示词。
class _LogSessionHandle implements HarnessSessionHandle {
  _LogSessionHandle(
    this._entry, {
    Future<void> Function(_LogSessionHandle handle)? onRelease,
  }) : _onRelease = onRelease,
       _status = ValueNotifier<HarnessSessionStatus>(_entry.status);

  final _LogEntry _entry;
  final Future<void> Function(_LogSessionHandle handle)? _onRelease;
  final ValueNotifier<HarnessSessionStatus> _status;
  StreamController<TranscriptEvent>? _controller;
  bool _released = false;

  /// 刷新时更新列表推断出的状态。
  void updateStatus(HarnessSessionStatus status) {
    if (_released) return;
    _status.value = status;
  }

  @override
  HarnessSessionInfo get info => _entry.info;

  @override
  ValueListenable<HarnessSessionStatus> get status => _status;

  @override
  Stream<TranscriptEvent>? get transcript {
    _controller ??= _createController();
    return _controller!.stream;
  }

  StreamController<TranscriptEvent> _createController() {
    late final StreamController<TranscriptEvent> controller;
    controller = StreamController<TranscriptEvent>(
      onListen: () => unawaited(_pump(controller)),
      // 取消订阅就释放，避免把整窗事件缓冲在没有接收方的 controller 里；
      // 也保证同一个句柄不会因为二次订阅而抛“已经监听过”。
      onCancel: () => unawaited(controller.close()),
    );
    return controller;
  }

  Future<void> _pump(StreamController<TranscriptEvent> controller) async {
    try {
      final events = await _entry.reader.read(_entry.ref.filePath);
      for (final event in events) {
        if (controller.isClosed) return;
        controller.add(event);
      }
    } on Object {
      // 读盘失败不能把流憋死：订阅方 `await transcript.toList()` 等的是
      // done，控制器不关就永远不会返回。错误本身不给界面看（日志内容不进
      // 诊断），调用方看到的是“这个历史会话没有事件”。
    } finally {
      if (!controller.isClosed) await controller.close();
    }
  }

  @override
  HarnessTerminalChannel? get terminal => null;

  @override
  Future<void> sendPrompt(String text) async {
    throw UnsupportedError('历史会话只读，不能发送提示词');
  }

  @override
  Future<void> reply(HarnessReply reply) async {
    throw UnsupportedError('历史会话只读，不能回复');
  }

  @override
  Future<void> detach() async {
    final controller = _controller;
    _controller = null;
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
    if (_released) return;
    _released = true;
    await _onRelease?.call(this);
  }

  @override
  Future<void> stop() async {
    throw UnsupportedError('历史会话已经结束');
  }
}

/// A tracked read-only lease. Its release never reaches a cached handle.
class _LocalTranscriptView implements LocalTranscriptSessionHandle {
  _LocalTranscriptView(this._lease, this._onRelease);

  final LocalTranscriptSessionHandle _lease;
  final void Function(HarnessSessionHandle) _onRelease;
  bool _released = false;

  @override
  HarnessSessionInfo get info => _lease.info;
  @override
  ValueListenable<HarnessSessionStatus> get status => _lease.status;
  @override
  AgentSessionIdentity get sessionIdentity => _lease.sessionIdentity;
  @override
  Stream<TranscriptEvent>? get transcript => _lease.transcript;
  @override
  HarnessTerminalChannel? get terminal => null;
  @override
  bool get hasEarlier => _lease.hasEarlier;
  @override
  String? get beforeCursor => _lease.beforeCursor;
  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) => _lease.readTranscriptPage(limit: limit, beforeCursor: beforeCursor);
  @override
  Future<HarnessTranscriptPage> loadEarlier() => _lease.loadEarlier();
  @override
  void setViewActive(bool active) => _lease.setViewActive(active);
  @override
  Future<void> sendPrompt(String text) => _lease.sendPrompt(text);
  @override
  Future<void> reply(HarnessReply reply) => _lease.reply(reply);
  @override
  Future<void> stop() => _lease.stop();
  @override
  Future<void> detach() async {
    if (_released) return;
    _released = true;
    try {
      await _lease.detach();
    } finally {
      _onRelease(this);
    }
  }
}

/// An independent view of an existing mux process. Discovery, when needed for
/// a Studio-launched PTY, belongs only to this view. Once a file is known, all
/// page/live reads use a private exact lease instead of the editor's follower.
class _LiveSessionView extends _LiveSessionHandle
    implements
        HarnessBoundSessionHandle,
        HarnessPagedTranscriptHandle,
        HarnessSessionActivityHandle {
  _LiveSessionView(
    MuxSession session, {
    required bool hasTranscript,
    required LiveLogFollower? Function() createFollower,
    LiveLogFollower? knownFollower,
    Future<void> Function(_LiveSessionHandle handle)? onRelease,
  }) : _createFollower = createFollower,
       _knownFollower = knownFollower,
       super(session, hasTranscript: hasTranscript, onRelease: onRelease);

  final LiveLogFollower? Function() _createFollower;
  LiveLogFollower? _knownFollower;
  LiveLogFollower? _discovery;
  ExactLocalTranscriptLease? _lease;
  Future<ExactLocalTranscriptLease?>? _binding;
  StreamController<TranscriptEvent>? _viewEvents;
  StreamSubscription<TranscriptEvent>? _subscription;
  Timer? _discoveryTimer;
  int _viewGeneration = 0;
  bool _active = true;
  bool _paused = false;
  bool _released = false;

  @override
  AgentSessionIdentity get sessionIdentity => AgentSessionIdentity(
    hostId: LocalHarnessHost.hostId,
    providerId: _session.providerId,
    sessionId: _session.id,
    sourceKind: 'pty',
    sourceRef: _session.id,
  );

  @override
  Stream<TranscriptEvent>? get transcript {
    if (!_hasTranscript) return null;
    if (_released) return const Stream<TranscriptEvent>.empty();
    return (_viewEvents ??= StreamController<TranscriptEvent>(
      onListen: _resume,
      onPause: () {
        _paused = true;
        _suspend();
      },
      onResume: () {
        _paused = false;
        _resume();
      },
      onCancel: _suspend,
    )).stream;
  }

  @override
  HarnessTerminalChannel? get terminal => _released ? null : super.terminal;

  bool get _visible => !_released && _active && !_paused;
  bool get _following => _visible && (_viewEvents?.hasListener ?? false);

  Future<ExactLocalTranscriptLease?> _ensureLease() {
    if (_released) {
      return Future.error(StateError('Local view has been released.'));
    }
    final lease = _lease;
    if (lease != null) return Future.value(lease);
    if (!_hasTranscript || !_visible) return Future.value(null);
    return _binding ??= Future<ExactLocalTranscriptLease?>.microtask(_bind);
  }

  Future<ExactLocalTranscriptLease?> _bind() async {
    final generation = _viewGeneration;
    try {
      if (!_visible) return null;
      var follower = _knownFollower;
      var path = follower?.logPath;
      if (path == null) {
        follower = _discovery ??= _createFollower();
        // Discovery is legacy PTY binding only, never an exact-source fallback.
        // This private follower has no timer: only a visible view requests a
        // bounded poll. The terminal itself opened before any log I/O.
        await follower?.poll();
        path = follower?.logPath;
      }
      if (_released ||
          !_visible ||
          generation != _viewGeneration ||
          path == null ||
          follower == null) {
        _scheduleDiscovery();
        return null;
      }
      final source = HarnessSessionSource(
        agent: _session.providerId,
        kind: 'file',
        source: 'local',
        value: path,
      );
      final reader = createLogReader(
        providerId: follower.reader.providerId,
        format: follower.reader.format,
        rootPath: File(path).parent.path,
        source: source,
      );
      if (reader == null) {
        throw StateError('The local transcript format has no reader.');
      }
      final lease = ExactLocalTranscriptLease(
        reader: reader,
        source: source,
        filePath: path,
        info: info,
      );
      _lease = lease;
      _knownFollower = null;
      _discoveryTimer?.cancel();
      _discoveryTimer = null;
      final discovery = _discovery;
      _discovery = null;
      if (discovery != null) unawaited(discovery.stop());
      lease.setViewActive(_following);
      _connectStream();
      return lease;
    } finally {
      _binding = null;
      if (!_following && _lease == null) _suspend();
    }
  }

  void _connectStream() {
    final lease = _lease;
    if (!_following || lease == null || _subscription != null) return;
    _subscription = lease.transcript.listen(
      (event) {
        if (!_released) _viewEvents?.add(event);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (!_released) _viewEvents?.addError(error, stackTrace);
      },
      onDone: () {
        if (!_released) {
          final events = _viewEvents;
          if (events != null && !events.isClosed) unawaited(events.close());
        }
      },
    );
  }

  void _scheduleDiscovery() {
    if (!_following || _discoveryTimer != null || _lease != null) return;
    _discoveryTimer = Timer(const Duration(seconds: 2), () {
      _discoveryTimer = null;
      _resume();
    });
  }

  void _resume() {
    if (!_following) return;
    _lease?.setViewActive(true);
    _connectStream();
    unawaited(_tryBind());
  }

  Future<void> _tryBind() async {
    try {
      await _ensureLease();
    } on Object catch (error, stackTrace) {
      if (!_released) _viewEvents?.addError(error, stackTrace);
    } finally {
      _scheduleDiscovery();
    }
  }

  void _suspend() {
    _viewGeneration++;
    _discoveryTimer?.cancel();
    _discoveryTimer = null;
    _lease?.setViewActive(false);
    final discovery = _discovery;
    _discovery = null;
    if (discovery != null) unawaited(discovery.stop());
  }

  @override
  void setViewActive(bool active) {
    if (_released) return;
    _active = active;
    if (active) {
      _resume();
    } else {
      _suspend();
    }
  }

  @override
  bool get hasEarlier => _lease?.hasEarlier ?? false;
  @override
  String? get beforeCursor => _lease?.beforeCursor;
  @override
  Future<HarnessTranscriptPage> readTranscriptPage({
    int limit = 80,
    String? beforeCursor,
  }) async {
    if (limit < 1 || limit > 200) {
      throw RangeError.range(limit, 1, 200, 'limit');
    }
    final lease = await _ensureLease();
    if (_released) throw StateError('Local view has been released.');
    if (lease == null) {
      if (beforeCursor != null) {
        throw const FormatException('No bound local transcript.');
      }
      return const HarnessTranscriptPage(events: <TranscriptEvent>[]);
    }
    return lease.readTranscriptPage(limit: limit, beforeCursor: beforeCursor);
  }

  @override
  Future<HarnessTranscriptPage> loadEarlier() async {
    final lease = await _ensureLease();
    if (_released) throw StateError('Local view has been released.');
    if (lease == null) {
      return const HarnessTranscriptPage(events: <TranscriptEvent>[]);
    }
    return lease.loadEarlier();
  }

  @override
  Future<void> detach() async {
    if (_released) return;
    _released = true;
    _suspend();
    await super.detach();
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    await _lease?.detach();
    final events = _viewEvents;
    if (events != null && !events.isClosed) unawaited(events.close());
  }

  @override
  Future<void> stop() async {
    try {
      await super.stop();
    } finally {
      await detach();
    }
  }
}

/// 本机主机实现。
class LocalHarnessHost implements HarnessHost, HarnessSessionViewHost {
  LocalHarnessHost({
    ProviderRegistry? registry,
    StudioMux? mux,
    PtyLauncher? launcher,
    bool? supported,
    this.logRefreshInterval = const Duration(seconds: 20),
    this.maxLogSessions = 24,
    this.maxSessionEntries = 80,
  }) : _registry = registry ?? ProviderRegistry(),
       _mux = mux,
       _launcher = launcher ?? createPtyLauncher(),
       _ownsLauncher = launcher == null,
       _supported = supported ?? _platformSupportsLocalSessions() {
    if (!_supported) _state.value = HarnessHostState.unsupported;
  }

  /// 主机 id；界面用它区分本机与其他主机。
  static const String hostId = 'local';

  /// 历史会话刷新间隔。不做高频轮询。
  final Duration logRefreshInterval;

  /// 每个 provider 最多列出的历史会话数。
  final int maxLogSessions;

  /// 列表最多显示的会话数。
  final int maxSessionEntries;

  final ProviderRegistry _registry;
  final PtyLauncher _launcher;
  final bool _ownsLauncher;
  final bool _supported;
  final ValueNotifier<HarnessHostState> _state =
      ValueNotifier<HarnessHostState>(HarnessHostState.offline);
  final StreamController<List<HarnessSessionInfo>> _sessions =
      StreamController<List<HarnessSessionInfo>>.broadcast();
  final Map<String, _LogEntry> _logEntries = <String, _LogEntry>{};
  final Map<String, LiveLogFollower> _followers = <String, LiveLogFollower>{};
  final Map<String, _LiveSessionHandle> _liveHandles =
      <String, _LiveSessionHandle>{};
  final Map<String, _LogSessionHandle> _logHandles =
      <String, _LogSessionHandle>{};
  final Set<HarnessSessionHandle> _viewHandles = <HarnessSessionHandle>{};

  List<HarnessSessionInfo> _latest = const <HarnessSessionInfo>[];

  StudioMux? _mux;
  StreamSubscription<MuxEvent>? _muxEvents;
  Timer? _refreshTimer;
  Future<void>? _starting;
  bool _watching = false;
  bool _disposed = false;

  @override
  String get id => hostId;

  @override
  String get label => '本机';

  @override
  HarnessHostKind get kind => HarnessHostKind.local;

  @override
  ValueListenable<HarnessHostState> get state => _state;

  /// 当前平台能否启动本机会话。
  bool get isSupported => _supported;

  /// PTY 后端名，供设置页诊断。
  String get ptyStrategy => _launcher.strategy;

  /// 子进程是否看到真实终端。
  bool get allocatesTerminal => _launcher.allocatesTerminal;

  /// 提供方加载诊断。
  List<String> get warnings => _registry.warnings;

  /// 日志读取诊断。
  List<String> get logWarnings => _logWarnings;
  final List<String> _logWarnings = <String>[];

  @override
  Stream<List<HarnessSessionInfo>> watchSessions() {
    unawaited(_beginWatching());
    // 每个订阅者先拿一帧当前快照：广播流不重放，晚挂载的页面否则要等到
    // 下一次刷新（最长 logRefreshInterval）才有内容。
    return Stream.multi((MultiStreamController<List<HarnessSessionInfo>> c) {
      c.add(_latest);
      final subscription = _sessions.stream.listen(
        c.add,
        onError: c.addError,
        onDone: c.close,
      );
      c.onCancel = subscription.cancel;
    });
  }

  @override
  Future<List<HarnessProviderInfo>> providers() async {
    await _ensureStarted();
    return _registry.infosFor(allocatesTerminal: _launcher.allocatesTerminal);
  }

  @override
  Future<HarnessSessionHandle> open(String sessionId) async {
    await _ensureStarted();
    final live = _mux?.sessionFor(sessionId);
    if (live != null) {
      final cached = _liveHandles[sessionId];
      if (cached != null) return cached;
      var follower = _followers[sessionId];
      if (follower == null) {
        // 上次 detach 关掉了跟随器；重新建一个，since 用会话启动时刻，
        // 因此仍能找回同一个日志文件并补齐已有事件。
        follower = _startFollower(
          live.providerId,
          live.workingDirectory,
          since: live.startedAt,
        );
        if (follower != null) _followers[sessionId] = follower;
      }
      late final _LiveSessionHandle handle;
      handle = _LiveSessionHandle(
        live,
        follower: follower,
        onRelease: (released) async {
          if (!identical(_liveHandles[sessionId], released)) return;
          _liveHandles.remove(sessionId);
          await _followers.remove(sessionId)?.stop();
        },
      );
      _liveHandles[sessionId] = handle;
      return handle;
    }
    await refreshLogSessions();
    final entry = _logEntries[sessionId];
    if (entry == null) {
      throw StateError('会话不存在：$sessionId');
    }
    final cached = _logHandles[sessionId];
    if (cached != null) return cached;
    late final _LogSessionHandle handle;
    handle = _LogSessionHandle(
      entry,
      onRelease: (released) async {
        if (identical(_logHandles[sessionId], released)) {
          _logHandles.remove(sessionId);
        }
      },
    );
    _logHandles[sessionId] = handle;
    return handle;
  }

  /// Opens a fresh lease without returning or releasing a legacy cached view.
  @override
  Future<HarnessSessionHandle> openView(String sessionId) async {
    if (_disposed) throw StateError('Local host has been disposed.');
    await _ensureStarted();
    if (_disposed) throw StateError('Local host has been disposed.');
    final live = _mux?.sessionFor(sessionId);
    if (live != null) {
      final handle = _LiveSessionView(
        live,
        hasTranscript: _hasTranscriptProvider(live.providerId),
        knownFollower: _followers[sessionId],
        createFollower: () => _startFollower(
          live.providerId,
          live.workingDirectory,
          since: live.startedAt,
          start: false,
        ),
        onRelease: (released) async {
          _viewHandles.remove(released);
        },
      );
      _viewHandles.add(handle);
      return handle;
    }
    var entry = _logEntries[sessionId];
    if (entry == null) {
      await refreshLogSessions();
      entry = _logEntries[sessionId];
    }
    if (_disposed) throw StateError('Local host has been disposed.');
    if (entry == null) throw StateError('会话不存在：$sessionId');
    final file = await File(entry.ref.filePath).open(mode: FileMode.read);
    await file.close();
    if (_disposed) throw StateError('Local host has been disposed.');
    final source = entry.info.source!;
    final reader = createLogReader(
      providerId: entry.reader.providerId,
      format: entry.reader.format,
      rootPath: File(entry.ref.filePath).parent.path,
      source: source,
    );
    if (reader == null) {
      throw StateError('The local transcript format has no reader.');
    }
    final lease = ExactLocalTranscriptLease(
      reader: reader,
      source: source,
      filePath: entry.ref.filePath,
      info: entry.info,
    );
    return _trackTranscript(lease);
  }

  /// Opens an externally supplied opaque binding. Unsupported sources return
  /// null; a supported source's resolution/read errors remain visible.
  Future<LocalTranscriptSessionHandle?> openExactSource(
    HarnessSessionSource source,
  ) async {
    if (_disposed) throw StateError('Local host has been disposed.');
    final lease = await openExactLocalTranscript(
      source: source,
      info: HarnessSessionInfo(
        id: AgentSessionIdentity(
          hostId: hostId,
          providerId: source.agent,
          sessionId: source.value,
          sourceKind: source.kind,
          sourceRef: source.source,
        ).key,
        hostId: hostId,
        providerId: source.agent,
        title: source.agent,
        status: HarnessSessionStatus.unknown,
        capabilities: const <HarnessCapability>{HarnessCapability.transcript},
        sourceRef: source.value,
        source: source,
      ),
    );
    if (_disposed) {
      await lease?.detach();
      throw StateError('Local host has been disposed.');
    }
    return lease == null ? null : _trackTranscript(lease);
  }

  LocalTranscriptSessionHandle _trackTranscript(
    LocalTranscriptSessionHandle lease,
  ) {
    final handle = _LocalTranscriptView(lease, (released) {
      _viewHandles.remove(released);
    });
    _viewHandles.add(handle);
    return handle;
  }

  @override
  Future<HarnessSessionHandle> launch(HarnessLaunchRequest request) async {
    if (!_supported) {
      throw UnsupportedError('当前平台没有本机终端会话');
    }
    await _ensureStarted();
    final provider = _registry.byId(request.providerId);
    if (provider == null) {
      throw ArgumentError.value(
        request.providerId,
        'providerId',
        '未知的 harness',
      );
    }
    if (!provider.available) {
      throw StateError('未安装 ${provider.spec.label}');
    }
    if (provider.spec.requiresTerminal && !_launcher.allocatesTerminal) {
      // 管道后端下全屏 TUI 无法工作；宁可拒绝，也不给一个假终端。
      throw StateError(
        '${provider.spec.label} 需要真实终端，当前后端（${_launcher.strategy}）只有管道',
      );
    }
    final cwd = request.cwd.trim();
    if (cwd.isEmpty || !Directory(cwd).existsSync()) {
      throw ArgumentError.value(request.cwd, 'cwd', '工作目录不存在');
    }
    final spec = provider.launchSpec;
    final mux = _mux;
    if (mux == null) throw StateError('本机会话管理器未就绪');
    final session = await mux.start(
      providerId: spec.id,
      executable: spec.executable,
      arguments: <String>[...spec.args, ...request.args],
      workingDirectory: cwd,
      environment: spec.environment.isEmpty ? null : spec.environment,
      title: request.title ?? spec.label,
    );
    final follower = _startFollower(spec.id, cwd, since: session.startedAt);
    if (follower != null) _followers[session.id] = follower;
    await _emitSessions();
    late final _LiveSessionHandle handle;
    handle = _LiveSessionHandle(
      session,
      follower: follower,
      onRelease: (released) async {
        if (!identical(_liveHandles[session.id], released)) return;
        _liveHandles.remove(session.id);
        await _followers.remove(session.id)?.stop();
      },
    );
    _liveHandles[session.id] = handle;
    return handle;
  }

  /// 为直播会话建立日志跟随；没有日志配置时返回 null。
  LiveLogFollower? _startFollower(
    String providerId,
    String cwd, {
    DateTime? since,
    bool start = true,
  }) {
    final format = _registry.byId(providerId)?.spec.logFormat;
    if (format == null) return null;
    final reader = createLogReader(
      providerId: providerId,
      format: format,
      rootPath: _registry.logDirectory(providerId),
    );
    if (reader == null) return null;
    final follower = LiveLogFollower(
      reader: reader,
      workingDirectory: cwd,
      since: since ?? DateTime.now(),
    );
    if (start) follower.start();
    return follower;
  }

  /// 重新读取日志目录。界面下拉刷新时调用。
  Future<void> refreshLogSessions() async {
    if (!_supported || _disposed) return;
    await _ensureStarted();
    _logWarnings.clear();
    final entries = <String, _LogEntry>{};
    for (final provider in _registry.resolved) {
      final spec = provider.spec;
      if (!spec.hasTranscript) continue;
      final reader = createLogReader(
        providerId: spec.id,
        format: spec.logFormat!,
        rootPath: _registry.logDirectory(spec.id),
      );
      if (reader == null) continue;
      try {
        final refs = await reader.listSessions(maxSessions: maxLogSessions);
        for (final ref in refs) {
          entries[ref.id] = _LogEntry(
            reader: reader,
            ref: ref,
            status: ref.status,
          );
        }
      } on FileSystemException catch (error) {
        _logWarnings.add('${spec.id}: ${error.message}');
      } on FormatException {
        _logWarnings.add('${spec.id}: 日志格式无法识别');
      }
    }
    _logEntries
      ..clear()
      ..addAll(entries);
    // 已打开的日志句柄跟着刷新状态，列表与详情不会各说各话。
    for (final entry in _logHandles.entries.toList()) {
      final fresh = _logEntries[entry.key];
      entry.value.updateStatus(fresh?.status ?? HarnessSessionStatus.exited);
    }
    await _emitSessions();
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    await _muxEvents?.cancel();
    _muxEvents = null;
    for (final handle in _viewHandles.toList()) {
      await handle.detach();
    }
    _viewHandles.clear();
    for (final follower in _followers.values) {
      await follower.stop();
    }
    _followers.clear();
    for (final handle in _liveHandles.values.toList()) {
      await handle.detach();
    }
    _liveHandles.clear();
    for (final handle in _logHandles.values.toList()) {
      await handle.detach();
    }
    _logHandles.clear();
    await _mux?.dispose();
    _mux = null;
    if (_ownsLauncher) await _launcher.dispose();
    _logEntries.clear();
    if (!_sessions.isClosed) await _sessions.close();
    _state.dispose();
  }

  Future<void> _beginWatching() async {
    if (_watching) {
      // 已有扫描在跑：只等启动完成，不重复扫日志目录。
      await _ensureStarted();
      if (_disposed) return;
      await _emitSessions();
      return;
    }
    _watching = true;
    await _ensureStarted();
    if (_disposed) return;
    _refreshTimer ??= Timer.periodic(
      logRefreshInterval,
      (Timer _) => unawaited(refreshLogSessions()),
    );
    await refreshLogSessions();
  }

  Future<void> _ensureStarted() {
    final starting = _starting;
    if (starting != null) return starting;
    return _starting = _start();
  }

  Future<void> _start() async {
    if (_disposed) return;
    if (!_supported) {
      _state.value = HarnessHostState.unsupported;
      // 订阅者仍会拿到一次空列表，界面因此不必区分“没有会话”与“未收到”。
      await _emitSessions();
      return;
    }
    _state.value = HarnessHostState.connecting;
    try {
      await _registry.load();
    } on Object {
      // 配置损坏不影响内置项；注册表保留诊断信息。
    }
    if (_disposed) return;
    final mux = _mux ??= StudioMux(launcher: _launcher);
    _muxEvents ??= mux.events.listen((MuxEvent event) {
      if (event.kind == MuxEventKind.exited) {
        // 会话结束后再读日志没有意义，释放轮询。
        final sessionId = event.session.id;
        unawaited(_followers.remove(sessionId)?.stop());
        _liveHandles.remove(sessionId);
      }
      unawaited(_emitSessions());
    });
    if (_disposed) return;
    _state.value = HarnessHostState.online;
    await _emitSessions();
  }

  Future<void> _emitSessions() async {
    if (_disposed || _sessions.isClosed) return;
    final infos = <HarnessSessionInfo>[];
    final mux = _mux;
    if (mux != null) {
      for (final session in mux.sessions) {
        infos.add(_sessionInfo(session));
      }
    }
    for (final entry in _logEntries.values) {
      infos.add(entry.info);
    }
    infos.sort((HarnessSessionInfo a, HarnessSessionInfo b) {
      final left = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final right = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return right.compareTo(left);
    });
    _latest = List<HarnessSessionInfo>.unmodifiable(
      infos.length > maxSessionEntries
          ? infos.sublist(0, maxSessionEntries)
          : infos,
    );
    _sessions.add(_latest);
  }

  /// 列表行不需要跟随器；能力集取决于 provider 是否配置了可读日志，而不是
  /// 此刻是否恰好有一个活着的跟随器（detach 后重开会重建）。
  HarnessSessionInfo _sessionInfo(MuxSession session) => _LiveSessionHandle(
    session,
    hasTranscript: _hasTranscriptProvider(session.providerId),
  ).info;

  /// 该 provider 是否配置了可读日志。
  bool _hasTranscriptProvider(String providerId) =>
      _registry.byId(providerId)?.spec.logFormat != null &&
      _registry.logDirectory(providerId) != null;

  static bool _platformSupportsLocalSessions() {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => true,
      _ => false,
    };
  }
}
