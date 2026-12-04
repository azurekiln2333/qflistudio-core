/// Additive Android driver contract. This is not the legacy Want protocol.
library;

import 'dart:convert';

import 'src/strict_json.dart';

const String kToolchainProtocol = 'qfli-toolchain/1';

final _sessionPattern = RegExp(r'^[0-9a-f]{32}$');
final _digestPattern = RegExp(r'^[0-9a-f]{64}$');
final _packagePattern = RegExp(
  r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$',
);
final _typePattern = RegExp(r'^[a-z][a-z0-9-]{0,47}$');

bool isToolchainSessionId(String value) => _sessionPattern.hasMatch(value);

enum ToolchainAction { compile, run, analyze, validate, format, query, preview }

enum ToolchainEventKind {
  accepted('accepted'),
  stdout('stdout'),
  stderr('stderr'),
  artifact('artifact'),
  previewReady('preview-ready'),
  done('done'),
  error('error');

  const ToolchainEventKind(this.wire);
  final String wire;
}

abstract final class ToolchainErrorCode {
  static const badRequest = 'bad_request';
  static const unsupportedAction = 'unsupported_action';
  static const unsupportedLanguage = 'unsupported_language';
  static const manifestInvalid = 'manifest_invalid';
  static const signatureMismatch = 'signature_mismatch';
  static const packageChanged = 'package_changed';
  static const abiUnsupported = 'abi_unsupported';
  static const toolchainUnavailable = 'toolchain_unavailable';
  static const busy = 'busy';
  static const payloadTooLarge = 'payload_too_large';
  static const payloadIntegrity = 'payload_integrity';
  static const insufficientSpace = 'insufficient_space';
  static const compileFailed = 'compile_failed';
  static const runFailed = 'run_failed';
  static const outputLimit = 'output_limit';
  static const protocolError = 'protocol_error';
  static const timeout = 'timeout';
  static const cancelled = 'cancelled';
  static const internal = 'internal';

  static const all = <String>{
    badRequest,
    unsupportedAction,
    unsupportedLanguage,
    manifestInvalid,
    signatureMismatch,
    packageChanged,
    abiUnsupported,
    toolchainUnavailable,
    busy,
    payloadTooLarge,
    payloadIntegrity,
    insufficientSpace,
    compileFailed,
    runFailed,
    outputLimit,
    protocolError,
    timeout,
    cancelled,
    internal,
  };
}

class ToolchainProtocolException implements Exception {
  const ToolchainProtocolException(this.code, this.message);
  final String code;
  final String message;
  @override
  String toString() => 'ToolchainProtocolException($code): $message';
}

/// Effective Android limits. A package may reduce, never enlarge, these limits.
class ToolchainProtocolLimits {
  ToolchainProtocolLimits({
    this.eventLineBytes = 65536,
    this.retainedOutputBytes = 131072,
    this.artifactBytes = 33554432,
    this.artifactFiles = 64,
    this.stdinBytes = 1048576,
    this.argvCount = 64,
    this.argvBytes = 16384,
    this.timeoutMs = 120000,
  }) {
    _range(eventLineBytes, 1024, 65536, 'eventLineBytes');
    _range(retainedOutputBytes, 1024, 131072, 'retainedOutputBytes');
    _range(artifactBytes, 0, 33554432, 'artifactBytes');
    _range(artifactFiles, 0, 64, 'artifactFiles');
    _range(stdinBytes, 0, 1048576, 'stdinBytes');
    _range(argvCount, 0, 64, 'argvCount');
    _range(argvBytes, 0, 16384, 'argvBytes');
    _range(timeoutMs, 1000, 120000, 'timeoutMs');
  }

  static const maxTransportBytes = 1048576;
  static const maxEvents = 8192;
  static const maxTextChunkBytes = 4096;
  static const maxRequestBytes = 65536;
  final int eventLineBytes;
  final int retainedOutputBytes;
  final int artifactBytes;
  final int artifactFiles;
  final int stdinBytes;
  final int argvCount;
  final int argvBytes;
  final int timeoutMs;

  static void _range(int value, int min, int max, String name) {
    if (value < min || value > max) {
      throw ArgumentError.value(value, name, 'Expected $min..$max');
    }
  }
}

