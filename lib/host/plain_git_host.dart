import '../git/git_models.dart';
import 'git_host.dart';

/// Any Git service that needs only an address and an access token.
///
/// It can fetch, clone and push, so it also serves as a backup target. A
/// self-hosted service or a new platform works through it without new code.
/// The token stays in memory; the caller owns secure storage.
class PlainGitHost extends GitHost {
  PlainGitHost({required this.info, String username = 'git'})
    : _username = username;

  @override
  final HostInfo info;

  final String _username;
  String? _token;

  @override
  Set<HostCapability> get capabilities => const {HostCapability.git};

  @override
  List<HostSignInMethod> get signInMethods => const [
    HostSignInMethod.accessToken,
  ];

  @override
  HostAccount? get account =>
      _token == null ? null : HostAccount(id: _username, login: _username);

  @override
  bool owns(RemoteIdentity remote) {
    final own = info.webUrl;
    final defaultPort = own.scheme == 'http' ? 80 : 443;
    final host = own.hasPort && own.port != defaultPort
        ? '${own.host}:${own.port}'
        : own.host;
    return remote.host == host.toLowerCase();
  }

  @override
  Future<HostAccount> signIn(
    HostSignInMethod method, {
    String? accessToken,
  }) async {
    if (method != HostSignInMethod.accessToken) {
      throw HostException(
        HostErrorKind.unsupported,
        '${info.name} 只支持用访问令牌登录。',
      );
    }
    final token = accessToken?.trim() ?? '';
    if (token.isEmpty) {
      throw const HostException(HostErrorKind.invalid, '请填写访问令牌。');
    }
    _token = token;
    return account!;
  }

  @override
  Future<void> signOut() async => _token = null;

  @override
  Future<GitCredentials?> gitCredentials() async {
    final token = _token;
    return token == null
        ? null
        : GitCredentials(username: _username, token: token);
  }
}
