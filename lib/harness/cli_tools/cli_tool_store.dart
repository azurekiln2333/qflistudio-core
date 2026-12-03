/// `qfli_cli_tools.json` 的读写。
///
/// 与 SettingsStore 分开存放，避免整份设置 JSON 的写入队列与它互相覆盖。
/// 文件只保存覆盖路径与紧凑的上次检查结果：不写 PATH、不写命令输出、不写
/// 凭据、不写协议事件与对话内容。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../services/app_paths.dart';
import '../../services/local_store_backend.dart';
import 'cli_tool_catalog.dart';
import 'cli_tool_result.dart';
import 'cli_tool_spec.dart';

/// 设置页使用的存储契约。
///
/// 三个核心方法按设计冻结。`settled` 是排队写入的排空钩子：没有写入队列的
/// 实现返回已完成的 Future，界面与测试在断言持久化前调用。
abstract interface class CliToolStore {
  /// 读出全部持久化状态。只有磁盘读取，不探测任何可执行文件。
  Future<CliToolSettingsSnapshot> load();

  /// 保存或清除一个工具的覆盖路径；`null` 表示清除。
  Future<void> saveOverride(CliToolId id, String? path);

  /// 保存一个工具的最近检查结果。
  Future<void> saveResult(CliToolResult result);

  /// 等待排队中的写入完成；无队列时立即完成。
  Future<void> settled();
}

/// 默认文件名，放在 `AppPaths.storageDirectory()` 下。
const String kCliToolStoreFileName = 'qfli_cli_tools.json';

/// 文件格式版本；读取更高版本时按未知字段忽略处理。
const int kCliToolStoreVersion = 1;

/// 单次读取上限，防止损坏或异常文件被整份载入。
const int kCliToolStoreMaxBytes = 128 * 1024;

/// 默认后端：测试进程用内存，应用进程写存储目录。
///
/// 与 `ToolStateStore` 的约定一致：widget 测试里不留下未完成的真实 I/O。
LocalStoreBackend defaultCliToolStoreBackend() {
  if (Platform.environment['FLUTTER_TEST'] == 'true') {
    return LocalMemoryBackend();
  }
  return const LocalFileBackend(kCliToolStoreFileName);
}

/// 存储读写失败的稳定异常。
///
/// 写入失败时内存状态仍然生效，但必须让调用方知道下次启动读不到这次改动。
class CliToolPersistenceException implements Exception {
  const CliToolPersistenceException(this.message, {this.cause});

  /// 面向界面的说明，陈述实际结果。
  final String message;

  /// 原始异常，便于日志定位。
  final Object? cause;

  @override
  String toString() => 'CliToolPersistenceException: $message';
}

/// 基于 [LocalStoreBackend] 的 store。
///
/// 所有改动走同一条队列：先确保已读盘，再改内存快照，再写整份文档，最后
/// 把写入结果告诉调用方。写入失败不回退内存状态，但也不伪装成功。
class JsonCliToolStore implements CliToolStore {
  JsonCliToolStore({
    LocalStoreBackend? backend,
    Future<String?> Function()? storageDirectory,
  }) : _backend = backend ?? defaultCliToolStoreBackend(),
       _storageDirectory = storageDirectory ?? AppPaths.storageDirectory;

  /// 读文件用的后端；测试可直接换成 [LocalMemoryBackend]。
  final LocalStoreBackend _backend;

  /// 真实写入前确认存储目录确实存在。
  ///
  /// `LocalFileBackend` 在目录不可用时静默返回，直接相信它会报告
  /// “已保存”一个下次启动读不到的改动。
  final Future<String?> Function() _storageDirectory;

  CliToolSettingsSnapshot _snapshot = CliToolSettingsSnapshot.empty;
  Future<void> _queue = Future<void>.value();
  Future<CliToolSettingsSnapshot>? _loading;
  bool _loaded = false;

  /// 最近一次成功读出的快照；未加载时为空。
  CliToolSettingsSnapshot get snapshot => _snapshot;

  bool get isLoaded => _loaded;

  @override
  Future<CliToolSettingsSnapshot> load() {
    final pending = _loading;
    if (pending != null) return pending;
    if (_loaded) return Future<CliToolSettingsSnapshot>.value(_snapshot);
    final future = _loadOnce();
    _loading = future;
    return future;
  }

  Future<CliToolSettingsSnapshot> _loadOnce() async {
    try {
      final raw = await _backend.read();
      _snapshot = decode(raw);
    } on Object {
      _snapshot = CliToolSettingsSnapshot.empty;
    }
    _loaded = true;
    // 读取完成后释放缓存 Future：之后的 load() 返回当前快照，而不是首次
    // 读盘时那一份。
    _loading = null;
    return _snapshot;
  }

