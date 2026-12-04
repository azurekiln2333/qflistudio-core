import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'src/capability_canonical_json.dart';
import 'src/strict_json.dart';
import 'toolchain_catalog.dart';

const int _maxCanonicalBytes = 16 * 1024;
const int _maxRevision = 0x7fffffff;
const String _expectedProtocol = 'qfli-toolchain/1';

const Set<String> _rootFields = <String>{
  'schema',
  'protocol',
  'revision',
  'language',
  'languages',
  'platforms',
};
const Set<String> _platformFields = <String>{
  'actions',
  'commands',
  'delivery',
  'presentation',
  'nestedPath',
};
const Set<String> _actionFields = <String>{
  'action',
  'languages',
  'engine',
  'mode',
  'inputs',
  'outputs',
  'analysisLevel',
  'queryModes',
  'stdinPolicy',
  'acceptedExtensions',
  'commands',
};
const Set<String> _commandFields = <String>{'file', 'kind'};
const Set<String> _actions = <String>{
  'compile',
  'run',
  'analyze',
  'validate',
  'format',
  'query',
  'preview',
};
const Set<String> _modes = <String>{
  'artifact',
  'source-interpreter',
  'vm',
  'native-shared-object',
  'diagnostics',
  'document',
  'project-engine',
  'document-preview',
};
const Set<String> _deliveries = <String>{'jsonl', 'final', 'none'};
const Set<String> _presentations = <String>{'caller', 'receiver'};
const Set<String> _analysisLevels = <String>{'syntax', 'semantic'};
const Set<String> _queryModes = <String>{'statement', 'script'};
const Set<String> _stdinPolicies = <String>{
  'request-only',
  'request-preferred-project-input-file-fallback',
  'project-input-file',
  'none',
};
final RegExp _typeToken = RegExp(r'^[a-z][a-z0-9-]{0,47}$');
final RegExp _commandName = RegExp(r'^[a-z][a-z0-9+._-]{0,47}$');
final RegExp _nativeBasename = RegExp(
  r'^lib[A-Za-z0-9][A-Za-z0-9+._-]{0,119}\.so$',
);
final RegExp _acceptedExtension = RegExp(r'^\.[a-z0-9][a-z0-9+_-]*$');

/// Strict, immutable view of one complete revision-1 capability document.
///
/// A document is either accepted whole or rejected. The [profile] API exposes
/// exactly one platform at a time and never merges Android/OHOS actions.
final class ToolchainCapabilities {
  ToolchainCapabilities._({
    required this.schema,
    required this.protocol,
    required this.revision,
    required this.language,
    required List<String> languages,
    required Map<String, ToolchainPlatformProfile> platforms,
    required List<int> canonicalUtf8,
    required this.sha256,
  }) : languages = List<String>.unmodifiable(languages),
       _platforms = Map<String, ToolchainPlatformProfile>.unmodifiable(
         platforms,
       ),
       _canonicalUtf8 = Uint8List.fromList(canonicalUtf8);

