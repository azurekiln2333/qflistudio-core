import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/remote_control/execution_hosts.dart';

import '../support/fake_relay.dart';

Future<void> _settle() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

FakeSocket _agentWithHost(String host, {String platform = 'win32'}) {
  final socket = FakeSocket();
  socket.onSend = (s, frame) {
    if (frame['t'] == 'hello') {
      scheduleMicrotask(
        () => s.push(<String, dynamic>{
          't': 'hello_ok',
          'clientId': 'c1',
          'online': true,
          'name': host,
        }),
      );
      return;
    }
    final data = frame['data'] as Map<String, dynamic>;
    final id = data['id'];
    scheduleMicrotask(() {
      switch (data['type']) {
        case 'info':
          s.msg(<String, dynamic>{
            'kind': 'info',
            'id': id,
            'host': host,
            'platform': platform,
            'defaultCwd': '/work',
            'roots': <String>['/work'],
            'allowBypass': false,
            'capabilities': const <String>[],
          });
        case 'list_sessions':
          s.msg(<String, dynamic>{
            'kind': 'sessions',
            'id': id,
            'sessions': const <Map<String, dynamic>>[],
          });
        default:
          s.msg(<String, dynamic>{'kind': 'ok', 'id': id});
      }
    });
  };
  return socket;
}

class _FakeGrantClient implements RelayGrantClient {
  RelayGrantToken? nextGrant;
  RelayIntrospectionResult? nextIntrospection;
  RelayGrantError? mintError;
  RelayGrantError? introspectError;
  int mintCalls = 0;
  int introspectCalls = 0;

  @override
  Future<RelayGrantToken> mintGrant({
    required String bearerToken,
    String audience = RelayGrantContract.audience,
    String scope = RelayGrantContract.scope,
  }) async {
    mintCalls++;
    if (mintError != null) throw mintError!;
    return nextGrant ??
        RelayGrantToken(
          grant: 'qrg_test_token_1234567890',
          expiresAt: DateTime.utc(2026, 12, 31, 10, 1),
          audience: audience,
          scope: scope,
        );
  }

  @override
  Future<RelayIntrospectionResult> introspectGrant({
    required String grant,
    required RelayBasicCredentials credentials,
  }) async {
    introspectCalls++;
    if (introspectError != null) throw introspectError!;
    return nextIntrospection ??
        RelayIntrospectionResult(
          active: true,
          issuer: 'https://qfli.example.test',
          subject: 'gw-user-1',
          audience: const <String>[RelayGrantContract.audience],
          scope: RelayGrantContract.scope,
          expiresAt: DateTime.utc(2026, 12, 31, 10, 1),
          name: 'Developer',
        );
  }
}

