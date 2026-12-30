// Web build: no processes and no filesystem, so Herdr cannot exist here.
//
// Signatures must match `herdr_platform_io.dart` exactly; both are selected by
// `herdr_platform.dart`.

import '../cli_tools/cli_tool_result.dart';
import 'herdr_cli.dart';

/// No `dart:io`, so nothing can be launched.
Future<String?> locateHerdrExecutable({
  String? explicitPath,
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
  Future<Map<String, String>> Function()? readEnvironment,
  Future<String?> Function()? readOverride,
}) async => null;

/// No PATH to inspect.
bool executableOnPath(
  String name, {
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
}) => false;

/// No PATH to inspect (async twin of [executableOnPath]).
Future<bool> executableOnPathAsync(
  String name, {
  Map<String, String>? environment,
  HerdrPathProbe? isExecutable,
  HerdrDirectoryLister? listDirectory,
  bool? isWindows,
  bool? isMacOS,
}) async => false;

/// A runner that reports the platform limitation on every call.
class HerdrCliRunner {
  HerdrCliRunner({
    String? explicitPath,
    Map<String, String>? environment,
    Future<String?> Function()? readOverride,
    Future<Map<String, String>> Function()? readEnvironment,
    HerdrPathProbe? isExecutable,
    HerdrDirectoryLister? listDirectory,
    bool? isWindows,
    bool? isMacOS,
  });

  Future<CliToolInvocation> prepareInvocation(
    List<String> argv, {
    String? workingDirectory,
  }) async =>
      throw const HerdrException(HerdrFailure.unavailable, '此平台不支持 Herdr');

  Future<Set<String>> availableExecutables(Iterable<String> names) async =>
      const <String>{};

  Future<HerdrProcessResult> call(
    List<String> argv, {
    String? workingDirectory,
    required Duration timeout,
  }) async => const HerdrProcessResult(exitCode: -1, spawnError: 'ENOENT');

  Future<void> dispose() async {}
}
