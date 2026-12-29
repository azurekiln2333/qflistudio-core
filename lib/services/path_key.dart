import 'package:path/path.dart' as p;

/// 把本机绝对路径归一化成可比较的键。
///
/// 解决三件事（`p.canonicalize` 只做第一件）：
/// 1. 统一分隔符、去掉 `.`、`..` 与末尾斜杠；
/// 2. Windows 盘符大小写归一（`C:\x` 与 `c:\x` 是同一个盘）；
/// 3. Windows 风格路径整体按小写比较（NTFS 不区分大小写）。
///
/// 归一只认 Windows 风格输入：分隔符全是 `\`、或者以盘符开头
/// （`C:/...`）。POSIX 路径原样走 `p.canonicalize`，保持大小写敏感。
/// 在 Linux CI 上跑 Windows 样式路径时行为与 Windows 一致。
String canonicalPathKey(String rawPath) {
  var input = rawPath.trim().replaceAll('"', '');
  if (input.isEmpty) return '';
  final windowsStyle =
      !input.contains('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(input);
  if (windowsStyle) {
    input = input.replaceAll('/', r'\');
    while (input.length > 1 && input.endsWith(r'\')) {
      input = input.substring(0, input.length - 1);
    }
    if (input.length == 2 && input.endsWith(':')) input = '$input\\';
    return p.canonicalize(input).toLowerCase();
  }
  return p.canonicalize(input);
}
