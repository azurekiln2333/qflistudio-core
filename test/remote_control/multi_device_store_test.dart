import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/remote_control/models/execution_node.dart';
import 'package:qfli_studio_core/remote_control/models/paired_device.dart';
import 'package:qfli_studio_core/remote_control/state/remote_store.dart';
import 'package:qfli_studio_core/remote_control/state/remote_store_backend.dart';

void main() {
  group('RemoteStore multi-device & node bindings', () {
    test('migrates legacy single pairing document transparently', () async {
      final backend = MemoryRemoteStoreBackend(<String, dynamic>{
        'pairing': <String, dynamic>{
          'relayUrl': 'wss://relay.example.com/ws',
          'agentId': 'agent-legacy',
          'secret': 'legacy-secret',
          'name': 'Workstation',
        },
      });
      final store = await RemoteStore.open(backend: backend);

      expect(store.pairing?.agentId, 'agent-legacy');
      expect(store.pairing?.name, 'Workstation');
      expect(store.devices, hasLength(1));
      expect(store.devices.single.id, 'agent-legacy');
      expect(store.devices.single.displayName, 'Workstation');
      expect(store.activeDeviceId, 'agent-legacy');
      expect(store.activeDevice?.secret, 'legacy-secret');
    });

    test(
      'persists multiple paired devices and preserves backward-compatible pairing getter',
      () async {
        final backend = MemoryRemoteStoreBackend();
        final store = await RemoteStore.open(backend: backend);

        final pc1 = PairedDevice(
          id: 'pc-1',
          relayUrl: 'wss://relay.example.com/ws',
          agentId: 'a_1',
          secret: 'sec-1',
          name: 'Mac Studio',
          platform: 'darwin',
          os: 'macOS',
          osVersion: '15.2',
          reachability: DeviceReachability.online,
          lastSeenAt: DateTime.utc(2026, 12, 31, 8, 30),
          pairedAt: DateTime.utc(2026, 12, 30, 10, 0),
        );
        final pc2 = PairedDevice(
          id: 'pc-2',
          relayUrl: 'wss://relay.example.com/ws',
          agentId: 'a_2',
          secret: 'sec-2',
          name: 'Linux Build Box',
          platform: 'linux',
          reachability: DeviceReachability.offline,
          pairedAt: DateTime.utc(2026, 12, 31, 1, 0),
        );

        await store.upsertDevice(pc1, setActive: true);
        await store.upsertDevice(pc2);

        expect(store.devices, hasLength(2));
        expect(store.activeDeviceId, 'pc-1');
        expect(store.pairing?.agentId, 'a_1');
        expect(store.pairing?.name, 'Mac Studio');

        // Reopen from persisted backend and verify round-trip.
        final reopened = await RemoteStore.open(backend: backend);
        expect(reopened.devices, hasLength(2));
        expect(reopened.activeDeviceId, 'pc-1');
        expect(reopened.deviceById('pc-1')?.platformSummary, 'macOS 15.2');
        expect(reopened.deviceById('pc-2')?.platformSummary, 'Linux');

        // Switch active device.
        await reopened.setActiveDeviceId('pc-2');
        expect(reopened.activeDeviceId, 'pc-2');
        expect(reopened.pairing?.agentId, 'a_2');
        expect(reopened.pairing?.secret, 'sec-2');

        // Removing active device clears active pointer without dropping pc-1.
        await reopened.removeDevice('pc-2');
        expect(reopened.devices.map((d) => d.id), <String>['pc-1']);
        expect(reopened.activeDeviceId, isNull);
        expect(reopened.pairing, isNull);
      },
    );

    test(
      'setPairing(Pairing) upserts into multi-device list without wiping others',
      () async {
        final store = RemoteStore.memory();
        await store.setPairing(
          const Pairing(
            relayUrl: 'wss://relay.example.com/ws',
            agentId: 'a_first',
            secret: 's1',
            name: 'PC One',
          ),
        );
        await store.setPairing(
          const Pairing(
            relayUrl: 'wss://relay.example.com/ws',
            agentId: 'a_second',
            secret: 's2',
            name: 'PC Two',
          ),
        );

        expect(store.devices, hasLength(2));
        expect(store.activeDeviceId, 'a_second');
        expect(store.pairing?.agentId, 'a_second');

        await store.setPairing(null);
        expect(store.pairing, isNull);
        expect(store.activeDeviceId, isNull);
        expect(store.devices, hasLength(2));
      },
    );

    test('persists and removes per-project execution node bindings', () async {
      final backend = MemoryRemoteStoreBackend();
      final store = await RemoteStore.open(backend: backend);

      final bindingA = ProjectNodeBinding(
        projectId: 'proj-a',
        nodeKind: ExecutionNodeKind.remoteComputer,
        deviceId: 'pc-1',
        updatedAt: DateTime.utc(2026, 12, 31, 9, 0),
        lastValidatedAt: DateTime.utc(2026, 12, 31, 9, 0),
        lastGrantExpiresAt: DateTime.utc(2026, 12, 31, 9, 1),
      );
      final bindingB = ProjectNodeBinding(
        projectId: 'proj-b',
        nodeKind: ExecutionNodeKind.localDevice,
        updatedAt: DateTime.utc(2026, 12, 31, 9, 5),
      );

      await store.setProjectNodeBinding(bindingA);
      await store.setProjectNodeBinding(bindingB);

      final reopened = await RemoteStore.open(backend: backend);
      expect(reopened.projectNodeBindings, hasLength(2));
      expect(reopened.projectNodeBinding('proj-a'), bindingA);
      expect(reopened.projectNodeBinding('proj-b'), bindingB);

      await reopened.removeProjectNodeBinding('proj-a');
      expect(reopened.projectNodeBinding('proj-a'), isNull);
      expect(reopened.projectNodeBinding('proj-b'), bindingB);
    });

    test('PairedDevice.toString never leaks secret', () {
      const device = PairedDevice(
        id: 'pc-1',
        relayUrl: 'wss://relay.example.com/ws',
        agentId: 'a_1',
        secret: 'top-secret-token-value',
        name: 'Office PC',
      );
      expect(device.toString(), isNot(contains('top-secret-token-value')));
      expect(device.toString(), contains('Office PC'));
    });
  });
}
