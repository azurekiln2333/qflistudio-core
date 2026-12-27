// UI regressions for cloud CI. Do not execute tests locally.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/widgets/project_card.dart';
import 'package:qfli_studio_core/widgets/project_dialogs.dart';

void main() {
  Project cloud() => Project.create(
    name: 'Cloud repository',
    path: '/cache/workspace',
    cloudId: 'proj_cloud',
    cloudOrigin: 'https://qfli.suanxiwanjie.cn',
    cloudAccountId: 'account-a',
  );

  Future<void> mount(
    WidgetTester tester,
    CloudCacheStatus status, {
    bool busy = false,
    VoidCallback? share,
    VoidCallback? cache,
    VoidCallback? clear,
    VoidCallback? remove,
  }) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 380,
            child: ProjectCard(
              project: cloud(),
              onOpen: () {},
              onRemove: remove ?? () {},
              cacheStatus: status,
              cloudBusy: busy,
              onShare: share ?? () {},
              onCache: cache ?? () {},
              onClearCache: clear ?? () {},
            ),
          ),
        ),
      ),
    ),
  );

  String cacheTooltip(WidgetTester tester) => tester
      .widget<Tooltip>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('cloud-cache-status')),
              matching: find.byType(Tooltip),
            )
            .first,
      )
      .message!;

  /// Opens the detail sheet via the row's overflow button. The eight actions
  /// and their busy/disabled gates live in the sheet's bottom row and its
  /// 「更多」 list now that the overflow button pops the sheet directly.
  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('project-card-more')));
    await tester.pumpAndSettle();
  }

  Future<void> openMoreMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('project-detail-more')));
    await tester.pumpAndSettle();
  }

  /// Opens sheet + 「更多」 with explicit pumps. A caching row keeps an
  /// indeterminate progress bar animating under the modal, so pumpAndSettle
  /// would never finish; advance the routes frame by frame instead.
  Future<void> openMoreMenuSettled(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('project-card-more')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('project-detail-more')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('R8 renders cache states with and without complete snapshots', (
    tester,
  ) async {
    final snapshotTime = DateTime(2026, 11, 21, 14, 35);
    for (final entry in <(CloudCachePhase, String)>[
      (CloudCachePhase.notCached, '未缓存'),
      (CloudCachePhase.caching, '缓存中'),
      (CloudCachePhase.cached, '已缓存'),
      (CloudCachePhase.failed, '同步失败'),
    ]) {
      for (final cachedAt in <DateTime?>[null, snapshotTime]) {
        final status = CloudCacheStatus(
          phase: entry.$1,
          fileCount: 7,
          bytes: 2048,
          completedFiles: 2,
          totalFiles: 8,
          downloadedBytes: 1024,
          cachedAt: cachedAt,
          error: entry.$1 == CloudCachePhase.failed
              ? 'cache request failed'
              : null,
        );
        await mount(tester, status);
        final statusFinder = find.byKey(const ValueKey('cloud-cache-status'));
        final l10n = StudioLocalizations.of(tester.element(statusFinder));
        final label = tester.widget<Text>(statusFinder).data!;
        final tooltip = cacheTooltip(tester);
        final counts = entry.$1 == CloudCachePhase.caching
            ? l10n.cacheFileProgress(2, 8)
            : l10n.cacheFileCount(7);
        final bytes = entry.$1 == CloudCachePhase.caching
            ? '1.0 KiB'
            : '2.0 KiB';
        expect(label, contains(entry.$2));
        expect(label, contains(counts));
        expect(label, contains(bytes));
        expect(tooltip, contains(entry.$2));
        expect(tooltip, contains(counts));
        expect(tooltip, contains(bytes));
        expect(tooltip.contains(l10n.cacheSnapshotHint), cachedAt != null);
        expect(
          find.byKey(const ValueKey('cloud-cache-time')),
          cachedAt == null ? findsNothing : findsOneWidget,
        );
        if (cachedAt != null) {
          final timeLabel = tester
              .widget<Text>(find.byKey(const ValueKey('cloud-cache-time')))
              .data!;
          expect(timeLabel, l10n.cacheTime('2026-11-21 14:35'));
          expect(tooltip, contains(timeLabel));
        }
        if (status.error != null) expect(tooltip, contains(status.error!));
        if (entry.$1 == CloudCachePhase.caching) {
          expect(
            tester
                .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator),
                )
                .value,
            0.25,
          );
          expect(label, isNot(contains(l10n.cacheFileCount(7))));
        }
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('R8 a complete empty snapshot still has a time and scope hint', (
    tester,
  ) async {
    await mount(
      tester,
      CloudCacheStatus(
        phase: CloudCachePhase.cached,
        cachedAt: DateTime(2026, 11, 21, 14, 35),
      ),
    );
    final statusFinder = find.byKey(const ValueKey('cloud-cache-status'));
    final l10n = StudioLocalizations.of(tester.element(statusFinder));
    final label = tester.widget<Text>(statusFinder).data!;
    expect(label, contains(l10n.cacheCached));
    expect(label, contains(l10n.cacheFileCount(0)));
    expect(label, contains('0 B'));
    expect(cacheTooltip(tester), contains(l10n.cacheSnapshotHint));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('cloud-cache-time'))).data,
      l10n.cacheTime('2026-11-21 14:35'),
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R6 cloud cards offer ZIP sharing without a local directory', (
    tester,
  ) async {
    var shared = 0;
    await mount(tester, const CloudCacheStatus(), share: () => shared++);
    // The overflow button pops the detail sheet; the bottom row offers share.
    await openSheet(tester);
    expect(find.text('分享'), findsOneWidget);
    // Existing qsz export stays local-only, so the cloud sheet has no export.
    expect(find.text('导出'), findsNothing);
    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(shared, 1);
  });

  testWidgets('R8 update and clear invoke distinct callbacks', (tester) async {
    var updates = 0;
    var clears = 0;
    var deletes = 0;
    await mount(
      tester,
      CloudCacheStatus(
        phase: CloudCachePhase.cached,
        cachedAt: DateTime.utc(2026),
        fileCount: 1,
        bytes: 4,
      ),
      cache: () => updates++,
      clear: () => clears++,
      remove: () => deletes++,
    );
    // Update/clear live in the sheet's 「更多」 list.
    await openSheet(tester);
    await openMoreMenu(tester);
    await tester.tap(find.text('更新缓存'));
    await tester.pumpAndSettle();
    expect(updates, 1);
    expect(clears, 0);
    expect(deletes, 0);
    await openSheet(tester);
    await openMoreMenu(tester);
    await tester.tap(find.text('清理缓存'));
    await tester.pumpAndSettle();
    expect(clears, 1);
    expect(deletes, 0);
  });

  testWidgets(
    'R3/R8 busy cloud operations cannot duplicate destructive actions',
    (tester) async {
      await mount(
        tester,
        const CloudCacheStatus(phase: CloudCachePhase.caching),
        busy: true,
      );
      // The busy gates ride the sheet's 「更多」 menu items.
      await openMoreMenuSettled(tester);
      for (final action in [
        ProjectCardAction.remove,
        ProjectCardAction.cache,
        ProjectCardAction.clearCache,
        ProjectCardAction.share,
      ]) {
        final item = tester
            .widgetList<PopupMenuItem<ProjectCardAction>>(
              find.byType(PopupMenuItem<ProjectCardAction>),
            )
            .singleWhere((item) => item.value == action);
        expect(item.enabled, isFalse);
      }
    },
  );

  testWidgets(
    'R3 server delete and R8 cache clear have distinct confirmations',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () =>
                        showDeleteCloudProjectConfirm(context, cloud()),
                    child: const Text('delete'),
                  ),
                  TextButton(
                    onPressed: () =>
                        showClearCloudCacheConfirm(context, cloud()),
                    child: const Text('clear'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('delete'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('cloud-project-delete-confirm')),
        findsOneWidget,
      );
      expect(find.textContaining('无法从本地回收站恢复'), findsOneWidget);
      expect(find.text('永久删除'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('clear'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('cloud-project-cache-clear-confirm')),
        findsOneWidget,
      );
      expect(find.textContaining('不删除云端项目'), findsOneWidget);
      expect(find.text('永久删除'), findsNothing);
    },
  );
}
