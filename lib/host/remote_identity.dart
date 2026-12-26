import 'package:flutter/foundation.dart';

/// The repository that a Git remote points to, without transport details.
///
/// HTTPS and SSH addresses of one repository are equal. The path is compared
/// without letter case, as the hosting platforms do. The account server applies
/// the same rules in `src/project-registry.js`.
@immutable
class RemoteIdentity {
  const RemoteIdentity._(this.host, this.path);

  /// Host name. HTTP and HTTPS keep a non-default port. An SSH port is dropped,
  /// because it usually differs from the web port of the same service.
  final String host;

  /// Lower-case path without the leading slash and the `.git` suffix.
  final String path;

  static final RegExp _scp = RegExp(r'^(?:[^@/\s]+@)?([^:/\s]+):([^/:][^:]*)$');

  /// Null when [remote] is not a network address of a repository.
  static RemoteIdentity? parse(String remote) {
    final value = remote.trim();
    if (value.isEmpty || value.contains(RegExp(r'[\s\\]'))) return null;
    final Uri? uri;
    if (value.contains('://')) {
      uri = Uri.tryParse(value);
    } else {
      final scp = _scp.firstMatch(value);
      // A single letter before the colon is a Windows drive, not a host.
      if (scp == null || scp[1]!.length == 1) return null;
      uri = Uri.tryParse('ssh://${scp[1]}/${scp[2]}');
    }
    if (uri == null ||
        uri.host.isEmpty ||
        !const {'https', 'http', 'ssh', 'git'}.contains(uri.scheme)) {
      return null;
    }
    final web = uri.scheme == 'https' || uri.scheme == 'http';
    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    final host = web && uri.hasPort && uri.port != defaultPort
        ? '${uri.host}:${uri.port}'
        : uri.host;
    var path = uri.path.replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
    if (path.endsWith('.git')) path = path.substring(0, path.length - 4);
    if (path.isEmpty) return null;
    return RemoteIdentity._(host.toLowerCase(), path);
  }

  @override
  bool operator ==(Object other) =>
      other is RemoteIdentity && other.host == host && other.path == path;

  @override
  int get hashCode => Object.hash(host, path);

  @override
  String toString() => '$host/$path';
}
