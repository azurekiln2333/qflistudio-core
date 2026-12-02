// Source-only regressions. Execute only on GitHub-hosted runners.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/agent_ui/workspace/agent_workspace_controller.dart';
import 'package:qfli_studio_core/agent_ui/workspace/agent_workspace_models.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_cli.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_host.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_workspace_models.dart';
import 'package:qfli_studio_core/harness/herdr/herdr_workspace_source.dart';

void main() {
  late _WorkspaceSource source;
  late AgentWorkspaceController controller;

  setUp(() {
    source = _WorkspaceSource(
      _snapshot(<AgentWorkspacePane>[
        _pane('pane-a', operations: {AgentWorkspaceOperation.focus}),
      ]),
    );
    controller = AgentWorkspaceController(source: source);
  });

  tearDown(() async {
    controller.dispose();
    await source.close();
  });

  test(
    'synchronous refresh failures clear loading and remain retryable',
    () async {
      source.throwSynchronouslyOnRefresh = true;

      await controller.refresh();

      expect(controller.loading, isFalse);
      expect(controller.error, isA<StateError>());
      expect(source.refreshCalls, 1);

      source.throwSynchronouslyOnRefresh = false;
      await controller.refresh();

      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(source.refreshCalls, 2);
      expect(controller.snapshot, same(source.current));
    },
  );

  test('watch errors are surfaced and a later snapshot clears them', () async {
    await controller.refresh();
    final error = StateError('watch failed');

    source.emitError(error);
    await pumpEventQueue();

    expect(controller.error, same(error));

    final replacement = _snapshot(<AgentWorkspacePane>[
      _pane('pane-a', operations: {AgentWorkspaceOperation.focus}),
      _pane('pane-b'),
    ]);
    source.emit(replacement);
    await pumpEventQueue();

    expect(controller.error, isNull);
    expect(controller.snapshot, same(replacement));
  });

  test('stop and start do not open a second mutation lane', () async {
    source.focusGate = Completer<void>();
    await controller.refresh();

    final first = controller.focusPane('pane-a');
    expect(source.focusCalls, ['pane-a']);
    expect(controller.busy, isTrue);

    controller.stop();
    controller.start();
    final second = controller.focusPane('pane-a');
    await second;

    expect(source.focusCalls, ['pane-a']);
    expect(controller.busy, isTrue);

    source.focusGate!.complete();
    await first;
    await pumpEventQueue();

    expect(source.focusCalls, ['pane-a']);
    expect(controller.busy, isFalse);
  });

  test(
    'successful mutations adopt source.current without refreshing again',
    () async {
      await controller.refresh();
      final refreshed = source.refreshCalls;
      final replacement = _snapshot(<AgentWorkspacePane>[
        _pane('pane-b'),
        _pane('pane-a', operations: {AgentWorkspaceOperation.focus}),
      ]);

      source.onFocus = () {
        source.current = replacement;
      };
      await controller.focusPane('pane-a');

      expect(source.refreshCalls, refreshed);
      expect(controller.snapshot, same(replacement));
      expect(
        controller.snapshot.workspaces.single.tabs.single.panes.map(
          (p) => p.id,
        ),
        ['pane-b', 'pane-a'],
      );
    },
  );

  test(
    'authoritative order and exact mutation identities are preserved',
    () async {
      final sourcePane = _pane(
        'source-pane',
        tabId: 'source-tab',
        operations: {
          AgentWorkspaceOperation.swap,
          AgentWorkspaceOperation.move,
        },
      );
      final targetPane = _pane(
        'target-pane',
        tabId: 'target-tab',
        operations: {AgentWorkspaceOperation.swap},
      );
      source.current = _snapshot(<AgentWorkspacePane>[targetPane, sourcePane]);
      await controller.refresh();

      await controller.swapPanes('source-pane', 'target-pane');
      expect(source.swapCalls, [('source-pane', 'target-pane')]);
      expect(
        controller.snapshot.workspaces.single.tabs.single.panes.map(
          (p) => p.id,
        ),
        ['target-pane', 'source-pane'],
      );

      await controller.movePane(
        'source-pane',
        targetTabId: 'destination-tab',
        targetPaneId: 'target-pane',
        direction: AgentWorkspaceDirection.left,
      );
      expect(source.moveCalls, [
        (
          paneId: 'source-pane',
          targetTabId: 'destination-tab',
          targetPaneId: 'target-pane',
          direction: AgentWorkspaceDirection.left,
        ),
      ]);
      expect(source.lastMutationSource, 'source-pane');
      expect(source.lastMutationTarget, 'target-pane');
    },
  );

  test(
    'concurrent refreshes share one request and stale resume reads are inert',
    () async {
      source.refreshGate = Completer<AgentWorkspaceSnapshot>();
      final oldRead = controller.refresh();
      expect(controller.refresh(), same(oldRead));
      expect(source.refreshCalls, 1);
      expect(controller.loading, isTrue);

      controller.stop();
      final oldGate = source.refreshGate!;
      source.refreshGate = Completer<AgentWorkspaceSnapshot>();
      final newRead = controller.refresh();
      final replacement = _snapshot([_pane('replacement')]);
      source.refreshGate!.complete(replacement);
      await newRead;
      expect(controller.snapshot, same(replacement));
      expect(controller.loading, isFalse);

      oldGate.complete(_snapshot([_pane('obsolete')]));
      await oldRead;
      expect(controller.snapshot, same(replacement));
      expect(controller.error, isNull);
      expect(controller.loading, isFalse);
    },
  );

  test(
    'a failed mutation is not replayed and the lane can be used again',
    () async {
      await controller.refresh();
      source.onFocus = () => throw StateError('response lost after delivery');

      await controller.focusPane('pane-a');
      expect(source.focusCalls, ['pane-a']);
      expect(controller.error, isA<StateError>());
      expect(controller.busy, isFalse);
      expect(source.refreshCalls, 1);

      source.onFocus = null;
      await controller.focusPane('pane-a');
      expect(source.focusCalls, ['pane-a', 'pane-a']);
      expect(controller.error, isNull);
      expect(controller.busy, isFalse);
    },
  );

  group('real local Herdr workspace adapter', () {
    test(
      'server workspace/tab/pane order and layout are authoritative',
      () async {
        final fixture = _herdrFixture();
        final snapshot = await fixture.source.refresh();
        expect(snapshot.workspaces.map((workspace) => workspace.id), [
          'wB',
          'wA',
        ]);
        expect(snapshot.workspaces.first.tabs.map((tab) => tab.id), [
          'wB:t9',
          'wB:t3',
        ]);
        expect(
          snapshot.workspaces.first.tabs.first.panes.map((pane) => pane.id),
          ['wB:p9', 'wB:p2'],
        );
        final layout = snapshot.workspaces.first.tabs.first.layout!;
        expect(layout.zoomed, isTrue);
        expect(layout.focusedPaneId, 'wB:p2');
        expect(layout.panes.keys, ['wB:p2', 'wB:p9']);
        expect(layout.panes['wB:p9']!.x, 35);
        expect(
          snapshot.pane('wB:p9')!.sessionKey,
          isNot(snapshot.pane('wB:p2')!.sessionKey),
        );
        expect(
          fixture.host.commands,
          isEmpty,
          reason: 'Listing must not attach a terminal.',
        );
      },
    );

    for (final operation in ['swap', 'move']) {
      for (final replaced in ['source', 'target']) {
        test(
          '$operation rejects a captured $replaced binding changed during refresh',
          () async {
            final fixture = _herdrFixture();
            await fixture.source.refresh();
            final oldSource = fixture.source.current.pane('wB:p9')!;
            final targetId = operation == 'swap' ? 'wB:p2' : 'wB:p3';
            final oldTarget = fixture.source.current.pane(targetId)!;
            final gate = Completer<HerdrWorkspaceSnapshot>();
            fixture.host.snapshotGate = gate;
            final mutation = operation == 'swap'
                ? fixture.source.swapPanes(oldSource.id, oldTarget.id)
                : fixture.source.movePane(
                    oldSource.id,
                    targetTabId: oldTarget.tabId,
                    targetPaneId: oldTarget.id,
                  );
            final assertion = expectLater(mutation, throwsA(isA<StateError>()));
            final replacement = _herdrSnapshot(
              changedPane: replaced == 'source' ? oldSource.id : oldTarget.id,
            );
            // IDs, titles and cwd are unchanged. Only the exact Agent binding moves.
            gate.complete(replacement);
            await assertion;
            expect(fixture.host.commands, isEmpty);
            expect(fixture.host.snapshotReads, 2);
          },
        );
      }
    }

    test(
      'commands retain explicit source and target IDs and refresh once after delivery',
      () async {
        final fixture = _herdrFixture();
        await fixture.source.refresh();
        await fixture.source.focusPane('wB:p9');
        await fixture.source.promptPane(
          'wB:p9',
          'literal text; no implicit focus',
        );
        await fixture.source.splitPane('wB:p9', AgentWorkspaceDirection.down);
        await fixture.source.resizePane(
          'wB:p9',
          AgentWorkspaceDirection.left,
          0.125,
        );
        await fixture.source.swapPanes('wB:p9', 'wB:p2');
        await fixture.source.movePane(
          'wB:p9',
          targetTabId: 'wB:t3',
          targetPaneId: 'wB:p3',
          direction: AgentWorkspaceDirection.down,
        );
        await fixture.source.zoomPane('wB:p9', false);

        expect(fixture.host.commands, [
          ['agent', 'focus', 'wB:p9'],
          ['agent', 'prompt', 'wB:p9', 'literal text; no implicit focus'],
          [
            'pane',
            'split',
            'wB:p9',
            '--direction',
            'down',
            '--cwd',
            '/same/cwd',
            '--no-focus',
          ],
          [
            'pane',
            'resize',
            '--pane',
            'wB:p9',
            '--direction',
            'left',
            '--amount',
            '0.125',
          ],
          ['pane', 'swap', '--source-pane', 'wB:p9', '--target-pane', 'wB:p2'],
          [
            'pane',
            'move',
            'wB:p9',
            '--tab',
            'wB:t3',
            '--target-pane',
            'wB:p3',
            '--split',
            'down',
            '--no-focus',
          ],
          ['pane', 'zoom', 'wB:p9', '--off'],
        ]);
        expect(
          fixture.host.snapshotReads,
          1 + 7 * 2,
          reason:
              'Each mutation validates once and adopts one authoritative result.',
        );
      },
    );

    test(
      'an uncertain command result is never retried automatically',
      () async {
        final fixture = _herdrFixture();
        await fixture.source.refresh();
        fixture.host.commandError = StateError('delivery unknown');
        await expectLater(
          fixture.source.zoomPane('wB:p9', true),
          throwsA(isA<StateError>()),
        );
        expect(fixture.host.commands, [
          ['pane', 'zoom', 'wB:p9', '--on'],
        ]);
        expect(fixture.host.snapshotReads, 2);
        fixture.host.commandError = null;
        await fixture.source.zoomPane('wB:p9', false);
        expect(fixture.host.commands, hasLength(2));
      },
    );
  });
}

