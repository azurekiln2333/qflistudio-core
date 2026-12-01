import 'dart:async';

import 'package:flutter/foundation.dart';

import 'agent_workspace_models.dart';

/// One presentation's selection and metadata subscription. Never owns a host or
/// a pane handle. Disposing it cannot close a terminal or detach another view.
class AgentWorkspaceController extends ChangeNotifier {
  AgentWorkspaceController({required this.source}) : _snapshot = source.current;

  final AgentWorkspaceSource source;
  AgentWorkspaceSnapshot _snapshot;
  StreamSubscription<AgentWorkspaceSnapshot>? _subscription;
  Future<void>? _refreshing;
  String? _selectedPaneId;
  Object? _error;
  bool _disposed = false;
  bool _busy = false;
  int _generation = 0;

  AgentWorkspaceSnapshot get snapshot => _snapshot;
  String? get selectedPaneId => _selectedPaneId;
  AgentWorkspacePane? get selectedPane => _snapshot.pane(_selectedPaneId ?? '');
  Object? get error => _error;
  bool get busy => _busy;
  bool get loading => _refreshing != null;

  void start() {
    if (_disposed || _subscription != null) return;
    _listen();
    unawaited(refresh());
  }

  void _listen() {
    if (_disposed || _subscription != null) return;
    final generation = _generation;
    try {
      _subscription = source.watch().listen(
        (value) {
          if (!_disposed && generation == _generation) _accept(value);
        },
        onError: (Object error) {
          if (_disposed || generation != _generation) return;
          _error = error;
          notifyListeners();
        },
      );
    } on Object catch (error) {
      _error = error;
      notifyListeners();
    }
  }

  void stop() {
    if (_disposed) return;
    _generation++;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _refreshing = null;
  }

  Future<void> refresh() {
    if (_disposed) return Future<void>.value();
    _listen();
    final existing = _refreshing;
    if (existing != null) return existing;
    final generation = _generation;
    final completion = Completer<void>();
    _refreshing = completion.future;
    notifyListeners();
    unawaited(
      _refresh(generation).then(
        (_) {
          if (!completion.isCompleted) completion.complete();
        },
        onError: (Object error, StackTrace stack) {
          if (!completion.isCompleted) completion.completeError(error, stack);
        },
      ),
    );
    return completion.future;
  }

  Future<void> _refresh(int generation) async {
    try {
      final value = await source.refresh();
      if (!_disposed && generation == _generation) _accept(value);
    } on Object catch (error) {
      if (!_disposed && generation == _generation) _error = error;
    } finally {
      if (!_disposed && generation == _generation) {
        _refreshing = null;
        notifyListeners();
      }
    }
  }

  void _accept(AgentWorkspaceSnapshot value) {
    if (_disposed) return;
    _snapshot = value;
    _error = null;
    if (_selectedPaneId != null && value.pane(_selectedPaneId!) == null) {
      _selectedPaneId = null;
    }
    notifyListeners();
  }

  /// Opening is local selection only. Focusing the desktop is an explicit verb.
  void selectPane(String paneId) {
    if (_disposed || _snapshot.pane(paneId) == null) return;
    _selectedPaneId = paneId;
    notifyListeners();
  }

  Future<void> focusPane(String id) =>
      _run(id, AgentWorkspaceOperation.focus, () => source.focusPane(id));
  Future<void> promptPane(String id, String text) => _run(
    id,
    AgentWorkspaceOperation.prompt,
    () => source.promptPane(id, text),
  );
  Future<void> splitPane(String id, AgentWorkspaceDirection direction) => _run(
    id,
    AgentWorkspaceOperation.split,
    () => source.splitPane(id, direction),
  );
  Future<void> resizePane(
    String id,
    AgentWorkspaceDirection direction, {
    double amount = 0.05,
  }) => _run(
    id,
    AgentWorkspaceOperation.resize,
    () => source.resizePane(id, direction, amount),
  );
  Future<void> swapPanes(String id, String targetId) => _run(
    id,
    AgentWorkspaceOperation.swap,
    () => source.swapPanes(id, targetId),
  );
  Future<void> movePane(
    String id, {
    required String targetTabId,
    String? targetPaneId,
    AgentWorkspaceDirection direction = AgentWorkspaceDirection.right,
  }) => _run(
    id,
    AgentWorkspaceOperation.move,
    () => source.movePane(
      id,
      targetTabId: targetTabId,
      targetPaneId: targetPaneId,
      direction: direction,
    ),
  );
  Future<void> zoomPane(String id, bool zoomed) =>
      _run(id, AgentWorkspaceOperation.zoom, () => source.zoomPane(id, zoomed));

  Future<void> _run(
    String id,
    AgentWorkspaceOperation operation,
    Future<void> Function() action,
  ) async {
    if (_disposed || _busy) return;
    final pane = _snapshot.pane(id);
    if (pane == null || !pane.supports(operation)) return;
    final generation = _generation;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      await action();
      if (!_disposed && generation == _generation) _accept(source.current);
    } on Object catch (error) {
      // Do not retry mutations: a lost response does not prove non-delivery.
      if (!_disposed && generation == _generation) _error = error;
    } finally {
      if (!_disposed) {
        _busy = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    unawaited(_subscription?.cancel());
    _subscription = null;
    super.dispose();
  }
}
