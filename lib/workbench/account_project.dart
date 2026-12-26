import 'dart:math';

import 'package:flutter/foundation.dart';

import '../host/remote_identity.dart';

/// A repository binding in the account project list. It never holds a token.
@immutable
class AccountRemote {
  const AccountRemote({required this.provider, required this.url, this.repoId});

  /// `HostInfo.id` of the platform, or `git` for a plain Git service.
  final String provider;
  final String url;

  /// The platform's own number, which survives a rename.
  final String? repoId;

  RemoteIdentity? get identity => RemoteIdentity.parse(url);

  AccountRemote withoutCredentials() => AccountRemote(
    provider: provider,
    url: remoteWithoutCredentials(url),
    repoId: repoId,
  );

  Map<String, Object?> toJson() => {
    'provider': provider,
    'url': url,
    'repoId': repoId,
  };

  static AccountRemote? fromJson(Object? json) => switch (json) {
    {'provider': final String provider, 'url': final String url} =>
      AccountRemote(
        provider: provider,
        url: url,
        repoId: (json as Map)['repoId'] as String?,
      ),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      other is AccountRemote &&
      other.provider == provider &&
      other.url == url &&
      other.repoId == repoId;

  @override
  int get hashCode => Object.hash(provider, url, repoId);
}

/// Drops a password or token that was pasted as part of an address, and the
/// query, which can hold one too. The user name of an SSH address stays.
String remoteWithoutCredentials(String remote) {
  final uri = remote.contains('://') ? Uri.tryParse(remote.trim()) : null;
  if (uri == null || uri.host.isEmpty) return remote.trim();
  return Uri(
    scheme: uri.scheme,
    userInfo: uri.scheme == 'ssh' ? uri.userInfo.split(':').first : '',
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
  ).toString();
}

/// The fields that people edit, and that a version number protects.
enum AccountProjectField {
  name,
  primary,
  mirrors,
  defaultBranch,
  forkOf,
  cloudProjectId,
}

@immutable
class AccountProjectContent {
  const AccountProjectContent({
    required this.name,
    this.primary,
    this.mirrors = const [],
    this.defaultBranch,
    this.forkOf,
    this.cloudProjectId,
  });

  final String name;
  final AccountRemote? primary;
  final List<AccountRemote> mirrors;
  final String? defaultBranch;
  final String? forkOf;
  final String? cloudProjectId;

  /// Copies [fields] from [other] and keeps the rest.
  AccountProjectContent withFieldsFrom(
    AccountProjectContent other,
    Set<AccountProjectField> fields,
  ) {
    T pick<T>(AccountProjectField field, T own, T others) =>
        fields.contains(field) ? others : own;
    return AccountProjectContent(
      name: pick(AccountProjectField.name, name, other.name),
      primary: pick(AccountProjectField.primary, primary, other.primary),
      mirrors: pick(AccountProjectField.mirrors, mirrors, other.mirrors),
      defaultBranch: pick(
        AccountProjectField.defaultBranch,
        defaultBranch,
        other.defaultBranch,
      ),
      forkOf: pick(AccountProjectField.forkOf, forkOf, other.forkOf),
      cloudProjectId: pick(
        AccountProjectField.cloudProjectId,
        cloudProjectId,
        other.cloudProjectId,
      ),
    );
  }

  AccountProjectContent withoutCredentials() => AccountProjectContent(
    name: name,
    primary: primary?.withoutCredentials(),
    mirrors: [for (final mirror in mirrors) mirror.withoutCredentials()],
    defaultBranch: defaultBranch,
    forkOf: switch (forkOf) {
      final fork? => remoteWithoutCredentials(fork),
      null => null,
    },
    cloudProjectId: cloudProjectId,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'primary': primary?.toJson(),
    'mirrors': [for (final mirror in mirrors) mirror.toJson()],
    'defaultBranch': defaultBranch,
    'forkOf': forkOf,
    'cloudProjectId': cloudProjectId,
  };

  factory AccountProjectContent.fromJson(Map<String, Object?> json) =>
      AccountProjectContent(
        name: json['name'] as String,
        primary: AccountRemote.fromJson(json['primary']),
        mirrors: [
          for (final mirror in json['mirrors'] as List? ?? const [])
            ?AccountRemote.fromJson(mirror),
        ],
        defaultBranch: json['defaultBranch'] as String?,
        forkOf: json['forkOf'] as String?,
        cloudProjectId: json['cloudProjectId'] as String?,
      );

  @override
  bool operator ==(Object other) =>
      other is AccountProjectContent &&
      other.name == name &&
      other.primary == primary &&
      listEquals(other.mirrors, mirrors) &&
      other.defaultBranch == defaultBranch &&
      other.forkOf == forkOf &&
      other.cloudProjectId == cloudProjectId;