AgentWorkspaceSnapshot _snapshot(List<AgentWorkspacePane> panes) =>
    AgentWorkspaceSnapshot(
      workspaces: [
        AgentWorkspace(
          id: 'workspace-1',
          label: 'Workspace',
          tabs: [
            AgentWorkspaceTab(
              id: 'source-tab',
              workspaceId: 'workspace-1',
              label: 'Source',
              panes: panes,
            ),
          ],
        ),
      ],
    );

AgentWorkspacePane _pane(
  String id, {
  String tabId = 'source-tab',
  Set<AgentWorkspaceOperation> operations = const {},
}) => AgentWorkspacePane(
  id: id,
  hostId: 'host-1',
  workspaceId: 'workspace-1',
  tabId: tabId,
  title: id,
  operations: operations,
);

class _WorkspaceSource implements AgentWorkspaceSource {
  _WorkspaceSource(this.current);

  @override
  AgentWorkspaceSnapshot current;

  final StreamController<AgentWorkspaceSnapshot> _watch =
      StreamController<AgentWorkspaceSnapshot>.broadcast();
  int refreshCalls = 0;
  bool throwSynchronouslyOnRefresh = false;
  Completer<AgentWorkspaceSnapshot>? refreshGate;
  Completer<void>? focusGate;
  void Function()? onFocus;
  final List<String> focusCalls = <String>[];
  final List<(String, String)> swapCalls = <(String, String)>[];
  final List<
    ({
      String paneId,
      String targetTabId,
      String? targetPaneId,
      AgentWorkspaceDirection direction,
    })
  >
  moveCalls = [];
  String? lastMutationSource;
  String? lastMutationTarget;

