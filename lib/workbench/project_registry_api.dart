import 'package:flutter/foundation.dart';

import '../models/cloud_project.dart';
import '../services/api_client.dart';
import 'account_project.dart';

@immutable
class AccountProjectPage {
  const AccountProjectPage({
    required this.items,
    required this.cursor,
    required this.full,
  });

  final List<AccountProject> items;
  final String cursor;

  /// The page is the whole list, so anything missing from it is gone.
  final bool full;
}

/// The server refused an edit and returned its [current] project.
class AccountProjectConflict implements Exception {
  const AccountProjectConflict(this.current, {required this.duplicate});

  final AccountProject current;

  /// True when [current] is another entry for the same repository. False when
  /// another device changed the same entry first.
  final bool duplicate;
}

/// The project no longer exists on the server.
class AccountProjectMissing implements Exception {
  const AccountProjectMissing();
}

/// The account project list on the server.
abstract interface class ProjectRegistryApi {
  Future<AccountProjectPage> list({String? since});

  Future<AccountProject> save(
    String id,
    AccountProjectContent content, {
    required int baseVersion,
  });

  Future<void> remove(String id, {required int version});

  Future<AccountProject> saveDevice(String id, AccountProjectDevice device);

  Future<AccountProject> removeDevice(String id, String deviceId);
}

/// Binds every request to one login, so a late answer never reaches the next
/// account.
class AccountProjectRegistryApi implements ProjectRegistryApi {
  const AccountProjectRegistryApi(this._client, this._session);

  final ApiClient _client;
  final CloudSession _session;

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, Object>? body,
    Map<String, Object>? query,
  }) async {
    try {
      final data = await _client.accountProjects(
        _session.token,
        method: method,
        path: path,
        body: body,
        query: query,
      );
      _session.ensureCurrent();
      return data;
    } on ApiException catch (error) {
      _session.ensureCurrent();
      switch (error.details['errorKey']) {
        case final String key
            when key == 'project.version_conflict' ||
                key == 'project.duplicate':
          throw AccountProjectConflict(
            AccountProject.fromJson(error.details['current']),
            duplicate: key == 'project.duplicate',
          );
        case 'project.not_found':
          throw const AccountProjectMissing();
      }
      rethrow;
    }
  }

  @override
  Future<AccountProjectPage> list({String? since}) async {
    final data = await _send(
      'GET',
      '',
      query: since == null ? null : {'since': since},
    );
    if (data case {
      'items': final List<Object?> items,
      'cursor': final String cursor,
      'full': final bool full,
    }) {
      return AccountProjectPage(
        items: items.map(AccountProject.fromJson).toList(),
        cursor: cursor,
        full: full,
      );
    }
    throw const FormatException('项目清单格式不正确');
  }

  @override
  Future<AccountProject> save(
    String id,
    AccountProjectContent content, {
    required int baseVersion,
  }) async => AccountProject.fromJson(
    await _send(
      'PUT',
      '/$id',
      body: {
        'baseVersion': baseVersion,
        for (final MapEntry(:key, :value) in content.toJson().entries)
          key: ?value,
      },
    ),
  );

  @override
  Future<void> remove(String id, {required int version}) =>
      _send('DELETE', '/$id', query: {'version': version});

  @override
  Future<AccountProject> saveDevice(
    String id,
    AccountProjectDevice device,
  ) async => AccountProject.fromJson(
    await _send(
      'PUT',
      '/$id/devices/${device.id}',
      body: {'name': device.name, 'state': device.state.name},
    ),
  );

  @override
  Future<AccountProject> removeDevice(String id, String deviceId) async =>
      AccountProject.fromJson(await _send('DELETE', '/$id/devices/$deviceId'));
}
