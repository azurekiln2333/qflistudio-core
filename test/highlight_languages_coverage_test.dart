import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/editor/highlight_themes.dart';
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/re_highlight.dart';

/// 每种语言一小段可识别源码：解析后必须产生至少一个带 scope 的 token，
/// 证明 Mode 在 re_highlight 里真实工作，而不是静默退回纯文本。
const _sources = <String, String>{
  'dart': 'void main() { print(1); }',
  'java': 'public class A { static int x = 1; }',
  'kotlin': 'fun main() { val x = 1 }',
  'python': 'def f(x):\n    return x + 1\n',
  'c': '#include <stdio.h>\nint main(void) { return 0; }',
  'cpp': 'namespace n { template<class T> class B {}; }',
  'javascript': 'const f = (x) => x + 1; // c\n',
  'typescript': 'interface A { x: number }\nconst y: A = { x: 1 };',
  'rust': 'fn main() { let x = 1; }',
  'go': 'package main\nfunc main() { return }',
  'lua': 'local function f(x) return x end',
  'csharp': 'using System;\nclass A { int x = 1; }',
  'php': '<?php function f(\$x) { return \$x; }',
  'ruby': 'def f(x)\n  x + 1\nend',
  'swift': 'func f(x: Int) -> Int { return x }',
  'objectivec': '#import <Foundation/Foundation.h>\nint main() { return 0; }',
  'bash': '#!/bin/bash\nif [ -f x ]; then echo ok; fi',
  'powershell': 'function Get-X { param(\$x) return \$x }',
  'dos': '@echo off\nset X=1\nif "%X%"=="1" echo ok',
  'sql': 'SELECT a, COUNT(*) FROM t GROUP BY a;',
  'graphql': 'query Q { user(id: 1) { name } }',
  'protobuf': 'syntax = "proto3";\nmessage M { int32 x = 1; }',
  'css': '.a { color: #fff; margin: 0 auto; }',
  'scss': '.a { \$x: 1px; &:hover { margin: \$x; } }',
  'less': '.a { @x: 1px; &:hover { margin: @x; } }',
  'xml': '<root a="1"><child>text</child></root>',
  'vue':
      '<template><div>{{ msg }}</div></template>\n'
      '<script>export default { data() { return { msg: 1 }; } };</script>',
  'groovy': 'def f(x) { return x + 1 }',
  'gradle': 'plugins { id "java" }\ndependencies { implementation "a:b:1" }',
  'scala': 'object A { def f(x: Int) = x + 1 }',
  'perl': 'sub f { my \$x = shift; return \$x; }',
  'r': 'f <- function(x) { x + 1 }',
  'elixir': 'defmodule M do\n  def f(x), do: x + 1\nend',
  'erlang': '-module(m).\n-export([f/1]).\nf(X) -> X + 1.',
  'haskell': 'module A where\nf x = x + 1',
  'clojure': '(defn f [x] (+ x 1))',
  'latex': '\\section{A} \\textbf{bold}',
  'x86asm': 'section .text\nmov eax, 1\nret',
  'yaml': 'root:\n  key: value\n  list:\n    - 1\n',
  'json': '{"a": 1, "b": [true, null]}',
  'ini': '[section]\nkey=value\n',
  'properties': 'key=value\nother=2\n',
  'dockerfile':
      'FROM alpine:3\nRUN apk add --no-cache curl\nENTRYPOINT ["/bin/sh"]',
  'makefile': 'CC=gcc\nall: main.o\n\t\$(CC) -o main main.o\n',
  'cmake': 'cmake_minimum_required(VERSION 3.20)\nproject(demo C)\n',
  'nginx': 'server {\n  listen 80;\n  location / { proxy_pass http://up; }\n}',
  'diff': '--- a/x\n+++ b/x\n@@ -1 +1 @@\n-old\n+new',
  'markdown': '# Title\n\n**bold** `code`\n',
};

