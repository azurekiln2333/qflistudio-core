// 「远端与同步」卡的最小 remotes 接口：脱敏、领先/落后、未跟踪、取消。

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/workbench/remote_sync_status.dart';

void main() {
  group('redactRemoteUrl', () {
    test('strips userinfo, tokens and passwords from http(s) URLs', () {
      expect(
        RemoteSyncInspector.redactRemoteUrl(
          'https://oauth2:SECRET_TOKEN@gitlab.com/team/app.git',
        ),
        'gitlab.com/team/app.git',
      );
      expect(
        RemoteSyncInspector.redactRemoteUrl(
          'https://alice@github.com/me/app.git',
        ),
        'github.com/me/app.git',
      );
      // 查询参数与 fragment 也可能藏 token，一并去掉。
      expect(
        RemoteSyncInspector.redactRemoteUrl(
          'https://github.com/me/app.git?token=abc#frag',
        ),
        'github.com/me/app.git',
      );
    });

    test('keeps host/path for clean https, ssh and scp-style URLs', () {
      expect(
        RemoteSyncInspector.redactRemoteUrl('https://github.com/me/app.git'),
        'github.com/me/app.git',
      );
      expect(
        RemoteSyncInspector.redactRemoteUrl('ssh://git@github.com/me/app.git'),
        'github.com/me/app.git',
      );
      expect(
        RemoteSyncInspector.redactRemoteUrl('git@github.com:me/app.git'),
        'github.com:me/app.git',
      );
    });

    test('local paths have no credentials to hide and stay as-is', () {
      expect(
        RemoteSyncInspector.redactRemoteUrl('/srv/git/app.git'),
        '/srv/git/app.git',
      );
    });
  });

  group('RemoteSyncInspector.inspect', () {
    test('reports redacted urls and per-remote ahead/behind', () async {
      final calls = <List<String>>[];
      Future<({int code, String out, String err})> runner(
        String cwd,
        List<String> args,
      ) async {
        calls.add(args);
        if (args.join(' ') == 'remote') {
          return (code: 0, out: 'origin\nupstream\n', err: '');
        }
        if (args.join(' ') == 'remote get-url -- origin') {
          return (
            code: 0,
            out: 'https://oauth2:SECRET@gitlab.com/team/app.git\n',
            err: '',
          );
        }
        if (args.join(' ') == 'remote get-url -- upstream') {
          return (code: 0, out: 'git@github.com:me/app.git\n', err: '');
        }
        if (args.join(' ') ==
            'rev-parse --verify --quiet refs/remotes/origin/main') {
          return (code: 0, out: 'abc123\n', err: '');
        }
        if (args.join(' ') ==
            'rev-parse --verify --quiet refs/remotes/upstream/main') {
          return (code: 1, out: '', err: '');
        }
        if (args.join(' ') == 'rev-list --count origin/main..HEAD') {
          return (code: 0, out: '2\n', err: '');
        }
        if (args.join(' ') == 'rev-list --count HEAD..origin/main') {
          return (code: 0, out: '3\n', err: '');
        }
        throw StateError('unexpected call: $args');
      }

      final report = await RemoteSyncInspector(
        runner: runner,
      ).inspect('/repo', branch: 'main');

      expect(report.remotes, hasLength(2));
      expect(report.remotes[0].name, 'origin');
      expect(report.remotes[0].url, 'gitlab.com/team/app.git');
      expect(report.remotes[0].tracked, isTrue);
      expect(report.remotes[0].ahead, 2);
      expect(report.remotes[0].behind, 3);
      expect(report.remotes[1].name, 'upstream');
      expect(report.remotes[1].url, 'github.com:me/app.git');
      expect(report.remotes[1].tracked, isFalse);
      expect(report.remotes[1].ahead, isNull);
      expect(report.remotes[1].behind, isNull);
    });

    test('untracked when there is no current branch', () async {
      Future<({int code, String out, String err})> runner(
        String cwd,
        List<String> args,
      ) async {
        if (args.join(' ') == 'remote') {
          return (code: 0, out: 'origin\n', err: '');
        }
        if (args.join(' ') == 'remote get-url -- origin') {
          return (code: 0, out: 'https://github.com/me/app.git\n', err: '');
        }
        throw StateError('unexpected call: $args');
      }

      final report = await RemoteSyncInspector(runner: runner).inspect('/repo');
      expect(report.remotes.single.tracked, isFalse);
      expect(report.remotes.single.ahead, isNull);
    });

    test(
      'not a repository yields an empty report instead of throwing',
      () async {
        Future<({int code, String out, String err})> runner(
          String cwd,
          List<String> args,
        ) async => (code: 128, out: '', err: 'fatal: not a git repository');

        final report = await RemoteSyncInspector(
          runner: runner,
        ).inspect('/repo', branch: 'main');
        expect(report.remotes, isEmpty);
      },
    );

    test(
      'cancel aborts the in-flight query and the instance stays usable',
      () async {
        final gates = <Completer<void>>[];
        var blocked = false;
        Future<({int code, String out, String err})> runner(
          String cwd,
          List<String> args,
        ) async {
          // 只在第一次调用时堵住，模拟在飞查询；之后调用立即返回。
          if (!blocked) {
            blocked = true;
            final gate = Completer<void>();
            gates.add(gate);
            await gate.future;
          }
          if (args.join(' ') == 'remote') {
            return (code: 0, out: 'origin\n', err: '');
          }
          if (args.join(' ') == 'remote get-url -- origin') {
            return (code: 0, out: 'https://github.com/me/app.git\n', err: '');
          }
          return (code: 1, out: '', err: '');
        }

        final inspector = RemoteSyncInspector(runner: runner);
        final first = inspector.inspect('/repo', branch: 'main');
        await Future<void>.delayed(Duration.zero);
        expect(gates, hasLength(1));
        inspector.cancel();
        gates.single.complete();
        await expectLater(first, throwsA(isA<RemoteSyncCancelled>()));

        // 同一个实例取消后还能开新查询。
        final report = await inspector.inspect('/repo', branch: 'main');
        expect(report.remotes.single.name, 'origin');
      },
    );

    testWidgets(
      'plain directory without .git returns empty without pending timers',
      (tester) async {
        final dir = await tester.runAsync(
          () => Directory.systemTemp.createTemp('remote_sync_non_git_'),
        );
        addTearDown(() async {
          await tester.runAsync(() async {
            if (dir != null && dir.existsSync()) {
              await dir.delete(recursive: true);
            }
          });
        });

        // Invoke inside the fakeAsync zone (as widgets do) so any spawned
        // git subprocess timeout timer would trigger `!timersPending`.
        RemoteSyncReport? report;
        final future = RemoteSyncInspector()
            .inspect(dir!.path)
            .then((value) => report = value);
        for (var i = 0; i < 20 && report == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await future;
        expect(report?.remotes, isEmpty);
      },
    );
  });
}
