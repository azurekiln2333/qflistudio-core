import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/network/doh_config.dart';
import 'package:qfli_studio_core/network/doh_http_overrides.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

void main() {
  group('DohConfig & DohEndpoint', () {
    test(
      'defaults enable DoH with preset domestic and international nodes',
      () {
        final config = DohConfig.defaults();
        expect(config.enabled, isTrue);
        expect(config.selectedId, DohConfig.alidnsId);
        expect(config.selectedEndpoint.name, 'AliDNS');
        expect(config.endpoints.length, 4);
        expect(config.endpoints.map((e) => e.url).toList(), <String>[
          'https://dns.alidns.com/dns-query',
          'https://doh.pub/dns-query',
          'https://cloudflare-dns.com/dns-query',
          'https://dns.google/dns-query',
        ]);
        for (final endpoint in config.endpoints) {
          expect(endpoint.isPreset, isTrue);
          expect(endpoint.enabled, isTrue);
          expect(endpoint.bootstrapIps, isNotEmpty);
        }
        expect(config.orderedActiveEndpoints.first.id, DohConfig.alidnsId);
        expect(config.orderedActiveEndpoints.length, 4);
      },
    );

    test('validates endpoint name, https URL, and bootstrap IPs', () {
      expect(DohEndpoint.validateName(''), isNotNull);
      expect(DohEndpoint.validateName('   '), isNotNull);
      expect(DohEndpoint.validateName('Quad9'), isNull);

      expect(DohEndpoint.validateUrl(''), isNotNull);
      expect(
        DohEndpoint.validateUrl('http://dns.example.com/dns-query'),
        isNotNull,
      );
      expect(DohEndpoint.validateUrl('https://'), isNotNull);
      expect(
        DohEndpoint.validateUrl('https://dns.example.com/dns query'),
        isNotNull,
      );
      expect(DohEndpoint.validateUrl('not-a-url'), isNotNull);
      expect(
        DohEndpoint.validateUrl('https://dns.quad9.net/dns-query'),
        isNull,
      );

      expect(DohEndpoint.parseBootstrapIps('').ips, isEmpty);
      expect(DohEndpoint.parseBootstrapIps('').error, isNull);
      expect(
        DohEndpoint.parseBootstrapIps('9.9.9.9, 149.112.112.112').ips,
        <String>['9.9.9.9', '149.112.112.112'],
      );
      expect(
        DohEndpoint.parseBootstrapIps('2606:4700:4700::1111').error,
        isNull,
      );
      expect(DohEndpoint.parseBootstrapIps('999.999.1.1').error, isNotNull);
    });

    test(
      'serializes and deserializes with preset protection and selected fallback',
      () {
        final custom = const DohEndpoint(
          id: 'custom-quad9',
          name: 'Quad9',
          url: 'https://dns.quad9.net/dns-query',
          bootstrapIps: <String>['9.9.9.9'],
          isPreset: false,
        );
        final original = DohConfig.defaults().copyWith(
          enabled: true,
          selectedId: custom.id,
          endpoints: <DohEndpoint>[
            for (final preset in DohConfig.defaultPresets)
              preset.id == DohConfig.googleId
                  ? preset.copyWith(enabled: false)
                  : preset,
            custom,
          ],
        );

        final restored = DohConfig.fromJson(original.toJson());
        expect(restored, original);
        expect(restored.selectedEndpoint.id, custom.id);
        expect(
          restored.endpoints
              .firstWhere((e) => e.id == DohConfig.googleId)
              .enabled,
          isFalse,
        );
        expect(
          restored.orderedActiveEndpoints.map((e) => e.id).toList(),
          <String>[
            custom.id,
            DohConfig.alidnsId,
            DohConfig.dnspodId,
            DohConfig.cloudflareId,
          ],
        );

        // Missing presets in persisted JSON are automatically restored.
        final partial = DohConfig.fromJson(<String, Object?>{
          'enabled': false,
          'selectedId': 'non-existent-id',
          'endpoints': <Object?>[custom.toJson()],
        });
        expect(partial.enabled, isFalse);
        expect(partial.endpoints.length, 5);
        expect(partial.selectedId, DohConfig.alidnsId);
      },
    );
  });

  group('SettingsStore DoH persistence & CRUD', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('qfli_doh_settings_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'persists DoH config, handles custom CRUD and active deletion fallback',
      () async {
        final storageFile = File(p.join(tempDir.path, 'settings.json'));
        final store = SettingsStore(storageFile: storageFile);
        await store.load();

        expect(store.dohConfig.enabled, isTrue);
        expect(store.dohConfig.selectedId, DohConfig.alidnsId);

        // Add custom node and select it.
        final added = await store.addCustomDohEndpoint(
          name: 'Quad9',
          url: 'https://dns.quad9.net/dns-query',
          bootstrapIps: const <String>['9.9.9.9'],
        );
        await store.selectDohEndpoint(added.id);
        expect(store.dohConfig.selectedId, added.id);
        expect(GlobalDohManager.instance.config.selectedId, added.id);

        // Edit custom node.
        await store.updateCustomDohEndpoint(
          id: added.id,
          name: 'Quad9 Updated',
          url: 'https://dns11.quad9.net/dns-query',
          bootstrapIps: const <String>['9.9.9.11'],
        );
        expect(store.dohConfig.selectedEndpoint.name, 'Quad9 Updated');
        expect(
          store.dohConfig.selectedEndpoint.url,
          'https://dns11.quad9.net/dns-query',
        );

        // Reload from disk in a fresh SettingsStore.
        final reloaded = SettingsStore(storageFile: storageFile);
        await reloaded.load();
        expect(reloaded.dohConfig.selectedId, added.id);
        expect(reloaded.dohConfig.selectedEndpoint.name, 'Quad9 Updated');
        expect(reloaded.dohConfig.endpoints.length, 5);

        // Deleting the currently selected custom node falls back to a preset node.
        await reloaded.removeCustomDohEndpoint(added.id);
        expect(reloaded.dohConfig.endpoints.length, 4);
        expect(reloaded.dohConfig.selectedEndpoint.isPreset, isTrue);
        expect(reloaded.dohConfig.selectedId, DohConfig.alidnsId);

        // Preset nodes are protected from editing and deletion.
        await expectLater(
          () => reloaded.removeCustomDohEndpoint(DohConfig.alidnsId),
          throwsStateError,
        );
        await expectLater(
          () => reloaded.updateCustomDohEndpoint(
            id: DohConfig.alidnsId,
            name: 'Hacked',
            url: 'https://example.com/dns-query',
          ),
          throwsStateError,
        );

        // Disabling nodes keeps at least one enabled node.
        expect(
          await reloaded.setDohEndpointEnabled(DohConfig.dnspodId, false),
          isTrue,
        );
        expect(
          await reloaded.setDohEndpointEnabled(DohConfig.cloudflareId, false),
          isTrue,
        );
        expect(
          await reloaded.setDohEndpointEnabled(DohConfig.googleId, false),
          isTrue,
        );
        // Last remaining enabled node cannot be disabled.
        expect(
          await reloaded.setDohEndpointEnabled(DohConfig.alidnsId, false),
          isFalse,
        );

        // Toggle global switch & reset defaults.
        await reloaded.setDohEnabled(false);
        expect(reloaded.dohConfig.enabled, isFalse);
        await reloaded.resetDohDefaults();
        expect(reloaded.dohConfig, DohConfig.defaults());

        store.dispose();
        reloaded.dispose();
      },
    );
  });
}