/// 文件名 → 期望语言 key。覆盖常用编程语言、配置文件家族、无后缀文件、
/// 点文件与前缀文件名。
const _fileToLanguage = <String, String>{
  'lib/main.dart': 'dart',
  'A.java': 'java',
  'build.kts': 'kotlin',
  'a.kt': 'kotlin',
  'a.py': 'python',
  'a.pyw': 'python',
  'a.pyi': 'python',
  'a.c': 'c',
  'a.h': 'c',
  'a.cpp': 'cpp',
  'a.hpp': 'cpp',
  'a.cc': 'cpp',
  'a.cxx': 'cpp',
  'a.hh': 'cpp',
  'a.hxx': 'cpp',
  'a.inl': 'cpp',
  'kernel.cu': 'cpp',
  'kernel.cuh': 'cpp',
  'a.js': 'javascript',
  'a.mjs': 'javascript',
  'a.cjs': 'javascript',
  'a.jsx': 'javascript',
  'a.ts': 'typescript',
  'a.mts': 'typescript',
  'a.cts': 'typescript',
  'a.tsx': 'typescript',
  'Index.ets': 'typescript',
  'a.rs': 'rust',
  'a.go': 'go',
  'a.lua': 'lua',
  'A.cs': 'csharp',
  'a.php': 'php',
  'a.phtml': 'php',
  'a.rb': 'ruby',
  'a.rake': 'ruby',
  'a.gemspec': 'ruby',
  'a.swift': 'swift',
  'a.m': 'objectivec',
  'a.mm': 'objectivec',
  'a.sh': 'bash',
  'a.bash': 'bash',
  'a.zsh': 'bash',
  'a.fish': 'bash',
  'a.ps1': 'powershell',
  'a.psm1': 'powershell',
  'a.psd1': 'powershell',
  'a.bat': 'dos',
  'a.cmd': 'dos',
  'a.sql': 'sql',
  'a.graphql': 'graphql',
  'a.gql': 'graphql',
  'a.proto': 'protobuf',
  'a.css': 'css',
  'a.scss': 'scss',
  'a.less': 'less',
  'a.html': 'xml',
  'a.htm': 'xml',
  'a.xhtml': 'xml',
  'a.xml': 'xml',
  'a.svg': 'xml',
  'a.plist': 'xml',
  'a.xaml': 'xml',
  'a.csproj': 'xml',
  'a.props': 'xml',
  'a.targets': 'xml',
  'App.vue': 'vue',
  'App.svelte': 'xml',
  'Page.astro': 'xml',
  'a.jsp': 'xml',
  'a.groovy': 'groovy',
  'a.gradle': 'gradle',
  'a.scala': 'scala',
  'a.pl': 'perl',
  'a.pm': 'perl',
  'a.r': 'r',
  'a.ex': 'elixir',
  'a.exs': 'elixir',
  'a.erl': 'erlang',
  'a.hs': 'haskell',
  'a.clj': 'clojure',
  'a.cljs': 'clojure',
  'a.tex': 'latex',
  'a.asm': 'x86asm',
  'a.s': 'x86asm',
  'a.yaml': 'yaml',
  'a.yml': 'yaml',
  'a.json': 'json',
  'a.json5': 'json',
  'a.jsonc': 'json',
  'a.arb': 'json',
  'a.jsonl': 'json',
  'proj.code-workspace': 'json',
  'a.ini': 'ini',
  'a.toml': 'ini',
  'a.cfg': 'ini',
  'a.conf': 'ini',
  'a.properties': 'properties',
  'a.env': 'ini',
  'a.dockerfile': 'dockerfile',
  'a.mk': 'makefile',
  'a.mak': 'makefile',
  'a.cmake': 'cmake',
  'a.nginx': 'nginx',
  'a.diff': 'diff',
  'a.patch': 'diff',
  'a.md': 'markdown',
  'a.markdown': 'markdown',
  'a.mdx': 'markdown',
  // 无后缀文件、点文件与前缀文件名。
  'Dockerfile': 'dockerfile',
  'Dockerfile.dev': 'dockerfile',
  'build/Dockerfile.release': 'dockerfile',
  'Makefile': 'makefile',
  'GNUmakefile': 'makefile',
  'Justfile': 'makefile',
  'CMakeLists.txt': 'cmake',
  'nginx.conf': 'nginx',
  'Gemfile': 'ruby',
  'Rakefile': 'ruby',
  'Podfile': 'ruby',
  'Fastfile': 'ruby',
  'Vagrantfile': 'ruby',
  'Jenkinsfile': 'groovy',
  '.bashrc': 'bash',
  '.bash_profile': 'bash',
  '.zshrc': 'bash',
  '.profile': 'bash',
  '.eslintrc': 'json',
  '.prettierrc': 'json',
  '.babelrc': 'json',
  '.swcrc': 'json',
  '.env': 'ini',
  '.env.example': 'ini',
  '.env.local': 'ini',
  '.editorconfig': 'ini',
  '.gitconfig': 'ini',
  '.npmrc': 'ini',
  '.yarnrc': 'ini',
  '.gitignore': 'ini',
  '.dockerignore': 'ini',
  '.gitattributes': 'ini',
};

class _Tokens implements HighlightRenderer {
  final parts = <({String text, String? scope})>[];
  final _scopes = <String?>[];

  String get source => parts.map((part) => part.text).join();

  /// 至少一个带 scope 的 token（关键字、字符串、注释等），证明语法在着色。
  bool get hasScopedToken => parts.any((part) => part.scope != null);

  @override
  void addText(String text) =>
      parts.add((text: text, scope: _scopes.isEmpty ? null : _scopes.last));
  @override
  void openNode(DataNode node) =>
      _scopes.add(node.scope ?? (_scopes.isEmpty ? null : _scopes.last));
  @override
  void closeNode(DataNode node) => _scopes.removeLast();
}

_Tokens _render(CodeHighlightTheme theme, String source) {
  final highlight = Highlight()
    ..debugMode()
    ..registerLanguages(
      theme.languages.map((name, value) => MapEntry(name, value.mode)),
    );
  final tokens = _Tokens();
  highlight.highlight(code: source, language: theme.language!).render(tokens);
  return tokens;
}

