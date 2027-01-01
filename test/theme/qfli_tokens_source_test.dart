import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Frozen at 31aefb8. Screen migrations follow the shared theme. Match exact
// uses in source order so no file (including an old screen) is exempt.
// Retire entries as the corresponding controls migrate to the theme.
const _legacy = {
  'community/community_widgets': '8',
  'interop/interop_run_dialog': '8',
  'interop/ohos_runtime_guide': '8',
  'pages/local_stats_audit_pages': '8 4 3 2',
  'pages/profile_page': '8 2',
  'remote_control/pages/herdr_screen': '16 12 12 12 12',
  'remote_control/pages/home_screen': '12',
  'remote_control/pages/pair_screen': '18 14 14 14 10 12 16 10',
  'remote_control/pages/session_screen': '10 24 24 24',
  'remote_control/widgets/event_tiles': '18 18 18 6 8 12 12 12',
  'remote_control/widgets/herdr_status': '6',
  'remote_control/widgets/new_session_sheet': '12 12',
  'remote_control/widgets/permission_card': '20 10 12 12',
  'remote_control/widgets/session_card': '16 12 6',
  'remote_control/widgets/tool_format': '10',
  'theme/qfli_popup_glass': 'BoxShadow BackdropFilter ImageFilter.blur',
  'terminal/theme/app_theme': '8 3',
  'terminal/widgets/terminal_output': '1',
  'widgets/code_snippet': '8 8',
};

final _styles = RegExp(
  r'\b(LinearGradient|RadialGradient|SweepGradient|StadiumBorder|CircleBorder)'
  r'|\b(?:Border)?Radius\s*\.\s*(?:circular|elliptical)\s*\(([^)]*)\)'
  r'|\b(BackdropFilter|ImageFilter\s*\.\s*blur|BoxShadow)\b',
);

List<String> _scan(String path, String source) {
  final uses = <String>[];
  final code = source.replaceAll(RegExp(r'//[^\n]*|/\*[\s\S]*?\*/'), '');
  for (final match in _styles.allMatches(code)) {
    final value = (match[1] ?? match[2] ?? match[3]!)
        .replaceAll(RegExp(r'\s'), '')
        .replaceFirst(RegExp(r',$'), '');
    if (value == 'QfliTokens.radius') continue;
    if (path == 'theme/qfli_tokens' &&
        (value == 'radius' || value == 'avatarCorner')) {
      continue;
    }
    if (path == 'theme/qfli_glass' &&
        (value == 'BackdropFilter' || value == 'ImageFilter.blur')) {
      continue;
    }
    if (value == 'BoxShadow') {
      // Only literal black or transparent shadows are permitted. A variable
      // colour cannot prove this constraint.
      final call = code.substring(match.end);
      if (RegExp(
        r'^\s*\(\s*color:\s*(?:Colors\.(?:black\d*|transparent)|'
        r'(?:const\s+)?Color\(0x[\da-fA-F]{2}000000\))\s*[,)]',
      ).hasMatch(call)) {
        continue;
      }
    }
    uses.add(value);
  }
  return uses;
}

final _outlineInputBorder = RegExp(r'\bOutlineInputBorder\s*\(');

/// Returns every `OutlineInputBorder(...)` call in [source] that omits
/// `borderRadius:` (which would revert to Flutter's 4px default radius).
List<String> _scanBareOutlineInputBorders(String source) {
  final bare = <String>[];
  final code = source.replaceAll(RegExp(r'//[^\n]*|/\*[\s\S]*?\*/'), '');
  for (final match in _outlineInputBorder.allMatches(code)) {
    var depth = 1;
    var index = match.end;
    while (index < code.length && depth > 0) {
      final ch = code.codeUnitAt(index);
      if (ch == 0x28) {
        depth++;
      } else if (ch == 0x29) {
        depth--;
      }
      index++;
    }
    final args = code.substring(match.end, index - 1);
    if (!RegExp(r'\bborderRadius\s*:').hasMatch(args)) {
      bare.add('OutlineInputBorder(${args.trim()})');
    }
  }
  return bare;
}

void main() {
  test('all lib sources respect theme shapes, shadows and glass ownership', () {
    final actual = <String, String>{};
    final root = Directory('lib');
    for (final file in root.listSync(recursive: true, followLinks: false)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll('\\', '/');
      final key = path.substring(4, path.length - 5);
      final uses = _scan(key, file.readAsStringSync());
      if (uses.isNotEmpty) actual[key] = uses.join(' ');
    }
    expect(actual, _legacy, reason: 'Use QfliTokens and QfliGlass in lib/.');
  });

  test('catches additions even inside an unmigrated file', () {
    const sample = '''
      Radius.circular(
        24,
      )
      BorderRadius.circular(12)
      LinearGradient() RadialGradient() SweepGradient()
      BoxShadow(color: Colors.red)
      BoxShadow(color: Color(0x2E000000))
      BorderRadius.circular(QfliTokens.radius)
    ''';
    expect(_scan('terminal/widgets/shortcut_bar', sample), [
      '24',
      '12',
      'LinearGradient',
      'RadialGradient',
      'SweepGradient',
      'BoxShadow',
    ]);
  });

  test('no bare OutlineInputBorder() calls in lib/', () {
    final actual = <String, List<String>>{};
    final root = Directory('lib');
    for (final file in root.listSync(recursive: true, followLinks: false)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final path = file.path.replaceAll('\\', '/');
      final key = path.substring(4, path.length - 5);
      final bare = _scanBareOutlineInputBorders(file.readAsStringSync());
      if (bare.isNotEmpty) actual[key] = bare;
    }
    expect(
      actual,
      isEmpty,
      reason:
          'Pass borderRadius: QfliTokens.radiusAll or inherit AppTheme '
          'InputDecorationThemeData instead of bare OutlineInputBorder().',
    );
  });

  test('catches bare OutlineInputBorder() calls', () {
    const sample = '''
      OutlineInputBorder()
      const OutlineInputBorder()
      OutlineInputBorder(borderSide: BorderSide.none)
      OutlineInputBorder(borderRadius: QfliTokens.radiusAll)
      const OutlineInputBorder(
        borderRadius: QfliTokens.radiusAll,
        borderSide: BorderSide.none,
      )
    ''';
    expect(_scanBareOutlineInputBorders(sample), [
      'OutlineInputBorder()',
      'OutlineInputBorder()',
      'OutlineInputBorder(borderSide: BorderSide.none)',
    ]);
  });
}
