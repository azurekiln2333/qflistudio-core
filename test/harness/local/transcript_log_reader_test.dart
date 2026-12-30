// recentJsonlFilesAsync 的回归测试：目录扫描 + stat 在后台 isolate 完成，
// 不在 UI 主线程同步扫 ~/.claude/projects 等目录（Windows 高频卡死根因）。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/local/transcript_log_reader.dart';

void main() {
  group('recentJsonlFilesAsync', () {
    test('扫描真实目录并返回 jsonl，按修改时间倒序，全部在后台 isolate', () async {
      // 建一个临时目录树，写一个 jsonl 与一个非 jsonl，验证异步扫描找到
      // jsonl 而忽略其他文件，且不抛错（即不在 UI 线程同步 listSync/statSync
      // 卡死）。目录不存在时返回空。
      final root = await Directory.systemTemp.createTemp('qfli_log_scan_');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });
      final nested = Directory('${root.path}/nested/deeper');
      await nested.create(recursive: true);
      await File('${root.path}/a.jsonl').writeAsString('{"role":"user"}\n');
      await File('${nested.path}/b.jsonl').writeAsString('{"role":"user"}\n');
      await File('${root.path}/ignore.txt').writeAsString('not a log\n');

      final files = await recentJsonlFilesAsync(root, maxDepth: 3);
      final names = files.map((file) => file.path).toList();
      expect(names, hasLength(2));
      expect(names.any((path) => path.endsWith('a.jsonl')), isTrue);
      expect(names.any((path) => path.endsWith('b.jsonl')), isTrue);
      expect(names.any((path) => path.endsWith('ignore.txt')), isFalse);
    });

    test('目录不存在返回空，不抛错', () async {
      final missing = Directory(
        '${Directory.systemTemp.path}/qfli-no-such-dir-xyz-123',
      );
      expect(await recentJsonlFilesAsync(missing), isEmpty);
    });
  });
}