/// Immutable installed-package lease, not a filesystem or project-snapshot grant.
class ToolchainLease {
  factory ToolchainLease({
    required String packageName,
    required String longVersionCode,
    required String abi,
    required String manifestSha256,
  }) {
    // Matching package names are ASCII, so decoded length equals UTF-8 bytes.
    if (!_packagePattern.hasMatch(packageName) ||
        packageName.length > 223 ||
        !RegExp(r'^[1-9][0-9]{0,18}$').hasMatch(longVersionCode) ||
        BigInt.parse(longVersionCode) > BigInt.parse('9223372036854775807') ||
        !const {'arm64-v8a', 'x86_64'}.contains(abi) ||
        !_digestPattern.hasMatch(manifestSha256)) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Invalid installed lease',
      );
    }
    return ToolchainLease._(packageName, longVersionCode, abi, manifestSha256);
  }

  const ToolchainLease._(
    this.packageName,
    this.longVersionCode,
    this.abi,
    this.manifestSha256,
  );
  final String packageName;
  final String longVersionCode;
  final String abi;
  final String manifestSha256;

  static ToolchainLease fromJson(StrictJsonValue? value) {
    final object = toolchainJsonObject(value, const {
      'packageName',
      'longVersionCode',
      'abi',
      'manifestSha256',
    });
    return ToolchainLease(
      packageName: toolchainJsonString(object['packageName']),
      longVersionCode: toolchainJsonString(object['longVersionCode']),
      abi: toolchainJsonString(object['abi']),
      manifestSha256: toolchainJsonString(object['manifestSha256']),
    );
  }

  Map<String, Object> toJson() => {
    'packageName': packageName,
    'longVersionCode': longVersionCode,
    'abi': abi,
    'manifestSha256': manifestSha256,
  };

  @override
  bool operator ==(Object other) =>
      other is ToolchainLease &&
      other.packageName == packageName &&
      other.longVersionCode == longVersionCode &&
      other.abi == abi &&
      other.manifestSha256 == manifestSha256;
  @override
  int get hashCode =>
      Object.hash(packageName, longVersionCode, abi, manifestSha256);
}

bool isToolchainRelativePath(String path) {
  if (path.isEmpty ||
      utf8.encode(path).length > 240 ||
      path.contains(RegExp(r'[\x00-\x1f\x7f\\:]')) ||
      path.startsWith('/')) {
    return false;
  }
  return path
      .split('/')
      .every((part) => part.isNotEmpty && part != '.' && part != '..');
}

/// Metadata only: the host still verifies no-follow regular files, bytes and hash.
class ToolchainArtifact {
  ToolchainArtifact._({
    required this.id,
    required this.path,
    required this.type,
    required this.size,
    required this.sha256,
    required this.abi,
    required this.runMode,
  });
  final String id;
  final String path;
  final String type;
  final int size;
  final String sha256;
  final String abi;
  final String runMode;

  bool get isProgram => const {
    'java-class',
    'dart-kernel',
    'micropython-bytecode',
    'native-shared-object',
    'wasm-wasi',
    'lua-bytecode',
  }.contains(type);

  static ToolchainArtifact fromJson(StrictJsonValue? value) {
    final object = toolchainJsonObject(value, const {
      'id',
      'path',
      'type',
      'size',
      'sha256',
      'abi',
      'runMode',
    });
    final id = toolchainJsonString(object['id']);
    final path = toolchainJsonString(object['path']);
    final type = toolchainJsonString(object['type']);
    final size = toolchainJsonInteger(object['size'], 0, 33554432);
    final digest = toolchainJsonString(object['sha256']);
    final abi = toolchainJsonString(object['abi']);
    final mode = toolchainJsonString(object['runMode']);
    if (id.isEmpty ||
        id.length > 64 ||
        id.codeUnits.any((unit) => unit < 0x21 || unit > 0x7e) ||
        !isToolchainRelativePath(path) ||
        !_typePattern.hasMatch(type) ||
        !_digestPattern.hasMatch(digest) ||
        !const {'arm64-v8a', 'x86_64', 'none'}.contains(abi) ||
        !const {
          'none',
          'vm',
          'source-interpreter',
          'native-shared-object',
        }.contains(mode)) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Invalid artifact descriptor',
      );
    }
    return ToolchainArtifact._(
      id: id,
      path: path,
      type: type,
      size: size,
      sha256: digest,
      abi: abi,
      runMode: mode,
    );
  }
}

/// Frozen descriptor shape only. HTTP ownership/health proof is not implemented.
/// A caller must validate this against its own live session binding before use.
class ToolchainPreviewDescriptor {
  ToolchainPreviewDescriptor._(this.fields);
  final Map<String, Object> fields;

