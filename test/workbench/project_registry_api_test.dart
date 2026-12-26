import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qfli_studio_core/models/cloud_project.dart';
import 'package:qfli_studio_core/services/api_client.dart';
import 'package:qfli_studio_core/workbench/account_project.dart';
import 'package:qfli_studio_core/workbench/project_registry_api.dart';

void main() {
  final id = 'aproj_${'a' * 32}';
  final project = <String, Object?>{
    'id': id,
    'name': 'app',
    'primary': {
      'provider': 'github',
      'url': 'https://github.com/me/app',
      'repoId': null,
    },
    'mirrors': <Object?>[],
    'defaultBranch': 'main',
    'forkOf': null,
    'cloudProjectId': null,
    'version': 2,
    'deleted': false,
    'devices': <Object?>[],
  };

  (AccountProjectRegistryApi, List<http.Request>) apiFor(
    (Object?, int) Function(http.Request request) reply, {
    bool Function()? isCurrent,
  }) {
    final requests = <http.Request>[];
    final client = ApiClient(
      transport: MockClient((request) async {
        requests.add(request);
        final (body, status) = reply(request);
        return http.Response.bytes(utf8.encode(jsonEncode(body)), status);
      }),
    );
    final session = CloudSession(
      scope: CloudProjectScope(
        origin: 'https://server.test',
        accountId: 'user_1',
      ),
      token: 'session-token',
      isCurrent: isCurrent ?? () => true,
    );
    return (AccountProjectRegistryApi(client, session), requests);
  }

  test('sends the paths and fields that the server documents', () async {
    final page = {
      'items': [project],
      'cursor': '9',
      'full': false,
    };
    final (api, requests) = apiFor(
      (request) => (request.method == 'GET' ? page : project, 200),
    );
    final list = await api.list(since: '4');
    expect(list.cursor, '9');
    expect(list.items.single.content.defaultBranch, 'main');
    await api.save(id, list.items.single.content, baseVersion: 2);
    await api.remove(id, version: 2);
    await api.saveDevice(
      id,
      const AccountProjectDevice(
        id: 'device-1',
        name: 'Phone',
        state: AccountDeviceState.complete,
      ),
    );
    await api.removeDevice(id, 'device-1');

    expect(
      requests.map((request) {
        final query = request.url.hasQuery ? '?${request.url.query}' : '';
        return '${request.method} ${request.url.path}$query';
      }),
      [
        'GET /api/projects?since=4',
        'PUT /api/projects/$id',
        'DELETE /api/projects/$id?version=2',
        'PUT /api/projects/$id/devices/device-1',
        'DELETE /api/projects/$id/devices/device-1',
      ],
    );
    expect(jsonDecode(requests[1].body), {
      'baseVersion': 2,
      'name': 'app',
      'primary': {
        'provider': 'github',
        'url': 'https://github.com/me/app',
        'repoId': null,
      },
      'mirrors': <Object?>[],
      'defaultBranch': 'main',
    });
    expect(jsonDecode(requests[3].body), {
      'name': 'Phone',
      'state': 'complete',
    });
  });

  test('turns server refusals into typed results', () async {
    for (final (key, duplicate) in const [
      ('project.version_conflict', false),
      ('project.duplicate', true),
    ]) {
      final (api, _) = apiFor(
        (_) => ({'error': 'x', 'errorKey': key, 'current': project}, 409),
      );
      await expectLater(
        api.save(id, const AccountProjectContent(name: 'x'), baseVersion: 1),
        throwsA(
          isA<AccountProjectConflict>()
              .having((error) => error.duplicate, 'duplicate', duplicate)
              .having((error) => error.current.version, 'version', 2),
        ),
      );
    }
    final (missing, _) = apiFor(
      (_) => ({'error': 'x', 'errorKey': 'project.not_found'}, 404),
    );
    await expectLater(
      missing.remove(id, version: 1),
      throwsA(isA<AccountProjectMissing>()),
    );
    final (broken, _) = apiFor((_) => ({'items': 'x'}, 200));
    await expectLater(broken.list(), throwsFormatException);
  });

  test('a late answer never reaches the next account', () async {
    var current = true;
    final (api, _) = apiFor((_) {
      current = false;
      return ({'items': <Object?>[], 'cursor': '1', 'full': true}, 200);
    }, isCurrent: () => current);
    await expectLater(api.list(), throwsA(isA<CloudOperationException>()));
  });
}
