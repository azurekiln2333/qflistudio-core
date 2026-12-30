// Web build: no processes and no filesystem, so the Herdr App cannot exist
// here. Signatures match `herdr_app_platform_io.dart` exactly; both are
// selected by `herdr_app_platform.dart`.

import 'herdr_cli.dart';

/// Where the user may point Studio at a Herdr App build that is not on PATH.
const String herdrAppPathEnvironmentVariable = 'QFLI_HERDR_APP_PATH';

/// Binary names in lookup order: the full name wins over the short alias.
const List<String> herdrAppBinaryNames = <String>['herdr-core', 'hc'];

typedef HerdrAppExecutableLocator =
    Future<String?> Function({String? explicitPath});

/// No `dart:io`, so nothing can be discovered.
Future<String?> locateHerdrAppExecutable({
  String? explicitPath,
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
  Future<Map<String, String>> Function()? readEnvironment,
}) async => null;

/// A runner that reports the platform limitation on every call.
class HerdrAppCliRunner {
  HerdrAppCliRunner({
    String? explicitPath,
    Map<String, String>? environment,
    Future<Map<String, String>> Function()? readEnvironment,
    HerdrPathProbe? isExecutable,
    HerdrDirectoryLister? listDirectory,
    bool? isWindows,
    bool? isMacOS,
  });

  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async => const HerdrProcessResult(exitCode: -1, spawnError: 'ENOENT');

  Future<void> dispose() async {}
}