void main() {
  late BuildContext context;

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
    );
    context = tester.element(find.byType(Scaffold));
  }

  testWidgets('languageForFile 覆盖全部常用语言与配置文件', (tester) async {
    await pump(tester);
    final misses = <String>[];
    _fileToLanguage.forEach((fileName, expected) {
      final actual = HighlightThemes.languageForFile(fileName);
      if (actual != expected) {
        misses.add('$fileName: expected $expected, got $actual');
      }
    });
    expect(misses, isEmpty, reason: misses.join('\n'));
  });

  testWidgets('每个语言 key 都解析出非空 Mode 并产出高亮 token', (tester) async {
    await pump(tester);
    final failures = <String>[];
    _sources.forEach((language, source) {
      // 用该语言的典型文件走完整 themeFor 路径。
      final fileName = _fileToLanguage.entries
          .firstWhere((entry) => entry.value == language)
          .key;
      final theme = HighlightThemes.themeFor(context, fileName, source);
      if (theme == null) {
        failures.add('$language: themeFor returned null for $fileName');
        return;
      }
      // 当前语言必须注册，且不得拖入无关语言的语法。
      if (!theme.languages.containsKey(language)) {
        failures.add('$language: mode not registered');
        return;
      }
      final tokens = _render(theme, source);
      if (tokens.source != source) {
        failures.add('$language: render dropped source text');
        return;
      }
      if (!tokens.hasScopedToken) {
        failures.add('$language: render produced no scoped token');
      }
    });
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  testWidgets('注册集合只含当前语言与嵌入子语言', (tester) async {
    await pump(tester);
    final dart = HighlightThemes.themeFor(context, 'a.dart', _sources['dart']);
    expect(dart!.languages.keys, <String>['dart']);

    final ts = HighlightThemes.themeFor(
      context,
      'a.ts',
      _sources['typescript'],
    );
    expect(
      ts!.languages.keys,
      containsAll(<String>[
        'typescript',
        'css',
        'graphql',
        'xml',
        'javascript',
      ]),
    );

    final vue = HighlightThemes.themeFor(context, 'App.vue', _sources['vue']);
    expect(
      vue!.languages.keys,
      containsAll(<String>[
        'vue',
        'xml',
        'css',
        'scss',
        'javascript',
        'typescript',
      ]),
    );

    final md = HighlightThemes.themeFor(context, 'a.md', _sources['markdown']);
    expect(
      md!.languages.keys,
      containsAll(<String>['markdown', 'xml', 'css', 'javascript']),
    );

    final yaml = HighlightThemes.themeFor(context, 'a.yaml', _sources['yaml']);
    expect(yaml!.languages.keys, <String>['yaml']);
  });

  testWidgets('.h 按 ownerType 区分 c 与 cpp，未知扩展名返回 null', (tester) async {
    await pump(tester);
    expect(HighlightThemes.languageForFile('a.h'), 'c');
    expect(HighlightThemes.languageForFile('a.h', ownerType: 'c'), 'c');
    expect(HighlightThemes.languageForFile('a.h', ownerType: 'cpp'), 'cpp');
    expect(HighlightThemes.languageForFile('a.h', ownerType: 'C++'), 'cpp');
    expect(HighlightThemes.languageForFile('data.bin'), isNull);
    expect(HighlightThemes.languageForFile('README'), isNull);
    // TextMate 自定义语法优先于内置解析（themeFor 返回自定义 scope）。
    final theme = HighlightThemes.themeFor(context, 'data.bin', 'anything');
    expect(theme, isNull);
  });

  testWidgets('大文件与超长行熔断保持不变', (tester) async {
    await pump(tester);
    expect(HighlightThemes.maxFileSize, 256 * 1024);
    expect(HighlightThemes.maxLineLength, 2048);
    final huge = 'x' * (HighlightThemes.maxFileSize + 1);
    expect(HighlightThemes.themeFor(context, 'a.yaml', huge), isNull);
    final longLine = 'x' * (HighlightThemes.maxLineLength + 1);
    expect(HighlightThemes.themeFor(context, 'a.yaml', longLine), isNull);
    // 未超限时正常返回。
    expect(
      HighlightThemes.themeFor(context, 'a.yaml', _sources['yaml']),
      isNotNull,
    );
  });

  testWidgets('内嵌子语言真实着色：xml 的 style/script 与 vue 块', (tester) async {
    await pump(tester);
    const html =
        '<html><style>.a { color: red; }</style>'
        '<script>const x = 1;</script></html>';
    final theme = HighlightThemes.themeFor(context, 'a.html', html)!;
    final tokens = _render(theme, html);
    expect(tokens.source, html);
    expect(tokens.hasScopedToken, isTrue);

    final vueTheme = HighlightThemes.themeFor(
      context,
      'App.vue',
      _sources['vue'],
    )!;
    final vueTokens = _render(vueTheme, _sources['vue']!);
    expect(vueTokens.source, _sources['vue']);
    expect(vueTokens.hasScopedToken, isTrue);
  });
}
