/// 本机 harness 主机。
///
/// 桌面版把 Studio 自己启动的 PTY 会话和历史日志会话合成一个列表。手机、
/// Web 与鸿蒙没有本机 PTY，状态为 [HarnessHostState.unsupported]，界面只
/// 显示已绑定电脑与内置 Agent。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../agent_ui/models/agent_session_identity.dart';
import '../../services/process_supervisor.dart';
import '../cli_tools/cli_tool_catalog.dart';
import '../cli_tools/cli_tool_resolver.dart';
import '../cli_tools/cli_tool_result.dart';
import '../cli_tools/cli_tool_spec.dart';
import '../cli_tools/cli_tool_store.dart';
import '../harness_host.dart';
import '../protocol/acp.dart';
import '../protocol/adapter_registry.dart';
import '../protocol/claude.dart';
import '../protocol/cli_agent_defs.dart';
import '../protocol/codex.dart';
import '../protocol/pi.dart';
import '../protocol/protocol_session_pool.dart';
import '../protocol/protocol_transport.dart';
import '../protocol/protocol_types.dart';
import 'exact_local_transcript.dart';
import 'harness_provider.dart';
import 'live_log_follower.dart';
import 'log_reader_factory.dart';
import 'pi_log_reader.dart';
import 'protocol_transcript.dart';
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

class _ProtocolEntry {
  _ProtocolEntry({
    required this.adapter,
    required this.reference,
    required this.executable,
    this.poolAdapter,
    this.createdArguments,
  });

  final AgentProtocolAdapter adapter;
  ProtocolSessionRef reference;
  final String executable;
  final AgentProtocolAdapter? poolAdapter;
  final List<String>? createdArguments;

  HarnessSessionInfo get info => HarnessSessionInfo(
    id: reference.identity.key,
    hostId: reference.identity.hostId,
    providerId: reference.providerId,
    title: reference.title,
    cwd: reference.cwd,
    status: HarnessSessionStatus.idle,
    capabilities: _protocolHarnessCapabilities(
      adapter.capabilities,
      resumable: adapter.capabilities.supports(
        ProtocolCapability.resumeSession,
      ),
    ),
    updatedAt: reference.updatedAt,
    sourceRef: reference.sourceRef ?? reference.sessionId,
    source: HarnessSessionSource(
      agent: reference.providerId,
      kind: reference.identity.sourceKind ?? 'protocol',
      source: 'protocol',
      value: reference.sessionId,
    ),
  );
}

class _ProtocolSelection {
  const _ProtocolSelection({
    required this.adapter,
    required this.executable,
    required this.version,
  });

  final AgentProtocolAdapter adapter;
  final String executable;
  final String? version;
}

Set<HarnessCapability> _protocolHarnessCapabilities(
  ProtocolCapabilities capabilities, {
  bool resumable = true,
}) => <HarnessCapability>{
  HarnessCapability.transcript,
  if (resumable && capabilities.supports(ProtocolCapability.sendPrompt))
    HarnessCapability.prompt,
  if (resumable && capabilities.supports(ProtocolCapability.interrupt))
    HarnessCapability.stop,
  if (resumable &&
      capabilities.supports(ProtocolCapability.respondToPermission))
    HarnessCapability.approve,
};