  /// Parse, validate, canonicalize and digest the complete capability document.
  factory ToolchainCapabilities.decode(List<int> utf8Bytes) {
    final root = parseStrictJsonBytes(utf8Bytes, maxDepth: 64);
    if (root is! StrictJsonObject) {
      throw const FormatException('Capability document must be an object');
    }

    // Canonicalization rejects NUL, floats and invalid scalar strings before any
    // public profile can be constructed.
    final canonical = canonicalCapabilityJsonUtf8(root);
    if (canonical.length > _maxCanonicalBytes) {
      throw const FormatException(
        'Canonical capability document exceeds 16 KiB',
      );
    }

    _requireExactFields(root, _rootFields, 'capability document');
    final schema = _requiredInteger(root, 'schema', 'capability document');
    if (schema != 1)
      throw const FormatException('Unsupported capability schema');
    final protocol = _requiredString(root, 'protocol', 'capability document');
    if (protocol != _expectedProtocol) {
      throw const FormatException('Unsupported capability protocol');
    }
    final revision = _requiredInteger(root, 'revision', 'capability document');
    if (revision < 1 || revision > _maxRevision) {
      throw const FormatException('Capability revision is out of range');
    }
    final language = _requiredString(root, 'language', 'capability document');
    final languages = _requiredStringArray(
      root,
      'languages',
      'capability document',
      minLength: 1,
      maxLength: 16,
      unique: true,
    );
    if (!languages.contains(language)) {
      throw const FormatException(
        'languages must include the primary language',
      );
    }
    for (var index = 1; index < languages.length; index++) {
      if (compareUnicodeScalars(languages[index - 1], languages[index]) >= 0) {
        throw const FormatException('languages must be sorted and unique');
      }
    }
    _validateCatalogLanguage(language);

    final rawPlatforms = _requiredObject(
      root,
      'platforms',
      'capability document',
    );
    _requireExactFields(rawPlatforms, const <String>{
      'android',
      'ohos',
    }, 'platforms');
    final platforms = <String, ToolchainPlatformProfile>{};
    for (final platform in const <String>['android', 'ohos']) {
      final value = rawPlatforms[platform];
      if (value is! StrictJsonObject) {
        throw FormatException('platforms.$platform must be an object');
      }
      platforms[platform] = _decodePlatform(value, platform, languages);
    }

    return ToolchainCapabilities._(
      schema: schema,
      protocol: protocol,
      revision: revision,
      language: language,
      languages: languages,
      platforms: platforms,
      canonicalUtf8: canonical,
      sha256: crypto.sha256.convert(canonical).toString(),
    );
  }

  final int schema;
  final String protocol;
  final int revision;
  final String language;
  final List<String> languages;
  final Map<String, ToolchainPlatformProfile> _platforms;
  final Uint8List _canonicalUtf8;
  final String sha256;

  /// Canonical UTF-8 bytes. A defensive copy prevents callers mutating identity.
  Uint8List get canonicalUtf8 => Uint8List.fromList(_canonicalUtf8);

  /// Return the isolated Android or OHOS profile.
  ToolchainPlatformProfile profile(String platform) {
    final result = _platforms[platform];
    if (result == null) {
      throw ArgumentError.value(
        platform,
        'platform',
        'must be android or ohos',
      );
    }
    return result;
  }
}

/// Immutable capability declaration for one platform.
final class ToolchainPlatformProfile {
  ToolchainPlatformProfile({
    required List<ToolchainActionDescriptor> actions,
    required Map<String, ToolchainCommand> commands,
    required this.delivery,
    required this.presentation,
    required this.nestedPath,
  }) : actions = List<ToolchainActionDescriptor>.unmodifiable(actions),
       commands = Map<String, ToolchainCommand>.unmodifiable(commands);

  final List<ToolchainActionDescriptor> actions;
  final Map<String, ToolchainCommand> commands;
  final String delivery;
  final String presentation;
  final bool nestedPath;

  ToolchainActionDescriptor? action(String name) {
    for (final candidate in actions) {
      if (candidate.action == name) return candidate;
    }
    return null;
  }
}

/// Immutable action declaration. Optional values remain absent when omitted.
final class ToolchainActionDescriptor {
  ToolchainActionDescriptor({
    required this.action,
    required List<String> languages,
    required this.engine,
    required this.mode,
    required List<String> inputs,
    required List<String> outputs,
    this.analysisLevel,
    List<String>? queryModes,
    this.stdinPolicy,
    List<String>? acceptedExtensions,
    List<String>? commands,
  }) : languages = List<String>.unmodifiable(languages),
       inputs = List<String>.unmodifiable(inputs),
       outputs = List<String>.unmodifiable(outputs),
       queryModes = queryModes == null
           ? null
           : List<String>.unmodifiable(queryModes),
       acceptedExtensions = acceptedExtensions == null
           ? null
           : List<String>.unmodifiable(acceptedExtensions),
       commands = commands == null ? null : List<String>.unmodifiable(commands);

