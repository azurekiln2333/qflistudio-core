@Timeout(Duration(seconds: 20))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_catalog.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_controller.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_resolver.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_result.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_spec.dart';
import 'package:qfli_studio_core/harness/cli_tools/cli_tool_store.dart';

void main() {
  test('controller exposes the 13-entry catalog without probing', () async {
    final resolver = _RecordingResolver();
    final controller = CliToolController(
      resolver: resolver,
      store: _MemoryStore(),
    );
    addTearDown(controller.dispose);

    expect(CliToolController.catalog, hasLength(13));
    expect(CliToolController.catalog.map((s) => s.id), kCliToolOrder);
    expect(controller.resultFor(CliToolId.git), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(resolver.resolveCalls, isEmpty);
    expect(resolver.invocationCalls, isEmpty);
  });

  test('load() reads saved state only and never resolves tools', () async {
    final store = _MemoryStore(
      overrides: <CliToolId, String>{CliToolId.pi: '/opt/pi'},
      results: <CliToolId, CliToolResult>{
        CliToolId.git: CliToolResult(
          id: CliToolId.git,
          status: CliDiscoveryStatus.available,
          checkedAt: DateTime.utc(2026, 12, 1),
          resolvedPath: '/usr/bin/git',
          version: 'git version 2.43.0',
          pathSource: CliPathSource.system,
        ),
      },
    );
    final resolver = _RecordingResolver();
    final controller = CliToolController(resolver: resolver, store: store);
    addTearDown(controller.dispose);

    await controller.load();

    expect(controller.isLoaded, isTrue);
    expect(controller.isLoading, isFalse);
    expect(controller.overrideFor(CliToolId.pi), '/opt/pi');
    expect(controller.resultFor(CliToolId.git)!.version, 'git version 2.43.0');
    expect(controller.checking, isEmpty);
    // 关键断言：打开设置页只读盘。
    expect(resolver.resolveCalls, isEmpty);
    expect(store.loadCount, 1);
  });

  test('load() notifies once and tolerates store failures', () async {
    final controller = CliToolController(
      resolver: _RecordingResolver(),
      store: _UnreadableStore(),
    );
    addTearDown(controller.dispose);
    var notifications = 0;
    controller.addListener(() => notifications += 1);

    await controller.load();

    expect(notifications, 1);
    expect(controller.isLoaded, isTrue);
    expect(controller.results, isEmpty);
  });

  test('redetect resolves one tool with the saved override', () async {
    final resolver = _RecordingResolver()
      ..resultFor = (CliToolSpec spec, String? overridePath) => CliToolResult(
        id: spec.id,
        status: CliDiscoveryStatus.available,
        checkedAt: DateTime.utc(2026, 12, 2),
        resolvedPath: '/opt/pi',
        version: '9.9.9',
        pathSource: overridePath == null
            ? CliPathSource.system
            : CliPathSource.manualOverride,
      );
    final store = _MemoryStore(
      overrides: <CliToolId, String>{CliToolId.pi: '/opt/pi'},
    );
    final controller = CliToolController(resolver: resolver, store: store);
    addTearDown(controller.dispose);
    await controller.load();

    final result = await controller.redetect(CliToolId.pi);

    expect(result.status, CliDiscoveryStatus.available);
    expect(result.pathSource, CliPathSource.manualOverride);
    expect(resolver.resolveCalls, hasLength(1));
    expect(resolver.resolveCalls.single.$2, '/opt/pi');
    expect(store.results[CliToolId.pi]!.version, '9.9.9');
    expect(controller.checking, isEmpty);
  });

  test('redetect surfaces resolver exceptions as probeFailed', () async {
    final resolver = _ThrowingResolver();
    final controller = CliToolController(
      resolver: resolver,
      store: _MemoryStore(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    final result = await controller.redetect(CliToolId.gh);

    expect(result.status, CliDiscoveryStatus.probeFailed);
    expect(result.diagnosticCode, 'resolve_threw');
    expect(controller.resultFor(CliToolId.gh), same(result));
  });

  test('redetectAll checks all 13 tools in catalog order', () async {
    final resolver = _RecordingResolver();
    final controller = CliToolController(
      resolver: resolver,
      store: _MemoryStore(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    await controller.redetectAll();

    expect(<CliToolId>[
      for (final call in resolver.resolveCalls) call.$1.id,
    ], kCliToolOrder);
    expect(controller.results, hasLength(13));
  });

  test(
    'setOverride keeps an invalid path and never falls back silently',
    () async {
      final resolver = _RecordingResolver()
        ..resultFor = (CliToolSpec spec, String? overridePath) => CliToolResult(
          id: spec.id,
          status: overridePath == null
              ? CliDiscoveryStatus.available
              : CliDiscoveryStatus.invalidOverride,
          checkedAt: DateTime.utc(2026, 12, 2),
          resolvedPath: overridePath,
          pathSource: overridePath == null
              ? CliPathSource.system
              : CliPathSource.manualOverride,
        );
      final store = _MemoryStore();
      final controller = CliToolController(resolver: resolver, store: store);
      addTearDown(controller.dispose);
      await controller.load();

      await controller.setOverride(CliToolId.codex, r'C:\missing\codex.exe');

      expect(controller.overrideFor(CliToolId.codex), r'C:\missing\codex.exe');
      expect(store.overrides[CliToolId.codex], r'C:\missing\codex.exe');
      expect(
        controller.resultFor(CliToolId.codex)!.status,
        CliDiscoveryStatus.invalidOverride,
      );
    },
  );

  test(
    'clearOverride removes the saved path and rechecks from system PATH',
    () async {
      final resolver = _RecordingResolver();
      final store = _MemoryStore(
        overrides: <CliToolId, String>{CliToolId.node: '/opt/node'},
      );
      final controller = CliToolController(resolver: resolver, store: store);
      addTearDown(controller.dispose);
      await controller.load();

      await controller.clearOverride(CliToolId.node);

      expect(controller.overrideFor(CliToolId.node), isNull);
      expect(store.overrides.containsKey(CliToolId.node), isFalse);
      expect(resolver.resolveCalls.single.$2, isNull);
    },
  );

  test('blank override behaves like clear', () async {
    final store = _MemoryStore(
      overrides: <CliToolId, String>{CliToolId.gh: '/x/gh'},
    );
    final controller = CliToolController(
      resolver: _RecordingResolver(),
      store: store,
    );
    addTearDown(controller.dispose);
    await controller.load();

    await controller.setOverride(CliToolId.gh, '   ');

    expect(controller.overrideFor(CliToolId.gh), isNull);
  });

  test('checking state is exposed while a redetect is running', () async {
    final gate = Completer<CliToolResult>();
    final resolver = _GatedResolver(gate);
    final controller = CliToolController(
      resolver: resolver,
      store: _MemoryStore(),
    );
    addTearDown(controller.dispose);
    await controller.load();

    final pending = controller.redetect(CliToolId.herdr);
    await Future<void>.delayed(Duration.zero);
    expect(controller.isChecking(CliToolId.herdr), isTrue);
    expect(controller.resultFor(CliToolId.herdr), isNull);

    gate.complete(
      const CliToolResult(
        id: CliToolId.herdr,
        status: CliDiscoveryStatus.notFound,
      ),
    );
    await pending;

    expect(controller.isChecking(CliToolId.herdr), isFalse);
    expect(
      controller.resultFor(CliToolId.herdr)!.status,
      CliDiscoveryStatus.notFound,
    );
  });

  test(
    'setOverride surfaces a write failure but keeps the applied state',
    () async {
      final store = _FailingStore();
      final resolver = _RecordingResolver();
      final controller = CliToolController(resolver: resolver, store: store);
      addTearDown(controller.dispose);
      await controller.load();

      await expectLater(
        controller.setOverride(CliToolId.git, '/usr/bin/git'),
        throwsA(isA<CliToolPersistenceException>()),
      );

      // 界面能看到新路径与本次检查结果，也能看到持久化失败。
      expect(controller.overrideFor(CliToolId.git), '/usr/bin/git');
      expect(controller.resultFor(CliToolId.git), isNotNull);
      expect(controller.persistenceError, isA<CliToolPersistenceException>());

      controller.clearPersistenceError();
      expect(controller.persistenceError, isNull);
    },
  );

  test('a successful result write keeps an unsaved override visible', () async {
    // 覆盖写入失败后，检测结果仍会写回；后者成功不能把前者的失败提示挤掉。
    final store = _OverrideFailingStore();
    final controller = CliToolController(
      resolver: _RecordingResolver(),
      store: store,
    );
    addTearDown(controller.dispose);
    await controller.load();

    await expectLater(
      controller.setOverride(CliToolId.git, '/usr/bin/git'),
      throwsA(isA<CliToolPersistenceException>()),
    );
    expect(controller.persistenceError, isA<CliToolPersistenceException>());
    expect(store.results.containsKey(CliToolId.git), isTrue);
    expect(controller.resultFor(CliToolId.git), isNotNull);

    // 又一次成功的结果写回仍不清掉覆盖失败。
    await controller.redetect(CliToolId.gh);
    expect(controller.persistenceError, isA<CliToolPersistenceException>());

    // 重新保存覆盖会成功，这才清掉提示。
    store.failOverrideWrites = false;
    await controller.setOverride(CliToolId.git, '/usr/bin/git');
    expect(controller.persistenceError, isNull);
  });

  test('a successful write clears a previous persistence error', () async {
    final store = _FlakyOnceStore();
    final controller = CliToolController(
      resolver: _RecordingResolver(),
      store: store,
    );
    addTearDown(controller.dispose);
    await controller.load();

    await expectLater(
      controller.setOverride(CliToolId.gh, '/usr/bin/gh'),
      throwsA(isA<CliToolPersistenceException>()),
    );
    await controller.setOverride(CliToolId.gh, '/usr/local/bin/gh');

    expect(controller.persistenceError, isNull);
    expect(store.overrides[CliToolId.gh], '/usr/local/bin/gh');
  });

  test('a superseded recheck cannot publish an older result last', () async {
    // 界面会禁用按钮，但 API 允许同一行重复调用。后开始的检查必须赢：先
    // 开始的旧结果不能最后写回，也不能提前清掉 checking。
    final first = Completer<CliToolResult>();
    final second = Completer<CliToolResult>();
    final resolver = _QueuedResolver(<Completer<CliToolResult>>[first, second]);
    final store = _MemoryStore();
    final controller = CliToolController(resolver: resolver, store: store);
    addTearDown(controller.dispose);
    await controller.load();

    final older = controller.redetect(CliToolId.herdr);
    final newer = controller.redetect(CliToolId.herdr);
    await Future<void>.delayed(Duration.zero);

    // 旧检查先返回：它已不是当前代号，不能写回也不能清 checking。
    first.complete(
      const CliToolResult(
        id: CliToolId.herdr,
        status: CliDiscoveryStatus.notFound,
        diagnosticCode: 'stale',
      ),
    );
    await older;
    expect(controller.resultFor(CliToolId.herdr), isNull);
    expect(controller.isChecking(CliToolId.herdr), isTrue);
    expect(store.results.containsKey(CliToolId.herdr), isFalse);

    // 后开始的检查完成后才写回并结束 checking。
    second.complete(
      const CliToolResult(
        id: CliToolId.herdr,
        status: CliDiscoveryStatus.available,
        resolvedPath: r'C:\tools\herdr.exe',
        version: 'herdr 9.9.9',
      ),
    );
    await newer;
    expect(
      controller.resultFor(CliToolId.herdr)?.status,
      CliDiscoveryStatus.available,
    );
    expect(controller.resultFor(CliToolId.herdr)?.version, 'herdr 9.9.9');
    expect(controller.isChecking(CliToolId.herdr), isFalse);
    expect(store.results[CliToolId.herdr]?.version, 'herdr 9.9.9');
  });

  test(
    'saving an override during an in-flight recheck keeps the newer result',
    () async {
      // setOverride 会立即按新路径重查；在那之前发出的检查已经过期。
      final inFlight = Completer<CliToolResult>();
      final resolver = _QueuedResolver(<Completer<CliToolResult>>[inFlight]);
      final store = _MemoryStore();
      final controller = CliToolController(resolver: resolver, store: store);
      addTearDown(controller.dispose);
      await controller.load();

      final stale = controller.redetect(CliToolId.claude);
      await Future<void>.delayed(Duration.zero);
      await controller.setOverride(CliToolId.claude, r'C:\manual\claude.exe');

      // 覆盖保存后的检查已经结束；迟到的旧结果不能把它覆盖回去。
      expect(
        controller.resultFor(CliToolId.claude)?.pathSource,
        CliPathSource.manualOverride,
      );
      expect(controller.isChecking(CliToolId.claude), isFalse);

      inFlight.complete(
        const CliToolResult(
          id: CliToolId.claude,
          status: CliDiscoveryStatus.notFound,
          diagnosticCode: 'stale',
        ),
      );
      await stale;

      expect(
        controller.resultFor(CliToolId.claude)?.status,
        CliDiscoveryStatus.available,
      );
      expect(
        controller.resultFor(CliToolId.claude)?.pathSource,
        CliPathSource.manualOverride,
      );
      expect(
        store.results[CliToolId.claude]?.status,
        CliDiscoveryStatus.available,
      );
    },
  );

  test('disposal stops further redetection', () async {
    final resolver = _RecordingResolver();
    final controller = CliToolController(
      resolver: resolver,
      store: _MemoryStore(),
    );
    await controller.load();
    controller.dispose();

    await expectLater(controller.redetect(CliToolId.git), throwsStateError);
    await controller.setOverride(CliToolId.git, '/x/git');
    expect(resolver.resolveCalls, isEmpty);
  });

  test(
    'unsupported platform results are cached without launching anything',
    () async {
      final resolver = _RecordingResolver()
        ..resultFor = (CliToolSpec spec, String? overridePath) => CliToolResult(
          id: spec.id,
          status: CliDiscoveryStatus.unsupportedPlatform,
          checkedAt: DateTime.utc(2026, 12, 2),
          diagnosticCode: 'desktop_only',
        );
      final controller = CliToolController(
        resolver: resolver,
        store: _MemoryStore(),
      );
      addTearDown(controller.dispose);
      await controller.load();

      await controller.redetect(CliToolId.cursorAgent);

      expect(
        controller.resultFor(CliToolId.cursorAgent)!.status,
        CliDiscoveryStatus.unsupportedPlatform,
      );
      expect(resolver.invocationCalls, isEmpty);
    },
  );
}

class _RecordingResolver implements CliToolResolver {
  final List<(CliToolSpec, String?)> resolveCalls = <(CliToolSpec, String?)>[];
  final List<CliToolSpec> invocationCalls = <CliToolSpec>[];
  CliToolResult Function(CliToolSpec spec, String? overridePath)? resultFor;

  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async {
    resolveCalls.add((tool, overridePath));
    final builder = resultFor;
    if (builder != null) return builder(tool, overridePath);
    return CliToolResult(
      id: tool.id,
      status: CliDiscoveryStatus.notFound,
      checkedAt: DateTime.utc(2026, 12, 2),
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async {
    invocationCalls.add(tool);
    throw StateError('settings page must never resolve an invocation');
  }
}

class _ThrowingResolver implements CliToolResolver {
  @override
  Future<CliToolResult> resolve(
    CliToolSpec tool, {
    String? overridePath,
  }) async => throw StateError('probe exploded');

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => throw StateError('not used');
}

class _GatedResolver implements CliToolResolver {
  _GatedResolver(this.gate);

  final Completer<CliToolResult> gate;

  @override
  Future<CliToolResult> resolve(CliToolSpec tool, {String? overridePath}) =>
      gate.future;

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async => throw StateError('not used');
}

class _MemoryStore implements CliToolStore {
  _MemoryStore({
    Map<CliToolId, String>? overrides,
    Map<CliToolId, CliToolResult>? results,
  }) : overrides = <CliToolId, String>{...?overrides},
       results = <CliToolId, CliToolResult>{...?results};

  final Map<CliToolId, String> overrides;
  final Map<CliToolId, CliToolResult> results;
  int loadCount = 0;

  @override
  Future<CliToolSettingsSnapshot> load() async {
    loadCount += 1;
    return CliToolSettingsSnapshot(
      overrides: Map<CliToolId, String>.unmodifiable(overrides),
      results: Map<CliToolId, CliToolResult>.unmodifiable(results),
    );
  }

  @override
  Future<void> saveOverride(CliToolId id, String? path) async {
    if (path == null || path.trim().isEmpty) {
      overrides.remove(id);
    } else {
      overrides[id] = path.trim();
    }
  }

  @override
  Future<void> saveResult(CliToolResult result) async =>
      results[result.id] = result;

  @override
  Future<void> settled() async {}
}

class _UnreadableStore implements CliToolStore {
  @override
  Future<CliToolSettingsSnapshot> load() async =>
      throw StateError('unreadable');

  @override
  Future<void> saveOverride(CliToolId id, String? path) async {}

  @override
  Future<void> saveResult(CliToolResult result) async {}

  @override
  Future<void> settled() async {}
}

/// 按调用顺序发出等待中的 completer；用完后回落到即时可用。
class _QueuedResolver implements CliToolResolver {
  _QueuedResolver(this._pending);

  final List<Completer<CliToolResult>> _pending;
  int _calls = 0;

  @override
  Future<CliToolResult> resolve(CliToolSpec tool, {String? overridePath}) {
    final index = _calls++;
    if (index < _pending.length) return _pending[index].future;
    return Future<CliToolResult>.value(
      CliToolResult(
        id: tool.id,
        status: CliDiscoveryStatus.available,
        checkedAt: DateTime.utc(2026, 12, 2),
        resolvedPath: overridePath ?? '/opt/${tool.id.id}',
        version: '${tool.id.id} 1.0.0',
        pathSource: overridePath == null
            ? CliPathSource.system
            : CliPathSource.manualOverride,
      ),
    );
  }

  @override
  Future<CliToolInvocation> resolveInvocation(
    CliToolSpec tool, {
    required List<String> arguments,
    required String workingDirectory,
    String? overridePath,
  }) async =>
      throw StateError('settings page must never resolve an invocation');
}

/// 覆盖写入失败但结果写入成功。
class _OverrideFailingStore implements CliToolStore {
  final Map<CliToolId, String> overrides = <CliToolId, String>{};
  final Map<CliToolId, CliToolResult> results = <CliToolId, CliToolResult>{};
  bool failOverrideWrites = true;

  @override
  Future<CliToolSettingsSnapshot> load() async => CliToolSettingsSnapshot.empty;

  @override
  Future<void> saveOverride(CliToolId id, String? path) async {
    if (failOverrideWrites) {
      throw const CliToolPersistenceException('read only');
    }
    if (path == null || path.trim().isEmpty) {
      overrides.remove(id);
    } else {
      overrides[id] = path.trim();
    }
  }

  @override
  Future<void> saveResult(CliToolResult result) async =>
      results[result.id] = result;

  @override
  Future<void> settled() async {}
}

class _FailingStore implements CliToolStore {
  final Map<CliToolId, String> overrides = <CliToolId, String>{};

  @override
  Future<CliToolSettingsSnapshot> load() async => CliToolSettingsSnapshot.empty;

  @override
  Future<void> saveOverride(CliToolId id, String? path) async =>
      throw const CliToolPersistenceException('read only');

  @override
  Future<void> saveResult(CliToolResult result) async =>
      throw const CliToolPersistenceException('read only');

  @override
  Future<void> settled() async {}
}

/// 第一次写入失败，之后成功。
class _FlakyOnceStore implements CliToolStore {
  final Map<CliToolId, String> overrides = <CliToolId, String>{};
  bool _failed = false;

  @override
  Future<CliToolSettingsSnapshot> load() async => CliToolSettingsSnapshot.empty;

  @override
  Future<void> saveOverride(CliToolId id, String? path) async {
    if (!_failed) {
      _failed = true;
      throw const CliToolPersistenceException('transient write failure');
    }
    if (path == null || path.trim().isEmpty) {
      overrides.remove(id);
    } else {
      overrides[id] = path.trim();
    }
  }

  @override
  Future<void> saveResult(CliToolResult result) async {}

  @override
  Future<void> settled() async {}
}
