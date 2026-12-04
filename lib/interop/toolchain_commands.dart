import 'interop_capabilities.dart' show ToolchainCommand, ToolchainCommandKind;
import 'toolchain_protocol.dart' show ToolchainLease;

final RegExp _publicCommandPattern = RegExp(r'^[a-z][a-z0-9+._-]{0,47}$');
final RegExp _nativeBasenamePattern = RegExp(
  r'^lib[A-Za-z0-9][A-Za-z0-9+._-]{0,119}\.so$',
);
final RegExp _pathControlPattern = RegExp(r'[\x00-\x1f\x7f]');

/// Selected-ABI inventory facts supplied from a Next-validated snapshot.
class ToolchainCommandNativeFile {
  const ToolchainCommandNativeFile({
    required this.file,
    required this.abi,
    required this.kind,
  });

  final String file;
  final String abi;
  final String kind;
}

/// Snapshot projection for one current installed lease.
///
/// [commands] is copied from the negotiated Android profile. [lease], the
/// canonical installed native-library directory and [nativeFiles] must come
/// from Next's current validated package snapshot. This projection validates
/// mappings against the supplied inventory but does not establish installation
/// trust, inspect the filesystem, or launch the command.
class ToolchainCommandSnapshot {
  ToolchainCommandSnapshot({
    required this.lease,
    required this.nativeLibraryDirectory,
    required Map<String, ToolchainCommand> commands,
    required Iterable<ToolchainCommandNativeFile> nativeFiles,
  }) : commands = Map<String, ToolchainCommand>.unmodifiable(commands),
       nativeFiles = List<ToolchainCommandNativeFile>.unmodifiable(nativeFiles);

  final ToolchainLease lease;
  final String nativeLibraryDirectory;
  final Map<String, ToolchainCommand> commands;
  final List<ToolchainCommandNativeFile> nativeFiles;
}

enum ToolchainCommandResolutionKind {
  builtin,
  external,
  unsupported,
  conflict,
  invalidInvocation,
}

/// Result of resolving one already-tokenized command invocation.
///
/// [argv] is an immutable copy of the exact caller-supplied argument vector.
/// External resolution supplies a separate executable path and lease; no shell
/// parsing, expansion, process creation or PATH mutation occurs here.
class ToolchainCommandResolution {
  ToolchainCommandResolution._({
    required this.kind,
    required Iterable<String> argv,
    this.commandName,
    this.executablePath,
    this.lease,
    Iterable<String> conflictingPackages = const <String>[],
  }) : argv = List<String>.unmodifiable(argv),
       conflictingPackages = List<String>.unmodifiable(conflictingPackages);

  final ToolchainCommandResolutionKind kind;
  final List<String> argv;
  final String? commandName;
  final String? executablePath;
  final ToolchainLease? lease;
  final List<String> conflictingPackages;

  bool get isExternal => kind == ToolchainCommandResolutionKind.external;
}

/// Pure registry over a complete set of Next-validated installed snapshots.
///
/// Builtins take precedence. External duplicate names from different packages
/// are conflicts, never first-match resolutions. Replacements build a complete
/// next index before publishing it, so malformed updates cannot partially alter
/// the current registry. The caller supplies the builtin names maintained by
/// the existing sandbox shell.
class ToolchainCommandRegistry {
  ToolchainCommandRegistry({required Iterable<String> builtinCommands})
    : _builtinCommands = Set<String>.unmodifiable(builtinCommands);

  final Set<String> _builtinCommands;
  Map<String, ToolchainCommandSnapshot> _snapshots = const {};
  Map<String, _ResolvedToolchainCommand> _commands = const {};
  Set<String> _conflicts = const {};

  Set<String> get conflictingNames => Set<String>.unmodifiable(_conflicts);

  /// Replaces the entire current snapshot set atomically.
  void replaceSnapshots(Iterable<ToolchainCommandSnapshot> snapshots) {
    _commitSnapshots(snapshots);
  }

  /// Adds or replaces the snapshot for the same package identity atomically.
  void updateSnapshot(ToolchainCommandSnapshot snapshot) {
    final next = Map<String, ToolchainCommandSnapshot>.of(_snapshots)
      ..[snapshot.lease.packageName] = snapshot;
    _commitSnapshots(next.values);
  }

  /// Removes a package snapshot and every command it supplied.
  void removeSnapshot(String packageName) {
    if (!_snapshots.containsKey(packageName)) return;
    final next = Map<String, ToolchainCommandSnapshot>.of(_snapshots)
      ..remove(packageName);
    _commitSnapshots(next.values);
  }