  @override
  Stream<AgentWorkspaceSnapshot> watch() => _watch.stream;

  @override
  Future<AgentWorkspaceSnapshot> refresh() {
    refreshCalls++;
    if (throwSynchronouslyOnRefresh) {
      throw StateError('refresh failed before its first await');
    }
    return refreshGate?.future ?? Future<AgentWorkspaceSnapshot>.value(current);
  }

  @override
  Future<void> focusPane(String paneId) async {
    focusCalls.add(paneId);
    lastMutationSource = paneId;
    onFocus?.call();
    final gate = focusGate;
    if (gate != null) await gate.future;
  }

  @override
  Future<void> promptPane(String paneId, String text) async {}

  @override
  Future<void> splitPane(
    String paneId,
    AgentWorkspaceDirection direction,
  ) async {}

  @override
  Future<void> resizePane(
    String paneId,
    AgentWorkspaceDirection direction,
    double amount,
  ) async {}

  @override
  Future<void> swapPanes(String sourcePaneId, String targetPaneId) async {
    swapCalls.add((sourcePaneId, targetPaneId));
    lastMutationSource = sourcePaneId;
    lastMutationTarget = targetPaneId;
  }

  @override
  Future<void> movePane(
    String paneId, {
    required String targetTabId,
    String? targetPaneId,
    AgentWorkspaceDirection direction = AgentWorkspaceDirection.right,
  }) async {
    moveCalls.add((
      paneId: paneId,
      targetTabId: targetTabId,
      targetPaneId: targetPaneId,
      direction: direction,
    ));
    lastMutationSource = paneId;
    lastMutationTarget = targetPaneId;
  }