  @override
  int get hashCode => Object.hash(
    name,
    primary,
    Object.hashAll(mirrors),
    defaultBranch,
    forkOf,
    cloudProjectId,
  );
}

/// How much of a project one device holds.
enum AccountDeviceState {
  /// Only recent history, or an unfinished copy.
  partial,
  complete,
}

@immutable
class AccountProjectDevice {
  const AccountProjectDevice({
    required this.id,
    required this.name,
    required this.state,
  });

  final String id;
  final String name;
  final AccountDeviceState state;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'state': state.name,
  };

  factory AccountProjectDevice.fromJson(Map<String, Object?> json) =>
      AccountProjectDevice(
        id: json['id'] as String,
        name: json['name'] as String,
        state: json['state'] == AccountDeviceState.complete.name
            ? AccountDeviceState.complete
            : AccountDeviceState.partial,
      );
}

/// One project as the account server returned it.
@immutable
class AccountProject {
  const AccountProject({
    required this.id,
    required this.content,
    required this.version,
    this.deleted = false,
    this.devices = const [],
  });

  final String id;
  final AccountProjectContent content;
  final int version;
  final bool deleted;
  final List<AccountProjectDevice> devices;

  static final RegExp idPattern = RegExp(r'^aproj_[0-9a-f]{32}$');

  /// The client creates the ID, so a project can start without a connection.
  static String newId([Random? random]) {
    final source = random ?? Random.secure();
    final hex = StringBuffer('aproj_');
    for (var index = 0; index < 16; index++) {
      hex.write(source.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return hex.toString();
  }

  Map<String, Object?> toJson() => {
    'id': id,
    ...content.toJson(),
    'version': version,
    'deleted': deleted,
    'devices': [for (final device in devices) device.toJson()],
  };

  /// Throws a [FormatException] for anything that is not a project.
  factory AccountProject.fromJson(Object? json) {
    try {
      final map = Map<String, Object?>.from(json! as Map);
      final id = map['id'] as String;
      if (!idPattern.hasMatch(id)) throw const FormatException('project id');
      return AccountProject(
        id: id,
        content: AccountProjectContent.fromJson(map),
        version: map['version'] as int,
        deleted: map['deleted'] == true,
        devices: [
          for (final device in map['devices'] as List? ?? const [])
            AccountProjectDevice.fromJson(
              Map<String, Object?>.from(device as Map),
            ),
        ],
      );
    } on TypeError {
      throw const FormatException('项目清单条目格式不正确');
    }
  }
}

/// Merges two edits that started from the same [base].
///
/// Different fields and different platforms combine without a question. Where
/// both sides changed the same thing, the result holds [theirs] and lists the
/// field, so the user can choose.
({AccountProjectContent content, Set<AccountProjectField> conflicts})
mergeAccountProject({
  required AccountProjectContent base,
  required AccountProjectContent mine,
  required AccountProjectContent theirs,
}) {
  final conflicts = <AccountProjectField>{};
  T pick<T>(AccountProjectField field, T base, T mine, T theirs) {
    if (mine == theirs || mine == base) return theirs;
    if (theirs == base) return mine;
    conflicts.add(field);
    return theirs;
  }

  Map<String, AccountRemote> keyed(List<AccountRemote> mirrors) => {
    for (final mirror in mirrors)
      // Several plain Git services can exist side by side.
      '${mirror.provider} ${mirror.identity?.host ?? mirror.url}': mirror,
  };
  final baseMirrors = keyed(base.mirrors);
  final myMirrors = keyed(mine.mirrors);
  final theirMirrors = keyed(theirs.mirrors);
  final mirrors = [
    for (final key in {...theirMirrors.keys, ...myMirrors.keys})
      ?pick<AccountRemote?>(
        AccountProjectField.mirrors,
        baseMirrors[key],
        myMirrors[key],
        theirMirrors[key],
      ),
  ];
  return (
    content: AccountProjectContent(
      name: pick(AccountProjectField.name, base.name, mine.name, theirs.name),
      primary: pick(
        AccountProjectField.primary,
        base.primary,
        mine.primary,
        theirs.primary,
      ),
      mirrors: mirrors,
      defaultBranch: pick(
        AccountProjectField.defaultBranch,
        base.defaultBranch,
        mine.defaultBranch,
        theirs.defaultBranch,
      ),
      forkOf: pick(
        AccountProjectField.forkOf,
        base.forkOf,
        mine.forkOf,
        theirs.forkOf,
      ),
      cloudProjectId: pick(
        AccountProjectField.cloudProjectId,
        base.cloudProjectId,
        mine.cloudProjectId,
        theirs.cloudProjectId,
      ),
    ),
    conflicts: conflicts,
  );
}
