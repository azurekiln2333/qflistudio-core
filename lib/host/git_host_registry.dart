import 'git_host.dart';

/// The hosts this app knows. Adding a platform means one more entry here.
class GitHostRegistry {
  GitHostRegistry(Iterable<GitHost> hosts) {
    for (final host in hosts) {
      if (_hosts.containsKey(host.info.id)) {
        throw ArgumentError.value(host.info.id, 'hosts', 'duplicate host id');
      }
      _hosts[host.info.id] = host;
    }
  }

  final Map<String, GitHost> _hosts = <String, GitHost>{};

  List<GitHost> get hosts => List<GitHost>.unmodifiable(_hosts.values);

  GitHost? byId(String id) => _hosts[id];

  /// The host that serves the Git remote [url], or null for an unknown one.
  GitHost? forRemote(String url) {
    final identity = RemoteIdentity.parse(url);
    if (identity == null) return null;
    for (final host in _hosts.values) {
      if (host.owns(identity)) return host;
    }
    return null;
  }

  /// The hosts that declare [capability], in registration order.
  List<GitHost> supporting(HostCapability capability) => [
    for (final host in _hosts.values)
      if (host.can(capability)) host,
  ];
}
