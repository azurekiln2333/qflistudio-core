// Hosted before/after captures use this exact fixture on both revisions.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/models/agent_conversation_event.dart';
import 'package:qfli_studio_core/agent_ui/widgets/agent_conversation_timeline.dart';

const _rootKey = ValueKey('conversation-timeline-screenshot-root');
const _sessionKey = 'conversation-timeline-fixture';
final _phase = Platform.environment['QFLI_CONVERSATION_SCREENSHOT_PHASE'];
final _enabled = _phase == 'before' || _phase == 'after';

const _events = <AgentConversationEvent>[
  AgentConversationEvent(
    id: 'request-1',
    kind: AgentEventKind.user,
    text: 'Review the profile screen and report the source changes.',
    turnId: 'turn-1',
  ),
  AgentConversationEvent(
    id: 'reasoning-1',
    kind: AgentEventKind.reasoning,
    summary: 'Check the profile layout and spacing',
    text: 'The profile content uses the shared page inset and card spacing.',
    status: AgentEventStatus.completed,
    durationMs: 420,
    turnId: 'turn-1',
    parentId: 'assistant-1',
  ),
  AgentConversationEvent(
    id: 'call-profile-1',
    kind: AgentEventKind.toolCall,
    toolCallId: 'profile-read-1',
    toolName: 'read_file',
    summary: 'Read lib/profile_screen.dart',
    text: 'Compared the current card spacing and responsive breakpoints.',
    status: AgentEventStatus.completed,
    durationMs: 12,
    turnId: 'turn-1',
    parentId: 'assistant-1',
  ),
  AgentConversationEvent(
    id: 'result-profile-1',
    kind: AgentEventKind.toolResult,
    toolCallId: 'profile-read-1',
    toolName: 'read_file',
    summary: 'Read lib/profile_screen.dart',
    text: 'The screen uses the shared page inset.',
    status: AgentEventStatus.completed,
    durationMs: 12,
    turnId: 'turn-1',
    parentId: 'assistant-1',
  ),
  AgentConversationEvent(
    id: 'call-theme-1',
    kind: AgentEventKind.toolCall,
    toolCallId: 'theme-read-1',
    toolName: 'read_file',
    summary: 'Read the shared theme tokens',
    text: 'Checked the page inset and card spacing definitions.',
    status: AgentEventStatus.completed,
    durationMs: 8,
    turnId: 'turn-1',
    parentId: 'assistant-1',
  ),
  AgentConversationEvent(
    id: 'result-theme-1',
    kind: AgentEventKind.toolResult,
    toolCallId: 'theme-read-1',
    toolName: 'read_file',
    summary: 'Read lib/theme.dart',
    text: 'The card spacing comes from the shared theme.',
    status: AgentEventStatus.completed,
    durationMs: 8,
    turnId: 'turn-1',
    parentId: 'assistant-1',
  ),
  AgentConversationEvent(
    id: 'files-1',
    kind: AgentEventKind.fileChange,
    summary: 'Updated profile spacing in 2 files (+18/-6 lines)',
    status: AgentEventStatus.completed,
    durationMs: 96,
    turnId: 'turn-1',
    parentId: 'assistant-1',
    files: [
      AgentFileChange(
        path: 'lib/profile_screen.dart',
        additions: 12,
        deletions: 4,
        diff: '@@ -18,4 +18,12 @@\n+const profileInset = 20;',
      ),
      AgentFileChange(
        path: 'lib/theme.dart',
        additions: 6,
        deletions: 2,
        diff: '@@ -42,2 +42,6 @@\n+const profileCardGap = 16;',
      ),
    ],
  ),
  AgentConversationEvent(
    id: 'reply-1',
    kind: AgentEventKind.assistant,
    text: 'Updated profile spacing. Changed 2 files (+18/-6 lines).',
    turnId: 'turn-1',
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    if (_enabled) await _loadScreenshotFont();
  });

  testWidgets(
    'captures the whole mobile and desktop viewport for the shared fixture',
    (tester) async {
      tester.platformDispatcher.localeTestValue = const Locale('en', 'US');
      addTearDown(tester.platformDispatcher.clearLocaleTestValue);
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;

      const viewports = <({String name, Size size})>[
        (name: 'mobile-390x844', size: Size(390, 844)),
        (name: 'desktop-1440x900', size: Size(1440, 900)),
      ];
      for (final viewport in viewports) {
        tester.view.physicalSize = viewport.size;
        await tester.pumpWidget(_scene());
        await tester.pumpAndSettle();

        // Assert only stable, eagerly built scene elements. Timeline rows are lazy.
        expect(find.text('Conversation'), findsOneWidget);
        expect(tester.getSize(find.byKey(_rootKey)), viewport.size);
        expect(
          tester.getSize(find.byType(AgentConversationTimeline)).width,
          viewport.size.width,
        );
        if (_phase == 'after') {
          final group = find.byKey(
            const ValueKey('agent-process-group-toggle-reasoning-1'),
          );
          expect(group, findsOneWidget);
          expect(find.text('过程步骤 · 5 项'), findsOneWidget);
          expect(
            tester.getSize(group).width,
            viewport.size.width < 480 ? viewport.size.width - 24 : 760,
          );
          expect(
            find.text(
              'Updated profile spacing. Changed 2 files (+18/-6 lines).',
            ),
            findsOneWidget,
          );
          expect(find.textContaining('2 个文件 +18 -6'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await _capture(tester, viewport.name);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    skip: !_enabled,
  );
}

Widget _scene() => MaterialApp(
  theme: ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff315f9a)),
    useMaterial3: true,
  ),
  home: Scaffold(
    body: RepaintBoundary(
      key: _rootKey,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Conversation',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Profile review · completed',
                    style: TextStyle(color: Color(0xff62676e), fontSize: 12),
                  ),
                ],
              ),
            ),
            Expanded(
              child: AgentConversationTimeline(
                events: _events,
                sessionKey: _sessionKey,
                padding: EdgeInsets.zero,
              ),
            ),
          ],
        ),
      ),
    ),
  ),
);

