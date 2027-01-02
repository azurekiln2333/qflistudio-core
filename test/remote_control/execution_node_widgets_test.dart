import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/remote_control/execution_hosts.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

import '../support/fake_relay.dart';

Widget _wrap(Widget child, {Brightness brightness = Brightness.light}) {
  final tokens = brightness == Brightness.dark
      ? const QfliTokens.dark()
      : const QfliTokens.light();
  return MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      useMaterial3: true,
      extensions: <ThemeExtension<dynamic>>[tokens],
    ),
    home: Scaffold(
      backgroundColor: tokens.bg,
      body: SingleChildScrollView(child: child),
    ),
  );
}

void main() {
  group('Execution node & multi-device widgets', () {
    late RemoteStore store;
    late RemoteController remote;
    late ExecutionNodeController controller;

    setUp(() async {
      store = RemoteStore.memory();
      await store.upsertDevice(
        PairedDevice(
          id: 'pc-1',
          relayUrl: 'wss://relay.example.com/ws',
          agentId: 'a_1',
          secret: 's1',
          name: 'Mac Studio',
          platform: 'darwin',
          os: 'macOS',
          osVersion: '15.2',
          reachability: DeviceReachability.online,
          lastSeenAt: DateTime.utc(2026, 12, 31, 9, 30),
        ),
        setActive: true,
      );
      await store.upsertDevice(
        const PairedDevice(
          id: 'pc-2',
          relayUrl: 'wss://relay.example.com/ws',
          agentId: 'a_2',
          secret: 's2',
          name: 'Windows Lab',
          platform: 'win32',
          reachability: DeviceReachability.offline,
        ),
      );
      remote = RemoteController(
        store: store,
        connector: (_) async => healthyAgent(),
      );
      controller = ExecutionNodeController(
        store: store,
        remoteController: remote,
      );
    });

    tearDown(() {
      controller.dispose();
      remote.dispose();
    });

    testWidgets(
      'ProjectExecutionNodePanel switches between auto, local, and paired devices',
      (tester) async {
        remote.connect();
        await tester.pumpAndSettle();

        var addTapped = false;
        await tester.pumpWidget(
          _wrap(
            ProjectExecutionNodePanel(
              projectId: 'proj-1',
              controller: controller,
              onAddDevice: () => addTapped = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('project-node-summary')),
          findsOneWidget,
        );
        expect(find.text('DESKTOP'), findsWidgets);
        expect(find.text('Windows Lab'), findsWidgets);
        expect(find.text('还没开放'), findsWidgets);

        // Switch to local device.
        await tester.tap(find.byKey(const ValueKey('node-option-local')));
        await tester.pumpAndSettle();
        expect(
          controller.bindingForProject('proj-1').nodeKind,
          ExecutionNodeKind.localDevice,
        );

        // Switch to specific paired computer pc-1.
        await tester.tap(find.byKey(const ValueKey('node-option-device-pc-1')));
        await tester.pumpAndSettle();
        expect(
          controller.bindingForProject('proj-1').nodeKind,
          ExecutionNodeKind.remoteComputer,
        );
        expect(controller.bindingForProject('proj-1').deviceId, 'pc-1');

        // Tap add computer button.
        final addFinder = find.byKey(const ValueKey('multi-device-add'));
        await tester.ensureVisible(addFinder);
        await tester.pumpAndSettle();
        await tester.tap(addFinder);
        await tester.pump();
        expect(addTapped, isTrue);

        // Verify no gradients exist anywhere in the widget tree.
        for (final element in find.byType(Container).evaluate()) {
          final container = element.widget as Container;
          final decoration = container.decoration;
          if (decoration is BoxDecoration) {
            expect(decoration.gradient, isNull);
          }
        }
      },
    );

    testWidgets('MultiDeviceListPanel supports rename and remove actions', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(
          MultiDeviceListPanel(controller: controller),
          brightness: Brightness.dark,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('已配对电脑（2）'), findsOneWidget);
      expect(find.text('当前默认'), findsOneWidget);

      // Rename pc-2 via dialog.
      await tester.tap(find.byKey(const ValueKey('rename-device-pc-2')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('rename-device-input')),
        '实验室主机',
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(find.text('实验室主机'), findsOneWidget);

      // Remove pc-2.
      await tester.tap(find.byKey(const ValueKey('remove-device-pc-2')));
      await tester.pumpAndSettle();
      expect(find.text('已配对电脑（1）'), findsOneWidget);
      expect(find.text('实验室主机'), findsNothing);
    });

    testWidgets(
      'showProjectExecutionNodeSheet opens and returns switch result',
      (tester) async {
        NodeSwitchResult? sheetResult;
        await tester.pumpWidget(
          _wrap(
            Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  sheetResult = await showProjectExecutionNodeSheet(
                    context,
                    projectId: 'proj-sheet',
                    projectName: 'Demo App',
                    controller: controller,
                  );
                },
                child: const Text('打开在哪跑'),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开在哪跑'));
        await tester.pumpAndSettle();
        expect(find.text('在哪跑 · Demo App'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('node-option-local')));
        await tester.pumpAndSettle();

        expect(sheetResult, isNotNull);
        expect(sheetResult?.outcome, NodeSwitchOutcome.switched);
        expect(
          sheetResult?.resolved.effectiveKind,
          ExecutionNodeKind.localDevice,
        );
      },
    );
  });
}
