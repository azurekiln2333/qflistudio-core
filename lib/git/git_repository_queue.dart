import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Coordinates separate pages that refer to the same physical repository.
abstract final class GitRepositoryQueue {
  static final Map<String, Future<void>> _tails = {};

  static Future<T> run<T>(String root, Future<T> Function() action) async {
    // NTFS 挂载点、网络盘与杀软都可能让同步解析符号链接卡死 UI 线程。
    var key = p.normalize(p.absolute(root));
    try {
      key = await Directory(key).resolveSymbolicLinks();
    } on FileSystemException {
      // init/clone may refer to a directory that does not exist yet.
    }
    if (Platform.isWindows) key = key.toLowerCase();
    final previous = _tails[key] ?? Future<void>.value();
    final completer = Completer<T>();
    late final Future<void> tail;
    tail = previous
        .then((_) async {
          try {
            completer.complete(await action());
          } catch (error, stack) {
            completer.completeError(error, stack);
          }
        })
        .whenComplete(() {
          if (identical(_tails[key], tail)) _tails.remove(key);
        });
    _tails[key] = tail;
    return completer.future;
  }
}
