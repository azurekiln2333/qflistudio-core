/// 设置页控制器。
///
/// 关键约束：`load()` 只读持久化状态，绝不运行版本探测，也不启动 host、
/// PTY、mux 或 CLI。只有用户显式点 Recheck 才调用解析器。
library;

import 'package:flutter/foundation.dart';

import 'cli_tool_catalog.dart';
import 'cli_tool_result.dart';
import 'cli_tool_spec.dart';
import 'cli_tool_store.dart';
import 'cli_tool_resolver.dart';

/// 13 行 CLI 的发现状态。
///
/// 控制器只缓存结果；真实启动必须再走 [CliToolResolver.resolveInvocation]。
class CliToolController extends ChangeNotifier {
  CliToolController({required this.resolver, required this.store});

  /// 设置页使用的目录，顺序固定。
  static List<CliToolSpec> get catalog => kCliToolCatalog;

  /// 路径/版本解析器。
  final CliToolResolver resolver;

  /// 覆盖与结果持久化。
  final CliToolStore store;

  final Map<CliToolId, CliToolResult> _results = <CliToolId, CliToolResult>{};
  final Map<CliToolId, String> _overrides = <CliToolId, String>{};
  final Set<CliToolId> _checking = <CliToolId>{};

  /// 每个工具最近一次检查的代号。
  ///
  /// 同一行可能同时存在多次检查：界面会禁用按钮，但 API 允许重复调用，
  /// 而保存覆盖路径也会立即重查。后开始的检查必须赢，先开始的旧结果不能
  /// 最后写回，也不能提前清掉 [checking]。
  final Map<CliToolId, int> _generations = <CliToolId, int>{};
  CliToolPersistenceException? _overrideWriteError;
  CliToolPersistenceException? _resultWriteError;
  bool _loaded = false;
  bool _loading = false;
  bool _disposed = false;

  /// 最近一次写入存储失败的原因；null 表示没有未处理的失败。
  ///
  /// 覆盖路径与检测结果是两类写入，各自保留自己的失败：一次成功的检测
  /// 结果写回不能把“覆盖路径没保存”擦掉。失败时内存状态仍然生效，但下次
  /// 启动读不到这次改动，界面必须展示它。
  Object? get persistenceError => _overrideWriteError ?? _resultWriteError;

  /// 清掉一次已展示过的写入错误。
  void clearPersistenceError() {
    if (_overrideWriteError == null && _resultWriteError == null) return;
    _overrideWriteError = null;
    _resultWriteError = null;
    _notify();
  }

  /// 是否已经读过硬盘状态。
  bool get isLoaded => _loaded;

  /// 正在读盘。
  bool get isLoading => _loading;

  /// 所有工具是否都在重新检查。
  bool get isCheckingAll => _checking.length == kCliToolCatalog.length;

  /// 正在重新检查的工具。
  Set<CliToolId> get checking => Set<CliToolId>.unmodifiable(_checking);

  /// 当前覆盖路径快照。
  Map<CliToolId, String> get overrides =>
      Map<CliToolId, String>.unmodifiable(_overrides);

  /// 当前结果快照，未检查的工具不在表里。
  Map<CliToolId, CliToolResult> get results =>
      Map<CliToolId, CliToolResult>.unmodifiable(_results);

  bool isChecking(CliToolId id) => _checking.contains(id);

  /// 某个工具的当前结果；从未检查为 null。
  CliToolResult? resultFor(CliToolId id) => _results[id];

  /// 某个工具的覆盖路径；没有覆盖为 null。
  String? overrideFor(CliToolId id) => _overrides[id];

  /// 覆盖路径没能写入磁盘。
  ///
  /// 与 [persistenceError] 同行。本页用它区分“路径没保存”和“检测结果没保存”。
  bool get hasUnsavedOverride => _overrideWriteError != null;

  /// 检测结果没能写入磁盘。
  bool get hasUnsavedResult => _resultWriteError != null;