  static ToolchainPreviewDescriptor fromJson(StrictJsonValue? value) {
    final object = toolchainJsonObject(value, const {
      'presentation',
      'frontMode',
      'bridgeHost',
      'bridgePort',
      'bridgeHealthPath',
      'bridgeBasePath',
      'frontHost',
      'frontPort',
      'frontHealthPath',
      'healthOk',
      'startURL',
      'startupTimeoutMs',
    });
    final fields = <String, Object>{};
    for (final key in const [
      'presentation',
      'frontMode',
      'bridgeHost',
      'bridgeHealthPath',
      'bridgeBasePath',
      'frontHost',
      'frontHealthPath',
      'startURL',
    ]) {
      fields[key] = toolchainJsonString(object[key]);
    }
    fields['bridgePort'] = toolchainJsonInteger(object['bridgePort'], 1, 65535);
    fields['frontPort'] = toolchainJsonInteger(object['frontPort'], 1, 65535);
    fields['startupTimeoutMs'] = toolchainJsonInteger(
      object['startupTimeoutMs'],
      1,
      9007199254740991,
    );
    fields['healthOk'] = toolchainJsonBoolean(object['healthOk']);
    if (fields['presentation'] != 'caller' ||
        fields['healthOk'] != true ||
        !const {'none', 'nginx'}.contains(fields['frontMode']) ||
        fields['bridgeHost'] != '127.0.0.1' ||
        fields['frontHost'] != '127.0.0.1' ||
        (fields['frontMode'] == 'none' &&
            (fields['frontPort'] != fields['bridgePort'] ||
                fields['frontHealthPath'] != fields['bridgeHealthPath']))) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Invalid preview descriptor',
      );
    }
    return ToolchainPreviewDescriptor._(Map.unmodifiable(fields));
  }
}

sealed class ToolchainEvent {
  const ToolchainEvent(this.sessionId, this.seq, this.kind);
  final String sessionId;
  final int seq;
  final ToolchainEventKind kind;
}

class ToolchainAcceptedEvent extends ToolchainEvent {
  const ToolchainAcceptedEvent(String sessionId, int seq, this.lease)
    : super(sessionId, seq, ToolchainEventKind.accepted);
  final ToolchainLease lease;
}

class ToolchainTextEvent extends ToolchainEvent {
  const ToolchainTextEvent(super.sessionId, super.seq, super.kind, this.text);
  final String text;
}

class ToolchainArtifactEvent extends ToolchainEvent {
  const ToolchainArtifactEvent(String sessionId, int seq, this.artifact)
    : super(sessionId, seq, ToolchainEventKind.artifact);
  final ToolchainArtifact artifact;
}

class ToolchainPreviewEvent extends ToolchainEvent {
  const ToolchainPreviewEvent(String sessionId, int seq, this.preview)
    : super(sessionId, seq, ToolchainEventKind.previewReady);
  final ToolchainPreviewDescriptor preview;
}

class ToolchainTerminalEvent extends ToolchainEvent {
  const ToolchainTerminalEvent(
    super.sessionId,
    super.seq,
    super.kind, {
    required this.exitCode,
    required this.outputTruncated,
    this.code,
    this.text,
  });
  final int exitCode;
  final bool outputTruncated;
  final String? code;
  final String? text;
}

/// Structural correlation stage, deliberately independent of capabilities.
/// Fractions, exponents and escaped NUL survive this stage in semantic fields.
class ToolchainRequestEnvelope {
  ToolchainRequestEnvelope._(this.object, this.sessionId, this.lease);
  final StrictJsonObject object;
  final String sessionId;
  final ToolchainLease lease;

