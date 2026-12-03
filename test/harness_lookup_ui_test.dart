import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_cli.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_host.dart';
import 'package:qfli_studio_core/i18n/herdr_lookup_localizations.dart';
import 'package:qfli_studio_core/remote_control/models/protocol.dart';
import 'package:qfli_studio_core/remote_control/pages/session_screen.dart';
import 'package:qfli_studio_core/remote_control/state/remote_controller.dart';
import 'package:qfli_studio_core/remote_control/state/remote_store.dart';

import 'support/fake_relay.dart' show sessionJson;

void main() {
  testWidgets('missing local panes refresh and can be opened on retry', (
    tester,
  ) async {
    var listReads = 0;
    var panePresent = false;
    final host = HerdrHost(
      cli: HerdrCli(
        executable: 'herdr',
        runner: (argv, {workingDirectory, required timeout}) async {
          switch (argv.join(' ')) {
            case 'agent list':
              listReads += 1;
              return HerdrProcessResult(
                exitCode: 0,
                stdout: jsonEncode({
                  'result': {
                    'agents': [
                      if (panePresent)
                        {
                          'pane_id': 'w1:p9',
                          'workspace_id': 'w1',
                          'tab_id': 'w1:t1',
                          'agent': 'pi',
                          'agent_status': 'idle',
                        },
                    ],
                  },
                }),
              );
            case 'workspace list':
              return const HerdrProcessResult(
                exitCode: 0,
                stdout: '{"result":{"workspaces":[]}}',
              );
            default:
              if (argv.take(2).join(' ') == 'pane read') {
                return const HerdrProcessResult(exitCode: 0, stdout: 'ready');
              }
              throw StateError('Unexpected Herdr command: $argv');
          }
        },
      ),
    );
    addTearDown(host.dispose);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    await host.refreshNow();
    expect(listReads, 1);
    for (final locale in StudioLocalizations.supportedLocales) {
      tester.platformDispatcher.localeTestValue = locale;
      final before = listReads;
      await expectLater(
        host.open('w1:p9'),
        throwsA(
          isA<HerdrException>()
              .having(
                (error) => error.failure,
                'failure',
                HerdrFailure.notFound,
              )
              .having(
                (error) => error.message,
                'message',
                StudioLocalizations(locale).herdrPaneNotFound,
              ),
        ),
      );
      expect(listReads, before + 1);
    }

    panePresent = true;
    final before = listReads;
    final handle = await host.open('w1:p9');
    expect(listReads, before + 1);
    expect(handle.info.id, 'w1:p9');
    expect(handle.terminal, isNotNull);
    await host.dispose();
  });

  testWidgets('gone notices follow the widget locale after a locale change', (
    tester,
  ) async {
    final controller = RemoteController(store: RemoteStore.memory());
    final view = controller.view(SessionInfo.fromJson(sessionJson('missing')))
      ..applyBacklog(const <SessionEvent>[], reset: true)
      ..markGone();
    addTearDown(view.dispose);
    addTearDown(controller.dispose);
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);

    for (final locale in StudioLocalizations.supportedLocales) {
      final platformLocale = locale.languageCode == 'en'
          ? const Locale('zh', 'CN')
          : const Locale('en');
      tester.platformDispatcher.localeTestValue = platformLocale;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: StudioLocalizations.supportedLocales,
          localizationsDelegates: const [
            StudioLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: SessionScreen(controller: controller, view: view),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(StudioLocalizations(locale).remoteSessionNotFound),
        findsOneWidget,
      );
      expect(
        find.text(StudioLocalizations(platformLocale).remoteSessionNotFound),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
