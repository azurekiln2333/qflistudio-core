import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/interop/interop_capabilities.dart';

/// Packaging bytes from the production capability codec, with no trailing LF.
final class CapabilityOutputs {
  CapabilityOutputs._(ToolchainCapabilities capabilities)
    : canonicalUtf8 = List<int>.unmodifiable(capabilities.canonicalUtf8),
      digestAscii = List<int>.unmodifiable(ascii.encode(capabilities.sha256));

  final List<int> canonicalUtf8;
  final List<int> digestAscii;
}

/// Validate the complete schema and reuse its canonical bytes and digest.
CapabilityOutputs canonicalizeCapabilities(List<int> source) =>
    CapabilityOutputs._(ToolchainCapabilities.decode(source));

/// Compare exact bytes; whitespace, digest casing and a final LF are drift.
List<String> capabilityOutputDrift(
  CapabilityOutputs expected, {
  required List<int>? canonicalUtf8,
  required List<int>? digestAscii,
}) => List<String>.unmodifiable(<String>[
  if (canonicalUtf8 == null)
    'missing: canonical output'
  else if (!_sameBytes(canonicalUtf8, expected.canonicalUtf8))
    'modified: canonical output',
  if (digestAscii == null)
    'missing: SHA-256 output'
  else if (!_sameBytes(digestAscii, expected.digestAscii))
    'modified: SHA-256 output',
]);

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) return false;
  }
  return true;
}

/// The CLI guard applies before argument parsing or filesystem access in all modes.
void requireGitHubHosted(Map<String, String> environment) {
  if (environment['GITHUB_ACTIONS'] != 'true' ||
      environment['RUNNER_ENVIRONMENT'] != 'github-hosted') {
    throw const FormatException(
      'Capability generation requires a GitHub-hosted Actions runner '
      '(GITHUB_ACTIONS=true, RUNNER_ENVIRONMENT=github-hosted)',
    );
  }
}

final class CapabilityGeneratorOptions {
  const CapabilityGeneratorOptions._({
    required this.input,
    required this.output,
    required this.digestOutput,
    required this.check,
  });

  final String input;
  final String output;
  final String digestOutput;
  final bool check;
}

/// Parse only the approved packaging invocation, without reading any files.
CapabilityGeneratorOptions parseCapabilityArguments(List<String> arguments) {
  const pathOptions = <String>{'--input', '--output', '--digest-output'};
  final paths = <String, String>{};
  var check = false;
  for (var index = 0; index < arguments.length; index++) {
    final option = arguments[index];
    if (option == '--check') {
      if (check) throw const FormatException('Duplicate --check');
      check = true;
      continue;
    }
    if (!pathOptions.contains(option)) {
      throw FormatException('Unknown argument: $option');
    }
    if (paths.containsKey(option)) {
      throw FormatException('Duplicate $option');
    }
    if (index + 1 >= arguments.length ||
        arguments[index + 1].trim().isEmpty ||
        arguments[index + 1].startsWith('--')) {
      throw FormatException('Missing path for $option');
    }
    if (arguments[index + 1].contains('\u0000')) {
      throw FormatException('NUL is forbidden in the path for $option');
    }
    paths[option] = arguments[++index];
  }
  for (final option in pathOptions) {
    if (!paths.containsKey(option)) {
      throw FormatException('Required argument: $option');
    }
  }
  return CapabilityGeneratorOptions._(
    input: paths['--input']!,
    output: paths['--output']!,
    digestOutput: paths['--digest-output']!,
    check: check,
  );
}

/// Run only on hosted Actions. Check mode never creates or repairs an output.
///
/// The explicit environment and diagnostic sink allow hosted tests to exercise
/// refusal paths without changing the process environment or global exit code.
Future<int> runCapabilityGenerator(
  List<String> arguments, {
  required Map<String, String> environment,
  required StringSink diagnostics,
}) async {
  try {
    requireGitHubHosted(environment);
    final options = parseCapabilityArguments(arguments);
    final input = File(options.input);
    final output = File(options.output);
    final digestOutput = File(options.digestOutput);
    await _requireDistinctFiles(<File>[input, output, digestOutput]);
    final expected = canonicalizeCapabilities(await input.readAsBytes());
    final canonicalBytes = await _readIfPresent(output);
    final digestBytes = await _readIfPresent(digestOutput);
    if (options.check) {
      final drift = capabilityOutputDrift(
        expected,
        canonicalUtf8: canonicalBytes,
        digestAscii: digestBytes,
      );
      if (drift.isEmpty) return 0;
      diagnostics.writeln(
        'Capability output drift (${options.output}, ${options.digestOutput}):',
      );
      for (final issue in drift) {
        diagnostics.writeln(issue);
      }
      return 1;
    }
    if (canonicalBytes == null ||
        !_sameBytes(canonicalBytes, expected.canonicalUtf8)) {
      await output.parent.create(recursive: true);
      await output.writeAsBytes(expected.canonicalUtf8, flush: true);
    }
    if (digestBytes == null || !_sameBytes(digestBytes, expected.digestAscii)) {
      await digestOutput.parent.create(recursive: true);
      await digestOutput.writeAsBytes(expected.digestAscii, flush: true);
    }
    return 0;
  } on Exception catch (error) {
    diagnostics.writeln('Capability generation failed: $error');
    return 1;
  }
}

Future<List<int>?> _readIfPresent(File file) async {
  if (!await file.exists()) return null;
  return file.readAsBytes();
}

Future<void> _requireDistinctFiles(List<File> files) async {
  // Check every leaf and parent before any output is created or rewritten.
  // File.exists() alone hides directories, dangling links and special files.
  for (var index = 0; index < files.length; index++) {
    await _requireRegularFilePath(files[index], mustExist: index == 0);
  }
  for (var index = 0; index < files.length; index++) {
    final current = files[index];
    final currentPath = p.normalize(current.absolute.path);
    for (var previous = 0; previous < index; previous++) {
      final other = files[previous];
      final otherPath = p.normalize(other.absolute.path);
      if (p.equals(currentPath, otherPath) ||
          p.isWithin(currentPath, otherPath) ||
          p.isWithin(otherPath, currentPath) ||
          (await current.exists() &&
              await other.exists() &&
              await FileSystemEntity.identical(current.path, other.path))) {
        throw const FormatException(
          '--input, --output and --digest-output must name distinct files '
          'with no ancestor relationship',
        );
      }
    }
  }
}

Future<void> _requireRegularFilePath(
  File file, {
  required bool mustExist,
}) async {
  // Retain explicit dot segments until their parents have been checked, so a
  // symlink followed by /.. cannot disappear during lexical normalization.
  var path = file.absolute.path;
  var leaf = true;
  while (true) {
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.link ||
        (leaf &&
            type != FileSystemEntityType.file &&
            type != FileSystemEntityType.notFound) ||
        (!leaf &&
            type != FileSystemEntityType.directory &&
            type != FileSystemEntityType.notFound)) {
      throw FormatException('Unsafe capability file path: $path');
    }
    if (leaf && mustExist && type == FileSystemEntityType.notFound) {
      throw FileSystemException('Capability input is missing', path);
    }
    final parent = p.dirname(path);
    if (parent == path) return;
    path = parent;
    leaf = false;
  }
}

Future<void> main(List<String> arguments) async {
  exitCode = await runCapabilityGenerator(
    arguments,
    environment: Platform.environment,
    diagnostics: stderr,
  );
}