  @override
  Future<void> zoomPane(String paneId, bool zoomed) async {}

  void emit(AgentWorkspaceSnapshot value) {
    current = value;
    _watch.add(value);
  }

  void emitError(Object error) => _watch.addError(error);

  Future<void> close() => _watch.close();
}

({HerdrWorkspaceSource source, _MetadataHost host}) _herdrFixture() {
  final host = _MetadataHost();
  final source = HerdrWorkspaceSource(host: host);
  addTearDown(() async {
    await source.dispose();
    await host.dispose();
  });
  return (source: source, host: host);
}

/// The real adapter and CLI serialization run, but no process/PTY is created.
class _MetadataHost extends HerdrHost {
  _MetadataHost()
    : super(
        cli: HerdrCli(executable: 'never-run', runner: _unexpectedRunner),
      );

  final List<List<String>> commands = [];
  int snapshotReads = 0;
  Completer<HerdrWorkspaceSnapshot>? snapshotGate;
  Object? commandError;
  late final HerdrCli client = HerdrCli(
    executable: 'never-run',
    runner: (arguments, {workingDirectory, required timeout}) async {
      commands.add(List<String>.of(arguments));
      final error = commandError;
      if (error != null) throw error;
      return HerdrProcessResult(
        exitCode: 0,
        stdout: jsonEncode({'result': {}}),
      );
    },
  );

  @override
  Future<HerdrWorkspaceSnapshot> workspaceSnapshot() {
    snapshotReads++;
    return snapshotGate?.future ?? Future.value(_herdrSnapshot());
  }

  @override
  Future<HerdrCli> localWorkspaceClient() async => client;
}

Future<HerdrProcessResult> _unexpectedRunner(
  List<String> arguments, {
  String? workingDirectory,
  required Duration timeout,
}) async => throw StateError('Unexpected CLI call outside the fixture port.');

HerdrWorkspaceSnapshot _herdrSnapshot({String? changedPane}) {
  Map<String, dynamic> pane(String id, String tab, {bool focused = false}) => {
    'pane_id': id,
    'workspace_id': 'wB',
    'tab_id': tab,
    'agent': 'pi',
    'agent_status': focused ? 'done' : 'working',
    'focused': focused,
    'terminal_id': 'terminal-$id',
    'terminal_title': 'Same title',
    'cwd': '/same/cwd',
    'agent_session': {
      'agent': 'pi',
      'kind': 'path',
      'source': 'herdr:pi',
      'value':
          '/exact/$id-${changedPane == id ? 'replacement' : 'original'}.jsonl',
    },
  };
  return HerdrWorkspaceSnapshot.fromJson(<String, dynamic>{
    'workspaces': [
      {
        'workspace_id': 'wB',
        'label': 'Z workspace',
        'number': 9,
        'active_tab_id': 'wB:t9',
        'tab_count': 2,
        'pane_count': 3,
      },
      {
        'workspace_id': 'wA',
        'label': 'A workspace',
        'number': 1,
        'tab_count': 0,
        'pane_count': 0,
      },
    ],
    'tabs': [
      {'workspace_id': 'wB', 'tab_id': 'wB:t9', 'label': 'Z tab'},
      {'workspace_id': 'wB', 'tab_id': 'wB:t3', 'label': 'A tab'},
    ],
    'panes': [
      pane('wB:p9', 'wB:t9'),
      pane('wB:p3', 'wB:t3'),
      pane('wB:p2', 'wB:t9', focused: true),
    ],
    'layouts': [
      {
        'tab_id': 'wB:t9',
        'zoomed': true,
        'focused_pane_id': 'wB:p2',
        'area': {'x': 5, 'y': 0, 'width': 100, 'height': 60},
        'panes': [
          {
            'pane_id': 'wB:p2',
            'rect': {'x': 5, 'y': 0, 'width': 30, 'height': 60},
          },
          {
            'pane_id': 'wB:p9',
            'rect': {'x': 35, 'y': 0, 'width': 70, 'height': 60},
          },
        ],
      },
    ],
  });
}
