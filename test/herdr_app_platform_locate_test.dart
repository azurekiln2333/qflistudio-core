// locateHerdrAppExecutable 的回归测试：默认（真实磁盘）探针在未注入时整段
// 发现放进后台 isolate，空 PATH 不阻塞、不抛错、返回 null；注入探针保持
// 原同步路径 100% 兼容。
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_app_platform.dart';

void main() {
  group('locateHerdrAppExecutable', () {
    test('prefers an injected explicit path on the sync path', () async {
      final path = await locateHerdrAppExecutable(
        explicitPath: r'D:\tools\herdr-core.exe',
        environment: const <String, String>{'PATH': ''},
        isExecutable: (candidate) => candidate == r'D:\tools\herdr-core.exe',
        isWindows: true,
        isMacOS: false,
      );
      expect(path, r'D:\tools\herdr-core.exe');
    });

    test(
      'honours QFLI_HERDR_APP_PATH before PATH with an injected probe',
      () async {
        final path = await locateHerdrAppExecutable(
          environment: const <String, String>{
            'QFLI_HERDR_APP_PATH': r'D:\custom\herdr-core.exe',
            'PATH': r'D:\bin',
          },
          isExecutable: (candidate) =>
              candidate == r'D:\custom\herdr-core.exe' ||
              candidate == r'D:\bin\herdr-core.exe',
          isWindows: true,
          isMacOS: false,
        );
        expect(path, r'D:\custom\herdr-core.exe');
      },
    );

    test(
      'empty PATH with default probes returns null off the UI isolate',
      () async {
        // 未注入 isExecutable / listDirectory：整段默认磁盘探测放进
        // Isolate.run（同步扫 PATH / 安装目录，不能卡 UI 主线程）。空 PATH
        // 与不存在的目录保证真实默认探针不命中，断言异步路径返回 null 而
        // 不是抛错或卡死。
        final path = await locateHerdrAppExecutable(
          environment: const <String, String>{
            'PATH': '',
            'HOME': '/nonexistent-qfli-home-xyz',
            'USERPROFILE': r'C:\nonexistent-qfli-home-xyz',
          },
          isWindows: false,
          isMacOS: false,
        );
        expect(path, isNull);
      },
    );

    test('reports missing when injected probe matches nothing', () async {
      final path = await locateHerdrAppExecutable(
        environment: const <String, String>{'PATH': '', 'HOME': '/home/dev'},
        isExecutable: (_) => false,
        listDirectory: (_) => const <String>[],
        isWindows: false,
        isMacOS: false,
      );
      expect(path, isNull);
    });
  });
}
