// 首页筛选条顺序的本地存储（screens.md §1 第 3 项：「筛选条可长按拖动排序」）。
//
// 与 HomeTabOrderStore（旧标签条，存 List<ProjectScope>）完全独立：筛选条
// 的 id 是「全部 / 收藏 / 没推送 / 没备份 / 没下载 / 复刻来的 / 按语言 /
// 按 GitHub 账号」，和旧的 ProjectScope 枚举不是一回事。这里只存筛选条
// 顺序，复用同一套 LocalStoreBackend 模式：一个小 JSON 文件，损坏或旧格式
// 一律按「没存过」处理——丢一个排好的顺序绝不能挡住首页。
//
// id 编码：固定项用稳定字符串（all、favorite、unpushed、notBackedUp、
// notDownloaded、fork）；动态项带参数（language:<lang>、account:<login>），
// 这样换语言集、换账号后旧顺序里失效的项自然被丢弃。

import 'dart:convert';

import '../services/local_store_backend.dart';

/// 一个筛选条 id。固定项没有参数，动态项（按语言 / 按 GitHub 账号）带
/// [argument]。按 [key] 判等与排序存储。
class HomeFilterKey {
  const HomeFilterKey(this.kind, [this.argument]);

  /// 固定项 kind：all、favorite、unpushed、notBackedUp、notDownloaded、fork。
  /// 动态项 kind：language、account。
  final String kind;

  /// language 的语言值、account 的 GitHub 登录名；固定项为 null。
  final String? argument;

  /// 序列化用的稳定 key。
  String get key => argument == null ? kind : '$kind:$argument';

  static HomeFilterKey? parse(String raw) {
    const fixed = {
      'all',
      'favorite',
      'unpushed',
      'notBackedUp',
      'notDownloaded',
      'fork',
    };
    if (fixed.contains(raw)) return HomeFilterKey(raw);
    final colon = raw.indexOf(':');
    if (colon <= 0 || colon == raw.length - 1) return null;
    final kind = raw.substring(0, colon);
    if (kind != 'language' && kind != 'account') return null;
    return HomeFilterKey(kind, raw.substring(colon + 1));
  }

  @override
  bool operator ==(Object other) =>
      other is HomeFilterKey &&
      other.kind == kind &&
      other.argument == argument;

  @override
  int get hashCode => Object.hash(kind, argument);
}

/// 筛选条顺序存储。payload 形如 `{"version": 1, "order": ["all", ...]}`。
class HomeFilterOrderStore {
  HomeFilterOrderStore({LocalStoreBackend? backend})
    : _backend = backend ?? const LocalFileBackend('home_filter_order.json');

  static const int schemaVersion = 1;

  final LocalStoreBackend _backend;

  List<String> _order = const [];
  Future<void>? _loading;
  Future<void>? _writes;
  bool _loaded = false;

  bool get isLoaded => _loaded;

  /// Whether [load] can read right now instead of starting a storage probe.
  bool get canReadNow => _backend.isReady;

  /// The saved order of filter keys; empty before [load] runs or when nothing
  /// was saved.
  List<String> get order => List.unmodifiable(_order);

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final payload = await _backend.read();
      if (payload != null) _order = _decode(payload);
    } catch (_) {
      // A corrupt file only costs the saved order, never the app.
      _order = const [];
    }
    _loaded = true;
  }

  static List<String> _decode(String payload) {
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return const [];
    final raw = decoded['order'];
    if (raw is! List) return const [];
    final order = <String>[];
    for (final entry in raw) {
      if (entry is! String) continue;
      if (HomeFilterKey.parse(entry) == null) continue;
      if (order.contains(entry)) continue;
      order.add(entry);
    }
    return order;
  }

  String _encode() => jsonEncode({'version': schemaVersion, 'order': _order});

  /// Replaces the saved order. Later calls win; the intermediate order of a
  /// drag that fires several updates never reaches the disk twice.
  Future<void> save(List<String> order) {
    _order = List.unmodifiable(order);
    _loaded = true;
    return _enqueueWrite();
  }

  Future<void> _enqueueWrite() {
    final previous = _writes ?? Future.value();
    final next = previous.then((_) => _backend.write(_encode()));
    _writes = next.catchError((_) {});
    return next;
  }
}