void main() {
  group('Multi-device RemoteController & ExecutionNodeController', () {
    late RemoteStore store;
    late List<FakeSocket> sockets;
    late List<FakeSocket> queue;
    late RemoteController remote;
    late _FakeGrantClient grantClient;
    late ExecutionNodeController nodeController;

    setUp(() async {
      store = RemoteStore.memory();
      sockets = <FakeSocket>[];
      queue = <FakeSocket>[];
      grantClient = _FakeGrantClient();
      remote = RemoteController(
        store: store,
        connector: (Uri _) async {
          final socket = queue.isNotEmpty ? queue.removeAt(0) : healthyAgent();
          sockets.add(socket);
          return socket;
        },
      );
      nodeController = ExecutionNodeController(
        store: store,
        remoteController: remote,
        grantClient: grantClient,
        clock: () => DateTime.utc(2026, 12, 31, 10, 0),
      );
    });

    tearDown(() {
      nodeController.dispose();
      remote.dispose();
    });

    test(
      'pairs multiple devices, switches active connection, and syncs AgentInfo metadata',
      () async {
        queue.addAll(<FakeSocket>[
          _agentWithHost('MAC-PRO', platform: 'darwin'),
          _agentWithHost('WIN-DESKTOP', platform: 'win32'),
          _agentWithHost('MAC-PRO', platform: 'darwin'),
        ]);

        await remote.pairManually(
          'wss://relay.example.com/ws',
          'agent-mac',
          'sec-mac',
        );
        await _settle();

        expect(remote.devices, hasLength(1));
        expect(remote.activeDeviceId, 'agent-mac');
        expect(remote.activeDevice?.host, 'MAC-PRO');
        expect(remote.activeDevice?.reachability, DeviceReachability.online);
        expect(remote.activeDevice?.lastSeenAt, isNotNull);

        await remote.pairManually(
          'wss://relay.example.com/ws',
          'agent-win',
          'sec-win',
        );
        await _settle();

        expect(remote.devices, hasLength(2));
        expect(remote.activeDeviceId, 'agent-win');
        expect(remote.pairing?.agentId, 'agent-win');
        expect(remote.activeDevice?.host, 'WIN-DESKTOP');

        // Switch back to agent-mac.
        await remote.selectDevice('agent-mac');
        await _settle();
        expect(remote.activeDeviceId, 'agent-mac');
        expect(remote.pairing?.agentId, 'agent-mac');
        expect(remote.isOnline, isTrue);

        // Rename agent-win.
        await remote.renameDevice('agent-win', '办公室主机');
        expect(remote.deviceById('agent-win')?.displayName, '办公室主机');

        // Remove active device falls back to remaining device.
        queue.add(_agentWithHost('WIN-DESKTOP'));
        await remote.removeDevice('agent-mac');
        await _settle();
        expect(remote.devices.map((d) => d.id), <String>['agent-win']);
        expect(remote.activeDeviceId, 'agent-win');
        expect(remote.isOnline, isTrue);
      },
    );

    test(
      'per-project execution node bindings isolate projects and handle offline/missing devices',
      () async {
        await store.upsertDevice(
          const PairedDevice(
            id: 'pc-online',
            relayUrl: 'wss://relay.example.com/ws',
            agentId: 'a_online',
            secret: 's1',
            name: 'MacBook Pro',
            platform: 'darwin',
          ),
          setActive: true,
        );
        await store.upsertDevice(
          const PairedDevice(
            id: 'pc-offline',
            relayUrl: 'wss://relay.example.com/ws',
            agentId: 'a_offline',
            secret: 's2',
            name: 'Home PC',
            platform: 'win32',
            reachability: DeviceReachability.offline,
          ),
        );

        queue.add(_agentWithHost('MBP', platform: 'darwin'));
        await remote.selectDevice('pc-online');
        await _settle();

        // Default auto picks online computer.
        final autoResolved = nodeController.resolveNodeForProject('proj-auto');
        expect(autoResolved.effectiveKind, ExecutionNodeKind.remoteComputer);
        expect(autoResolved.status, ExecutionNodeStatus.online);
        expect(autoResolved.device?.id, 'pc-online');

        // Bind proj-local to local device.
        final localResult = await nodeController.switchProjectNode(
          'proj-local',
          kind: ExecutionNodeKind.localDevice,
        );
        expect(localResult.outcome, NodeSwitchOutcome.switched);
        expect(localResult.resolved.status, ExecutionNodeStatus.ready);

        // Bind proj-remote to offline computer without activating it.
        final offlineResult = await nodeController.switchProjectNode(
          'proj-remote',
          kind: ExecutionNodeKind.remoteComputer,
          deviceId: 'pc-offline',
          activateDevice: false,
        );
        expect(offlineResult.outcome, NodeSwitchOutcome.boundOffline);
        expect(offlineResult.resolved.status, ExecutionNodeStatus.offline);
        expect(offlineResult.resolved.nextActionLabel, isNotNull);

        // proj-local remains local.
        expect(
          nodeController.bindingForProject('proj-local').nodeKind,
          ExecutionNodeKind.localDevice,
        );

        // Removing pc-offline surfaces missingDevice on proj-remote.
        await nodeController.removeDevice('pc-offline');
        final missingResolved = nodeController.resolveNodeForProject(
          'proj-remote',
        );
        expect(missingResolved.status, ExecutionNodeStatus.missingDevice);
        expect(missingResolved.nextActionLabel, '换一台');

        // Unsupported target rejected cleanly.
        final unsupported = await nodeController.switchProjectNode(
          'proj-local',
          kind: ExecutionNodeKind.vps,
        );
        expect(unsupported.outcome, NodeSwitchOutcome.unsupportedTarget);
        expect(unsupported.errorMessage, contains('尚未开放'));
      },
    );

    test(
      'switchProjectNode validates /relay/grants and /relay/introspect when enabled',
      () async {
        await store.upsertDevice(
          const PairedDevice(
            id: 'pc-1',
            relayUrl: 'wss://relay.example.com/ws',
            agentId: 'a_1',
            secret: 's1',
            name: 'Dev Box',
          ),
          setActive: true,
        );
        queue.add(_agentWithHost('DEV-BOX', platform: 'linux'));
        await remote.selectDevice('pc-1');
        await _settle();

        const creds = RelayBasicCredentials(
          clientId: 'relay-client',
          clientSecret: 'relay-secret',
        );

        final okResult = await nodeController.switchProjectNode(
          'proj-1',
          kind: ExecutionNodeKind.remoteComputer,
          deviceId: 'pc-1',
          validateGrant: true,
          bearerToken: 'jwt-valid',
          introspectCredentials: creds,
        );

        expect(okResult.outcome, NodeSwitchOutcome.switched);
        expect(grantClient.mintCalls, 1);
        expect(grantClient.introspectCalls, 1);
        expect(okResult.grant?.audience, RelayGrantContract.audience);
        expect(okResult.introspection?.active, isTrue);
        expect(
          store.deviceById('pc-1')?.grantMetadata?.introspectionActive,
          isTrue,
        );
        expect(store.deviceById('pc-1')?.grantMetadata?.subject, 'gw-user-1');

        // Inactive introspection fails cleanly and marks grant metadata.
        grantClient.nextIntrospection = const RelayIntrospectionResult(
          active: false,
        );
        final inactiveResult = await nodeController.switchProjectNode(
          'proj-2',
          kind: ExecutionNodeKind.remoteComputer,
          deviceId: 'pc-1',
          validateGrant: true,
          bearerToken: 'jwt-valid',
          introspectCredentials: creds,
        );
        expect(inactiveResult.outcome, NodeSwitchOutcome.grantFailed);
        expect(
          store.deviceById('pc-1')?.grantMetadata?.introspectionActive,
          isFalse,
        );

        // Rate-limited error surfaces retryAfterSeconds.
        grantClient.mintError = const RelayGrantError(
          code: RelayGrantErrorCode.rateLimited,
          message: 'relay 授权请求过于频繁，请稍后再试',
          statusCode: 429,
          errorKey: 'relay.rate_limited',
          retryAfterSeconds: 60,
        );
        final limitedResult = await nodeController.switchProjectNode(
          'proj-3',
          kind: ExecutionNodeKind.remoteComputer,
          deviceId: 'pc-1',
          validateGrant: true,
          bearerToken: 'jwt-valid',
        );
        expect(limitedResult.outcome, NodeSwitchOutcome.grantFailed);
        expect(limitedResult.retryAfterSeconds, 60);
        expect(nodeController.lastError, contains('频繁'));
      },
    );
  });
}
