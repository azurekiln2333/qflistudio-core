import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/editor/editor_controller.dart';
import 'package:qfli_studio_core/editor/editor_page.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/workspace/saved_workspace.dart';
import 'package:qfli_studio_core/workspace/workspace_store.dart';
import 'package:re_editor/re_editor.dart';

void main() {
  late Directory root;
  late Project project;
  late AuthStore auth;
  late ProjectStore store;
  late SettingsStore settings;
  late StudioProfile? previousProfile;
  late _Formatter formatter;

  String controllerPath() => p.join(root.path, 'data.json');

  setUp(() async {
    previousProfile = StudioProfile.current;
    root = await Directory.systemTemp.createTemp('qfli_product_formatter_');
    final path = p.join(root.path, 'data.json');
    await File(path).writeAsString('{"disk":true}\r\n');
    project = Project.create(name: 'Formatter', path: root.path);
    auth = AuthStore();
    store = ProjectStore();
    settings = SettingsStore();
    formatter = _Formatter();
    StudioProfile.current = StudioProfile(
      id: 'formatter-test',
      appTitle: 'Formatter test',
      templates: const [],
      codeFormatter: formatter,
    );
  });

  tearDown(() async {
    StudioProfile.current = previousProfile;
    auth.dispose();
    store.dispose();
    settings.dispose();
    try {
      await root.delete(recursive: true);
    } on FileSystemException {
      // The editor's existing session write may still be releasing a handle.
    }
  });

  Future<void> mount(
    WidgetTester tester, {
    Size size = const Size(1000, 800),
    bool workbench = false,
    SavedWorkspace? workspace,
    ValueNotifier<List<Project>>? members,
    WorkspaceStore? workspaceStore,
  }) async {
    LargeScreenController? shell;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      shell?.dispose();
    });
    Widget page(List<Project> currentMembers) => EditorPage(
      project: project,
      auth: auth,
      store: store,
      settings: settings,
      initialOpenPath: p.join(root.path, 'data.json'),
      workspace: workspace,
      workspaceMembers: currentMembers,
      workspaceStore: workspaceStore,
    );
    Widget content = members == null
        ? page(const [])
        : ValueListenableBuilder<List<Project>>(
            valueListenable: members,
            builder: (context, currentMembers, _) => page(currentMembers),
          );
    if (workbench) {
      final controller = LargeScreenController();
      shell = controller;
      content = LargeScreenScope(controller: controller, child: content);
    }
    await tester.pumpWidget(MaterialApp(home: content));
    await _until(tester, () => find.byType(CodeEditor).evaluate().isNotEmpty);
    expect(find.byType(CodeEditor), findsOneWidget);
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

  void invokeFormat(WidgetTester tester) {
    Actions.invoke(
      tester.element(find.byType(CodeEditor)),
      const FormatIntent(),
    );
  }

  bool formatEnabled(WidgetTester tester) =>
      tester
          .widget<InkWell>(find.byKey(const ValueKey('quick-format')))
          .onTap !=
      null;

  Future<void> complete(
    WidgetTester tester,
    _Operation operation, {
    String text = '{"stale":true}\r\n',
  }) async {
    operation.resultCompleter.complete(CodeFormatSuccess(text));
    operation.doneCompleter.complete();
    await tester.pump();
    await tester.pump();
  }

  testWidgets('formats the captured unsaved snapshot only after cleanup', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    const unsaved = '{"unsaved":"😀"}\r\n';
    controller.text = unsaved;
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quick-format')));
    await tester.pump();

    expect(formatter.request, isNotNull);
    expect(formatter.request!.document.text, unsaved);
    expect(formatter.request!.document.revision, 1);
    expect(
      formatter.request!.document.path,
      p.normalize(p.absolute(controllerPath())),
    );
    expect(formatter.request!.projectPath, p.normalize(p.absolute(root.path)));
    expect(formatter.starts, 1);
    expect(formatter.lastOperation, isNotNull);

    formatter.lastOperation!.resultCompleter.complete(
      const CodeFormatSuccess('{"formatted":true}\r\n'),
    );
    await tester.pump();
    expect(controller.text, unsaved, reason: 'result alone is not cleanup');

    formatter.lastOperation!.doneCompleter.complete();
    await tester.pump();
    await tester.pump();
    expect(controller.text, '{"formatted":true}\r\n');
    expect(formatter.starts, 1);
    expect(editor(tester).current!.dirty, isTrue);
    controller.undo();
    expect(controller.text, unsaved);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edits cancel the captured operation and fence stale output', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    await tester.tap(find.byKey(const ValueKey('quick-format')));
    await tester.pump();
    final running = formatter.lastOperation!;
    expect(running.cancelCalls, 0);

    // Applicability turns false before this content change invalidates the
    // running request. The synchronous default remains usable while cleanup waits.
    formatter.handlesJson = false;
    controller.text = '{"newer":  1}\n';
    await tester.pump();
    expect(running.cancelCalls, 1);
    final formatSlot = tester.widget<InkWell>(
      find.byKey(const ValueKey('quick-format')),
    );
    expect(formatSlot.onTap, isNotNull);
    await tester.tap(find.byKey(const ValueKey('quick-format')));
    await tester.pump();
    expect(controller.text, '{\r\n  "newer": 1\r\n}\r\n');
    expect(formatter.starts, 1);

    running.resultCompleter.complete(
      const CodeFormatSuccess('{"stale":true}\n'),
    );
    running.doneCompleter.complete();
    await tester.pump();
    await tester.pump();
    expect(controller.text, '{\r\n  "newer": 1\r\n}\r\n');
    expect(find.byKey(const ValueKey('quick-cancel_format')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancel action requests stop without claiming cleanup', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.byKey(const ValueKey('quick-format')));
    await tester.pump();
    final running = formatter.lastOperation!;
    final cancel = find.byKey(const ValueKey('quick-cancel_format'));
    expect(cancel, findsOneWidget);
    await tester.tap(cancel);
    await tester.pump();
    expect(running.cancelCalls, 1);
    expect(find.text('已请求取消格式化'), findsOneWidget);
    expect(find.byKey(const ValueKey('quick-cancel_format')), findsNothing);
    running.resultCompleter.complete(
      const CodeFormatFailure(
        kind: CodeFormatFailureKind.cancelled,
        message: 'Cancellation requested',
      ),
    );
    running.doneCompleter.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('watchdog retains the lane until cleanup and permits a retry', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    final original = controller.text;
    invokeFormat(tester);
    await tester.pump();
    final running = formatter.lastOperation!;
    expect(formatter.request!.timeout, const Duration(seconds: 120));
    await tester.pump(const Duration(seconds: 119));
    expect(running.cancelCalls, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(running.cancelCalls, 1);
    expect(find.text('格式化已超时，正在清理'), findsOneWidget);
    expect(formatEnabled(tester), isFalse);
    invokeFormat(tester);
    expect(formatter.starts, 1);

    await complete(tester, running);
    expect(controller.text, original);
    expect(formatEnabled(tester), isTrue);
    invokeFormat(tester);
    expect(formatter.starts, 2);
    await complete(tester, formatter.lastOperation!, text: original);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'composition blocks admission and cancels an existing operation',
    (tester) async {
      await mount(tester);
      final controller = editor(tester).current!.controller;
      final original = controller.text;
      controller.composing = const TextRange(start: 0, end: 1);
      invokeFormat(tester);
      expect(formatter.starts, 0);
      expect(controller.text, original);
      controller.composing = TextRange.empty;
      invokeFormat(tester);
      final running = formatter.lastOperation!;
      controller.composing = const TextRange(start: 0, end: 1);
      expect(running.cancelCalls, 1);
      controller.composing = TextRange.empty;
      await complete(tester, running);
      expect(controller.text, original);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('editing then undoing does not revive the captured revision', (
    tester,
  ) async {
    await mount(tester);
    final open = editor(tester).current!;
    final original = open.controller.text;
    invokeFormat(tester);
    final capturedRevision = formatter.request!.document.revision;
    final running = formatter.lastOperation!;
    open.controller.text = '{"edited":true}\r\n';
    open.controller.undo();
    expect(open.controller.text, original);
    expect(open.revision, greaterThan(capturedRevision));
    expect(running.cancelCalls, 1);
    await complete(tester, running);
    expect(open.controller.text, original);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switching away and back keeps the old result invalid', (
    tester,
  ) async {
    await mount(tester);
    final model = editor(tester);
    final open = model.current!;
    final original = open.controller.text;
    final otherPath = p.join(root.path, 'other.json');
    await tester.runAsync(() async {
      await File(otherPath).writeAsString('{"other":true}\n');
    });
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    await tester.runAsync(() => model.openPath(otherPath));
    await tester.pump();
    expect(model.current, isNot(same(open)));
    expect(running.cancelCalls, 1);
    model.select(model.files.indexOf(open));
    await tester.pump();
    await complete(tester, running);
    expect(model.current, same(open));
    expect(open.controller.text, original);
    expect(tester.takeException(), isNull);
  });

  testWidgets('close and reopen fences an equal path and equal buffer', (
    tester,
  ) async {
    await mount(tester);
    final model = editor(tester);
    final open = model.current!;
    final original = open.controller.text;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    model.closeAt(model.files.indexOf(open));
    await tester.pump();
    expect(running.cancelCalls, 1);
    await tester.runAsync(() => model.openPath(controllerPath()));
    await tester.pump();
    final reopened = model.current!;
    expect(reopened, isNot(same(open)));
    expect(reopened.controller.text, original);
    await complete(tester, running);
    expect(reopened.controller.text, original);
    expect(tester.takeException(), isNull);
  });

  testWidgets('owner removal and readdition do not revive a dirty operation', (
    tester,
  ) async {
    final members = ValueNotifier<List<Project>>([project]);
    final workspaces = WorkspaceStore(
      root: Directory(p.join(root.path, 'workspaces')),
    );
    late SavedWorkspace workspace;
    await tester.runAsync(() async {
      workspace = (await workspaces.save(
        name: 'Formatter workspace',
        members: [project],
        primary: project,
      )).workspace!;
    });
    addTearDown(() async {
      var settled = false;
      workspaces.settle().then((_) => settled = true);
      await _until(tester, () => settled);
      workspaces.dispose();
      members.dispose();
    });
    await mount(
      tester,
      workspace: workspace,
      members: members,
      workspaceStore: workspaces,
    );
    final open = editor(tester).current!;
    const unsaved = '{"unsaved":true}\r\n';
    open.controller.text = unsaved;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    members.value = [];
    await tester.pump();
    await tester.pump();
    expect(running.cancelCalls, 1);
    expect(editor(tester).files, contains(open));
    members.value = [project];
    await tester.pump();
    await complete(tester, running);
    expect(open.controller.text, unsaved);
    expect(open.dirty, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('disposal cancels once and ignores late result and cleanup', (
    tester,
  ) async {
    await mount(tester);
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    await tester.pumpWidget(const SizedBox.shrink());
    expect(running.cancelCalls, 1);
    await complete(tester, running);
    expect(running.cancelCalls, 1);
    expect(tester.takeException(), isNull);
  });

  for (final failure in ['supports', 'start']) {
    testWidgets('$failure error does not fall back and allows a clean retry', (
      tester,
    ) async {
      await mount(tester);
      final controller = editor(tester).current!.controller;
      const original = '{"unformatted":  1}\r\n';
      controller.text = original;
      formatter.supportsError = failure == 'supports';
      formatter.startError = failure == 'start';
      invokeFormat(tester);
      await tester.pump();
      expect(controller.text, original);
      expect(formatter.starts, 0);
      expect(find.textContaining('$failure failed'), findsOneWidget);
      expect(formatEnabled(tester), isTrue);
      formatter.supportsError = false;
      formatter.startError = false;
      invokeFormat(tester);
      expect(formatter.starts, 1);
      await complete(tester, formatter.lastOperation!, text: original);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('synchronous edit during start cancels the returned handle', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    const edited = '{"editedDuringStart":true}\r\n';
    formatter.onStart = () => controller.text = edited;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    expect(running.cancelCalls, 1);
    await complete(tester, running);
    expect(controller.text, edited);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cleanup failure keeps the lane and never applies success', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    final original = controller.text;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    running.resultCompleter.complete(const CodeFormatSuccess('{}\n'));
    running.doneCompleter.completeError(StateError('cleanup failed'));
    await tester.pump();
    expect(controller.text, original);
    expect(running.cancelCalls, 1);
    expect(formatEnabled(tester), isFalse);
    invokeFormat(tester);
    expect(formatter.starts, 1);
    expect(find.textContaining('格式化清理未完成'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing provider still falls back while cleanup is pending', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    StudioProfile.current = null;
    controller.text = '{"fallback":  2}\n';
    await tester.pump();
    expect(running.cancelCalls, 1);
    invokeFormat(tester);
    final formatted = controller.text;
    expect(formatted, '{\r\n  "fallback": 2\r\n}\r\n');
    await complete(tester, running);
    expect(controller.text, formatted);
    expect(formatter.starts, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replacing the provider fences an otherwise unchanged result', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    final original = controller.text;
    invokeFormat(tester);
    final running = formatter.lastOperation!;
    final replacement = _Formatter();
    StudioProfile.current = StudioProfile(
      id: 'replacement-formatter',
      appTitle: 'Formatter test',
      templates: const [],
      codeFormatter: replacement,
    );
    await complete(tester, running);
    expect(controller.text, original);
    invokeFormat(tester);
    expect(replacement.starts, 1);
    await complete(tester, replacement.lastOperation!, text: original);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cleanup before result cannot overwrite a later operation', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    final original = controller.text;
    invokeFormat(tester);
    final old = formatter.lastOperation!;
    old.doneCompleter.complete();
    await tester.pump();
    invokeFormat(tester);
    expect(formatter.starts, 2);
    old.resultCompleter.complete(const CodeFormatSuccess('{"late":true}\n'));
    await tester.pump();
    expect(controller.text, original);
    expect(formatEnabled(tester), isFalse);
    await complete(
      tester,
      formatter.lastOperation!,
      text: '{"current":true}\r\n',
    );
    expect(controller.text, '{"current":true}\r\n');
    expect(tester.takeException(), isNull);
  });

  testWidgets('equivalent normalized success adds no undo step', (
    tester,
  ) async {
    await mount(tester);
    final controller = editor(tester).current!.controller;
    final original = controller.text;
    expect(controller.canUndo, isFalse);
    invokeFormat(tester);
    await complete(
      tester,
      formatter.lastOperation!,
      text: original.replaceAll('\r\n', '\n'),
    );
    expect(controller.text, original);
    expect(controller.canUndo, isFalse);
    expect(tester.takeException(), isNull);
  });

  for (final modifier in [
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.metaLeft,
  ]) {
    testWidgets('${modifier.keyLabel}+I invokes the product formatter', (
      tester,
    ) async {
      await mount(tester);
      final open = editor(tester).current!;
      open.focusNode.requestFocus();
      await tester.pump();
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
      await tester.sendKeyUpEvent(modifier);
      await tester.pump();
      expect(formatter.starts, 1);
      await complete(
        tester,
        formatter.lastOperation!,
        text: open.controller.text,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('short-height menu exposes format and cancellation callbacks', (
    tester,
  ) async {
    await mount(tester, size: const Size(1000, 220));
    expect(find.byKey(const ValueKey('quick-format')), findsNothing);
    await _menuAction(tester, 'quick-fallback-format');
    expect(formatter.starts, 1);
    final running = formatter.lastOperation!;
    await _menuAction(tester, 'quick-fallback-cancel_format');
    expect(running.cancelCalls, 1);
    await complete(tester, running);
    expect(tester.takeException(), isNull);
  });

  testWidgets('workbench menu shares format and cancellation callbacks', (
    tester,
  ) async {
    await mount(tester, workbench: true);
    expect(find.byKey(const ValueKey('quick-format')), findsNothing);
    await _menuAction(tester, 'workbench-menu-format');
    expect(formatter.starts, 1);
    final running = formatter.lastOperation!;
    await _menuAction(tester, 'workbench-menu-cancel_format');
    expect(running.cancelCalls, 1);
    await complete(tester, running);
    expect(tester.takeException(), isNull);
  });

}

class _Formatter implements ProductCodeFormatter {
  final List<_Operation> operations = [];
  CodeFormatRequest? request;
  bool handlesJson = true;
  bool supportsError = false;
  bool startError = false;
  VoidCallback? onStart;

  int get starts => operations.length;
  _Operation? get lastOperation => operations.isEmpty ? null : operations.last;

  @override
  bool supportsFile(String path) {
    if (supportsError) throw StateError('supports failed');
    return handlesJson && path.endsWith('.json');
  }

  @override
  CodeFormatOperation start(CodeFormatRequest request) {
    if (startError) throw StateError('start failed');
    this.request = request;
    final operation = _Operation();
    operations.add(operation);
    onStart?.call();
    return operation;
  }
}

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

Future<void> _menuAction(WidgetTester tester, String key) async {
  await tester.tap(find.byTooltip('更多'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  final item = find.byKey(ValueKey(key));
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

class _Operation implements CodeFormatOperation {
  final resultCompleter = Completer<CodeFormatResult>();
  final doneCompleter = Completer<void>();
  int cancelCalls = 0;

  @override
  Future<CodeFormatResult> get result => resultCompleter.future;

  @override
  Future<void> get done => doneCompleter.future;

  @override
  Future<CodeFormatStop> cancel() async {
    cancelCalls++;
    return const CodeFormatStop(
      confirmedStop: false,
      message: 'Cancellation requested',
    );
  }
}
