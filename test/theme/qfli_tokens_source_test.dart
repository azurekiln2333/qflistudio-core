import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Frozen at 31aefb8. Screen migrations follow the shared theme. Match exact
// uses in source order so no file (including an old screen) is exempt.
// Retire entries as the corresponding controls migrate to the theme.
const _legacy = {
  'agent_ui/widgets/agent_conversation_event_tile': '16',
  'chat/chat_transcript': '12',
  'chat/composer_card': '16 12 CircleBorder 10',
  'chat/thinking_bubble': '12',
  'community/community_widgets': '8 8 6 6',
  'editor/agent/agent_dock': '8',
  'editor/agent/session_list_view': '8 8',
  'editor/ai_panel': '20 12 12 8 8',
  'editor/editor_find_panel': '8 8',
  'editor/editor_page': '6',
  'editor/editor_quick_bar': '6 StadiumBorder 7',
  'editor/file_explorer': '12 8 8 8',
  'editor/retained_editor_restore_control': 'CircleBorder CircleBorder 24',
  'editor/symbols_bar': '8',
  'editor/terminal_pane': '2 6',
  'harness/ui/home_agents_tab': '8 8',
  'harness/ui/hub_chat_view': '12 16',
  'harness/ui/hub_host_switcher': '999 999 999 999 999 999',
  'harness/ui/hub_session_list': '8 8',
  'harness/ui/hub_status': '999',
  'interop/interop_run_dialog': '8',
  'interop/ohos_runtime_guide': '12 8',
  'pages/about_page': 'size/4 12',
  'pages/community/post_detail_page': '20',
  'pages/file_history_page': '12 8 6',
  'pages/git/git_local_view': '10 20',
  'pages/home_page': '8',
  'pages/local_stats_audit_pages': '8 4 3 2',
  'pages/offline_tool_pages': '10',
  'pages/profile_page': '8 2',
  'pages/settings_page': '28',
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
  'shell/ui_zoom': '8',
  'shell/workbench_chrome': 'StadiumBorder 20',
  'shell/workbench_explorer': '6 6 6',
  'terminal/theme/app_theme': '12 10 12 28 16 8 3',
  'terminal/widgets/key_cap': 'flat?0:(dense?8:9',
  'terminal/widgets/shortcut_bar': 'LinearGradient 10',
  'terminal/widgets/terminal_output': '1 6',
  'terminal/widgets/terminal_tabs': '20',
  'tools/ported/netrix_common': '12 12',
  'trellis/trellis_task_panel_view': '8 4',
  'vibe_coding/vibe_coding_panel': '20',
  'vibe_coding/vibe_coding_widgets': '12 12',
  'widgets/code_snippet': '8 8',
  'widgets/language_badge': 'size/2',
  'widgets/project_card': '16 16 12',
  'widgets/tool_widgets': 'cardRadius ToolsTheme.cardRadius',
  'workspace/saved_workspaces_tab': '12',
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
    if (path == 'theme/qfli_tokens' && value == 'radius') continue;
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
}
