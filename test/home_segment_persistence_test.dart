// Tests for the Home segment-control persistence added to HomeTabOrderStore:
// `workspaceSelected` lives in the same home_project_tabs.json payload as the
// tab order, defaults to projects, tolerates unknown/missing values, and is
// never clobbered by an in-flight read. Do not run locally.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/pages/home_project_tabs.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HomeTabOrderStore.workspaceSelected', () {
    test('defaults to projects before any load', () {
      final store = HomeTabOrderStore(backend: LocalMemoryBackend());
      expect(store.workspaceSelected, isFalse);
    });

    test('saveWorkspaceSelected flips the flag and writes it', () async {
      final backend = LocalMemoryBackend();
      final store = HomeTabOrderStore(backend: backend);
      await store.saveWorkspaceSelected(true);
      expect(store.workspaceSelected, isTrue);
      final decoded = jsonDecode(backend.payload!) as Map;
      expect(decoded['workspaceSelected'], isTrue);
    });

    test('the flag survives a round trip through the backend', () async {
      final backend = LocalMemoryBackend();
      final writer = HomeTabOrderStore(backend: backend);
      await writer.saveWorkspaceSelected(true);

      final reader = HomeTabOrderStore(backend: backend);
      await reader.load();
      expect(reader.workspaceSelected, isTrue);
    });

    test(
      'a payload without the field reads as projects (old payload)',
      () async {
        final backend = LocalMemoryBackend(
          jsonEncode({
            'version': 1,
            'order': ['history', 'all'],
          }),
        );
        final store = HomeTabOrderStore(backend: backend);
        await store.load();
        expect(store.workspaceSelected, isFalse);
        // The tab order still reads back; the new field does not break it.
        expect(store.order, [ProjectScope.history, ProjectScope.all]);
      },
    );

    test(
      'a non-bool value reads as projects (unknown value tolerance)',
      () async {
        for (final bad in ['yes', 1, 0, null]) {
          final backend = LocalMemoryBackend(
            jsonEncode({
              'version': 1,
              'order': <String>[],
              'workspaceSelected': bad,
            }),
          );
          final store = HomeTabOrderStore(backend: backend);
          await store.load();
          expect(store.workspaceSelected, isFalse, reason: 'value: $bad');
        }
      },
    );

    test('a corrupt payload reads as projects, not an error', () async {
      final store = HomeTabOrderStore(backend: LocalMemoryBackend('{not json'));
      await store.load();
      expect(store.workspaceSelected, isFalse);
    });

    test('saveWorkspaceSelected keeps the saved tab order', () async {
      final backend = LocalMemoryBackend();
      final store = HomeTabOrderStore(backend: backend);
      await store.save([ProjectScope.favorite, ProjectScope.all]);
      await store.saveWorkspaceSelected(true);
      final decoded = jsonDecode(backend.payload!) as Map;
      expect(decoded['order'], ['favorite', 'all']);
      expect(decoded['workspaceSelected'], isTrue);
      expect(store.order, [ProjectScope.favorite, ProjectScope.all]);
    });

    test('save(order) keeps the saved segment flag', () async {
      final backend = LocalMemoryBackend();
      final store = HomeTabOrderStore(backend: backend);
      await store.saveWorkspaceSelected(true);
      await store.save([ProjectScope.all, ProjectScope.history]);
      final decoded = jsonDecode(backend.payload!) as Map;
      expect(decoded['workspaceSelected'], isTrue);
      expect(decoded['order'], ['all', 'history']);
      expect(store.workspaceSelected, isTrue);
    });

    test('a save issued before a read is not clobbered by that read', () async {
      // The backend still holds an old payload that says "projects". Saving
      // "workspaces" awaits the in-flight load first, then writes, so the
      // final in-memory and on-disk value is the saved one, not the stale read.
      final backend = LocalMemoryBackend(
        jsonEncode({
          'version': 1,
          'order': <String>[],
          'workspaceSelected': false,
        }),
      );
      final store = HomeTabOrderStore(backend: backend);
      await store.saveWorkspaceSelected(true);
      expect(store.workspaceSelected, isTrue);
      final decoded = jsonDecode(backend.payload!) as Map;
      expect(decoded['workspaceSelected'], isTrue);
    });
  });
}
