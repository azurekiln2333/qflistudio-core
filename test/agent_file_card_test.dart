@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/chat/chat_transcript.dart';
import 'package:qfli_studio_core/vibe_coding/vibe_agent_facade.dart';

/// Agent 写入的文件在对话流里是一张可点的卡片；已删除的文件只显示禁用的卡片。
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

  Future<void> expandTool(WidgetTester tester) async {
    final toggle = find.byKey(const ValueKey('agent-event-toggle-tool-1'));
    final details = find.byKey(const ValueKey('agent-event-details-tool-1'));
    expect(toggle, findsOneWidget);
    expect(details, findsNothing);

    await tester.tap(toggle);
    await tester.pump();

    expect(details, findsOneWidget);
  }

  testWidgets('点卡片把路径交给调用方打开', (tester) async {
    final opened = <String>[];
    await mount(
      tester,
      message: toolMessage(['src/main.dart']),
      onOpenFile: opened.add,
      fileExists: (_) => true,
    );

    expect(find.text('src/main.dart'), findsNothing);
    expect(opened, isEmpty);
    await expandTool(tester);

    final card = find.widgetWithText(TextButton, 'src/main.dart');
    expect(card, findsOneWidget);
    expect(tester.widget<TextButton>(card).onPressed, isNotNull);
    expect(opened, isEmpty, reason: '展开工具详情不打开文件');

    await tester.tap(card);
    await tester.pump();

    expect(opened, ['src/main.dart'], reason: '一次点击只打开那一个文件');
  });

  testWidgets('已删除的文件显示禁用的卡片', (tester) async {
    final opened = <String>[];
    await mount(
      tester,
      message: toolMessage(['src/gone.dart']),
      onOpenFile: opened.add,
      fileExists: (_) => false,
    );

    expect(find.text('src/gone.dart'), findsNothing);
    await expandTool(tester);

    final card = find.widgetWithText(TextButton, 'src/gone.dart');
    expect(card, findsOneWidget);
    expect(tester.widget<TextButton>(card).onPressed, isNull);

    await tester.tap(card);
    await tester.pump();

    expect(opened, isEmpty, reason: '已删除的文件不得打开');
  });

  testWidgets('没有回调时卡片只显示路径，不可点', (tester) async {
    await mount(
      tester,
      message: toolMessage(['a.txt']),
      onOpenFile: null,
      fileExists: (_) => true,
    );

    expect(find.text('a.txt'), findsNothing);
    await expandTool(tester);

    final details = find.byKey(const ValueKey('agent-event-details-tool-1'));
    expect(
      find.descendant(of: details, matching: find.text('a.txt')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: details, matching: find.byType(TextButton)),
      findsNothing,
    );
  });
}
