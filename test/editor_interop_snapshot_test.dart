import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_controller.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/interop/interop_protocol.dart';
import 'package:qfli_studio_core/interop/interop_runner.dart';
import 'package:qfli_studio_core/interop/interop_sibling_memory.dart';
import 'package:qfli_studio_core/interop/interop_snapshot_handler.dart';
import 'package:qfli_studio_core/interop/interop_targets.dart';
import 'package:qfli_studio_core/interop/interop_transport.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/file_encoding.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:re_editor/re_editor.dart';

const _runTooltip = '运行（在 QFLIJVMX 中，长按运行当前文件）';

void main() {
  late _Fixture fixture;
  late StudioProfile? previousProfile;

  setUp(() async {
    previousProfile = StudioProfile.current;
    InteropSiblingMemory.instance.clear();
    fixture = _Fixture(await Directory.systemTemp.createTemp('qfli_snapshot_'));
    fixture.source('Main.java').writeAsStringSync('class Main {}\r\n');
    fixture.source('Helper.java').writeAsStringSync('class Helper {}\r\n');
    fixture.source('Clean.java').writeAsStringSync('class Clean {}\n');
    fixture.installProfile();
  });

  tearDown(() async {
    StudioProfile.current = previousProfile;
    InteropSiblingMemory.instance.clear();
    fixture.auth.dispose();
    fixture.store.dispose();
    fixture.settings.dispose();
    try {
      await fixture.directory.delete(recursive: true);
    } on FileSystemException {
      // Existing asynchronous editor history can still hold a Windows handle.
    }
  });

  void androidTest(String description, WidgetTesterCallback callback) {
    testWidgets(
      description,
      callback,
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  androidTest('captures all selected-project buffers before host handoff', (
    tester,
  ) async {
    final finished = Completer<InteropRunOutcome?>();
    addTearDown(() {
      if (!finished.isCompleted) finished.complete(null);
    });
    InteropProjectSnapshotInput? captured;
    String? capturedLanguage;
    var calls = 0;
    late EditorController model;
    await fixture.mount(
      tester,
      handler: ({required context, required snapshot, required language}) {
        calls++;
        captured = snapshot;
        capturedLanguage = language;
        // Even reentrant host code sees already frozen bytes for every tab.
        model.files.first.controller.text = 'class Main { /* later */ }\r\n';
        return finished.future;
      },
    );
    model = fixture.editor(tester);
    const unsaved = 'class Main { /* 😀 */ }\r\n';
    model.current!.controller.text = unsaved;
    await fixture.open(tester, 'Helper.java');
    final helper = model.current!;
    helper.encoding = 'UTF-16 LE';
    const helperText = 'class Helper { /* 中文 */ }\r\n';
    helper.controller.text = helperText;
    await fixture.open(tester, 'Clean.java');
    final foreign = Directory(p.join(fixture.directory.path, 'foreign'))
      ..createSync();
    final foreignSource = File(p.join(foreign.path, 'Foreign.java'))
      ..writeAsStringSync('class Foreign {}\n');
    await tester.runAsync(
      () => model.openPath(
        foreignSource.path,
        ownerProjectPath: foreign.path,
        ownerProjectName: 'Foreign',
      ),
    );
    model.current!.controller.text = 'class Foreign { /* unsaved */ }\n';
    model.select(0);
    await tester.pump();
    await tester.tap(find.byTooltip(_runTooltip));
    await _until(
      tester,
      () => calls == 1 || _hasTextContaining('跨应用运行失败：'),
    );
    if (fixture.expectNonPosixRefusal(tester, calls)) return;

    expect(calls, 1);
    expect(capturedLanguage, 'java');
    expect(captured!.projectRoot, p.posix.normalize(fixture.directory.path));
    expect(captured!.entry, 'Main.java');
    expect(
      captured!.overlays.keys,
      unorderedEquals(['Main.java', 'Helper.java', 'Clean.java']),
    );
    expect(captured!.overlays['Main.java'], TextCodec.utf8.encode(unsaved));
    expect(
      captured!.overlays['Helper.java'],
      TextCodec.utf16le.encode(helperText),
    );
    expect(
      captured!.overlays['Clean.java'],
      TextCodec.utf8.encode('class Clean {}\n'),
    );
    helper.controller.text = 'changed again';
    expect(
      captured!.overlays['Helper.java'],
      TextCodec.utf16le.encode(helperText),
    );
    expect(
      () => captured!.overlays['Main.java']![0] = 0,
      throwsUnsupportedError,
    );
    expect(fixture.source('Main.java').readAsStringSync(), 'class Main {}\r\n');
    expect(
      fixture.source('Helper.java').readAsStringSync(),
      'class Helper {}\r\n',
    );

    // The editor gesture lane is busy until its host-owned UI flow returns.
    await tester.tap(find.byTooltip(_runTooltip));
    await tester.pump();
    expect(calls, 1);
    finished.complete(null);
    await tester.pump();
    expect(fixture.local.calls, 0);
    expect(fixture.transport.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  androidTest(
    'long press forwards the selected entry rather than project entry',
    (tester) async {
      final entries = <String>[];
      await fixture.mount(
        tester,
        handler:
            ({required context, required snapshot, required language}) async {
              entries.add(snapshot.entry);
              return null;
            },
      );
      await fixture.open(tester, 'Helper.java');
      fixture.editor(tester).current!.controller.text =
          'class Helper { /* dirty */ }';
      await tester.longPress(find.byTooltip(_runTooltip));
      await _until(
        tester,
        () =>
            entries.isNotEmpty ||
            _hasTextContaining('跨应用运行失败：'),
      );
      if (fixture.expectNonPosixRefusal(tester, entries.length)) return;
      expect(entries, ['Helper.java']);
      await tester.tap(find.byTooltip(_runTooltip));
      await _until(tester, () => entries.length == 2);
      expect(entries, ['Helper.java', 'Main.java']);
      expect(fixture.local.calls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  androidTest('no handler retains the legacy dirty-buffer guard', (
    tester,
  ) async {
    fixture.installProfile(legacy: true);
    await fixture.mount(tester);
    final controller = fixture.editor(tester).current!.controller;
    controller.text = 'class Main { /* dirty */ }\r\n';
    await tester.pump();
    await tester.tap(find.byTooltip(_runTooltip));
    await _until(
      tester,
      () => _hasText('请先保存 1 个未保存的文件'),
    );
    expect(find.text('请先保存 1 个未保存的文件'), findsOneWidget);
    expect(fixture.transport.requests, isEmpty);
    expect(fixture.local.calls, 0);
    expect(fixture.source('Main.java').readAsStringSync(), 'class Main {}\r\n');
    expect(tester.takeException(), isNull);
  });

  androidTest('legacy missing memory does not bypass the Android host', (
    tester,
  ) async {
    InteropSiblingMemory.instance.markMissing('java');
    var calls = 0;
    await fixture.mount(
      tester,
      handler:
          ({required context, required snapshot, required language}) async {
            calls++;
            return null;
          },
    );
    await tester.tap(find.byTooltip(_runTooltip));
    await _until(
      tester,
      () => calls == 1 || _hasTextContaining('跨应用运行失败：'),
    );
    if (fixture.expectNonPosixRefusal(tester, calls)) return;
    expect(calls, 1);
    expect(fixture.local.calls, 0);
    expect(fixture.transport.requests, isEmpty);
    expect(tester.takeException(), isNull);
  });

  androidTest('clean no-handler invocation still uses the legacy collector', (
    tester,
  ) async {
    fixture.installProfile(legacy: true);
    await fixture.mount(tester);
    await tester.tap(find.byTooltip(_runTooltip));
    await _until(tester, () => fixture.transport.requests.isNotEmpty);
    final request = fixture.transport.requests.single;
    expect(request.entry, 'Main.java');
    expect(request.language, 'java');
    expect(request.action, InteropAction.run);
    expect(
      request.files.singleWhere((file) => file.path == 'Main.java').content,
      TextCodec.utf8.encode('class Main {}\r\n'),
    );
    expect(InteropLimits.maxPayloadBytes, 256 * 1024);
    expect(InteropLimits.maxFiles, 64);
    expect(fixture.local.calls, 0);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'a non-Android host ignores the callback and keeps the legacy guard',
    (tester) async {
      fixture.installProfile(legacy: true);
      var calls = 0;
      await fixture.mount(
        tester,
        handler:
            ({required context, required snapshot, required language}) async {
              calls++;
              return null;
            },
      );
      fixture.editor(tester).current!.controller.text =
          'class Main { /* dirty */ }';
      await tester.pump();
      await tester.tap(find.byTooltip(_runTooltip));
      await _until(
        tester,
        () => _hasText('请先保存 1 个未保存的文件'),
      );
      expect(calls, 0);
      expect(find.text('请先保存 1 个未保存的文件'), findsOneWidget);
      expect(fixture.transport.requests, isEmpty);
      expect(fixture.local.calls, 0);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  androidTest(
    'snapshot encoding failure reports error without either fallback',
    (tester) async {
      fixture.installProfile(legacy: true);
      var calls = 0;
      await fixture.mount(
        tester,
        handler:
            ({required context, required snapshot, required language}) async {
              calls++;
              return null;
            },
      );
      final open = fixture.editor(tester).current!;
      open.encoding = 'Latin-1';
      open.controller.text = 'class Main { /* 中文 */ }\r\n';
      await tester.pump();
      await tester.tap(find.byTooltip(_runTooltip));
      await _until(
        tester,
        () => _hasTextContaining('跨应用运行失败：'),
      );
      expect(calls, 0);
      expect(find.textContaining('跨应用运行失败：'), findsOneWidget);
      expect(fixture.transport.requests, isEmpty);
      expect(fixture.local.calls, 0);
      expect(
        fixture.source('Main.java').readAsStringSync(),
        'class Main {}\r\n',
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final failure in ['throw', 'appMissing']) {
    androidTest('host $failure never starts a second disk-based run', (
      tester,
    ) async {
      fixture.installProfile(legacy: true);
      var calls = 0;
      await fixture.mount(
        tester,
        handler:
            ({required context, required snapshot, required language}) async {
              calls++;
              if (failure == 'throw') throw StateError('snapshot host failed');
              return const InteropRunOutcome(
                exitCode: 127,
                appMissing: true,
                diagnostic: 'No installed snapshot toolchain',
              );
            },
      );
      fixture.editor(tester).current!.controller.text =
          'class Main { /* dirty */ }';
      await tester.pump();
      await tester.tap(find.byTooltip(_runTooltip));
      await _until(
        tester,
        () =>
            calls == 1 || _hasTextContaining('跨应用运行失败：'),
      );
      if (fixture.expectNonPosixRefusal(tester, calls)) return;
      expect(calls, 1);
      expect(
        find.textContaining(
          failure == 'throw'
              ? 'snapshot host failed'
              : 'No installed snapshot toolchain',
        ),
        findsOneWidget,
      );
      expect(fixture.transport.requests, isEmpty);
      expect(fixture.local.calls, 0);
      expect(
        fixture.source('Main.java').readAsStringSync(),
        'class Main {}\r\n',
      );
      expect(InteropSiblingMemory.instance.isMissing('java'), isFalse);
      expect(tester.takeException(), isNull);
    });
  }

  androidTest('page disposal leaves the host future and frozen input intact', (
    tester,
  ) async {
    final finished = Completer<InteropRunOutcome?>();
    addTearDown(() {
      if (!finished.isCompleted) finished.complete(null);
    });
    InteropProjectSnapshotInput? captured;
    await fixture.mount(
      tester,
      handler: ({required context, required snapshot, required language}) {
        captured = snapshot;
        return finished.future;
      },
    );
    await tester.tap(find.byTooltip(_runTooltip));
    await _until(
      tester,
      () =>
          captured != null || _hasTextContaining('跨应用运行失败：'),
    );
    if (fixture.expectNonPosixRefusal(tester, captured == null ? 0 : 1)) return;
    await tester.pumpWidget(const SizedBox.shrink());
    expect(finished.isCompleted, isFalse);
    expect(
      captured!.overlays['Main.java'],
      TextCodec.utf8.encode('class Main {}\r\n'),
    );
    finished.complete(const InteropRunOutcome(exitCode: 0));
    await tester.pump();
    expect(fixture.local.calls, 0);
    expect(tester.takeException(), isNull);
  });
}

class _Fixture {
  _Fixture(this.directory)
    : project = Project.create(name: 'Snapshot', path: directory.path);

  final Directory directory;
  final Project project;
  final auth = AuthStore();
  final store = ProjectStore();
  final settings = SettingsStore();
  final local = _LocalRunner();
  final transport = _LegacyTransport();

  File source(String name) => File(p.join(directory.path, name));

  void installProfile({bool legacy = false}) {
    StudioProfile.current = StudioProfile(
      id: 'snapshot-test',
      appTitle: 'Snapshot',
      templates: const [],
      offlineOnly: true,
      isOffline: true,
      runner: local,
      interopRunner: legacy ? InteropRunner(transport: transport) : null,
      entryFileNames: const ['Main.java'],
      supportedFileExtensions: const ['.java'],
    );
  }

  Future<void> mount(
    WidgetTester tester, {
    InteropSnapshotHandler? handler,
  }) async {
    tester.view.physicalSize = const Size(1100, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: EditorPage(
          project: project,
          auth: auth,
          store: store,
          settings: settings,
          initialOpenPath: source('Main.java').path,
          androidSnapshotHandler: handler,
        ),
      ),
    );
    await _until(tester, () => find.byType(CodeEditor).evaluate().isNotEmpty);
  }

  EditorController editor(WidgetTester tester) => tester
      .widgetList<ListenableBuilder>(
        find.descendant(
          of: find.byType(EditorPage),
          matching: find.byType(ListenableBuilder),
        ),
      )
      .map((builder) => builder.listenable)
      .whereType<EditorController>()
      .first;

  Future<void> open(WidgetTester tester, String name) async {
    await tester.runAsync(() => editor(tester).openPath(source(name).path));
    await tester.pump();
  }

  bool expectNonPosixRefusal(WidgetTester tester, int calls) {
    if (p.posix.isAbsolute(directory.path)) return false;
    // A Windows-hosted widget override is not an Android filesystem. Exercise
    // the real fail-closed root contract instead of rewriting drive paths.
    expect(calls, 0);
    expect(find.textContaining('跨应用运行失败：'), findsOneWidget);
    expect(transport.requests, isEmpty);
    expect(local.calls, 0);
    expect(tester.takeException(), isNull);
    return true;
  }
}

class _LocalRunner implements ProgramRunner {
  int calls = 0;

  @override
  Future<ProgramRunResult?> run({
    required String projectPath,
    required String entryFile,
  }) async {
    calls++;
    return null;
  }
}

class _LegacyTransport implements InteropTransport {
  final requests = <InteropRequest>[];

  @override
  bool get isSupported => true;

  @override
  Future<InteropProbe> probe(InteropTarget target) async =>
      const InteropProbe.unknown('Fixture does not probe');

  @override
  Future<InteropLaunch> start(
    InteropTarget target,
    InteropRequest request,
  ) async {
    requests.add(request);
    throw const InteropException(
      InteropErrorCode.badRequest,
      'Unexpected legacy launch',
    );
  }
}

bool _hasText(String text) => find.text(text).evaluate().isNotEmpty;

bool _hasTextContaining(String text) =>
    find.textContaining(text).evaluate().isNotEmpty;

Future<void> _until(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 120; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 2)),
    );
  }
  expect(ready(), isTrue, reason: 'Expected editor state did not arrive');
}
