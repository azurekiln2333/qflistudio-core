import 'package:http/http.dart' as http;

/// Web stub: browsers own DNS resolution, so a plain HTTP client is returned.
http.Client createGitHubResilientHttpClient({
  Duration timeout = const Duration(seconds: 12),
}) => http.Client();
