import '../../i18n/studio_localizations.dart';

/// Formats GitHub server errors without exposing the response body.
///
/// Other API statuses keep their existing sanitized distinctions.
String localizeGitHubApiError(
  StudioLocalizations localizations,
  String message, {
  int? statusCode,
}) {
  if (statusCode == null || statusCode < 500 || statusCode > 599) {
    return message;
  }
  if (localizations.isEnglish) {
    return 'GitHub returned HTTP $statusCode. Try again.';
  }
  if (localizations.isTraditionalChinese) {
    return 'GitHub 回傳伺服器錯誤（HTTP $statusCode），請重試';
  }
  return 'GitHub 返回服务器错误（HTTP $statusCode），请重试';
}
