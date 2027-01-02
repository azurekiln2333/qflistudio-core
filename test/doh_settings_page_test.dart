import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/network/doh_config.dart';
import 'package:qfli_studio_core/pages/doh_settings_page.dart';
import 'package:qfli_studio_core/pages/settings_page.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';

class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late PathProviderPlatform previousPaths;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('qfli_doh_ui_test_');
    previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _TempPathProvider(tempDir.path);
    await AppPaths.storageDirectory();
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPaths;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap(Widget child, {LargeScreenController? shell}) {
    final themed = MaterialApp(theme: AppTheme.light, home: child);
    if (shell == null) return themed;
    return LargeScreenScope(controller: shell, child: themed);
  }

  testWidgets('SettingsPage shows DoH DNS entry and opens DohSettingsPage', (
    tester,
  ) async {
    final settings = SettingsStore();

    await tester.pumpWidget(
      wrap(SettingsPage(settings: settings, showAi: false)),
    );
    await tester.pumpAndSettle();

    final entry = find.byKey(const ValueKey('settings-doh-dns'));
    await tester.scrollUntilVisible(
      entry,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(entry, findsOneWidget);
    expect(find.text('DoH DNS 设置'), findsOneWidget);
    expect(find.text('已启用 · AliDNS'), findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byType(DohSettingsPage), findsOneWidget);
    expect(find.text('AliDNS'), findsOneWidget);
    expect(find.text('DNSPod (Tencent)'), findsOneWidget);
    expect(find.text('Cloudflare'), findsOneWidget);
    expect(find.text('Google'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    settings.dispose();
  });

  testWidgets(
    'desktop SettingsPage category rail opens Network / DoH section',
    (tester) async {
      final settings = SettingsStore();
      final shell = LargeScreenController();

      await tester.pumpWidget(
        wrap(SettingsPage(settings: settings, showAi: false), shell: shell),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('settings-category-8')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('settings-doh-dns')), findsOneWidget);
      expect(find.text('已启用 · AliDNS'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      shell.dispose();
      settings.dispose();
    },
  );

  testWidgets(
    'DohSettingsPage supports global toggle, node switching, custom CRUD with validation, and reset',
    (tester) async {
      final settings = SettingsStore();

      await tester.pumpWidget(wrap(DohSettingsPage(settings: settings)));
      await tester.pumpAndSettle();

      // 1. Toggle global switch off and back on.
      final globalSwitch = find.byKey(const ValueKey('doh-global-switch'));
      expect(tester.widget<SwitchListTile>(globalSwitch).value, isTrue);
      await tester.tap(globalSwitch);
      await tester.pumpAndSettle();
      expect(settings.dohConfig.enabled, isFalse);

      await tester.tap(globalSwitch);
      await tester.pumpAndSettle();
      expect(settings.dohConfig.enabled, isTrue);

      // 2. Switch active preset node to DNSPod.
      await tester.tap(find.byKey(const ValueKey('doh-node-preset-dnspod')));
      await tester.pumpAndSettle();
      expect(settings.dohConfig.selectedId, DohConfig.dnspodId);

      // 3. Open add custom node dialog and test validation.
      await tester.tap(find.byKey(const ValueKey('doh-add-action')));
      await tester.pumpAndSettle();

      // Submit empty -> validation errors shown.
      await tester.tap(find.byKey(const ValueKey('doh-dialog-save')));
      await tester.pumpAndSettle();
      expect(find.text('请输入节点名称'), findsOneWidget);
      expect(find.text('请输入 DoH Endpoint URL'), findsOneWidget);

      // Enter invalid http:// URL -> rejected.
      await tester.enterText(
        find.byKey(const ValueKey('doh-field-name')),
        'Quad9',
      );
      await tester.enterText(
        find.byKey(const ValueKey('doh-field-url')),
        'http://dns.quad9.net/dns-query',
      );
      await tester.tap(find.byKey(const ValueKey('doh-dialog-save')));
      await tester.pumpAndSettle();
      expect(find.text('仅支持合法的 https:// 地址'), findsOneWidget);

      // Enter valid https:// URL and bootstrap IP -> added.
      await tester.enterText(
        find.byKey(const ValueKey('doh-field-url')),
        'https://dns.quad9.net/dns-query',
      );
      await tester.enterText(
        find.byKey(const ValueKey('doh-field-bootstrap')),
        '9.9.9.9',
      );
      await tester.tap(find.byKey(const ValueKey('doh-dialog-save')));
      await tester.pumpAndSettle();

      expect(settings.dohConfig.endpoints.length, 5);
      final custom = settings.dohConfig.endpoints.last;
      expect(custom.name, 'Quad9');
      expect(custom.isPreset, isFalse);

      // Select the newly added custom node.
      final customTile = find.byKey(ValueKey('doh-node-${custom.id}'));
      await tester.scrollUntilVisible(
        customTile,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(customTile);
      await tester.pumpAndSettle();
      expect(settings.dohConfig.selectedId, custom.id);

      // Edit custom node.
      await tester.tap(find.byKey(ValueKey('doh-edit-${custom.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('doh-field-name')),
        'Quad9 Custom',
      );
      await tester.tap(find.byKey(const ValueKey('doh-dialog-save')));
      await tester.pumpAndSettle();
      expect(settings.dohConfig.selectedEndpoint.name, 'Quad9 Custom');

      // Delete currently selected custom node -> auto-falls back to preset AliDNS.
      await tester.tap(find.byKey(ValueKey('doh-delete-${custom.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();

      expect(settings.dohConfig.endpoints.length, 4);
      expect(settings.dohConfig.selectedId, DohConfig.alidnsId);

      // Reset defaults via AppBar action.
      await tester.tap(find.byKey(const ValueKey('doh-reset-action')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '恢复默认'));
      await tester.pumpAndSettle();
      expect(settings.dohConfig, DohConfig.defaults());

      await tester.pumpWidget(const SizedBox());
      settings.dispose();
    },
  );
}