  final String action;
  final List<String> languages;
  final String engine;
  final String mode;
  final List<String> inputs;
  final List<String> outputs;
  final String? analysisLevel;
  final List<String>? queryModes;
  final String? stdinPolicy;
  final List<String>? acceptedExtensions;
  final List<String>? commands;
}

/// Native executable kind declared by the capability schema.
enum ToolchainCommandKind { pie }

/// A command target declaration. [file] is always a basename, never a path.
final class ToolchainCommand {
  const ToolchainCommand({required this.file, required this.kind});

  final String file;
  final ToolchainCommandKind kind;
}

ToolchainPlatformProfile _decodePlatform(
  StrictJsonObject value,
  String platform,
  List<String> rootLanguages,
) {
  _requireExactFields(value, _platformFields, 'platforms.$platform');
  final rawActions = _requiredArray(value, 'actions', 'platforms.$platform');
  if (rawActions.items.length > 7) {
    throw FormatException('platforms.$platform.actions exceeds 7 entries');
  }
  final commands = _decodeCommands(value, platform);
  final actions = <ToolchainActionDescriptor>[];
  final actionNames = <String>{};
  for (var index = 0; index < rawActions.items.length; index++) {
    final raw = rawActions.items[index];
    if (raw is! StrictJsonObject) {
      throw FormatException(
        'platforms.$platform.actions[$index] must be an object',
      );
    }
    final action = _decodeAction(raw, platform, index, rootLanguages, commands);
    if (!actionNames.add(action.action)) {
      throw FormatException(
        'Duplicate action ${action.action} in $platform profile',
      );
    }
    actions.add(action);
  }

  final delivery = _requiredString(value, 'delivery', 'platforms.$platform');
  if (!_deliveries.contains(delivery)) {
    throw FormatException('Unknown delivery in platforms.$platform');
  }
  final presentation = _requiredString(
    value,
    'presentation',
    'platforms.$platform',
  );
  if (!_presentations.contains(presentation)) {
    throw FormatException('Unknown presentation in platforms.$platform');
  }
  final nestedPath = _requiredBoolean(
    value,
    'nestedPath',
    'platforms.$platform',
  );

  if (actions.isEmpty && commands.isEmpty) {
    if (delivery != 'none' || nestedPath) {
      throw FormatException(
        'Unimplemented $platform profile must use delivery none and nestedPath false',
      );
    }
  } else {
    final requiredDelivery = platform == 'android' ? 'jsonl' : 'final';
    if (delivery != requiredDelivery) {
      throw FormatException(
        '$platform profile must use delivery $requiredDelivery',
      );
    }
  }

  return ToolchainPlatformProfile(
    actions: actions,
    commands: commands,
    delivery: delivery,
    presentation: presentation,
    nestedPath: nestedPath,
  );
}

Map<String, ToolchainCommand> _decodeCommands(
  StrictJsonObject profile,
  String platform,
) {
  final raw = _requiredObject(profile, 'commands', 'platforms.$platform');
  if (raw.members.length > 128) {
    throw FormatException('platforms.$platform.commands exceeds 128 entries');
  }
  final commands = <String, ToolchainCommand>{};
  for (final member in raw.members) {
    if (!_commandName.hasMatch(member.key)) {
      throw FormatException('Invalid public command name ${member.key}');
    }
    if (member.value is! StrictJsonObject) {
      throw FormatException('Command ${member.key} must be an object');
    }
    final command = member.value as StrictJsonObject;
    _requireExactFields(command, _commandFields, 'commands.${member.key}');
    final file = _requiredString(command, 'file', 'commands.${member.key}');
    if (!_nativeBasename.hasMatch(file)) {
      throw FormatException(
        'Invalid native command basename for ${member.key}',
      );
    }
    final kindValue = _requiredString(
      command,
      'kind',
      'commands.${member.key}',
    );
    if (kindValue != 'pie') {
      throw FormatException('Unknown command kind for ${member.key}');
    }
    commands[member.key] = ToolchainCommand(
      file: file,
      kind: ToolchainCommandKind.pie,
    );
  }
  return commands;
}

