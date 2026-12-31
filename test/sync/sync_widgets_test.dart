import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/sync/cloud_sync_manifest.dart';
import 'package:qfli_studio_core/sync/three_way_sync_state.dart';
import 'package:qfli_studio_core/sync/widgets/cloud_sync_backup_panel.dart';
import 'package:qfli_studio_core/sync/widgets/sync_conflict_dialog.dart';
import 'package:qfli_studio_core/sync/widgets/sync_progress_card.dart';
import 'package:qfli_studio_core/sync/widgets/sync_status_badge.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';

Widget _wrap({
  required Widget child,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) {
  final tokens = brightness == Brightness.dark
      ? const QfliTokens.dark()
      : const QfliTokens.light();
  return MaterialApp(
    theme: ThemeData(
      brightness: brightness,
      extensions: <ThemeExtension<dynamic>>[tokens],
    ),
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(390, 844),
        textScaler: TextScaler.linear(textScale),
      ),
      child: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('SyncStatusBadge renders phase labels and handles tap', (
    tester,
  ) async {
    var tapped = false;
    await tester.pumpWidget(
      _wrap(
        child: SyncStatusBadge(
          snapshot: const ThreeWaySyncSnapshot(
            phase: ThreeWaySyncPhase.localChangesPending,
            localDiff: CloudSyncDiff(
              added: <SyncManifestEntry>[
                SyncManifestEntry(
                  path: 'lib/new.dart',
                  sha256: 'abc',
                  size: 12,
                  mtimeMs: 1,
                ),
              ],
            ),
          ),
          onTap: () => tapped = true,
        ),
      ),
    );

    expect(find.text('1 处本地改动未同步'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sync-status-badge')));
    expect(tapped, isTrue);
  });

  testWidgets(
    'SyncProgressCard displays direction, percentage, files, bytes and path',
    (tester) async {
      var cancelled = false;
      await tester.pumpWidget(
        _wrap(
          child: SyncProgressCard(
            progress: const ThreeWaySyncProgress(
              direction: ThreeWaySyncDirection.pushToCloud,
              doneFiles: 3,
              totalFiles: 10,
              doneBytes: 2048,
              totalBytes: 4096,
              currentPath: 'lib/sync/cloud_sync_manifest.dart',
            ),
            onCancel: () => cancelled = true,
          ),
        ),
      );

      expect(find.text('正在上传改动到云端'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('3 / 10 个文件'), findsOneWidget);
      expect(find.text('2.0 KB / 4.0 KB'), findsOneWidget);
      expect(find.text('lib/sync/cloud_sync_manifest.dart'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sync-progress-cancel')));
      expect(cancelled, isTrue);
    },
  );

  testWidgets(
    'SyncConflictDialog returns selected per-file and batch decisions',
    (tester) async {
      const conflicts = <SyncConflictItem>[
        SyncConflictItem(
          path: 'lib/main.dart',
          kind: SyncConflictKind.bothModified,
          localSide: SyncSideState(
            endpoint: SyncEndpoint.phone,
            exists: true,
            size: 512,
          ),
          remoteSide: SyncSideState(
            endpoint: SyncEndpoint.cloud,
            exists: true,
            size: 640,
          ),
        ),
        SyncConflictItem(
          path: 'README.md',
          kind: SyncConflictKind.localModifiedRemoteDeleted,
          localSide: SyncSideState(
            endpoint: SyncEndpoint.phone,
            exists: true,
            size: 128,
          ),
          remoteSide: SyncSideState(
            endpoint: SyncEndpoint.cloud,
            exists: false,
          ),
        ),
      ];

      Map<String, SyncConflictResolution>? result;
      await tester.pumpWidget(
        _wrap(
          child: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showSyncConflictDialog(
                  context,
                  conflicts: conflicts,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('sync-conflict-dialog')),
        findsOneWidget,
      );
      expect(find.text('lib/main.dart'), findsOneWidget);
      expect(find.text('README.md'), findsOneWidget);

      // Choose batch "全部保留本机".
      await tester.tap(find.byKey(const ValueKey('sync-conflict-all-local')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('sync-conflict-confirm')));
      await tester.pumpAndSettle();

      expect(result, <String, SyncConflictResolution>{
        'lib/main.dart': SyncConflictResolution.keepLocal,
        'README.md': SyncConflictResolution.keepLocal,
      });
    },
  );

  testWidgets(
    'CloudSyncBackupPanel renders cleanly in light/dark and 200% text scale',
    (tester) async {
      final snapshot = ThreeWaySyncSnapshot(
        phase: ThreeWaySyncPhase.conflict,
        revision: 4,
        lastSyncedAt: DateTime.utc(2026, 12, 31, 9, 30),
        localDiff: const CloudSyncDiff(
          added: <SyncManifestEntry>[
            SyncManifestEntry(
              path: 'lib/new_feature.dart',
              sha256: '111',
              size: 100,
              mtimeMs: 1,
            ),
          ],
          modified: <SyncManifestEntry>[
            SyncManifestEntry(
              path: 'lib/main.dart',
              sha256: '222',
              size: 200,
              mtimeMs: 2,
            ),
          ],
          deleted: <String>['old.txt'],
        ),
        conflicts: const <SyncConflictItem>[
          SyncConflictItem(
            path: 'lib/main.dart',
            kind: SyncConflictKind.bothModified,
            localSide: SyncSideState(
              endpoint: SyncEndpoint.phone,
              exists: true,
              size: 200,
            ),
            remoteSide: SyncSideState(
              endpoint: SyncEndpoint.cloud,
              exists: true,
              size: 240,
            ),
          ),
        ],
        endpoints: const <SyncEndpoint, SyncEndpointStatus>{
          SyncEndpoint.phone: SyncEndpointStatus(
            endpoint: SyncEndpoint.phone,
            connection: SyncEndpointConnectionState.online,
            label: '本机',
            detail: '3 处本地改动',
          ),
          SyncEndpoint.desktop: SyncEndpointStatus(
            endpoint: SyncEndpoint.desktop,
            connection: SyncEndpointConnectionState.online,
            label: '配对电脑',
            detail: '在线 · 12 个文件',
          ),
          SyncEndpoint.cloud: SyncEndpointStatus(
            endpoint: SyncEndpoint.cloud,
            connection: SyncEndpointConnectionState.online,
            label: '云端项目',
            detail: '1 个文件存在冲突',
          ),
        },
      );

      var syncNowTapped = false;
      var desktopTapped = false;
      var checkTapped = false;
      var resolveTapped = false;

      for (final brightness in Brightness.values) {
        for (final scale in <double>[1.0, 2.0]) {
          await tester.pumpWidget(
            _wrap(
              brightness: brightness,
              textScale: scale,
              child: CloudSyncBackupPanel(
                projectName: '演示项目',
                snapshot: snapshot,
                onSyncNow: () => syncNowTapped = true,
                onSyncFromDesktop: () => desktopTapped = true,
                onCheckStatus: () => checkTapped = true,
                onResolveConflicts: () => resolveTapped = true,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const ValueKey('cloud-sync-backup-panel')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('sync-conflict-banner')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('sync-panel-local-diff')),
            findsOneWidget,
          );
        }
      }

      for (final key in const <ValueKey<String>>[
        ValueKey<String>('sync-panel-sync-now'),
        ValueKey<String>('sync-panel-sync-desktop'),
        ValueKey<String>('sync-panel-check-status'),
        ValueKey<String>('sync-conflict-banner-action'),
      ]) {
        final finder = find.byKey(key);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
      }

      expect(syncNowTapped, isTrue);
      expect(desktopTapped, isTrue);
      expect(checkTapped, isTrue);
      expect(resolveTapped, isTrue);
    },
  );
}
