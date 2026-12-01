import 'dart:async';

import '../../agent_ui/workspace/agent_workspace_models.dart';
import 'herdr_cli.dart';
import 'herdr_host.dart';

/// Local metadata adapter. No terminal is opened by listing workspaces. Multiple
/// listeners share the refresh; final cancellation stops its safety timer.
/// The embedder owns the source and host; controller disposal only cancels watch.
class HerdrWorkspaceSource implements AgentWorkspaceSource {
  HerdrWorkspaceSource({
    required this.host,
    this.refreshInterval = const Duration(seconds: 5),
  });
  final HerdrHost host;
  final Duration refreshInterval;
  AgentWorkspaceSnapshot _current = const AgentWorkspaceSnapshot();
  late final StreamController<AgentWorkspaceSnapshot> _changes =
      StreamController<AgentWorkspaceSnapshot>.broadcast(
        onListen: _start,
        onCancel: _stop,
      );
  Timer? _timer;
  Future<AgentWorkspaceSnapshot>? _refreshing;
  bool _disposed = false;
  bool _mutating = false;
  int _generation = 0;

  @override
  AgentWorkspaceSnapshot get current => _current;
  @override
  Stream<AgentWorkspaceSnapshot> watch() => Stream.multi((controller) {
    controller.add(_current);
    final subscription = _changes.stream.listen(
      controller.add,
      onError: controller.addError,
      onDone: controller.close,
    );
    controller.onCancel = subscription.cancel;
  });

  void _start() {
    if (_disposed || _timer != null) return;
    _timer = Timer.periodic(
      refreshInterval,
      (_) => unawaited(_refreshQuietly()),
    );
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _refreshQuietly() async {
    try {
      await refresh();
    } on Object {
      /* Error is delivered on the metadata stream. */
    }
  }

  @override
  Future<AgentWorkspaceSnapshot> refresh() {
    if (_disposed)
      return Future.error(StateError('Herdr workspace source disposed'));
    return _refreshing ??= _read().whenComplete(() => _refreshing = null);
  }

  Future<AgentWorkspaceSnapshot> _read() async {
    final generation = _generation;
    try {
      final snapshot = await host.workspaceSnapshot();
      if (_disposed || generation != _generation) return _current;
      _current = snapshot.toPresentation(hostId: host.id);
      _changes.add(_current);
      return _current;
    } on Object catch (error) {
      if (!_disposed && generation == _generation) _changes.addError(error);
      rethrow;
    }
  }

  Future<void> _mutate(
    String id,
    AgentWorkspaceOperation operation,
    Future<void> Function(HerdrCli cli, AgentWorkspacePane pane) action,
  ) async {
    if (_disposed || _mutating)
      throw StateError(
        'Herdr operation already in progress or source disposed',
      );
    _mutating = true;
    try {
      final expected = _current.pane(id);
      if (expected == null || !expected.supports(operation))
        throw StateError('Herdr pane operation unavailable');
      final fresh = await refresh();
      final pane = fresh.pane(id);
      if (_disposed ||
          pane == null ||
          pane.sessionKey != expected.sessionKey ||
          pane.tabId != expected.tabId ||
          pane.hostId != expected.hostId) {
        throw StateError(
          'Herdr pane changed; select its current session again',
        );
      }
      final cli = await host.localWorkspaceClient();
      if (_disposed) return;
      await action(cli, pane);
      // Mutations are never replayed automatically, even after a lost response.
      // Discard a poll started before the command completed, then read once.
      final pendingRead = _refreshing;
      if (pendingRead != null) {
        try {
          await pendingRead;
        } on Object {
          /* Read authoritative state below. */
        }
      }
      await refresh();
    } finally {
      _mutating = false;
    }
  }

  @override
  Future<void> focusPane(String id) => _mutate(
    id,
    AgentWorkspaceOperation.focus,
    (cli, pane) => cli.focusAgentPane(pane.id),
  );
  @override
  Future<void> promptPane(String id, String text) =>
      _mutate(id, AgentWorkspaceOperation.prompt, (cli, pane) async {
        await cli.prompt(pane.id, text);
      });
  @override
  Future<void> splitPane(String id, AgentWorkspaceDirection direction) =>
      _mutate(
        id,
        AgentWorkspaceOperation.split,
        (cli, pane) => cli.splitPane(pane.id, direction.name, cwd: pane.cwd),
      );
  @override
  Future<void> resizePane(
    String id,
    AgentWorkspaceDirection direction,
    double amount,
  ) => _mutate(
    id,
    AgentWorkspaceOperation.resize,
    (cli, pane) => cli.resizePane(pane.id, direction.name, amount),
  );
  @override
  Future<void> swapPanes(String id, String targetId) {
    final expectedTarget = _current.pane(targetId);
    return _mutate(id, AgentWorkspaceOperation.swap, (cli, pane) {
      final target = _current.pane(targetId);
      if (target == null ||
          expectedTarget == null ||
          target.id == pane.id ||
          target.tabId != pane.tabId ||
          target.sessionKey != expectedTarget.sessionKey ||
          target.tabId != expectedTarget.tabId ||
          target.hostId != expectedTarget.hostId)
        throw StateError('Swap target changed');
      return cli.swapPanes(pane.id, target.id);
    });
  }

  @override
  Future<void> movePane(
    String id, {
    required String targetTabId,
    String? targetPaneId,
    AgentWorkspaceDirection direction = AgentWorkspaceDirection.right,
  }) {
    final expectedTarget = targetPaneId == null
        ? null
        : _current.pane(targetPaneId);
    return _mutate(id, AgentWorkspaceOperation.move, (cli, pane) {
      final tabs = _current.workspaces.expand((workspace) => workspace.tabs);
      if (!tabs.any((tab) => tab.id == targetTabId))
        throw StateError('Move target tab no longer exists');
      if (targetPaneId != null) {
        final target = _current.pane(targetPaneId);
        if (target == null ||
            expectedTarget == null ||
            target.id == pane.id ||
            target.tabId != targetTabId ||
            target.sessionKey != expectedTarget.sessionKey ||
            target.tabId != expectedTarget.tabId ||
            target.hostId != expectedTarget.hostId)
          throw StateError('Move target pane changed');
      }
      return cli.movePane(
        pane.id,
        targetTabId: targetTabId,
        targetPaneId: targetPaneId,
        direction: direction.name,
      );
    });
  }

  @override
  Future<void> zoomPane(String id, bool zoomed) => _mutate(
    id,
    AgentWorkspaceOperation.zoom,
    (cli, pane) => cli.zoomPane(pane.id, zoomed),
  );

  /// Releases metadata only. Never closes host-owned panes or handles.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _stop();
    await _changes.close();
  }
}
