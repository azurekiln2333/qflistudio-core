@Timeout(Duration(seconds: 20))
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_store.dart';
import 'package:qfli_studio_core/services/local_store_backend.dart';

void main() {
  group('enum decoding', () {
    test('every CliDiscoveryStatus survives a lowercase round trip', () {
      // 持久化写的是 `name`（camelCase），重读时输入不区分大小写。两侧
      // 必须同规则，否则多词状态在重启后静默丢失。
      for (final status in CliDiscoveryStatus.values) {
        expect(
          CliDiscoveryStatus.fromName(status.name),
          status,
          reason: '${status.name} exact',
        );
        expect(
          CliDiscoveryStatus.fromName(status.name.toUpperCase()),
          status,
          reason: '${status.name} upper',
        );
        expect(
          CliDiscoveryStatus.fromName('  ${status.name.toLowerCase()}  '),
          status,
          reason: '${status.name} lower+spaces',
        );
      }
    });

    test('every CliPathSource survives a lowercase round trip', () {
      for (final source in CliPathSource.values) {
        expect(
          CliPathSource.fromName(source.name),
          source,
          reason: source.name,
        );
        expect(
          CliPathSource.fromName(source.name.toUpperCase()),
          source,
          reason: '${source.name} upper',
        );
      }
    });

    test('every CliToolId survives a lowercase round trip', () {
      for (final tool in CliToolId.values) {
        expect(CliToolId.fromId(tool.id), tool, reason: tool.id);
        expect(
          CliToolId.fromId(tool.id.toUpperCase()),
          tool,
          reason: '${tool.id} upper',
        );
      }
      expect(CliToolId.fromId('cursor-agent'), CliToolId.cursorAgent);
    });

    test('unknown and non-string values stay null', () {
      expect(CliDiscoveryStatus.fromName('nope'), isNull);
      expect(CliDiscoveryStatus.fromName(null), isNull);
      expect(CliDiscoveryStatus.fromName(7), isNull);
      expect(CliPathSource.fromName('nope'), isNull);
      expect(CliPathSource.fromName(<String>[]), isNull);
      expect(CliToolId.fromId('nope'), isNull);
      expect(CliToolId.fromId(1), isNull);
    });
  });

  group('CliToolResult JSON', () {
    test('round-trips every field', () {
      final checkedAt = DateTime.utc(2026, 12, 2, 10, 30);
      final result = CliToolResult(
        id: CliToolId.claude,
        status: CliDiscoveryStatus.available,
        checkedAt: checkedAt,
        resolvedPath: r'C:\Users\dev\AppData\Roaming\npm\claude.cmd',
        version: '2.0.1 (Claude Code)',
        pathSource: CliPathSource.system,
        diagnosticCode: 'shell_shim',
      );

      final decoded = CliToolResult.fromJson(result.toJson())!;
      expect(decoded.id, CliToolId.claude);
      expect(decoded.status, CliDiscoveryStatus.available);
      expect(decoded.checkedAt, checkedAt);
      expect(decoded.resolvedPath, result.resolvedPath);
      expect(decoded.version, result.version);
      expect(decoded.pathSource, CliPathSource.system);
      expect(decoded.diagnosticCode, 'shell_shim');
    });

    test('omits null fields and keeps a never-checked record readable', () {
      const result = CliToolResult(
        id: CliToolId.gh,
        status: CliDiscoveryStatus.notFound,
      );

      final json = result.toJson();
      expect(json.containsKey('path'), isFalse);
      expect(json.containsKey('version'), isFalse);
      expect(json.containsKey('checkedAt'), isFalse);
      final decoded = CliToolResult.fromJson(json)!;
      expect(decoded.checkedAt, isNull);
      expect(decoded.resolvedPath, isNull);
      expect(decoded.hasExecutable, isFalse);
    });

    test('rejects unknown ids and statuses', () {
      expect(
        CliToolResult.fromJson(<String, Object?>{
          'id': 'nope',
          'status': 'available',
        }),
        isNull,
      );
      expect(
        CliToolResult.fromJson(<String, Object?>{
          'id': 'git',
          'status': 'nope',
        }),
        isNull,
      );
      expect(CliToolResult.fromJson('git'), isNull);
    });

    test('keeps only the first non-empty version line, bounded', () {
      final result = CliToolResult.fromJson(<String, Object?>{
        'id': 'node',
        'status': 'available',
        'version': '\n\nv22.11.0\nsecond line\n',
      })!;

      expect(result.version, 'v22.11.0');
      expect(result.hasVersion, isTrue);
    });

    test('bounds overlong version text', () {
      final result = CliToolResult.fromJson(<String, Object?>{
        'id': 'node',
        'status': 'available',
        'version': 'v' * 500,
      })!;

      expect(result.version!.length, CliToolResult.maxVersionLength);
    });

    test('malformed values degrade instead of throwing', () {
      final result = CliToolResult.fromJson(<String, Object?>{
        'id': 'node',
        'status': 'available',
        'checkedAt': 'not-a-date',
        'path': 42,
        'version': <String>[],
        'source': 'bogus',
      })!;

      expect(result.checkedAt, isNull);
      expect(result.resolvedPath, isNull);
      expect(result.version, isNull);
      expect(result.pathSource, isNull);
    });
  });

  group('JsonCliToolStore', () {
    test('encodes overrides and results in catalog order', () async {
      final backend = LocalMemoryBackend();
      final store = JsonCliToolStore(backend: backend);
      await store.load();
      await store.saveOverride(
        CliToolId.node,
        r'C:\Program Files\nodejs\node.exe',
      );
      await store.saveOverride(CliToolId.git, '/usr/bin/git');
      await store.saveResult(
        const CliToolResult(
          id: CliToolId.node,
          status: CliDiscoveryStatus.available,
          resolvedPath: r'C:\Program Files\nodejs\node.exe',
          version: 'v22.11.0',
        ),
      );
      await store.saveResult(
        const CliToolResult(
          id: CliToolId.git,
          status: CliDiscoveryStatus.available,
          resolvedPath: '/usr/bin/git',
          version: 'git version 2.43.0',
        ),
      );
      await store.settled();

      final payload = backend.payload!;
      expect(payload, contains('"version":1'));
      expect(
        payload.indexOf('"overrides"'),
        lessThan(payload.indexOf('"results"')),
      );
      final encoded = jsonDecode(payload) as Map<String, Object?>;
      expect((encoded['overrides'] as Map<String, Object?>).keys, <String>[
        'git',
        'node',
      ]);
      expect(
        (encoded['results'] as List<Object?>).map(
          (result) => (result as Map<String, Object?>)['id'],
        ),
        <String>['git', 'node'],
      );
      final reloaded = JsonCliToolStore(backend: backend);
      final snapshot = await reloaded.load();
      expect(snapshot.overrides[CliToolId.git], '/usr/bin/git');
      expect(snapshot.overrides[CliToolId.node], contains('node.exe'));
      expect(snapshot.results[CliToolId.git]!.version, 'git version 2.43.0');
      expect(snapshot.results[CliToolId.node]!.version, 'v22.11.0');
    });

    test(
      'every status and source survives an encode/decode round trip',
      () async {
        // 文件写入 `status.name` / `source.name`。任何多词值在重读时丢失，
        // 都会让设置页把“未找到”显示成“从未检查”。
        final backend = LocalMemoryBackend();
        final store = JsonCliToolStore(backend: backend);
        await store.load();

        final statuses = CliDiscoveryStatus.values
            .where((value) => value != CliDiscoveryStatus.checking)
            .toList();
        final sources = CliPathSource.values.toList();
        for (var index = 0; index < statuses.length; index++) {
          await store.saveResult(
            CliToolResult(
              id: kCliToolOrder[index],
              status: statuses[index],
              resolvedPath: '/opt/${kCliToolOrder[index].id}',
              pathSource: sources[index % sources.length],
            ),
          );
        }
        await store.settled();

        final snapshot = JsonCliToolStore.decode(backend.payload);
        expect(snapshot.results, hasLength(statuses.length));
        for (var index = 0; index < statuses.length; index++) {
          final id = kCliToolOrder[index];
          final restored = snapshot.results[id];
          expect(restored, isNotNull, reason: id.id);
          expect(restored!.status, statuses[index], reason: id.id);
          expect(
            restored.pathSource,
            sources[index % sources.length],
            reason: id.id,
          );
        }
      },
    );

    test('a multi-word status written by an older build still loads', () {
      // 旧版本可能存在磁盘上的原文（camelCase）；无论大小写都要读回。
      final snapshot = JsonCliToolStore.decode(
        '{"version":1,"results":['
        '{"id":"git","status":"notFound","source":"manualOverride"},'
        '{"id":"gh","status":"versionUnavailable",'
        '"source":"legacyProviderConfig"},'
        '{"id":"node","status":"PROBEFAILED","source":"SYSTEM"}'
        ']}',
      );

      expect(
        snapshot.results[CliToolId.git]!.status,
        CliDiscoveryStatus.notFound,
      );
      expect(
        snapshot.results[CliToolId.git]!.pathSource,
        CliPathSource.manualOverride,
      );
      expect(
        snapshot.results[CliToolId.gh]!.status,
        CliDiscoveryStatus.versionUnavailable,
      );
      expect(
        snapshot.results[CliToolId.gh]!.pathSource,
        CliPathSource.legacyProviderConfig,
      );
      expect(
        snapshot.results[CliToolId.node]!.status,
        CliDiscoveryStatus.probeFailed,
      );
      expect(
        snapshot.results[CliToolId.node]!.pathSource,
        CliPathSource.system,
      );
    });

    test(
      'serializes concurrent writes without losing earlier entries',
      () async {
        final backend = LocalMemoryBackend();
        final store = JsonCliToolStore(backend: backend);
        await store.load();

        await Future.wait<void>(<Future<void>>[
          store.saveOverride(CliToolId.git, r'C:\git\git.exe'),
          store.saveOverride(CliToolId.gh, r'C:\gh\gh.exe'),
          store.saveResult(
            const CliToolResult(
              id: CliToolId.gh,
              status: CliDiscoveryStatus.available,
            ),
          ),
        ]);
        await store.settled();

        final snapshot = JsonCliToolStore.decode(backend.payload);
        expect(snapshot.overrides[CliToolId.git], r'C:\git\git.exe');
        expect(snapshot.overrides[CliToolId.gh], r'C:\gh\gh.exe');
        expect(
          snapshot.results[CliToolId.gh]!.status,
          CliDiscoveryStatus.available,
        );
      },
    );

    test('clears an override with null or blank input', () async {
      final backend = LocalMemoryBackend();
      final store = JsonCliToolStore(backend: backend);
      await store.load();
      await store.saveOverride(CliToolId.pi, '/opt/pi');
      await store.saveOverride(CliToolId.pi, null);
      await store.saveOverride(CliToolId.codex, '   ');
      await store.settled();

      final snapshot = JsonCliToolStore.decode(backend.payload);
      expect(snapshot.overrides, isEmpty);
    });

    test(
      'returns empty state for missing, oversized and malformed payloads',
      () async {
        expect(JsonCliToolStore.decode(null).overrides, isEmpty);
        expect(JsonCliToolStore.decode('   ').results, isEmpty);
        expect(JsonCliToolStore.decode('{not json').results, isEmpty);
        expect(JsonCliToolStore.decode('[' * 70000).results, isEmpty);
      },
    );

    test('skips bad records but keeps good ones', () {
      final snapshot = JsonCliToolStore.decode(
        '{"version":1,"overrides":{"git":"C:\\\\git\\\\git.exe",'
        '"unknown":"/x","gh":42},'
        '"results":[{"id":"git","status":"available"},{"id":"nope","status":"available"},'
        '{"id":"gh","status":"bogus"},"string"]}',
      );

      expect(snapshot.overrides.keys, <CliToolId>[CliToolId.git]);
      expect(snapshot.results.keys, <CliToolId>[CliToolId.git]);
    });

    test('load() is storage-only and reads the backend once', () async {
      final backend = _CountingBackend(
        '{"version":1,"overrides":{"pi":"/opt/pi"}}',
      );
      final store = JsonCliToolStore(backend: backend);
      final first = await store.load();
      final second = await store.load();

      expect(backend.reads, 1);
      expect(first.overrides[CliToolId.pi], '/opt/pi');
      expect(identical(first, second), isTrue);
    });

    test(
      'a write with no storage directory fails instead of reporting success',
      () async {
        // LocalFileBackend 在没有存储目录时静默返回；store 必须把它当失败，
        // 否则界面会把未落盘的路径当成已保存。
        final store = JsonCliToolStore(
          backend: const LocalFileBackend('x.json'),
          storageDirectory: () async => null,
        );

        await expectLater(
          store.saveOverride(CliToolId.git, '/usr/bin/git'),
          throwsA(isA<CliToolPersistenceException>()),
        );

        expect(store.snapshot.overrides[CliToolId.git], '/usr/bin/git');
      },
    );

    test('failed write still leaves memory state usable', () async {
      final store = JsonCliToolStore(backend: _FailingBackend());
      await store.load();
      await expectLater(
        store.saveOverride(CliToolId.node, '/usr/bin/node'),
        throwsA(isA<CliToolPersistenceException>()),
      );
      await store.settled();

      expect(store.snapshot.overrides[CliToolId.node], '/usr/bin/node');
    });

    test(
      'saveOverride loads storage first so an unsaved file is not overwritten',
      () async {
        // 磁盘上已有别的工具的记录；没先读盘就写会把它们抹掉。
        final backend = LocalMemoryBackend(
          '{"version":1,"overrides":{"gh":"C:\\\\gh\\\\gh.exe"},'
          '"results":[{"id":"git","status":"available"}]}',
        );
        final store = JsonCliToolStore(backend: backend);

        await store.saveOverride(CliToolId.pi, '/opt/pi');
        await store.settled();

        final snapshot = JsonCliToolStore.decode(backend.payload);
        expect(snapshot.overrides[CliToolId.gh], r'C:\gh\gh.exe');
        expect(snapshot.overrides[CliToolId.pi], '/opt/pi');
        expect(
          snapshot.results[CliToolId.git]!.status,
          CliDiscoveryStatus.available,
        );
      },
    );

    test(
      'saveResult loads storage first and keeps existing overrides',
      () async {
        final backend = LocalMemoryBackend(
          '{"version":1,"overrides":{"node":"/usr/bin/node"}}',
        );
        final store = JsonCliToolStore(backend: backend);

        await store.saveResult(
          const CliToolResult(
            id: CliToolId.node,
            status: CliDiscoveryStatus.available,
          ),
        );
        await store.settled();

        final snapshot = JsonCliToolStore.decode(backend.payload);
        expect(snapshot.overrides[CliToolId.node], '/usr/bin/node');
        expect(
          snapshot.results[CliToolId.node]!.status,
          CliDiscoveryStatus.available,
        );
      },
    );

    test('reports a write failure instead of claiming success', () async {
      final store = JsonCliToolStore(backend: _FailingBackend());

      await expectLater(
        store.saveOverride(CliToolId.node, '/usr/bin/node'),
        throwsA(isA<CliToolPersistenceException>()),
      );

      // 内存状态仍然生效，但调用方已经知道没落盘。
      expect(store.snapshot.overrides[CliToolId.node], '/usr/bin/node');
    });

    test('a failed write does not poison later writes', () async {
      final backend = _FlakyBackend(failuresBeforeSuccess: 1);
      final store = JsonCliToolStore(backend: backend);

      await expectLater(
        store.saveOverride(CliToolId.git, '/usr/bin/git'),
        throwsA(isA<CliToolPersistenceException>()),
      );

      await store.saveOverride(CliToolId.gh, '/usr/bin/gh');
      await store.settled();

      final snapshot = JsonCliToolStore.decode(backend.payload);
      expect(snapshot.overrides[CliToolId.git], '/usr/bin/git');
      expect(snapshot.overrides[CliToolId.gh], '/usr/bin/gh');
    });
  });

  test('empty snapshot is immutable and shared', () {
    expect(CliToolSettingsSnapshot.empty.overrides, isEmpty);
    expect(CliToolSettingsSnapshot.empty.results, isEmpty);
    expect(
      () => CliToolSettingsSnapshot.empty.overrides[CliToolId.git] = 'x',
      throwsUnsupportedError,
    );
  });
}

class _CountingBackend implements LocalStoreBackend {
  _CountingBackend(this.payload);

  final String? payload;
  int reads = 0;

  @override
  bool get isReady => true;

  @override
  Future<String?> read() async {
    reads += 1;
    return payload;
  }

  @override
  Future<void> write(String payload) async {}
}

class _FailingBackend implements LocalStoreBackend {
  @override
  bool get isReady => true;

  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String payload) async {
    throw StateError('disk full');
  }
}

class _FlakyBackend implements LocalStoreBackend {
  _FlakyBackend({required this.failuresBeforeSuccess});

  int failuresBeforeSuccess;
  String? payload;

  @override
  bool get isReady => true;

  @override
  Future<String?> read() async => payload;

  @override
  Future<void> write(String payload) async {
    if (failuresBeforeSuccess > 0) {
      failuresBeforeSuccess -= 1;
      throw StateError('transient write failure');
    }
    this.payload = payload;
  }
}
