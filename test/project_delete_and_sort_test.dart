import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/recycle_bin.dart';
import 'package:qfli_studio_core/shell/desktop_project_table.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/widgets/project_dialogs.dart';
import 'package:qfli_studio_core/workbench/local_copy.dart';

import 'support/symbol_finder.dart';

void main() {
  Project project({
    required String id,
    required String name,
    required String path,
    DateTime? lastOpenedAt,
  }) => Project(
    id: id,
    name: name,
    path: path,
    createdAt: DateTime.utc(2026, 1, 1),
    lastOpenedAt: lastOpenedAt ?? DateTime.utc(2026, 1, 1),
    language: 'dart',
    type: 'dart',
  );

  Future<ProjectStore> newStore(Directory root) async {
    final store = ProjectStore(
      storageFile: File(p.join(root.path, 'projects.json')),
    );
    await store.load();
    return store;
  }

  Future<Project> register(
    ProjectStore store,
    Directory root,
    String name,
  ) async {
    final dir = Directory(p.join(root.path, name))..createSync();
    File(p.join(dir.path, 'main.dart')).writeAsStringSync('void main() {}');
    final result = await store.addExisting(dir.path);
    expect(result.error, isNull);
    return result.project!;
  }

  test(
    'deleteProject keeps files by default and deletes only when asked',
    () async {
      final root = await Directory.systemTemp.createTemp('qfli_delete_sort_');
      addTearDown(() async => root.delete(recursive: true));
      RecycleBin.baseOverride = root.path;
      addTearDown(() {
        RecycleBin.baseOverride = null;
      });
      final store = await newStore(root);

      final kept = await register(store, root, 'kept');
      final keptDir = Directory(kept.path);
      final keepError = await store.deleteProject(kept);
      expect(keepError, isNull);
      expect(keptDir.existsSync(), isTrue);
      expect(store.projects.any((item) => item.id == kept.id), isFalse);

      final removed = await register(store, root, 'removed');
      final removedDir = Directory(removed.path);
      final deleteError = await store.deleteProject(removed, deleteFiles: true);
      expect(deleteError, isNull);
      expect(removedDir.existsSync(), isFalse);
      expect(store.projects.any((item) => item.id == removed.id), isFalse);
      expect(
        Directory(
          p.join(root.path, 'recyclebin', RecycleBin.projectsBin),
        ).existsSync(),
        isTrue,
      );
    },
  );

  testWidgets('delete dialog defaults to list-only and opt-in file deletion', (
    tester,
  ) async {
    final root = p.normalize(p.absolute('work/demo'));
    final demo = project(id: 'p1', name: 'Demo', path: root);

    Future<DeleteProjectChoice> open({required bool checkFiles}) async {
      DeleteProjectChoice? result;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showDeleteProjectDialog(context, demo);
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining(demo.name), findsWidgets);
      expect(find.text(root), findsOneWidget);
      var checkbox = tester.widget<CheckboxListTile>(
        find.byKey(const ValueKey('delete-project-files-checkbox')),
      );
      expect(checkbox.value, isFalse);
      if (checkFiles) {
        await tester.tap(
          find.byKey(const ValueKey('delete-project-files-checkbox')),
        );
        await tester.pumpAndSettle();
        checkbox = tester.widget<CheckboxListTile>(
          find.byKey(const ValueKey('delete-project-files-checkbox')),
        );
        expect(checkbox.value, isTrue);
        expect(find.text('备份并删除文件'), findsOneWidget);
      } else {
        expect(find.text('从列表移除'), findsOneWidget);
      }
      await tester.tap(find.byKey(const ValueKey('delete-project-confirm')));
      await tester.pumpAndSettle();
      return result!;
    }

    final listOnly = await open(checkFiles: false);
    expect(listOnly.confirmed, isTrue);
    expect(listOnly.deleteFiles, isFalse);

    final deleteFiles = await open(checkFiles: true);
    expect(deleteFiles.confirmed, isTrue);
    expect(deleteFiles.deleteFiles, isTrue);
  });

  test('sortDesktopProjects orders every field and direction', () {
    final a = project(
      id: 'a',
      name: 'alpha',
      path: r'C:\tools\beta',
      lastOpenedAt: DateTime.utc(2026, 1, 3),
    );
    final b = project(
      id: 'b',
      name: 'Beta',
      path: r'C:\alpha\z',
      lastOpenedAt: DateTime.utc(2026, 1, 1),
    );
    final c = project(
      id: 'c',
      name: 'carrot',
      path: r'D:\a',
      lastOpenedAt: DateTime.utc(2026, 1, 2),
    );
    final projects = [a, b, c];
    List<String> ids(List<Project> value) => [
      for (final item in value) item.id,
    ];

    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.recent,
          ascending: false,
        ),
      ),
      ['a', 'c', 'b'],
    );
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.name,
          ascending: true,
        ),
      ),
      ['a', 'b', 'c'],
    );
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.name,
          ascending: false,
        ),
      ),
      ['c', 'b', 'a'],
    );
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.path,
          ascending: true,
        ),
      ),
      ['b', 'a', 'c'],
    );

    final sizes = {'a': 10, 'b': 100};
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.size,
          ascending: true,
          sizes: sizes,
        ),
      ),
      ['a', 'b', 'c'],
    );
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.size,
          ascending: false,
          sizes: sizes,
        ),
      ),
      ['b', 'a', 'c'],
    );

    LocalCopyStatus branch(String value) =>
        LocalCopyStatus(phase: LocalCopyPhase.complete, branch: value);
    final statuses = {'a': branch('main'), 'b': branch('dev')};
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.branch,
          ascending: true,
          statuses: statuses,
        ),
      ),
      ['b', 'a', 'c'],
    );
    expect(
      ids(
        sortDesktopProjects(
          projects,
          field: ProjectSortField.branch,
          ascending: false,
          statuses: statuses,
        ),
      ),
      ['a', 'b', 'c'],
    );
  });

  testWidgets('desktop table header click reports the sort field', (
    tester,
  ) async {
    final demo = project(
      id: 'p1',
      name: 'Demo',
      path: p.normalize(p.absolute('work/demo')),
    );
    final sorts = <ProjectSortField>[];
    await tester.pumpWidget(
      _app(
        DesktopProjectTable(
          projects: [demo],
          currentId: null,
          openedIds: const {},
          onOpen: (_) {},
          menuBuilder: (_) => const [],
          sortField: ProjectSortField.name,
          sortAscending: true,
          onSort: sorts.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(findSymbol(MaterialSymbols.arrowBack), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-project-header-size')));
    await tester.pumpAndSettle();
    expect(sorts, [ProjectSortField.size]);
    expect(tester.takeException(), isNull);
  });
}

MaterialApp _app(Widget home) => MaterialApp(
  theme: AppTheme.light,
  home: Scaffold(body: home),
);
