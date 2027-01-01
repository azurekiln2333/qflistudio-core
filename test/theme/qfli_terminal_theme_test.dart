import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/harness_host.dart';
import 'package:qfli_studio_core/harness/ui/hub_terminal_view.dart';
import 'package:qfli_studio_core/terminal/shell/ansi.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_terminal_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:xterm/xterm.dart';

class _FakeTerminalChannel implements HarnessTerminalChannel {
  final StreamController<Uint8List> _controller =
      StreamController<Uint8List>.broadcast();

  @override
  Stream<Uint8List> get output => _controller.stream;

  @override
  void write(Uint8List bytes) {}

  @override
  void resize(int cols, int rows) {}

  Future<void> close() => _controller.close();
}

void main() {
  testWidgets(
    'QfliTerminalTheme.fromContext returns distinct light and dark themes',
    (tester) async {
      late TerminalTheme lightTheme;
      late TerminalTheme darkTheme;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) {
              lightTheme = QfliTerminalTheme.fromContext(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Builder(
            builder: (context) {
              darkTheme = QfliTerminalTheme.fromContext(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(lightTheme.background, TerminalPalette.light.background);
      expect(lightTheme.foreground, TerminalPalette.light.foreground);
      expect(lightTheme.cursor, const QfliTokens.light().brand);
      expect(lightTheme.red, TerminalPalette.light.normal[1]);
      expect(lightTheme.brightBlue, TerminalPalette.light.bright[4]);

      expect(darkTheme.background, TerminalPalette.dark.background);
      expect(darkTheme.foreground, TerminalPalette.dark.foreground);
      expect(darkTheme.cursor, const QfliTokens.dark().brandGraphic);
      expect(darkTheme.red, TerminalPalette.dark.normal[1]);
      expect(darkTheme.brightBlue, TerminalPalette.dark.bright[4]);

      expect(lightTheme.background, isNot(darkTheme.background));
      expect(lightTheme.foreground, isNot(darkTheme.foreground));
      expect(
        lightTheme.background.computeLuminance(),
        greaterThan(darkTheme.background.computeLuminance()),
      );
    },
  );

  testWidgets('HubTerminalView passes light and dark TerminalTheme', (
    tester,
  ) async {
    final channel = _FakeTerminalChannel();
    addTearDown(channel.close);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: HubTerminalView(channel: channel)),
      ),
    );
    final lightView = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(lightView.theme.background, TerminalPalette.light.background);
    expect(lightView.theme.foreground, TerminalPalette.light.foreground);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: HubTerminalView(channel: channel)),
      ),
    );
    await tester.pumpAndSettle();
    final darkView = tester.widget<TerminalView>(find.byType(TerminalView));
    expect(darkView.theme.background, TerminalPalette.dark.background);
    expect(darkView.theme.foreground, TerminalPalette.dark.foreground);
  });

  test('all TerminalView call sites in lib/ pass theme:', () {
    final expectedFiles = <String>{
      'lib/harness/ui/hub_terminal_view.dart',
      'lib/remote_control/widgets/remote_terminal_pane.dart',
      'lib/remote_control/widgets/herdr_terminal.dart',
    };
    final foundFiles = <String>{};
    final missingTheme = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      final source = entity.readAsStringSync().replaceAll(
        RegExp(r'//[^\n]*|/\*[\s\S]*?\*/'),
        '',
      );
      for (final match in RegExp(r'\bTerminalView\s*\(').allMatches(source)) {
        foundFiles.add(path);
        var depth = 1;
        var index = match.end;
        while (index < source.length && depth > 0) {
          final ch = source.codeUnitAt(index);
          if (ch == 0x28) {
            depth++;
          } else if (ch == 0x29) {
            depth--;
          }
          index++;
        }
        final args = source.substring(match.end, index - 1);
        if (!RegExp(r'\btheme\s*:').hasMatch(args)) {
          missingTheme.add(path);
        }
      }
    }

    expect(foundFiles, containsAll(expectedFiles));
    expect(
      missingTheme,
      isEmpty,
      reason:
          'Every TerminalView must pass theme: QfliTerminalTheme.fromContext(context).',
    );
  });
}