  /// 读取覆盖与上次结果。只读存储，不探测任何可执行文件。
  Future<void> load() async {
    if (_loading || _disposed) return;
    _loading = true;
    try {
      final snapshot = await store.load();
      _overrides
        ..clear()
        ..addAll(snapshot.overrides);
      _results
        ..clear()
        ..addAll(snapshot.results);
      _loaded = true;
    } on Object {
      // 读取失败按空状态处理；界面仍显示 13 行与“从未检查”。
      _loaded = true;
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// 重新检查一个工具。显式调用才启动进程。
  ///
  /// 同一行重复调用时，后开始的检查赢：先开始的检查返回后丢弃自己的结果，
  /// 也不清除仍在运行那一次的 `checking` 状态。
  Future<CliToolResult> redetect(CliToolId id) async {
    final spec = cliToolSpecFor(id);
    if (spec == null) {
      throw ArgumentError.value(id, 'id', '未知的 CLI 工具');
    }
    if (_disposed) {
      throw StateError('CliToolController has been disposed');
    }
    final generation = _beginGeneration(id);
    _checking.add(id);
    _notify();

    CliToolResult result;
    try {
      result = await resolver.resolve(spec, overridePath: _overrides[id]);
    } on Object {
      result = CliToolResult(
        id: id,
        status: CliDiscoveryStatus.probeFailed,
        checkedAt: DateTime.now(),
        resolvedPath: _results[id]?.resolvedPath,
        pathSource: _results[id]?.pathSource,
        diagnosticCode: 'resolve_threw',
      );
    }

    if (!_isCurrentGeneration(id, generation)) {
      // 更晚的一次检查已经接管这一行。调用方仍拿到自己这次的结果，但
      // 不写回、不落盘、不清 checking。
      return result;
    }

    _checking.remove(id);
    _results[id] = result;
    _notify();
    await _persist(() => store.saveResult(result), _WriteScope.result);
    return result;
  }

  /// 开一个新代号；返回的代号只在 == 当前代号时才能写回结果。
  int _beginGeneration(CliToolId id) =>
      _generations[id] = (_generations[id] ?? 0) + 1;

  bool _isCurrentGeneration(CliToolId id, int generation) =>
      !_disposed && _generations[id] == generation;

  /// 顺序重新检查全部工具。每行结果独立写回，单行失败不中断其余行。
  Future<void> redetectAll() async {
    for (final spec in kCliToolCatalog) {
      if (_disposed) return;
      await redetect(spec.id);
    }
  }

  /// 保存覆盖路径并立即按新路径检查。
  ///
  /// 先写入覆盖，再检查：无效路径必须保留用户输入并显示 invalidOverride，
  /// 不能静默回落到 PATH。写入磁盘失败时抛 [CliToolPersistenceException]，
  /// 内存中的覆盖与本次检查结果仍然保留。
  Future<void> setOverride(CliToolId id, String path) async {
    if (_disposed) return;
    final trimmed = path.trim();
    if (trimmed.isEmpty) {
      await clearOverride(id);
      return;
    }
    _overrides[id] = trimmed;
    _notify();
    final saved = await _persist(
      () => store.saveOverride(id, trimmed),
      _WriteScope.override,
    );
    await redetect(id);
    if (saved != null) throw saved;
  }

  /// 清除覆盖路径并重新按系统 PATH 检查。
  Future<void> clearOverride(CliToolId id) async {
    if (_disposed) return;
    _overrides.remove(id);
    _notify();
    final saved = await _persist(
      () => store.saveOverride(id, null),
      _WriteScope.override,
    );
    await redetect(id);
    if (saved != null) throw saved;
  }

  /// 执行一次写入并把失败记在对应作用域上。
  ///
  /// 返回失败对象供需要上抛的调用方使用；没有失败返回 null。写入成功只
  /// 清同一作用域的旧失败。
  Future<CliToolPersistenceException?> _persist(
    Future<void> Function() write,
    _WriteScope scope,
  ) async {
    try {
      await write();
      final previous = scope == _WriteScope.override
          ? _overrideWriteError
          : _resultWriteError;
      if (scope == _WriteScope.override) {
        _overrideWriteError = null;
      } else {
        _resultWriteError = null;
      }
      if (previous != null) _notify();
      return null;
    } on Object catch (error) {
      final failure = error is CliToolPersistenceException
          ? error
          : CliToolPersistenceException('写入命令行工具设置失败', cause: error);
      if (scope == _WriteScope.override) {
        _overrideWriteError = failure;
      } else {
        _resultWriteError = failure;
      }
      _notify();
      return failure;
    }
  }

  /// 等待排队中的存储写入完成。
  Future<void> settled() => store.settled();

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _checking.clear();
    _generations.clear();
    super.dispose();
  }
}

/// 两类独立写入：覆盖路径与检测结果。
///
/// 分开是为了让一次成功的检测写回不会抹掉“覆盖路径没保存”的提示。
enum _WriteScope { override, result }