  static ToolchainRequestEnvelope decode(
    List<int> bytes, {
    required String compiledAbi,
  }) {
    if (bytes.length > ToolchainProtocolLimits.maxRequestBytes) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Uncorrelatable request',
      );
    }
    final object = toolchainJsonObject(parseStrictJsonBytes(bytes), const {
      'protocol',
      'sessionId',
      'action',
      'language',
      'projectRoot',
      'entry',
      'outputDir',
      'assetsRoot',
      'timeoutMs',
      'stdinPresent',
      'argv',
      'lease',
      'options',
    }, requireAll: false);
    final session = toolchainJsonString(object['sessionId']);
    final lease = ToolchainLease.fromJson(object['lease']);
    if (toolchainJsonString(object['protocol']) != kToolchainProtocol ||
        !isToolchainSessionId(session) ||
        lease.abi != compiledAbi) {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.protocolError,
        'Uncorrelatable request',
      );
    }
    return ToolchainRequestEnvelope._(object, session, lease);
  }

  /// Called only after correlation/accepted. This validates portable semantics,
  /// not filesystem ownership, capabilities, stdin policy or action options.
  /// The driver must validate all of those before performing any side effect.
  void validateSemantics({
    required ToolchainProtocolLimits limits,
    required int stdinLength,
  }) {
    try {
      final action = toolchainJsonString(object['action']);
      if (!ToolchainAction.values.any((value) => value.name == action)) {
        throw const ToolchainProtocolException(
          ToolchainErrorCode.unsupportedAction,
          'Unsupported action',
        );
      }
      final language = toolchainJsonString(object['language']);
      if (!_typePattern.hasMatch(language))
        throw const FormatException('language');
      for (final key in const ['projectRoot', 'outputDir', 'assetsRoot']) {
        final path = toolchainJsonString(object[key]);
        if (!path.startsWith('/') ||
            path.contains('\u0000') ||
            utf8.encode(path).length > 4096 ||
            path
                .split('/')
                .skip(1)
                .any((p) => p.isEmpty || p == '.' || p == '..')) {
          throw const FormatException('absolute path');
        }
      }
      if (!isToolchainRelativePath(toolchainJsonString(object['entry']))) {
        throw const FormatException('entry');
      }
      toolchainJsonInteger(object['timeoutMs'], 1000, limits.timeoutMs);
      final present = toolchainJsonBoolean(object['stdinPresent']);
      if (stdinLength < 0 ||
          stdinLength > limits.stdinBytes ||
          (!present && stdinLength != 0)) {
        throw const FormatException('stdin');
      }
      final argv = object['argv'];
      if (argv is! StrictJsonArray || argv.items.length > limits.argvCount) {
        throw const FormatException('argv');
      }
      var total = 0;
      for (final item in argv.items) {
        final argument = toolchainJsonString(item);
        final size = utf8.encode(argument).length;
        if (argument.contains('\u0000') ||
            size > 4096 ||
            size > limits.argvBytes - total) {
          throw const FormatException('argument');
        }
        total += size;
      }
      if (object['options'] != null && object['options'] is! StrictJsonObject) {
        throw const FormatException('options');
      }
    } on ToolchainProtocolException catch (error) {
      if (error.code == ToolchainErrorCode.unsupportedAction) rethrow;
      throw const ToolchainProtocolException(
        ToolchainErrorCode.badRequest,
        'Invalid request semantics',
      );
    } on FormatException {
      throw const ToolchainProtocolException(
        ToolchainErrorCode.badRequest,
        'Invalid request semantics',
      );
    }
  }
}

// Shared typed accessors are internal to the toolchain codecs, not JSON parsers.
StrictJsonObject toolchainJsonObject(
  StrictJsonValue? value,
  Set<String> keys, {
  bool requireAll = true,
}) {
  if (value is! StrictJsonObject ||
      value.members.any((member) => !keys.contains(member.key)) ||
      (requireAll && value.members.length != keys.length)) {
    throw const ToolchainProtocolException(
      ToolchainErrorCode.protocolError,
      'Invalid closed object',
    );
  }
  return value;
}

String toolchainJsonString(StrictJsonValue? value) {
  if (value is! StrictJsonString) {
    throw const ToolchainProtocolException(
      ToolchainErrorCode.protocolError,
      'Expected string',
    );
  }
  return value.value;
}

bool toolchainJsonBoolean(StrictJsonValue? value) {
  if (value is! StrictJsonBoolean) {
    throw const ToolchainProtocolException(
      ToolchainErrorCode.protocolError,
      'Expected boolean',
    );
  }
  return value.value;
}

int toolchainJsonInteger(StrictJsonValue? value, int min, int max) {
  if (value is! StrictJsonNumber || !value.isIntegerToken) {
    throw const ToolchainProtocolException(
      ToolchainErrorCode.protocolError,
      'Expected integer token',
    );
  }
  final integer = value.integerValue;
  if (integer == null ||
      integer < BigInt.from(min) ||
      integer > BigInt.from(max)) {
    throw const ToolchainProtocolException(
      ToolchainErrorCode.protocolError,
      'Integer out of range',
    );
  }
  return integer.toInt();
}
