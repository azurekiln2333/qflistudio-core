// ProjectAgentMatcher 的路径匹配测试：精确路径、Windows 盘符大小写、子目录
// 前缀、嵌套项目最长前缀、Git worktree 追溯、Temp / 用户家目录排除。
//
// 本地不跑测试（brief 规定），这些用例交给云端 CI。

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/project_agent_matcher.dart';

import 'support/fake_harness_host.dart';

void main() {
  group('ProjectAgentMatcher.resolveGitWorktreeMainRoot', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('qfli_matcher_wt_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    test('traces a worktree .git file back to the main repository root', () {
      final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
        ..createSync();
      Directory(
        p.join(mainRepo.path, '.git', 'worktrees', 'hotfix'),
      ).createSync(recursive: true);

      final worktree = Directory(p.join(tempRoot.path, 'Temp', 'repo-hotfix'))
        ..createSync(recursive: true);
      // Real worktree pointer: `.git` is a file whose gitdir lives under the
      // main repository's `.git/worktrees/<name>`.
      File(p.join(worktree.path, '.git')).writeAsStringSync(
        'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'hotfix')}',
      );

      final resolved = ProjectAgentMatcher.resolveGitWorktreeMainRoot(
        worktree.path,
      );
      expect(resolved, isNotNull);
      expect(p.normalize(resolved!), p.normalize(mainRepo.path));
    });

    test(
      'traces a nested subdirectory of a worktree back to the main root',
      () {
        final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
          ..createSync();
        Directory(
          p.join(mainRepo.path, '.git', 'worktrees', 'feat'),
        ).createSync(recursive: true);

        final worktree = Directory(p.join(tempRoot.path, 'repo-feat'))
          ..createSync();
        File(p.join(worktree.path, '.git')).writeAsStringSync(
          'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'feat')}',
        );
        final nested = Directory(p.join(worktree.path, 'lib', 'src'))
          ..createSync(recursive: true);

        final resolved = ProjectAgentMatcher.resolveGitWorktreeMainRoot(
          nested.path,
        );
        expect(resolved, isNotNull);
        expect(p.normalize(resolved!), p.normalize(mainRepo.path));
      },
    );

    test('returns null for a main repository (`.git` is a directory)', () {
      final mainRepo = Directory(p.join(tempRoot.path, 'plain_repo'))
        ..createSync();
      Directory(p.join(mainRepo.path, '.git')).createSync();

      expect(
        ProjectAgentMatcher.resolveGitWorktreeMainRoot(mainRepo.path),
        isNull,
      );
    });

    test('returns null when no .git exists anywhere up the tree', () {
      final plain = Directory(p.join(tempRoot.path, 'plain', 'sub'))
        ..createSync(recursive: true);
      expect(
        ProjectAgentMatcher.resolveGitWorktreeMainRoot(plain.path),
        isNull,
      );
    });
  });

  group('ProjectAgentMatcher.resolveProjectRootForCwd', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('qfli_matcher_root_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    test('finds the nearest project root from a nested cwd', () {
      final project = Directory(p.join(tempRoot.path, 'proj'))..createSync();
      File(p.join(project.path, 'pubspec.yaml')).writeAsStringSync('name: a');
      final nested = Directory(p.join(project.path, 'lib', 'src'))
        ..createSync(recursive: true);

      final resolved = ProjectAgentMatcher.resolveProjectRootForCwd(
        nested.path,
      );
      expect(resolved, isNotNull);
      expect(p.normalize(resolved!), p.normalize(project.path));
    });

    test('recognizes a .git directory as a project root', () {
      final project = Directory(p.join(tempRoot.path, 'gitproj'))..createSync();
      Directory(p.join(project.path, '.git')).createSync();

      final resolved = ProjectAgentMatcher.resolveProjectRootForCwd(
        project.path,
      );
      expect(resolved, isNotNull);
      expect(p.normalize(resolved!), p.normalize(project.path));
    });

    test('returns null for a directory under Temp', () {
      final underTemp = Directory(p.join(tempRoot.path, 'Temp', 'scratch'))
        ..createSync(recursive: true);
      // No marker anywhere: excluded at the Temp container level.
      expect(
        ProjectAgentMatcher.resolveProjectRootForCwd(underTemp.path),
        isNull,
      );
    });

    test('returns null for a directory under ARecyclerBin', () {
      final underBin = Directory(
        p.join(tempRoot.path, 'ARecyclerBin', 'old_repo'),
      )..createSync(recursive: true);
      expect(
        ProjectAgentMatcher.resolveProjectRootForCwd(underBin.path),
        isNull,
      );
    });

    test('returns null for the user home directory root itself', () {
      final home =
          Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      if (home == null) return; // 环境缺省时跳过（CI 必有）。
      expect(ProjectAgentMatcher.resolveProjectRootForCwd(home), isNull);
    });

    test('a worktree cwd resolves to the main repository project root', () {
      final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
        ..createSync();
      File(p.join(mainRepo.path, 'go.mod')).writeAsStringSync('module m');
      Directory(
        p.join(mainRepo.path, '.git', 'worktrees', 'wt1'),
      ).createSync(recursive: true);

      final worktree = Directory(p.join(tempRoot.path, 'Temp', 'wt1'))
        ..createSync(recursive: true);
      File(p.join(worktree.path, '.git')).writeAsStringSync(
        'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'wt1')}',
      );

      // cwd 在 Temp 下的 worktree 里：追溯回主仓根，且主仓根有 go.mod。
      final resolved = ProjectAgentMatcher.resolveProjectRootForCwd(
        worktree.path,
      );
      expect(resolved, isNotNull);
      expect(p.normalize(resolved!), p.normalize(mainRepo.path));
    });
  });

  group('ProjectAgentMatcher.matchProjectForSession', () {
    Project makeProject(String path, {String id = 'p'}) => Project(
      id: id,
      name: p.basename(path),
      path: path,
      createdAt: DateTime(2026, 1, 1),
      lastOpenedAt: DateTime(2026, 1, 1),
    );

    test('matches an exact path', () {
      final project = makeProject(r'D:\code\app', id: 'a');
      expect(
        ProjectAgentMatcher.matchProjectForSession(r'D:\code\app', [project]),
        same(project),
      );
    });

    test('matches Windows drive-letter case insensitively', () {
      final project = makeProject(r'D:\code\app', id: 'a');
      expect(
        ProjectAgentMatcher.matchProjectForSession(r'd:\code\app', [project]),
        same(project),
      );
    });

    test('matches a subdirectory of a project', () {
      final project = makeProject(r'D:\code\app', id: 'a');
      expect(
        ProjectAgentMatcher.matchProjectForSession(r'D:\code\app\lib\src', [
          project,
        ]),
        same(project),
      );
    });

    test('prefers the longest prefix among nested projects', () {
      final parent = makeProject(r'D:\code', id: 'parent');
      final child = makeProject(r'D:\code\app', id: 'child');
      final grandchild = makeProject(r'D:\code\app\packages\sub', id: 'grand');
      final projects = [parent, child, grandchild];

      // cwd 落在最深层项目里：取最长前缀（grandchild），不是 parent。
      expect(
        ProjectAgentMatcher.matchProjectForSession(
          r'D:\code\app\packages\sub\lib',
          projects,
        ),
        same(grandchild),
      );
      // cwd 只落在 child 层：匹配 child 而不是 parent。
      expect(
        ProjectAgentMatcher.matchProjectForSession(
          r'D:\code\app\lib',
          projects,
        ),
        same(child),
      );
    });

    test('does not match a sibling sharing a name prefix', () {
      final project = makeProject(r'D:\code\app', id: 'a');
      // `D:\code\app2` 不是 `D:\code\app` 的子目录（路径段比较）。
      expect(
        ProjectAgentMatcher.matchProjectForSession(r'D:\code\app2', [project]),
        isNull,
      );
    });

    test('matches a worktree cwd back to its main project', () async {
      final tempRoot = await Directory.systemTemp.createTemp('qfli_match_wt_');
      try {
        final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
          ..createSync();
        File(p.join(mainRepo.path, 'go.mod')).writeAsStringSync('module m');
        Directory(
          p.join(mainRepo.path, '.git', 'worktrees', 'wt1'),
        ).createSync(recursive: true);

        final worktree = Directory(p.join(tempRoot.path, 'Temp', 'wt1'))
          ..createSync(recursive: true);
        File(p.join(worktree.path, '.git')).writeAsStringSync(
          'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'wt1')}',
        );

        final project = makeProject(mainRepo.path, id: 'main');
        expect(
          ProjectAgentMatcher.matchProjectForSession(worktree.path, [project]),
          same(project),
        );
      } finally {
        if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
      }
    });

    test('returns null for an empty or null cwd', () {
      final project = makeProject(r'D:\code\app', id: 'a');
      expect(
        ProjectAgentMatcher.matchProjectForSession(null, [project]),
        isNull,
      );
      expect(ProjectAgentMatcher.matchProjectForSession('', [project]), isNull);
      expect(
        ProjectAgentMatcher.matchProjectForSession('   ', [project]),
        isNull,
      );
    });
  });

  group('ProjectAgentMatcher.sessionsForProject', () {
    Project makeProject(String path, {String id = 'p'}) => Project(
      id: id,
      name: p.basename(path),
      path: path,
      createdAt: DateTime(2026, 1, 1),
      lastOpenedAt: DateTime(2026, 1, 1),
    );

    test('collects sessions whose cwd is the project or its subdirectory', () {
      final project = makeProject(r'D:\code\app');
      final exact = fakeSession(hostId: 'h', id: 's1', cwd: r'D:\code\app');
      final nested = fakeSession(
        hostId: 'h',
        id: 's2',
        cwd: r'D:\code\app\lib',
      );
      final other = fakeSession(hostId: 'h', id: 's3', cwd: r'D:\code\other');
      final noCwd = fakeSession(hostId: 'h', id: 's4');

      final matched = ProjectAgentMatcher.sessionsForProject(project, [
        exact,
        nested,
        other,
        noCwd,
      ]);
      expect(matched.map((s) => s.id), containsAll(['s1', 's2']));
      expect(matched.map((s) => s.id), isNot(contains('s3')));
      expect(matched.map((s) => s.id), isNot(contains('s4')));
    });

    test('collects sessions from a git worktree of the project', () async {
      final tempRoot = await Directory.systemTemp.createTemp('qfli_sess_wt_');
      try {
        final mainRepo = Directory(p.join(tempRoot.path, 'main_repo'))
          ..createSync();
        File(p.join(mainRepo.path, 'go.mod')).writeAsStringSync('module m');
        Directory(
          p.join(mainRepo.path, '.git', 'worktrees', 'wt1'),
        ).createSync(recursive: true);
        final worktree = Directory(p.join(tempRoot.path, 'Temp', 'wt1'))
          ..createSync(recursive: true);
        File(p.join(worktree.path, '.git')).writeAsStringSync(
          'gitdir: ${p.join(mainRepo.path, '.git', 'worktrees', 'wt1')}',
        );

        final project = makeProject(mainRepo.path);
        final inWorktree = fakeSession(
          hostId: 'h',
          id: 'wt',
          cwd: worktree.path,
        );
        final matched = ProjectAgentMatcher.sessionsForProject(project, [
          inWorktree,
        ]);
        expect(matched.map((s) => s.id), ['wt']);
      } finally {
        if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
      }
    });
  });
}
