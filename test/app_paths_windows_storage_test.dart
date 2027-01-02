@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:qfli_studio_core/community/models.dart';
import 'package:qfli_studio_core/models/tutorial.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/services/app_backup_service.dart';
import 'package:qfli_studio_core/services/app_paths.dart';
import 'package:qfli_studio_core/services/avatar_cache.dart';
import 'package:qfli_studio_core/services/demo_run_service.dart';
import 'package:qfli_studio_core/services/points_feed.dart';
import 'package:qfli_studio_core/services/studio_profile.dart';
import 'package:qfli_studio_core/store/auth_store.dart';
import 'package:qfli_studio_core/store/project_store.dart';
import 'package:qfli_studio_core/store/settings_store.dart';

/// Minimal valid 1x1 transparent PNG for deterministic [AvatarCache] testing.
final List<int> _oneByOnePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory appDataDir;
  late Directory documentsDir;
  late PathProviderPlatform originalPaths;
  StudioProfile? originalProfile;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('qfli_win_storage_');
    appDataDir = Directory(p.join(tempRoot.path, 'AppData', 'QFLIStudio'))
      ..createSync(recursive: true);
    documentsDir = Directory(p.join(tempRoot.path, 'Documents'))
      ..createSync(recursive: true);
    originalPaths = PathProviderPlatform.instance;
    originalProfile = StudioProfile.current;
    PathProviderPlatform.instance = _SplitPaths(
      support: appDataDir.path,
      documents: documentsDir.path,
      cache: p.join(tempRoot.path, 'Cache'),
      temp: p.join(tempRoot.path, 'Temp'),
    );
    AppPaths.debugIsWindowsOverride = true;
    AppPaths.debugResetStorageCaches();
    AvatarCache.debugReset();
    AppBackupService.rootOverride = null;
    AppBackupService.rootsResolverOverride = null;
  });

  tearDown(() async {
    AvatarCache.debugReset();
    AppBackupService.rootOverride = null;
    AppBackupService.rootsResolverOverride = null;
    DemoRunService.scratchRootOverride = null;
    DemoRunService.startOverride = null;
    StudioProfile.current = originalProfile;
    debugDefaultTargetPlatformOverride = null;
    AppPaths.debugIsWindowsOverride = null;
    AppPaths.debugResetStorageCaches();
    PathProviderPlatform.instance = originalPaths;
    if (tempRoot.existsSync()) {
      for (var attempt = 0; attempt < 20; attempt++) {
        try {
          tempRoot.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
    }
  });

  String expectedWindowsDocsAppDir() => p.normalize(
    p.absolute(
      p.join(documentsDir.path, AppPaths.windowsDocumentsSubdirectoryName),
    ),
  );

  group('Windows new install default storage', () {
    test(
      'defaultStorageDirectory, storageDirectory, and projectsRoot use Documents\\QFLI Studio',
      () async {
        final expected = expectedWindowsDocsAppDir();
        expect(await AppPaths.defaultStorageDirectory(), expected);
        expect(await AppPaths.storageDirectory(), expected);
        expect(Directory(expected).existsSync(), isTrue);

        final projects = await AppPaths.projectsRoot(create: true);
        expect(projects, p.join(expected, 'projects'));
        expect(Directory(projects!).existsSync(), isTrue);
      },
    );

    test(
      'non-Windows desktop continues to default to application support directory',
      () async {
        AppPaths.debugIsWindowsOverride = false;
        AppPaths.debugResetStorageCaches();

        expect(await AppPaths.defaultStorageDirectory(), appDataDir.path);
        expect(await AppPaths.storageDirectory(), appDataDir.path);
        expect(Directory(expectedWindowsDocsAppDir()).existsSync(), isFalse);
      },
    );
  });

  group('Windows legacy AppData compatibility', () {
    test(
      'keeps AppData when legacy projects.json and settings.json exist and Documents\\QFLI Studio is empty',
      () async {
        final legacyProjectDir = Directory(
          p.join(appDataDir.path, 'projects', 'JavaProjects', 'LegacyApp'),
        )..createSync(recursive: true);
        await File(
          p.join(legacyProjectDir.path, 'Main.java'),
        ).writeAsString('class Main {}');
        await File(p.join(appDataDir.path, 'projects.json')).writeAsString(
          jsonEncode({
            'version': 1,
            'projects': [
              {
                'id': 'legacy-1',
                'name': 'LegacyApp',
                'path': legacyProjectDir.path,
                'language': 'java',
                'type': 'java',
              },
            ],
          }),
        );
        await File(p.join(appDataDir.path, 'settings.json')).writeAsString(
          jsonEncode({'version': 1, 'themeMode': 'dark', 'uiScale': 1.2}),
        );

        expect(await AppPaths.defaultStorageDirectory(), appDataDir.path);
        expect(await AppPaths.storageDirectory(), appDataDir.path);
        expect(
          await AppPaths.projectsRoot(),
          p.join(appDataDir.path, 'projects'),
        );
        // Must not silently create or migrate files into Documents\QFLI Studio.
        expect(Directory(expectedWindowsDocsAppDir()).existsSync(), isFalse);

        // Verify existing settings & projects remain readable without migration.
        final settings = SettingsStore();
        await settings.load();
        expect(settings.themeMode, 'dark');
        expect(settings.uiScale, 1.2);
        settings.dispose();

        final store = ProjectStore();
        await store.load();
        expect(store.projects.map((e) => e.name), contains('LegacyApp'));
        store.dispose();
      },
    );

    test('keeps AppData when only legacy projects/ directory exists', () async {
      Directory(p.join(appDataDir.path, 'projects')).createSync();
      expect(await AppPaths.defaultStorageDirectory(), appDataDir.path);
      expect(Directory(expectedWindowsDocsAppDir()).existsSync(), isFalse);
    });

    test(
      'cache files and storage_override.json alone in AppData do not trigger legacy fallback',
      () async {
        Directory(p.join(appDataDir.path, 'avatar_cache')).createSync();
        Directory(p.join(appDataDir.path, 'demo_runs')).createSync();
        await File(
          p.join(appDataDir.path, 'points_u1.json'),
        ).writeAsString('{}');
        await File(
          p.join(appDataDir.path, 'storage_override.json'),
        ).writeAsString('{}');

        expect(
          await AppPaths.defaultStorageDirectory(),
          expectedWindowsDocsAppDir(),
        );
      },
    );

    test(
      'uses Documents\\QFLI Studio when both AppData and Documents\\QFLI Studio have persistent data',
      () async {
        await File(
          p.join(appDataDir.path, 'settings.json'),
        ).writeAsString('{"version":1}');
        final docsApp = Directory(expectedWindowsDocsAppDir())
          ..createSync(recursive: true);
        await File(
          p.join(docsApp.path, 'settings.json'),
        ).writeAsString('{"version":1}');

        expect(
          await AppPaths.defaultStorageDirectory(),
          expectedWindowsDocsAppDir(),
        );
      },
    );

    test(
      'custom override persists in AppData and resets back to Windows Documents default',
      () async {
        final custom = p.join(tempRoot.path, 'CustomData');
        expect(await AppPaths.setCustomDataDirectory(custom), isTrue);

        final overrideFile = File(
          p.join(appDataDir.path, 'storage_override.json'),
        );
        expect(overrideFile.existsSync(), isTrue);

        AppPaths.debugResetStorageCaches();
        expect(
          await AppPaths.storageDirectory(),
          p.normalize(p.absolute(custom)),
        );
        expect(
          await AppPaths.defaultStorageDirectory(),
          expectedWindowsDocsAppDir(),
        );

        expect(await AppPaths.setCustomDataDirectory(null), isTrue);
        AppPaths.debugResetStorageCaches();
        expect(await AppPaths.storageDirectory(), expectedWindowsDocsAppDir());
      },
    );
  });

  group('Cache and temporary directory isolation in AppData', () {
    test('cacheDirectory and supportDirectory resolve to AppData', () async {
      final expectedSupport = p.normalize(p.absolute(appDataDir.path));
      expect(await AppPaths.supportDirectory(), expectedSupport);
      expect(await AppPaths.cacheDirectory(), expectedSupport);
      expect(await AppPaths.storageDirectory(), expectedWindowsDocsAppDir());
    });

    test('AvatarCache writes into AppData and not Documents', () async {
      AvatarCache.clientOverride = MockClient(
        (_) async => http.Response.bytes(_oneByOnePng, 200),
      );
      final cached = await AvatarCache.resolve(
        'user-1',
        'https://example.test/avatar.png',
      );
      expect(cached, isNotNull);
      expect(p.isWithin(appDataDir.path, cached!.path), isTrue);
      expect(
        Directory(
          p.join(expectedWindowsDocsAppDir(), 'avatar_cache'),
        ).existsSync(),
        isFalse,
      );
    });

    test('PointsFeed writes cache into AppData and not Documents', () async {
      final auth = AuthStore(
        storageFile: File(p.join(tempRoot.path, 'auth.json')),
      );
      await auth.load();
      await auth.signIn(
        'tok',
        const CommunityUser(
          id: 'u42',
          username: 'u42',
          nickname: 'u42',
          bio: '',
          avatarColor: '#2196F3',
          points: 10,
          checkinStreak: 0,
          provider: 'local',
          isAdmin: false,
        ),
      );
      final client = ApiClient(
        transport: MockClient((request) async {
          final path = request.url.path;
          if (path.endsWith('/users/me/rewards')) {
            return http.Response(
              jsonEncode({'items': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.endsWith('/users/me/points')) {
            return http.Response(
              jsonEncode({'points': 99, 'entries': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.endsWith('/users/me/redemptions')) {
            return http.Response(
              jsonEncode({'items': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('not found', 404);
        }),
      );
      final feed = PointsFeed(
        auth: auth,
        client: client,
        clock: () => DateTime(2027, 1, 2),
      );
      addTearDown(feed.dispose);

      await feed.initialize();
      await feed.refreshLedger();

      final appDataCache = File(p.join(appDataDir.path, 'points_u42.json'));
      for (var i = 0; i < 100 && !appDataCache.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(appDataCache.existsSync(), isTrue);
      expect(
        File(
          p.join(expectedWindowsDocsAppDir(), 'points_u42.json'),
        ).existsSync(),
        isFalse,
      );
    });

    test(
      'DemoRunService creates scratch dir in AppData and not Documents',
      () async {
        StudioProfile.current = StudioProfile(
          id: 'java',
          appTitle: 'Java',
          templates: const [],
          isOffline: true,
          runner: _StubRunner(),
          supportedFileExtensions: const ['.java'],
        );
        final session = await DemoRunService.start(
          const ExampleCode(
            id: 'hello',
            type: 'java',
            title: 'Hello',
            summary: 'Hello world',
            code:
                'public class Main { public static void main(String[] args) {} }',
            output: '',
          ),
        );
        addTearDown(session.dispose);

        expect(p.isWithin(appDataDir.path, session.directory.path), isTrue);
        expect(
          Directory(
            p.join(expectedWindowsDocsAppDir(), 'demo_runs'),
          ).existsSync(),
          isFalse,
        );
      },
    );
  });

  group('Windows AppBackupService integration with Documents\\QFLI Studio', () {
    test(
      'export and restore succeed on Documents\\QFLI Studio without touching sibling Documents or AppData caches',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;

        final storagePath = await AppPaths.storageDirectory();
        expect(storagePath, expectedWindowsDocsAppDir());

        // Seed durable data in Documents\QFLI Studio.
        final settingsFile = File(p.join(storagePath!, 'settings.json'));
        await settingsFile.writeAsString(
          jsonEncode({'version': 1, 'themeMode': 'dark'}),
        );
        final projectFile = File(
          p.join(storagePath, 'projects', 'demo', 'Main.java'),
        )..createSync(recursive: true);
        await projectFile.writeAsString('class Main {}');

        // Seed unrelated user file in bare Documents and cache in AppData.
        final personalDoc = File(p.join(documentsDir.path, 'personal.txt'));
        await personalDoc.writeAsString('do not touch');
        final appDataCache = File(p.join(appDataDir.path, 'points_u1.json'));
        await appDataCache.writeAsString('{"cached":true}');

        // Export using real AppPrivateRoots.resolve (no rootOverride).
        final bundle = await AppBackupService.exportAll();
        expect(bundle.info.recordedRoots, {'storage': storagePath});

        // Mutate storage, then restore from backup.
        await settingsFile.writeAsString(
          jsonEncode({'version': 1, 'themeMode': 'light'}),
        );
        await File(p.join(storagePath, 'extra.txt')).writeAsString('temp');

        await AppBackupService.prepareImport(bundle.bytes);
        final restored = await AppBackupService.applyPendingRestore();
        expect(restored, isNotNull);

        expect(
          (jsonDecode(await settingsFile.readAsString()) as Map)['themeMode'],
          'dark',
        );
        expect(await projectFile.readAsString(), 'class Main {}');
        expect(File(p.join(storagePath, 'extra.txt')).existsSync(), isFalse);
        // Bare Documents sibling and AppData caches must remain untouched.
        expect(await personalDoc.readAsString(), 'do not touch');
        expect(await appDataCache.readAsString(), '{"cached":true}');
      },
    );
  });
}

class _SplitPaths extends PathProviderPlatform {
  _SplitPaths({
    required this.support,
    required this.documents,
    required this.cache,
    required this.temp,
  });

  final String support;
  final String documents;
  final String cache;
  final String temp;

  @override
  Future<String?> getApplicationSupportPath() async => support;

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;

  @override
  Future<String?> getApplicationCachePath() async => cache;

  @override
  Future<String?> getTemporaryPath() async => temp;
}

class _StubRunner implements ProgramRunner {
  @override
  Future<ProgramRunResult?> run({
    required String projectPath,
    required String entryFile,
  }) async => ProgramRunResult(
    title: 'java Main',
    stdout: const Stream.empty(),
    stderr: const Stream.empty(),
    exitCode: Future<int>.value(0),
  );
}