  /// Resolves an explicit argv vector without parsing shell text.
  ///
  /// The caller's simple-command parser admits syntax before invoking this
  /// method. Quoting/expansion operators are not interpreted in any argument.
  ToolchainCommandResolution resolve(Iterable<String> explicitArgv) {
    final argv = List<String>.of(explicitArgv);
    if (argv.isEmpty || argv.any((argument) => argument.contains('\u0000'))) {
      return ToolchainCommandResolution._(
        kind: ToolchainCommandResolutionKind.invalidInvocation,
        argv: argv,
        commandName: argv.isEmpty ? null : argv.first,
      );
    }

    final name = argv.first;
    if (_builtinCommands.contains(name)) {
      return ToolchainCommandResolution._(
        kind: ToolchainCommandResolutionKind.builtin,
        argv: argv,
        commandName: name,
      );
    }
    if (!_publicCommandPattern.hasMatch(name)) {
      return ToolchainCommandResolution._(
        kind: ToolchainCommandResolutionKind.unsupported,
        argv: argv,
        commandName: name,
      );
    }

    if (_conflicts.contains(name)) {
      final packages =
          _snapshots.values
              .where((snapshot) => snapshot.commands.containsKey(name))
              .map((snapshot) => snapshot.lease.packageName)
              .toList()
            ..sort();
      return ToolchainCommandResolution._(
        kind: ToolchainCommandResolutionKind.conflict,
        argv: argv,
        commandName: name,
        conflictingPackages: packages,
      );
    }

    final command = _commands[name];
    if (command == null) {
      return ToolchainCommandResolution._(
        kind: ToolchainCommandResolutionKind.unsupported,
        argv: argv,
        commandName: name,
      );
    }
    return ToolchainCommandResolution._(
      kind: ToolchainCommandResolutionKind.external,
      argv: argv,
      commandName: name,
      executablePath: command.executablePath,
      lease: command.lease,
    );
  }

  void _commitSnapshots(Iterable<ToolchainCommandSnapshot> snapshots) {
    final nextSnapshots = <String, ToolchainCommandSnapshot>{};
    for (final snapshot in snapshots) {
      final packageName = snapshot.lease.packageName;
      if (nextSnapshots.containsKey(packageName)) {
        throw ToolchainCommandSnapshotException(
          'More than one current snapshot for $packageName',
        );
      }
      _validateSnapshot(snapshot);
      nextSnapshots[packageName] = snapshot;
    }

    final candidates = <String, List<_ResolvedToolchainCommand>>{};
    for (final snapshot in nextSnapshots.values) {
      for (final entry in snapshot.commands.entries) {
        final executablePath =
            '${snapshot.nativeLibraryDirectory}/${entry.value.file}';
        candidates
            .putIfAbsent(entry.key, () => <_ResolvedToolchainCommand>[])
            .add(
              _ResolvedToolchainCommand(
                lease: snapshot.lease,
                executablePath: executablePath,
              ),
            );
      }
    }

    final resolved = <String, _ResolvedToolchainCommand>{};
    final conflicts = <String>{};
    for (final entry in candidates.entries) {
      if (entry.value.length == 1) {
        resolved[entry.key] = entry.value.single;
      } else {
        conflicts.add(entry.key);
      }
    }

    // Publish only after the complete candidate state passed validation.
    _snapshots = Map<String, ToolchainCommandSnapshot>.unmodifiable(
      nextSnapshots,
    );
    _commands = Map<String, _ResolvedToolchainCommand>.unmodifiable(resolved);
    _conflicts = Set<String>.unmodifiable(conflicts);
  }

  static void _validateSnapshot(ToolchainCommandSnapshot snapshot) {
    final directory = snapshot.nativeLibraryDirectory;
    if (!_isCanonicalAbsoluteDirectory(directory)) {
      throw ToolchainCommandSnapshotException(
        'Invalid native library directory for ${snapshot.lease.packageName}',
      );
    }

    final seenNativeFiles = <String>{};
    for (final nativeFile in snapshot.nativeFiles) {
      if (!_nativeBasenamePattern.hasMatch(nativeFile.file) ||
          !const {'arm64-v8a', 'x86_64'}.contains(nativeFile.abi) ||
          !const {'pie', 'shared', 'data'}.contains(nativeFile.kind)) {
        throw ToolchainCommandSnapshotException(
          'Invalid native-file inventory for ${snapshot.lease.packageName}',
        );
      }
      final inventoryKey = '${nativeFile.abi}\u0000${nativeFile.file}';
      if (!seenNativeFiles.add(inventoryKey)) {
        throw ToolchainCommandSnapshotException(
          'Duplicate native-file inventory entry for ${snapshot.lease.packageName}',
        );
      }
    }

    for (final entry in snapshot.commands.entries) {
      final name = entry.key;
      final command = entry.value;
      if (!_publicCommandPattern.hasMatch(name) ||
          !_nativeBasenamePattern.hasMatch(command.file) ||
          command.kind != ToolchainCommandKind.pie) {
        throw ToolchainCommandSnapshotException(
          'Invalid command declaration for ${snapshot.lease.packageName}',
        );
      }
      final matches = snapshot.nativeFiles.where(
        (file) => file.file == command.file && file.abi == snapshot.lease.abi,
      );
      if (matches.length != 1 || matches.single.kind != 'pie') {
        throw ToolchainCommandSnapshotException(
          'Command $name must target one selected-ABI PIE file',
        );
      }
    }
  }

  static bool _isCanonicalAbsoluteDirectory(String path) {
    if (!path.startsWith('/') ||
        path == '/' ||
        path.endsWith('/') ||
        path.contains('\\') ||
        path.contains(':') ||
        _pathControlPattern.hasMatch(path)) {
      return false;
    }
    return path
        .split('/')
        .skip(1)
        .every(
          (component) =>
              component.isNotEmpty && component != '.' && component != '..',
        );
  }
}

class ToolchainCommandSnapshotException implements Exception {
  const ToolchainCommandSnapshotException(this.message);

  final String message;

  @override
  String toString() => 'ToolchainCommandSnapshotException: $message';
}

class _ResolvedToolchainCommand {
  const _ResolvedToolchainCommand({
    required this.lease,
    required this.executablePath,
  });

  final ToolchainLease lease;
  final String executablePath;
}