Future<void> _capture(WidgetTester tester, String viewport) async {
  final phase = _phase;
  if (!_enabled || phase == null) {
    throw StateError(
      'Set QFLI_CONVERSATION_SCREENSHOT_PHASE to before or after.',
    );
  }
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_rootKey),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw StateError('Conversation screenshot encoding failed: $viewport');
      }
      final file = File(
        'build/screenshots/conversation-timeline-$phase-$viewport.png',
      );
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

Future<void> _loadScreenshotFont() async {
  final directory = Directory('/usr/share/fonts/opentype/noto');
  final candidates = await directory
      .list(recursive: true, followLinks: false)
      .where(
        (file) =>
            file is File &&
            file.uri.pathSegments.last.toLowerCase().contains('notosanscjk') &&
            file.uri.pathSegments.last.toLowerCase().contains('regular'),
      )
      .cast<File>()
      .toList();
  candidates.sort((a, b) => a.path.compareTo(b.path));
  if (candidates.isEmpty) {
    throw StateError('Install fonts-noto-cjk before screenshot capture.');
  }
  final bytes = await candidates.first.readAsBytes();
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await loader.load();
  // Brand UI font (Latin/digits) plus its CJK fallback names from
  // BrandFonts.fallback, so golden text matches the real app instead of
  // falling through to the Ahem test font.
  final brandBytes = await File(
    'assets/fonts/google_sans_flex/GoogleSansFlex.ttf',
  ).readAsBytes();
  final brand = FontLoader('packages/qfli_studio_core/GoogleSansFlex')
    ..addFont(Future.value(ByteData.sublistView(brandBytes)));
  await brand.load();
  for (final family in [
    'PingFang SC',
    'HarmonyOS Sans SC',
    'Microsoft YaHei',
    'Noto Sans CJK SC',
  ]) {
    final fallback = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await fallback.load();
  }
}