ToolchainActionDescriptor _decodeAction(
  StrictJsonObject value,
  String platform,
  int index,
  List<String> rootLanguages,
  Map<String, ToolchainCommand> profileCommands,
) {
  final path = 'platforms.$platform.actions[$index]';
  _requireAllowedFields(value, _actionFields, path);
  for (final required in const <String>{
    'action',
    'languages',
    'engine',
    'mode',
    'inputs',
    'outputs',
  }) {
    if (!value.containsKey(required))
      throw FormatException('$path.$required is required');
  }

  final action = _requiredString(value, 'action', path);
  if (!_actions.contains(action))
    throw FormatException('Unknown action $action');
  final languages = _requiredStringArray(
    value,
    'languages',
    path,
    minLength: 1,
    maxLength: 16,
    unique: true,
  );
  if (languages.any((language) => !rootLanguages.contains(language))) {
    throw FormatException('$path.languages must be a subset of root languages');
  }
  final engine = _requiredString(value, 'engine', path);
  if (engine.length < 1 ||
      engine.length > 64 ||
      engine.codeUnits.any((unit) => unit < 0x21 || unit > 0x7e)) {
    throw FormatException('$path.engine must be a 1..64 character ASCII token');
  }
  final mode = _requiredString(value, 'mode', path);
  if (!_modes.contains(mode)) throw FormatException('Unknown mode $mode');
  final inputs = _requiredStringArray(
    value,
    'inputs',
    path,
    minLength: 1,
    maxLength: 16,
    unique: true,
  );
  _validateTypeTokens(inputs, '$path.inputs');
  final outputs = _requiredStringArray(
    value,
    'outputs',
    path,
    minLength: 0,
    maxLength: 16,
    unique: true,
  );
  _validateTypeTokens(outputs, '$path.outputs');
  final permittedModes = switch (action) {
    'compile' => const <String>{'artifact'},
    'run' => const <String>{'source-interpreter', 'vm', 'native-shared-object'},
    'analyze' => const <String>{'diagnostics'},
    'validate' || 'format' => const <String>{'document'},
    'query' => const <String>{'project-engine'},
    'preview' => const <String>{'document-preview'},
    _ => const <String>{},
  };
  if (!permittedModes.contains(mode)) {
    throw FormatException('$path.mode is incompatible with action $action');
  }

  final analysisLevel = _optionalString(value, 'analysisLevel', path);
  if (action == 'analyze' && analysisLevel == null) {
    throw FormatException('$path.analysisLevel is required for analyze');
  }
  if (analysisLevel != null && !_analysisLevels.contains(analysisLevel)) {
    throw FormatException('Unknown analysisLevel in $path');
  }

  List<String>? queryModes;
  if (action == 'query') {
    queryModes = _requiredStringArray(
      value,
      'queryModes',
      path,
      minLength: 1,
      maxLength: _queryModes.length,
      unique: true,
    );
    if (queryModes.any((mode) => !_queryModes.contains(mode))) {
      throw FormatException('Unknown queryModes entry in $path');
    }
  } else if (value.containsKey('queryModes')) {
    throw FormatException('$path.queryModes is only valid for query');
  }

  final stdinPolicy = _optionalString(value, 'stdinPolicy', path);
  if (stdinPolicy != null && !_stdinPolicies.contains(stdinPolicy)) {
    throw FormatException('Unknown stdinPolicy in $path');
  }

  List<String>? acceptedExtensions;
  if (value.containsKey('acceptedExtensions')) {
    acceptedExtensions = _requiredStringArray(
      value,
      'acceptedExtensions',
      path,
      minLength: 0,
      maxLength: _maxCanonicalBytes,
      unique: true,
    );
    if (acceptedExtensions.any(
      (extension) => !_acceptedExtension.hasMatch(extension),
    )) {
      throw FormatException('Invalid canonical extension suffix in $path');
    }
  }

  List<String>? commandNames;
  if (value.containsKey('commands')) {
    commandNames = _requiredStringArray(
      value,
      'commands',
      path,
      minLength: 0,
      maxLength: _maxCanonicalBytes,
      unique: true,
    );
    for (final name in commandNames) {
      if (!_commandName.hasMatch(name) || !profileCommands.containsKey(name)) {
        throw FormatException('$path references unknown command $name');
      }
    }
  }

  return ToolchainActionDescriptor(
    action: action,
    languages: languages,
    engine: engine,
    mode: mode,
    inputs: inputs,
    outputs: outputs,
    analysisLevel: analysisLevel,
    queryModes: queryModes,
    stdinPolicy: stdinPolicy,
    acceptedExtensions: acceptedExtensions,
    commands: commandNames,
  );
}

