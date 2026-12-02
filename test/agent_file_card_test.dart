@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/chat/chat_transcript.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_agent_facade.dart';

/// 文件行直接显示路径。已删除的文件禁用打开操作。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AgentMessageView toolMessage(List<String> changedPaths) => AgentMessageView(
    id: 'tool-1',
    role: 'tool',
    text: '已写入 src/main.dart',
    toolName: 'write_file',
    changedPaths: changedPaths,
  );

  Future<void> mount(
    WidgetTester tester, {
    required AgentMessageView message,
    required void Function(String path)? onOpenFile,
    required bool Function(String path)? fileExists,
  }) async {
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ChatTranscript(
            messages: [message],
            state: AgentRunState.idle,
            onOpenFile: onOpenFile,
            fileExists: fileExists,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> checkToolDisclosure(WidgetTester tester, String path) async {
    final toggle = find.byKey(const ValueKey('agent-event-toggle-tool-1'));
    final details = find.byKey(const ValueKey('agent-event-details-tool-1'));
    final filename = find.text(path);
    expect(toggle, findsOneWidget);
    expect(details, findsNothing);
    expect(filename, findsOneWidget);
    expect(filename.hitTestable(), findsOneWidget);
    expect(find.text('已写入 src/main.dart'), findsNothing);

    await tester.tap(toggle);
    await tester.pump();

    expect(details, findsOneWidget);
    expect(filename, findsOneWidget);
    expect(filename.hitTestable(), findsOneWidget);
    expect(
      find.descendant(of: details, matching: filename),
      findsNothing,
      reason: '文件行不放在工具详情中',
    );
    expect(
      find.descendant(of: details, matching: find.text('已写入 src/main.dart')),
      findsOneWidget,
    );

    await tester.tap(toggle);
    await tester.pump();

    expect(details, findsNothing);
    expect(filename, findsOneWidget);
    expect(filename.hitTestable(), findsOneWidget);
    expect(find.text('已写入 src/main.dart'), findsNothing);
  }

  testWidgets('点击文件行只打开对应文件', (tester) async {
    final opened = <String>[];
    await mount(
      tester,
      message: toolMessage(['src/main.dart']),
      onOpenFile: opened.add,
      fileExists: (_) => true,
    );

    final card = find.widgetWithText(TextButton, 'src/main.dart');
    expect(card, findsOneWidget);
    expect(card.hitTestable(), findsOneWidget);
    expect(tester.widget<TextButton>(card).onPressed, isNotNull);
    expect(opened, isEmpty);
    await checkToolDisclosure(tester, 'src/main.dart');
    expect(opened, isEmpty, reason: '展开或收起详情不打开文件');

    await tester.tap(card);
    await tester.pump();

    expect(opened, ['src/main.dart'], reason: '一次点击只打开那一个文件');
    expect(
      find.byKey(const ValueKey('agent-event-details-tool-1')),
      findsNothing,
      reason: '打开文件不展开工具详情',
    );
  });

  testWidgets('已删除的文件行禁用打开操作', (tester) async {
    final opened = <String>[];
    await mount(
      tester,
      message: toolMessage(['src/gone.dart']),
      onOpenFile: opened.add,
      fileExists: (_) => false,
    );

    final card = find.widgetWithText(TextButton, 'src/gone.dart');
    expect(card, findsOneWidget);
    expect(card.hitTestable(), findsOneWidget);
    expect(tester.widget<TextButton>(card).onPressed, isNull);
    await checkToolDisclosure(tester, 'src/gone.dart');
    expect(tester.widget<TextButton>(card).onPressed, isNull);

    await tester.tap(card);
    await tester.pump();

    expect(opened, isEmpty, reason: '已删除的文件不得打开');
    expect(
      find.byKey(const ValueKey('agent-event-details-tool-1')),
      findsNothing,
    );
  });

  testWidgets('没有回调时文件行不可点击', (tester) async {
    await mount(
      tester,
      message: toolMessage(['a.txt']),
      onOpenFile: null,
      fileExists: (_) => true,
    );

    final filename = find.text('a.txt');
    expect(filename, findsOneWidget);
    expect(filename.hitTestable(), findsOneWidget);
    expect(
      find.ancestor(of: filename, matching: find.byType(TextButton)),
      findsNothing,
    );
    await checkToolDisclosure(tester, 'a.txt');

    expect(filename.hitTestable(), findsOneWidget);
    expect(
      find.ancestor(of: filename, matching: find.byType(TextButton)),
      findsNothing,
    );
    await tester.tap(filename);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('agent-event-details-tool-1')),
      findsNothing,
      reason: '点击路径不展开工具详情',
    );
  });
}