  @override
  Future<void> saveOverride(CliToolId id, String? path) => _mutate(() {
    final overrides = Map<CliToolId, String>.from(_snapshot.overrides);
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      overrides.remove(id);
    } else {
      overrides[id] = trimmed;
    }
    _snapshot = CliToolSettingsSnapshot(
      overrides: Map<CliToolId, String>.unmodifiable(overrides),
      results: _snapshot.results,
    );
  });

  @override
  Future<void> saveResult(CliToolResult result) => _mutate(() {
    final results = Map<CliToolId, CliToolResult>.from(_snapshot.results);
    results[result.id] = result;
    _snapshot = CliToolSettingsSnapshot(
      overrides: _snapshot.overrides,
      results: Map<CliToolId, CliToolResult>.unmodifiable(results),
    );
  });

  /// 排队：读盘 → 改快照 → 写整份文档。
  ///
  /// 每次写入都重新序列化当前快照，因此并发调用不会互相覆盖。队列本身
  /// 不承接错误：一次写入失败不会让后续写入全部失败。
  Future<void> _mutate(void Function() change) {
    final result = _queue.then((_) async {
      await load();
      change();
      await _writeSnapshot();
    });
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _writeSnapshot() async {
    final payload = encode(_snapshot);
    try {
      if (_backend is LocalFileBackend) {
        final directory = await _storageDirectory();
        if (directory == null || directory.isEmpty) {
          throw const FileSystemException('没有可写的存储目录');
        }
      }
      await _backend.write(payload);
    } on Object catch (error) {
      throw CliToolPersistenceException(
        '写入 $kCliToolStoreFileName 失败，改动仅在本次会话生效',
        cause: error,
      );
    }
  }

  @override
  Future<void> settled() async {
    while (true) {
      final pending = _queue;
      await pending;
      if (identical(pending, _queue)) return;
    }
  }

  /// 序列化快照。结果按目录顺序输出，便于人工核对差异。
  static String encode(CliToolSettingsSnapshot snapshot) {
    final overrides = <String, String>{};
    for (final spec in kCliToolCatalog) {
      final value = snapshot.overrides[spec.id];
      if (value != null && value.isNotEmpty) overrides[spec.id.id] = value;
    }
    final results = <Map<String, Object?>>[];
    for (final spec in kCliToolCatalog) {
      final result = snapshot.results[spec.id];
      if (result == null) continue;
      results.add(result.toJson());
    }
    return jsonEncode(<String, Object?>{
      'version': kCliToolStoreVersion,
      'overrides': overrides,
      'results': results,
    });
  }

  /// 解析文件内容。任何单条记录损坏只跳过该条，不影响其他工具。
  static CliToolSettingsSnapshot decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return CliToolSettingsSnapshot.empty;
    }
    if (raw.length > kCliToolStoreMaxBytes) {
      return CliToolSettingsSnapshot.empty;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return CliToolSettingsSnapshot.empty;
    }
    if (decoded is! Map) return CliToolSettingsSnapshot.empty;

    final overrides = <CliToolId, String>{};
    final rawOverrides = decoded['overrides'];
    if (rawOverrides is Map) {
      rawOverrides.forEach((Object? key, Object? value) {
        final id = CliToolId.fromId(key);
        if (id == null || value is! String) return;
        final trimmed = value.trim();
        if (trimmed.isEmpty) return;
        overrides[id] = trimmed;
      });
    }

    final results = <CliToolId, CliToolResult>{};
    final rawResults = decoded['results'];
    if (rawResults is List) {
      for (final item in rawResults) {
        final result = CliToolResult.fromJson(item);
        if (result == null) continue;
        // 未知工具 id 已在 fromJson 里过滤；重复记录保留先出现的项。
        results.putIfAbsent(result.id, () => result);
      }
    }

    return CliToolSettingsSnapshot(
      overrides: Map<CliToolId, String>.unmodifiable(overrides),
      results: Map<CliToolId, CliToolResult>.unmodifiable(results),
    );
  }
}

/// 默认存储目录下的路径，供诊断与测试断言。
Future<String?> cliToolStorePath() async {
  try {
    final directory = await AppPaths.storageDirectory();
    if (directory == null || directory.isEmpty) return null;
    return p.join(directory, kCliToolStoreFileName);
  } on Object {
    return null;
  }
}