void _validateCatalogLanguage(String language) {
  if (!ToolchainProducts.all.any(
    (product) => product.primaryLanguage == language,
  )) {
    throw FormatException('Unknown catalog primary language $language');
  }
}

void _validateTypeTokens(List<String> values, String path) {
  if (values.any((value) => !_typeToken.hasMatch(value))) {
    throw FormatException('$path contains an invalid type token');
  }
}

void _requireExactFields(
  StrictJsonObject value,
  Set<String> expected,
  String path,
) {
  _requireAllowedFields(value, expected, path);
  for (final field in expected) {
    if (!value.containsKey(field))
      throw FormatException('$path.$field is required');
  }
}

void _requireAllowedFields(
  StrictJsonObject value,
  Set<String> allowed,
  String path,
) {
  for (final member in value.members) {
    if (!allowed.contains(member.key)) {
      throw FormatException('Unknown field $path.${member.key}');
    }
  }
}

int _requiredInteger(StrictJsonObject object, String key, String path) {
  final value = object[key];
  if (value is! StrictJsonNumber || !value.isIntegerToken) {
    throw FormatException('$path.$key must be an integer token');
  }
  final integer = value.integerValue;
  if (integer == null ||
      integer < BigInt.from(-0x80000000) ||
      integer > BigInt.from(0x7fffffff)) {
    throw FormatException('$path.$key is outside signed 32-bit range');
  }
  return integer.toInt();
}

String _requiredString(StrictJsonObject object, String key, String path) {
  final value = object[key];
  if (value is! StrictJsonString)
    throw FormatException('$path.$key must be a string');
  return value.value;
}

String? _optionalString(StrictJsonObject object, String key, String path) {
  if (!object.containsKey(key)) return null;
  return _requiredString(object, key, path);
}

bool _requiredBoolean(StrictJsonObject object, String key, String path) {
  final value = object[key];
  if (value is! StrictJsonBoolean)
    throw FormatException('$path.$key must be a boolean');
  return value.value;
}

StrictJsonObject _requiredObject(
  StrictJsonObject object,
  String key,
  String path,
) {
  final value = object[key];
  if (value is! StrictJsonObject)
    throw FormatException('$path.$key must be an object');
  return value;
}

StrictJsonArray _requiredArray(
  StrictJsonObject object,
  String key,
  String path,
) {
  final value = object[key];
  if (value is! StrictJsonArray)
    throw FormatException('$path.$key must be an array');
  return value;
}

List<String> _requiredStringArray(
  StrictJsonObject object,
  String key,
  String path, {
  required int minLength,
  required int maxLength,
  required bool unique,
}) {
  final raw = _requiredArray(object, key, path);
  if (raw.items.length < minLength || raw.items.length > maxLength) {
    throw FormatException('$path.$key length must be $minLength..$maxLength');
  }
  final values = <String>[];
  final seen = <String>{};
  for (final item in raw.items) {
    if (item is! StrictJsonString) {
      throw FormatException('$path.$key entries must be strings');
    }
    if (unique && !seen.add(item.value)) {
      throw FormatException('$path.$key contains a duplicate value');
    }
    values.add(item.value);
  }
  return values;
}