/// File inventory is read-only when no verified protocol was selected.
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
class LocalHarnessHost
    implements
        HarnessHost,
        HarnessSessionViewHost,
        HarnessSessionSubscriptionHost {
  LocalHarnessHost({
    ProviderRegistry? registry,
    StudioMux? mux,
    PtyLauncher? launcher,
    bool? supported,
    CliToolResolver? protocolResolver,
    AgentProtocolRegistry? protocolRegistry,
    ProtocolSessionPool? protocolSessionPool,
    ProtocolTransportFactory? protocolTransportFactory,
    CliToolStore? protocolToolStore,
    String? protocolWorkingDirectory,
    String? Function(String providerId)? protocolOverridePath,
    List<String> Function(String providerId, String sessionId)?
    protocolLaunchArguments,
    this.logRefreshInterval = const Duration(seconds: 20),
    this.resumeRefreshCooldown = const Duration(seconds: 5),
    this.resumeRefreshDelay = const Duration(milliseconds: 32),
    this.providerRefreshTimeout = const Duration(seconds: 15),
    this.maxConcurrentProviderScans = 4,
    DateTime Function()? clock,
    this.maxLogSessions = 24,
    this.maxSessionEntries = 80,
  }) : _registry = registry ?? ProviderRegistry(),
       _mux = mux,
       _launcher = launcher ?? createPtyLauncher(),
       _ownsLauncher = launcher == null,
       _now = clock ?? DateTime.now,
       _protocolPool = protocolSessionPool ?? SharedProtocolSessionPool(),
       _ownsProtocolPool = protocolSessionPool == null,
       _protocolLaunchArguments = protocolLaunchArguments,
       _protocolWorkingDirectory =
           protocolWorkingDirectory ?? Directory.current.path,
       _supported = supported ?? _platformSupportsLocalSessions() {
    _protocolResolver = _LocalProtocolResolver(
      delegate:
          protocolResolver ??
          LocalCliToolResolver(legacyProviders: JsonLegacyProviderSource()),
      store: protocolToolStore,
      overridePath: protocolOverridePath,
    );
    _ownsProtocolRegistry = protocolRegistry == null;
    if (protocolRegistry != null) {
      _protocolRegistry = protocolRegistry;
    } else {
      final transports =
          protocolTransportFactory ??
          SupervisedProtocolTransportFactory(
            supervisor: _protocolSupervisor = ProcessSupervisor(),
          );
      _protocolRegistry = _LocalProtocolRegistry(
        resolver: _protocolResolver,
        transports: transports,
        providers: _registry,
        workingDirectory: _protocolWorkingDirectory,
      );
    }
    if (!_supported) _state.value = HarnessHostState.unsupported;
  }

  /// 主机 id；界面用它区分本机与其他主机。
  static const String hostId = 'local';

  /// 历史会话刷新间隔。不做高频轮询。
  final Duration logRefreshInterval;

  /// 切回前台触发自动刷新的最小冷却时间；手动刷新不受此限制。
  final Duration resumeRefreshCooldown;

  /// 切回前台自动刷新的首帧延后时长，避免阻塞切页过渡帧。
  final Duration resumeRefreshDelay;

  /// 单个提供方在会话扫描阶段的最大等待时长。
  final Duration providerRefreshTimeout;

  /// 会话扫描时最多并发执行的提供方数量。
  final int maxConcurrentProviderScans;

  /// 每个 provider 最多列出的历史会话数。
  final int maxLogSessions;

  /// 列表最多显示的会话数。
  final int maxSessionEntries;

  final DateTime Function() _now;

  final ProviderRegistry _registry;
  final PtyLauncher _launcher;
  final bool _ownsLauncher;
  final bool _supported;
  late final CliToolResolver _protocolResolver;
  late final AgentProtocolRegistry _protocolRegistry;
  late final bool _ownsProtocolRegistry;
  ProcessSupervisor? _protocolSupervisor;
  final String _protocolWorkingDirectory;
  final ProtocolSessionPool _protocolPool;
  final bool _ownsProtocolPool;
  final List<String> Function(String providerId, String sessionId)?
  _protocolLaunchArguments;
  final ValueNotifier<HarnessHostState> _state =
      ValueNotifier<HarnessHostState>(HarnessHostState.offline);
  final StreamController<List<HarnessSessionInfo>> _sessions =
      StreamController<List<HarnessSessionInfo>>.broadcast();
  final Map<String, _LogEntry> _logEntries = <String, _LogEntry>{};
  final Map<String, _ProtocolEntry> _protocolEntries =
      <String, _ProtocolEntry>{};
  final Map<String, ProtocolTranscriptSessionHandle> _protocolHandles =
      <String, ProtocolTranscriptSessionHandle>{};
  final Set<String> _protocolProviders = <String>{};
  final Map<String, Future<ProtocolTranscriptSessionHandle>> _openingProtocols =
      <String, Future<ProtocolTranscriptSessionHandle>>{};
  final Map<String, Object> _protocolListErrors = <String, Object>{};

  final Map<String, LiveLogFollower> _followers = <String, LiveLogFollower>{};
  final Map<String, _LiveSessionHandle> _liveHandles =
      <String, _LiveSessionHandle>{};
  final Map<String, _LogSessionHandle> _logHandles =
      <String, _LogSessionHandle>{};
  final Set<HarnessSessionHandle> _viewHandles = <HarnessSessionHandle>{};
  final Set<Future<void>> _protocolOperations = <Future<void>>{};

  List<HarnessSessionInfo> _latest = const <HarnessSessionInfo>[];

  StudioMux? _mux;
  StreamSubscription<MuxEvent>? _muxEvents;
  Timer? _refreshTimer;
  Timer? _resumeRefreshTimer;
  DateTime? _lastRefreshAt;
  Future<void>? _starting;
  bool _watching = false;
  bool _disposed = false;
  bool _sessionsEnabled = true;
  Future<void>? _disposeFuture;
  Future<void>? _refreshingLogs;
  Future<void>? _queuedRefreshLogs;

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
    final result = <HarnessProviderInfo>[];
    for (final info in _registry.infosFor(
      allocatesTerminal: _launcher.allocatesTerminal,
    )) {
      try {
        final selection = await _selectProtocol(info.id);
        result.add(
          selection == null
              ? info
              : HarnessProviderInfo(
                  id: info.id,
                  label: info.label,
                  available: true,
                  executable: selection.executable,
                  builtIn: info.builtIn,
                ),
        );
      } on Object catch (error) {
        _protocolListErrors[info.id] = error;
        result.add(
          HarnessProviderInfo(
            id: info.id,
            label: info.label,
            available: false,
            executable: info.executable,
            builtIn: info.builtIn,
          ),
        );
      }
    }
    return result;
  }

  @override
  Future<HarnessSessionHandle> open(String sessionId) async {
    _ensureNotDisposed();
    await _ensureStarted();
    _ensureNotDisposed();
    final cachedProtocol = _protocolHandles[sessionId];
    if (cachedProtocol != null) return cachedProtocol;
    final knownProtocol = _protocolEntries[sessionId];
    if (knownProtocol != null)
      return _openProtocol(knownProtocol, cached: true);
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
    _ensureNotDisposed();
    final protocol = _protocolEntries[sessionId];
    if (protocol != null) return _openProtocol(protocol, cached: true);
    final entry = _logEntries[sessionId];
    if (entry == null) {
      throw StateError('会话不存在：$sessionId');
    }
    await _ensureFileTranscriptAllowed(entry.ref.providerId);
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
    var protocol = _protocolEntries[sessionId];
    var entry = _logEntries[sessionId];
    if (protocol == null && entry == null) {
      await refreshLogSessions();
      protocol = _protocolEntries[sessionId];
      entry = _logEntries[sessionId];
    }
    if (protocol != null) return _openProtocol(protocol, cached: false);
    if (_disposed) throw StateError('Local host has been disposed.');
    if (entry == null) throw StateError('会话不存在：$sessionId');
    await _ensureFileTranscriptAllowed(entry.ref.providerId);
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
    _ensureNotDisposed();
    await _ensureStarted();
    await _ensureFileTranscriptAllowed(source.agent);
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
    final cwd = request.cwd.trim();
    if (cwd.isEmpty || !Directory(cwd).existsSync()) {
      throw ArgumentError.value(request.cwd, 'cwd', '工作目录不存在');
    }
    final protocol = await _selectProtocol(request.providerId);
    if (protocol != null) {
      if (request.args.isNotEmpty) {
        throw UnsupportedError('Protocol launch arguments are adapter-owned.');
      }
      return _createProtocolSession(protocol, request, cwd);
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

  /// The original discovery error remains available without provider payloads.
  Map<String, Object> get protocolErrors =>
      Map<String, Object>.unmodifiable(_protocolListErrors);

  void _ensureNotDisposed() {
    if (_disposed) throw StateError('Local host has been disposed.');
  }

  Future<void> _ensureFileTranscriptAllowed(String providerId) async {
    _ensureNotDisposed();
    final selection = await _selectProtocol(providerId);
    _ensureNotDisposed();
    if (selection != null || _protocolProviders.contains(providerId)) {
      _protocolProviders.add(providerId);
      throw UnsupportedError(
        'Open this provider through its exact protocol session identity.',
      );
    }
  }

  Future<_ProtocolSelection?> _selectProtocol(String providerId) async {
    _ensureNotDisposed();
    final providerSpec = _registry.byId(providerId)?.spec;
    final def = builtInCliAgentDefFor(providerId);
    final isOwnedDefaultProtocolProvider =
        _ownsProtocolRegistry &&
        _isBuiltInProtocolProvider(providerId) &&
        providerSpec != null &&
        providerSpec.args.isEmpty &&
        providerSpec.environment.isEmpty &&
        def != null &&
        (!def.requiresLogDirectory || providerSpec.hasTranscript);
    if (isOwnedDefaultProtocolProvider) _protocolProviders.add(providerId);
    final toolId = CliToolId.fromId(providerId);
    if (toolId == null || toolId.id != providerId) return null;
    final spec = cliToolSpecFor(toolId);
    if (spec == null) return null;
    final result = await _protocolResolver.resolve(spec);
    _ensureNotDisposed();
    final executable = result.resolvedPath;
    if (result.status == CliDiscoveryStatus.invalidOverride ||
        result.status == CliDiscoveryStatus.notFound ||
        result.status == CliDiscoveryStatus.unsupportedPlatform ||
        executable == null ||
        executable.isEmpty) {
      if (result.status == CliDiscoveryStatus.invalidOverride ||
          _protocolProviders.contains(providerId)) {
        throw CliToolResolutionException(
          id: toolId,
          status: result.status,
          message: 'The selected protocol executable is unavailable.',
        );
      }
      return null;
    }
    final adapter = _protocolRegistry.adapterFor(
      providerId: providerId,
      executable: executable,
    );
    if (adapter == null) {
      if (_protocolProviders.contains(providerId)) {
        throw StateError('The selected protocol binding is unavailable.');
      }
      return null;
    }
    if (adapter.providerId != providerId) {
      throw StateError('Protocol adapter changed the requested provider.');
    }
    // Once a verified adapter has claimed this provider, later discovery,
    // listing, open, or resume failures remain protocol errors. They must not
    // reinterpret the same session identity as a file transcript or PTY.
    _protocolProviders.add(providerId);
    return _ProtocolSelection(
      adapter: adapter,
      executable: executable,
      version: result.version,
    );
  }

  Future<void> _refreshProtocolProvider(_ProtocolSelection selection) async {
    final adapter = selection.adapter;
    if (adapter is GlobalProtocolSessionListingAdapter) {
      _requireProtocolWorkingDirectory();
    }
    final capabilities = await adapter.initialize();
    _ensureNotDisposed();
    final limit = maxLogSessions.clamp(1, 200).toInt();
    final List<ProtocolSessionRef> references;
    if (adapter is ClaudeCodeProtocolAdapter) {
      // Claude's adapter can expose inventory as a convenience list; it is not
      // a wire list capability. Use all configured roots without a cwd filter.
      references = await _protocolInventory(adapter.providerId, limit);
    } else if (capabilities.supports(ProtocolCapability.listSessions)) {
      references = await _listProtocolSessions(adapter, limit);
    } else if (adapter is PiRpcAdapter) {
      // Pi's public adapter method is explicitly metadata inventory, not RPC.
      references = (await adapter.listSessions(cwd: '', limit: limit)).sessions;
    } else {
      references = await _protocolInventory(adapter.providerId, limit);
    }
    _ensureNotDisposed();
    final fresh = <String, _ProtocolEntry>{};
    for (final reference in references) {
      _validateProtocolReference(reference, adapter.providerId);
      final key = reference.identity.key;
      if (fresh.containsKey(key)) {
        throw const FormatException('Duplicate protocol session identity.');
      }
      fresh[key] = _ProtocolEntry(
        adapter: adapter,
        reference: reference,
        executable: selection.executable,
      );
    }
    _protocolEntries.removeWhere(
      (key, entry) =>
          entry.reference.providerId == adapter.providerId &&
          !_protocolHandles.containsKey(key) &&
          !_viewHandles.any((handle) => handle.info.id == key) &&
          !fresh.containsKey(key),
    );
    for (final entry in fresh.entries) {
      final current = _protocolEntries[entry.key];
      if (current?.poolAdapter != null) continue;
      if (current != null && _sameProtocolBinding(current, entry.value)) {
        // Metadata refresh is not a new runtime generation. Rebinding any
        // exact launch/source field replaces the entry, including A-B-A.
        current.reference = entry.value.reference;
      } else {
        _protocolEntries[entry.key] = entry.value;
      }
    }
  }

  Future<List<ProtocolSessionRef>> _listProtocolSessions(
    AgentProtocolAdapter adapter,
    int limit,
  ) async {
    final result = <ProtocolSessionRef>[];
    final identities = <String>{};
    final cursors = <String>{};
    String? cursor;
    do {
      final remaining = limit - result.length;
      final page = adapter is GlobalProtocolSessionListingAdapter
          ? await (adapter as GlobalProtocolSessionListingAdapter)
                .listGlobalSessions(
                  workingDirectory: _requireProtocolWorkingDirectory(),
                  cursor: cursor,
                  limit: remaining,
                )
          : await adapter.listSessions(
              cwd: _protocolWorkingDirectory,
              cursor: cursor,
              limit: remaining,
            );
      if (page.sessions.length > remaining) {
        throw StateError(
          'Protocol session listing exceeded its requested limit.',
        );
      }
      for (final reference in page.sessions) {
        _validateProtocolReference(reference, adapter.providerId);
        if (!identities.add(reference.identity.key)) {
          throw const FormatException(
            'Protocol session listing repeated an identity.',
          );
        }
        result.add(reference);
      }
      if (!page.hasMore || result.length == limit) break;
      final nextCursor = page.nextCursor;
      if (nextCursor == null ||
          nextCursor.isEmpty ||
          !cursors.add(nextCursor)) {
        throw const FormatException(
          'Protocol session listing cursor did not advance.',
        );
      }
      cursor = nextCursor;
    } while (result.length < limit);
    return List<ProtocolSessionRef>.unmodifiable(result);
  }

  String _requireProtocolWorkingDirectory() {
    if (_protocolWorkingDirectory.trim().isEmpty) {
      throw ArgumentError.value(
        _protocolWorkingDirectory,
        'workingDirectory',
        'Protocol listing requires a non-empty process working directory.',
      );
    }
    return _protocolWorkingDirectory;
  }

  Future<List<ProtocolSessionRef>> _protocolInventory(
    String providerId,
    int limit,
  ) async {
    final provider = _registry.byId(providerId);
    if (provider == null || !provider.spec.hasTranscript) {
      return const <ProtocolSessionRef>[];
    }
    final reader = createLogReader(
      providerId: providerId,
      format: provider.spec.logFormat!,
      rootPath: _registry.logDirectory(providerId),
    );
    if (reader == null) return const <ProtocolSessionRef>[];
    final refs = await reader.listSessions(maxSessions: limit);
    final result = <ProtocolSessionRef>[];
    for (final ref in refs) {
      // Inventory provides only the recorded exact ID, path and metadata.
      // It is never read through TranscriptLogReader.read/readPage here.
      String? exactId;
      String? sourceKind;
      if (providerId == 'claude') {
        exactId = p.basenameWithoutExtension(ref.filePath);
        sourceKind = 'claude-stream-json';
      } else if (providerId == 'pi') {
        final sessionId = ref.protocolSessionId;
        if (sessionId != null && sessionId.isNotEmpty) {
          exactId = sessionId;
          sourceKind = 'pi-session-path';
        }
      }
      if (exactId == null || exactId.isEmpty || sourceKind == null) continue;
      final cwd = ref.workingDirectory;
      if (cwd == null || cwd.trim().isEmpty) continue;
      result.add(
        ProtocolSessionRef(
          providerId: providerId,
          sessionId: exactId,
          cwd: cwd,
          title: ref.displayTitle,
          identity: AgentSessionIdentity(
            hostId: hostId,
            providerId: providerId,
            sessionId: exactId,
            sourceKind: sourceKind,
            sourceRef: ref.filePath,
          ),
          updatedAt: ref.updatedAt,
          sourceRef: ref.filePath,
        ),
      );
    }
    return result;
  }

  void _validateProtocolReference(
    ProtocolSessionRef reference,
    String providerId,
  ) {
    if (reference.providerId != providerId ||
        reference.sourceRef != reference.identity.sourceRef ||
        reference.identity.hostId != hostId ||
        reference.identity.providerId != providerId ||
        reference.identity.sessionId != reference.sessionId ||
        reference.sessionId.isEmpty ||
        reference.cwd.trim().isEmpty) {
      throw StateError(
        'Protocol returned a different or incomplete session identity.',
      );
    }
  }

  Future<ProtocolTranscriptSessionHandle> _openProtocol(
    _ProtocolEntry entry, {
    required bool cached,
  }) {
    final id = entry.reference.identity.key;
    if (!cached) return _acquireProtocol(entry, cached: false);
    final existing = _protocolHandles[id];
    if (existing != null) return Future.value(existing);
    return _openingProtocols[id] ??= _acquireProtocol(entry, cached: true)
        .whenComplete(() {
          _openingProtocols.remove(id);
        });
  }

  Future<ProtocolTranscriptSessionHandle> _acquireProtocol(
    _ProtocolEntry entry, {
    required bool cached,
  }) => _trackProtocolOperation(
    () => _acquireProtocolTracked(entry, cached: cached),
  );

  Future<ProtocolTranscriptSessionHandle> _acquireProtocolTracked(
    _ProtocolEntry entry, {
    required bool cached,
  }) async {
    _ensureCurrentProtocolEntry(entry);
    final reference = entry.reference;
    final selection = await _selectProtocol(reference.providerId);
    _ensureCurrentProtocolEntry(entry);
    if (selection == null ||
        !identical(selection.adapter, entry.adapter) ||
        !_sameProtocolPath(selection.executable, entry.executable)) {
      throw StateError(
        'The exact protocol launch binding changed. Refresh and retry.',
      );
    }
    await selection.adapter.initialize();
    _ensureCurrentProtocolEntry(entry);
    if (entry.poolAdapter == null &&
        !selection.adapter.capabilities.supports(
          ProtocolCapability.resumeSession,
        )) {
      throw const ProtocolCapabilityException(ProtocolCapability.resumeSession);
    }
    _ensureNotDisposed();
    final arguments =
        entry.createdArguments ??
        _protocolLaunchArguments?.call(
          reference.providerId,
          reference.sessionId,
        ) ??
        _defaultProtocolArguments(
          reference.providerId,
          reference.sessionId,
          adapter: selection.adapter,
        );
    final lease = await _protocolPool.acquire(
      key: ProtocolSessionKey(
        providerId: reference.providerId,
        executable: entry.executable,
        arguments: List<String>.unmodifiable(arguments),
        cwd: reference.cwd,
        sessionId: reference.sessionId,
      ),
      adapter: entry.poolAdapter ?? selection.adapter,
      session: reference,
      // ACP load replays protocol history. Its resume method deliberately
      // does not, even when the peer also advertises load support.
      mode: selection.adapter is AcpProtocolAdapter
          ? ProtocolOpenMode.open
          : ProtocolOpenMode.resume,
    );
    try {
      _ensureCurrentProtocolEntry(entry);
      validateProtocolSessionIdentity(
        expected: reference.identity,
        session: lease,
      );
    } on Object {
      await lease.release();
      rethrow;
    }
    final capabilities = lease.capabilities;
    final info = HarnessSessionInfo(
      id: entry.info.id,
      hostId: hostId,
      providerId: reference.providerId,
      title: reference.title,
      cwd: reference.cwd,
      status: HarnessSessionStatus.idle,
      capabilities: _protocolHarnessCapabilities(capabilities),
      updatedAt: reference.updatedAt,
      sourceRef: reference.sourceRef ?? reference.sessionId,
      source: entry.info.source,
    );
    final handle = await ProtocolTranscriptSessionHandle.open(
      session: lease,
      reference: reference,
      info: info,
      allowHistoryUnavailable: reference.providerId == 'claude',
      onRelease: (released) async {
        _viewHandles.remove(released);
        if (identical(_protocolHandles[info.id], released)) {
          _protocolHandles.remove(info.id);
        }
      },
    );
    try {
      _ensureCurrentProtocolEntry(entry);
    } on Object {
      await handle.detach();
      rethrow;
    }
    if (cached) {
      _protocolHandles[info.id] = handle;
    } else {
      _viewHandles.add(handle);
    }
    return handle;
  }

  void _ensureCurrentProtocolEntry(_ProtocolEntry entry) {
    _ensureNotDisposed();
    if (!identical(_protocolEntries[entry.reference.identity.key], entry)) {
      throw StateError(
        'The exact protocol session entry changed. Refresh and retry.',
      );
    }
  }

  Future<HarnessSessionHandle> _createProtocolSession(
    _ProtocolSelection selection,
    HarnessLaunchRequest request,
    String cwd,
  ) => _trackProtocolOperation(
    () => _createProtocolSessionTracked(selection, request, cwd),
  );

  Future<HarnessSessionHandle> _createProtocolSessionTracked(
    _ProtocolSelection selection,
    HarnessLaunchRequest request,
    String cwd,
  ) async {
    final capabilities = await selection.adapter.initialize();
    if (!capabilities.supports(ProtocolCapability.createSession)) {
      throw const ProtocolCapabilityException(ProtocolCapability.createSession);
    }
    _ensureNotDisposed();
    final session = await selection.adapter.createSession(
      cwd: cwd,
      title: request.title,
      arguments: request.args,
    );
    final poolAdapter = _CreatedProtocolAdapter(selection.adapter, session);
    try {
      final identity = session.identity;
      final reference = ProtocolSessionRef(
        providerId: request.providerId,
        sessionId: identity.sessionId,
        cwd: cwd,
        title: request.title ?? _registry.byId(request.providerId)!.spec.label,
        identity: identity,
        sourceRef: identity.sourceRef,
      );
      _validateProtocolReference(reference, request.providerId);
      _ensureNotDisposed();
      if (_protocolEntries.containsKey(identity.key)) {
        throw StateError(
          'Provider created an existing protocol session identity.',
        );
      }
      final entry = _ProtocolEntry(
        adapter: selection.adapter,
        reference: reference,
        executable: selection.executable,
        poolAdapter: poolAdapter,
        createdArguments: _defaultProtocolArguments(
          request.providerId,
          reference.sessionId,
          adapter: selection.adapter,
          creating: true,
        ),
      );
      _protocolEntries[identity.key] = entry;
      _protocolProviders.add(request.providerId);
      final handle = await _openProtocol(entry, cached: true);
      await _emitSessions();
      return handle;
    } on Object {
      if (!poolAdapter.claimed) {
        final key = session.identity.key;
        if (identical(_protocolEntries[key]?.poolAdapter, poolAdapter)) {
          _protocolEntries.remove(key);
        }
        await session.release();
      }
      rethrow;
    }
  }

  Future<T> _trackProtocolOperation<T>(Future<T> Function() operation) {
    _ensureNotDisposed();
    final completed = Completer<void>();
    final marker = completed.future;
    _protocolOperations.add(marker);
    return _runTrackedProtocolOperation(operation, marker, completed);
  }

  Future<T> _runTrackedProtocolOperation<T>(
    Future<T> Function() operation,
    Future<void> marker,
    Completer<void> completed,
  ) async {
    try {
      return await operation();
    } finally {
      _protocolOperations.remove(marker);
      if (!completed.isCompleted) completed.complete();
    }
  }

  Future<void> _waitForProtocolOperations() async {
    while (_protocolOperations.isNotEmpty) {
      await Future.wait<void>(
        _protocolOperations.toList(growable: false),
        eagerError: false,
      );
    }
  }

  List<String> _defaultProtocolArguments(
    String providerId,
    String sessionId, {
    required AgentProtocolAdapter adapter,
    bool creating = false,
  }) {
    final def = builtInCliAgentDefFor(providerId);
    if (def == null) return const <String>[];
    switch (def.protocolKind) {
      case BuiltInCliProtocolKind.claude:
        // Claude's argv is session-dependent: a fixed stream-json base, then
        // the version-gated permission flag and the session selector.
        return <String>[
          '--print',
          '--input-format',
          'stream-json',
          '--output-format',
          'stream-json',
          '--verbose',
          '--include-partial-messages',
          if (adapter is ClaudeCodeProtocolAdapter &&
              RegExp(r'^2\.1\.332(?:\s|$)').hasMatch(adapter.version ?? ''))
            '--permission-prompt-tool=stdio',
          if (creating) '--session-id=$sessionId' else '--resume=$sessionId',
        ];
      case BuiltInCliProtocolKind.piRpc:
        // Canonical argv lives on the adapter so the two cannot drift.
        return PiRpcAdapter.rpcArguments;
      case BuiltInCliProtocolKind.codex:
      case BuiltInCliProtocolKind.acp:
        return def.launchArguments;
    }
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

  /// 重新读取日志目录。界面下拉刷新或手动刷新时调用，绕过切回前台冷却立即执行。
  Future<void> refreshLogSessions() {
    if (!_supported || _disposed) return Future<void>.value();
    _resumeRefreshTimer?.cancel();
    _resumeRefreshTimer = null;
    final inFlight = _refreshingLogs;
    if (inFlight != null) {
      return _queuedRefreshLogs ??= inFlight.then<void>((_) {
        _queuedRefreshLogs = null;
        if (!_supported || _disposed) return Future<void>.value();
        return refreshLogSessions();
      });
    }
    return _refreshingLogs = _trackProtocolOperation(_refreshSessions)
        .whenComplete(() {
          _refreshingLogs = null;
        });
  }

  Future<void> _refreshSessions() async {
    await _ensureStarted();
    if (_disposed) return;
    _lastRefreshAt = _now();
    _logWarnings.clear();
    final providers = _registry.resolved.toList(growable: false);
    final activeLogProviders = <String>{};
    if (providers.isNotEmpty) {
      final concurrency = maxConcurrentProviderScans < 1
          ? 1
          : (maxConcurrentProviderScans > providers.length
                ? providers.length
                : maxConcurrentProviderScans);
      var nextIndex = 0;

      Future<void> worker() async {
        while (!_disposed && nextIndex < providers.length) {
          final provider = providers[nextIndex++];
          await _refreshSingleProvider(provider.spec, activeLogProviders);
        }
      }

      await Future.wait<void>(
        List<Future<void>>.generate(concurrency, (_) => worker()),
      );
    }
    if (_disposed) return;
    _logEntries.removeWhere(
      (_, entry) => !activeLogProviders.contains(entry.ref.providerId),
    );
    // 已打开的日志句柄跟着刷新状态，列表与详情不会各说各话。
    for (final entry in _logHandles.entries.toList()) {
      final fresh = _logEntries[entry.key];
      entry.value.updateStatus(fresh?.status ?? HarnessSessionStatus.exited);
    }
    _lastRefreshAt = _now();
    await _emitSessions();
  }

  Future<void> _refreshSingleProvider(
    HarnessProviderSpec spec,
    Set<String> activeLogProviders,
  ) async {
    if (_disposed) return;
    try {
      final selection = await _withProviderTimeout(_selectProtocol(spec.id));
      if (_disposed) return;
      if (selection != null) {
        _protocolProviders.add(spec.id);
        await _withProviderTimeout(_refreshProtocolProvider(selection));
        if (_disposed) return;
        _protocolListErrors.remove(spec.id);
        _logEntries.removeWhere((_, entry) => entry.ref.providerId == spec.id);
        await _emitSessions();
        return;
      }
      // Selection is sticky for an already published protocol identity.
      // A changed/missing binding is retryable, never a file downgrade.
      if (_protocolProviders.contains(spec.id)) {
        throw StateError('The selected protocol binding is unavailable.');
      }
    } on Object catch (error) {
      if (_disposed) return;
      _protocolListErrors[spec.id] = error;
      final detail = sanitizeProtocolDiagnostic(
        error.toString(),
        maxChars: 240,
      );
      final summary = detail == null
          ? null
          : summarizeText(detail, maxChars: 240);
      _logWarnings.add(
        summary == null || summary.isEmpty
            ? '${spec.id}: protocol session discovery failed'
            : '${spec.id}: protocol session discovery failed ($summary)',
      );
      return;
    }
    if (!spec.hasTranscript) return;
    final reader = createLogReader(
      providerId: spec.id,
      format: spec.logFormat!,
      rootPath: _registry.logDirectory(spec.id),
    );
    if (reader == null) return;
    activeLogProviders.add(spec.id);
    try {
      final refs = await _withProviderTimeout(
        reader.listSessions(maxSessions: maxLogSessions),
      );
      if (_disposed) return;
      _logEntries.removeWhere((_, entry) => entry.ref.providerId == spec.id);
      for (final ref in refs) {
        _logEntries[ref.id] = _LogEntry(
          reader: reader,
          ref: ref,
          status: ref.status,
        );
      }
      for (final entry in _logHandles.entries.toList()) {
        if (entry.value.info.providerId != spec.id) continue;
        final fresh = _logEntries[entry.key];
        entry.value.updateStatus(fresh?.status ?? HarnessSessionStatus.exited);
      }
      await _emitSessions();
    } on TimeoutException {
      if (_disposed) return;
      _logEntries.removeWhere((_, entry) => entry.ref.providerId == spec.id);
      _logWarnings.add('${spec.id}: 日志扫描超时');
    } on FileSystemException catch (error) {
      if (_disposed) return;
      _logEntries.removeWhere((_, entry) => entry.ref.providerId == spec.id);
      _logWarnings.add('${spec.id}: ${error.message}');
    } on FormatException {
      if (_disposed) return;
      _logEntries.removeWhere((_, entry) => entry.ref.providerId == spec.id);
      _logWarnings.add('${spec.id}: 日志格式无法识别');
    }
  }

  Future<T> _withProviderTimeout<T>(Future<T> future) {
    if (providerRefreshTimeout <= Duration.zero) return future;
    return future.timeout(providerRefreshTimeout);
  }

  @override
  Future<void> dispose() => _disposeFuture ??= _dispose();

  Future<void> _dispose() async {
    if (_disposed) return;
    _disposed = true;
    _resumeRefreshTimer?.cancel();
    _resumeRefreshTimer = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    await _muxEvents?.cancel();
    _muxEvents = null;
    // A protocol create starts before it can be handed to the canonical pool.
    // Wait for its exact runtime to be adopted or released before disposing
    // adapters and the process supervisor.
    await _waitForProtocolOperations();
    for (final handle in _viewHandles.toList()) {
      await handle.detach();
    }
    _viewHandles.clear();
    for (final handle in _protocolHandles.values.toList(growable: false)) {
      await handle.detach();
    }
    _protocolHandles.clear();
    if (_ownsProtocolPool) {
      await _protocolPool.dispose();
      // Disposing a registry also disposes its adapters. When the pool is
      // caller-owned, those adapters may still back runtimes retained by it.
      if (_ownsProtocolRegistry) {
        await (_protocolRegistry as _LocalProtocolRegistry).dispose();
      }
      await _protocolSupervisor?.dispose();
    }
    _protocolEntries.clear();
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

  /// 停/开本机的会话轮询。订阅还在、界面快照不清空，只是日志目录的定时
  /// 扫描与活动日志跟随在面板隐藏时不再跑；回前台在首帧之后按冷却窗口补扫。
  @override
  void setSessionsEnabled(bool enabled) {
    if (_disposed || _sessionsEnabled == enabled) return;
    _sessionsEnabled = enabled;
    if (enabled) {
      if (_watching && !_disposed) {
        _refreshTimer ??= Timer.periodic(
          logRefreshInterval,
          (Timer _) => unawaited(refreshLogSessions()),
        );
        for (final follower in _followers.values) {
          follower.setViewActive(true);
        }
        _scheduleResumeRefresh();
      }
    } else {
      _resumeRefreshTimer?.cancel();
      _resumeRefreshTimer = null;
      _refreshTimer?.cancel();
      _refreshTimer = null;
      for (final follower in _followers.values) {
        follower.setViewActive(false);
      }
    }
  }

  void _scheduleResumeRefresh() {
    if (_disposed || !_sessionsEnabled || !_watching) return;
    if (_refreshingLogs != null || _isWithinResumeCooldown()) return;
    _resumeRefreshTimer?.cancel();
    _resumeRefreshTimer = Timer(resumeRefreshDelay, () {
      _resumeRefreshTimer = null;
      if (_disposed || !_sessionsEnabled || !_watching) return;
      if (_isWithinResumeCooldown()) return;
      unawaited(refreshLogSessions());
    });
  }

  bool _isWithinResumeCooldown() {
    if (resumeRefreshCooldown <= Duration.zero) return false;
    final last = _lastRefreshAt;
    if (last == null) return false;
    return _now().difference(last) < resumeRefreshCooldown;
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
    for (final entry in _protocolEntries.values) {
      infos.add(_protocolHandles[entry.info.id]?.info ?? entry.info);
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

bool _isBuiltInProtocolProvider(String providerId) =>
    builtInCliAgentDefFor(providerId) != null;

bool _sameProtocolBinding(_ProtocolEntry left, _ProtocolEntry right) =>
    identical(left.adapter, right.adapter) &&
    identical(left.poolAdapter, right.poolAdapter) &&
    left.reference.identity == right.reference.identity &&
    left.reference.providerId == right.reference.providerId &&
    left.reference.sessionId == right.reference.sessionId &&
    left.reference.cwd == right.reference.cwd &&
    left.reference.sourceRef == right.reference.sourceRef &&
    _sameProtocolPath(left.executable, right.executable) &&
    _sameProtocolArguments(left.createdArguments, right.createdArguments);

bool _sameProtocolArguments(List<String>? left, List<String>? right) {
  if (left == null || right == null) return left == right;
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

bool _sameProtocolPath(String left, String right) => Platform.isWindows
    ? left.toLowerCase() == right.toLowerCase()
    : left == right;

/// Reads current overrides, never the cached discovery result used by Settings.
class _LocalProtocolResolver implements CliToolResolver {
  _LocalProtocolResolver({
    required this.delegate,
    required this.store,
    required this.overridePath,
  });

  final CliToolResolver delegate;
  final CliToolStore? store;
  final String? Function(String providerId)? overridePath;

  Future<String?> _override(CliToolId id, String? explicit) async {
    if (explicit != null) return explicit;
    final supplied = overridePath?.call(id.id);
    if (supplied != null) return supplied;
    // A separate settings-page store can write while the host is alive.
    // Recreate the default read-only snapshot rather than caching its load.
    return (await (store ?? JsonCliToolStore()).load()).overrides[id];
  }

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => delegate.resolve(
    tool,
    overridePath: await _override(tool.id, overridePath),
  );

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => delegate.resolveInvocation(
    tool,
    arguments: arguments,
    workingDirectory: workingDirectory,
    overridePath: await _override(tool.id, overridePath),
  );
}

/// Production routing binds only reviewed provider/launch definitions to an
/// exact freshly resolved executable. Unknown/custom launch vectors keep PTY.
class _LocalProtocolRegistry implements AgentProtocolRegistry {
  _LocalProtocolRegistry({
    required this.resolver,
    required this.transports,
    required this.providers,
    required this.workingDirectory,
  });

  final CliToolResolver resolver;
  final ProtocolTransportFactory transports;
  final ProviderRegistry providers;
  final String workingDirectory;
  final Map<String, VerifiedAgentProtocolRegistry> _bindings =
      <String, VerifiedAgentProtocolRegistry>{};
  final Set<AgentProtocolAdapter> _ownedAdapters = <AgentProtocolAdapter>{};
  bool _disposed = false;

  @override
  AgentProtocolAdapter? adapterFor({
    required String providerId,
    required String executable,
  }) {
    if (_disposed) throw StateError('Local protocol registry is disposed.');
    final spec = providers.byId(providerId)?.spec;
    if (spec == null || spec.args.isNotEmpty || spec.environment.isNotEmpty) {
      return null;
    }
    // A custom provider's flags/environment are not evidence for a protocol.
    // Only the reviewed built-in registry may bind an adapter; explicit
    // injected registries can supply additional reviewed definitions.
    final def = builtInCliAgentDefFor(providerId);
    if (def == null) {
      return null;
    }
    final key = jsonEncode(<String>[
      providerId,
      Platform.isWindows ? executable.toLowerCase() : executable,
    ]);
    final existing = _bindings[key];
    if (existing != null) {
      return existing.adapterFor(
        providerId: providerId,
        executable: executable,
      );
    }
    final invocationFactory = _BoundProtocolTransportFactory(
      executable: executable,
      delegate: transports,
    );
    final AgentProtocolAdapter adapter;
    switch (def.protocolKind) {
      case BuiltInCliProtocolKind.claude:
        adapter = ClaudeCodeProtocolAdapter(
          resolver: resolver,
          transportFactory: invocationFactory,
          hostId: LocalHarnessHost.hostId,
        );
      case BuiltInCliProtocolKind.codex:
        adapter = CodexAppServerAdapter(
          resolver: resolver,
          transportFactory: invocationFactory,
          hostId: LocalHarnessHost.hostId,
        );
      case BuiltInCliProtocolKind.piRpc:
        // Pi's session inventory lives on disk: without a readable log
        // directory the provider cannot bind a protocol adapter.
        final root = providers.logDirectory(providerId);
        if (root == null) return null;
        adapter = PiRpcAdapter(
          hostId: LocalHarnessHost.hostId,
          inventory: PiLogReader(providerId: providerId, rootPath: root),
          resolveInvocation:
              ({
                required List<String> arguments,
                required String workingDirectory,
              }) => resolver.resolveInvocation(
                cliToolSpecFor(CliToolId.pi)!,
                arguments: arguments,
                workingDirectory: workingDirectory,
              ),
          transports: invocationFactory,
        );
      case BuiltInCliProtocolKind.acp:
        // Each child still negotiates optional ACP methods independently.
        adapter = AcpProtocolAdapter(
          resolver: resolver,
          transportFactory: invocationFactory,
          providerId: providerId,
          launchArguments: def.launchArguments,
          hostId: LocalHarnessHost.hostId,
          workingDirectory: workingDirectory,
        );
    }
    final binding = VerifiedAgentProtocolRegistry(
      definitions: <AgentProtocolLaunchDefinition>[
        AgentProtocolLaunchDefinition(
          providerId: providerId,
          executable: executable,
          adapter: adapter,
        ),
      ],
      isWindows: Platform.isWindows,
    );
    _bindings[key] = binding;
    _ownedAdapters.add(adapter);
    return binding.adapterFor(providerId: providerId, executable: executable);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await Future.wait<void>(_ownedAdapters.map((adapter) => adapter.dispose()));
    _ownedAdapters.clear();
    _bindings.clear();
  }
}

/// Re-resolution happens inside each adapter immediately before process start.
/// Reject a changed target instead of running it under an older pool key.
class _BoundProtocolTransportFactory implements ProtocolTransportFactory {
  _BoundProtocolTransportFactory({
    required this.executable,
    required this.delegate,
  });

  final String executable;
  final ProtocolTransportFactory delegate;

  @override
  Future<ProtocolTransport> start({required CliToolInvocation invocation}) {
    if (!invocation.canLaunch || invocation.runInShell) {
      throw StateError('The resolved protocol invocation is unsupported.');
    }
    if (!_sameProtocolPath(invocation.executable, executable)) {
      // The resolver alone owns reviewed cmd.exe quoting for .cmd/.bat.
      final shim = Platform.isWindows && isWindowsBatchFile(executable)
          ? windowsShellShimInvocation(
              scriptPath: executable,
              arguments: const <String>[],
            )
          : null;
      if (shim == null ||
          invocation.arguments.length != 3 ||
          invocation.arguments[0] != '/s' ||
          invocation.arguments[1] != '/c' ||
          !invocation.arguments[2].startsWith(shim[2])) {
        throw StateError('Protocol executable changed before process startup.');
      }
    }
    return delegate.start(invocation: invocation);
  }
}

/// Hands a newly created runtime to the same pool used by opened views, without
/// opening/resuming a second child for its just-created provider identity.
class _CreatedProtocolAdapter implements AgentProtocolAdapter {
  _CreatedProtocolAdapter(this.delegate, this.created);

  final AgentProtocolAdapter delegate;
  final ProtocolSession created;
  bool claimed = false;

  @override
  String get providerId => delegate.providerId;
  @override
  ProtocolCapabilities get capabilities => delegate.capabilities;
  @override
  Future<ProtocolCapabilities> initialize() => delegate.initialize();
  @override
  Future<ProtocolSessionPage> listSessions({
    required String cwd,
    String? cursor,
    int limit = 80,
  }) => delegate.listSessions(cwd: cwd, cursor: cursor, limit: limit);
  @override
  Future<ProtocolSession> openSession(ProtocolSessionRef session) async {
    if (session.identity != created.identity || claimed) {
      throw StateError('The created protocol runtime was already claimed.');
    }
    claimed = true;
    return created;
  }

  @override
  Future<ProtocolSession> resumeSession(ProtocolSessionRef session) =>
      openSession(session);
  @override
  Future<ProtocolSession> createSession({
    required String cwd,
    String? title,
    List<String> arguments = const <String>[],
  }) => delegate.createSession(cwd: cwd, title: title, arguments: arguments);
  @override
  Future<void> dispose() async {}
}
