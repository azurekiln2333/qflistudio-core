import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'content_repository.dart';

/// Offline repository backed by the two aggregate package assets.
class AssetContentRepository implements ContentRepository {
  AssetContentRepository({AssetBundle? bundle})
    : _bundle = bundle ?? rootBundle;

  static const tutorialAsset = 'assets/content/tutorials.json';
  static const exampleAsset = 'assets/content/examples.json';

  final AssetBundle _bundle;
  Future<ContentCatalog>? _catalogFuture;

  @override
  Future<ContentCatalog> load() => _catalogFuture ??= _loadCatalog();

  @override
  Future<List<TutorialContent>> tutorials({
    ContentFilter filter = const ContentFilter(),
  }) async {
    final catalog = await load();
    return [
      for (final tutorial in catalog.tutorials)
        if (filter.matches(tutorial)) tutorial,
    ];
  }

  @override
  Future<List<ExampleContent>> examples({
    ContentFilter filter = const ContentFilter(),
  }) async {
    final catalog = await load();
    return [
      for (final example in catalog.examples)
        if (filter.matches(example)) example,
    ];
  }

  Future<ContentCatalog> _loadCatalog() async {
    final sources = await Future.wait([
      _loadString(tutorialAsset),
      _loadString(exampleAsset),
    ]);
    // AssetBundle already decodes large UTF-8 assets off the UI isolate. Move
    // JSON decoding and construction of every content model off it as well.
    return compute(_parseCatalog, sources, debugLabel: 'parse-content-catalog');
  }

  Future<String> _loadString(String asset) async {
    final keys = <String>['packages/qfli_studio_core/$asset', asset];
    final failures = <String>[];
    for (final key in keys) {
      try {
        // cache: false：解析完就把数 MB 的原始 JSON 字符串放掉，不让
        // rootBundle 的字符串缓存把它们永久驻留在内存里。
        return await _bundle.loadString(key, cache: false);
      } on FlutterError catch (error) {
        failures.add('$key: ${error.message}');
      } on Exception catch (error) {
        failures.add('$key: $error');
      }
    }
    throw ContentAssetException(asset, failures);
  }
}

ContentCatalog _parseCatalog(List<String> sources) => ContentCatalog.fromJson(
  tutorialsSource: sources[0],
  examplesSource: sources[1],
);

class ContentAssetException implements Exception {
  const ContentAssetException(this.asset, this.failures);

  final String asset;
  final List<String> failures;

  @override
  String toString() =>
      'Unable to load content asset $asset: ${failures.join(' | ')}';
}
