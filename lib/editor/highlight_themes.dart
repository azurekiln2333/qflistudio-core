import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:re_editor/re_editor.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/clojure.dart';
import 'package:re_highlight/languages/cmake.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/diff.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/dos.dart';
import 'package:re_highlight/languages/elixir.dart';
import 'package:re_highlight/languages/erlang.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/graphql.dart';
import 'package:re_highlight/languages/groovy.dart';
import 'package:re_highlight/languages/gradle.dart';
import 'package:re_highlight/languages/haskell.dart';
import 'package:re_highlight/languages/ini.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/latex.dart';
import 'package:re_highlight/languages/less.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/makefile.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/nginx.dart';
import 'package:re_highlight/languages/objectivec.dart';
import 'package:re_highlight/languages/perl.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/powershell.dart';
import 'package:re_highlight/languages/properties.dart';
import 'package:re_highlight/languages/protobuf.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/r.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/scala.dart';
import 'package:re_highlight/languages/scss.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/vue.dart';
import 'package:re_highlight/languages/x86asm.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:re_highlight/styles/vs.dart';

import '../store/settings_store.dart';
import 'highlight_import.dart';
import 'textmate_grammar.dart';

abstract final class HighlightThemes {
  static const maxFileSize = 256 * 1024;
  static const maxLineLength = 2048;

  /// Built-in grammars keyed by the canonical re_highlight language key.
  ///
  /// Keys follow highlight.js / builtinAllLanguages exactly: TOML lives under
  /// `ini` (highlight.js merged it), JSON5/JSONC under `json`, and there is no
  /// dedicated TSX grammar, so TSX/ArkTS files use `typescript`. Explicit
  /// imports keep the package size down (no 190-language bundle).
  static final Map<String, Mode> _languages = {
    'bash': langBash,
    'c': langC,
    'clojure': langClojure,
    'cmake': langCmake,
    'cpp': langCpp,
    'csharp': langCsharp,
    'css': langCss,
    'dart': langDart,
    'diff': langDiff,
    'dockerfile': langDockerfile,
    'dos': langDos,
    'elixir': langElixir,
    'erlang': langErlang,
    'go': langGo,
    'graphql': langGraphql,
    'groovy': langGroovy,
    'gradle': langGradle,
    'haskell': langHaskell,
    'ini': langIni,
    'java': langJava,
    'javascript': langJavascript,
    'json': langJson,
    'kotlin': langKotlin,
    'latex': langLatex,
    'less': langLess,
    'lua': langLua,
    'makefile': langMakefile,
    'markdown': langMarkdown,
    'nginx': langNginx,
    'objectivec': langObjectivec,
    'perl': langPerl,
    'php': langPhp,
    'powershell': langPowershell,
    'properties': langProperties,
    'protobuf': langProtobuf,
    'python': langPython,
    'r': langR,
    'ruby': langRuby,
    'rust': langRust,
    'scala': langScala,
    'scss': langScss,
    'sql': langSql,
    'swift': langSwift,
    'typescript': langTypescript,
    'vue': langVue,
    'x86asm': langX86Asm,
    'xml': _htmlMode(),
    'yaml': langYaml,
  };

  /// Embedded grammars each language can reach through subLanguage. The theme
  /// registers the closure so an embedded block never hits a missing key.
  static const _subLanguages = <String, List<String>>{
    'javascript': ['css', 'graphql', 'xml'],
    'typescript': ['css', 'graphql', 'xml'],
    'xml': ['css', 'javascript'],
    'markdown': ['xml'],
    'vue': ['xml', 'css', 'scss', 'javascript', 'typescript'],
  };

  /// 扩展名 → 语言 key（小写，含前导点）。.h 走 ownerType 消歧，不在这里。
  static const _extToLang = {
    '.dart': 'dart',
    '.java': 'java',
    '.kt': 'kotlin',
    '.kts': 'kotlin',
    '.py': 'python',
    '.pyw': 'python',
    '.pyi': 'python',
    '.c': 'c',
    '.cpp': 'cpp',
    '.hpp': 'cpp',
    '.cc': 'cpp',
    '.cxx': 'cpp',
    '.hh': 'cpp',
    '.hxx': 'cpp',
    '.inl': 'cpp',
    '.cu': 'cpp',
    '.cuh': 'cpp',
    '.js': 'javascript',
    '.mjs': 'javascript',
    '.cjs': 'javascript',
    '.jsx': 'javascript',
    '.ts': 'typescript',
    '.mts': 'typescript',
    '.cts': 'typescript',
    '.tsx': 'typescript',
    '.ets': 'typescript',
    '.rs': 'rust',
    '.go': 'go',
    '.lua': 'lua',
    '.cs': 'csharp',
    '.php': 'php',
    '.phtml': 'php',
    '.rb': 'ruby',
    '.rake': 'ruby',
    '.gemspec': 'ruby',
    '.swift': 'swift',
    '.m': 'objectivec',
    '.mm': 'objectivec',
    '.sh': 'bash',
    '.bash': 'bash',
    '.zsh': 'bash',
    '.fish': 'bash',
    '.ps1': 'powershell',
    '.psm1': 'powershell',
    '.psd1': 'powershell',
    '.bat': 'dos',
    '.cmd': 'dos',
    '.sql': 'sql',
    '.graphql': 'graphql',
    '.gql': 'graphql',
    '.proto': 'protobuf',
    '.css': 'css',
    '.scss': 'scss',
    '.less': 'less',
    '.html': 'xml',
    '.htm': 'xml',
    '.xhtml': 'xml',
    '.xml': 'xml',
    '.svg': 'xml',
    '.plist': 'xml',
    '.xaml': 'xml',
    '.csproj': 'xml',
    '.props': 'xml',
    '.targets': 'xml',
    '.vue': 'vue',
    '.svelte': 'xml',
    '.astro': 'xml',
    '.jsp': 'xml',
    '.groovy': 'groovy',
    '.gradle': 'gradle',
    '.scala': 'scala',
    '.pl': 'perl',
    '.pm': 'perl',
    '.r': 'r',
    '.ex': 'elixir',
    '.exs': 'elixir',
    '.erl': 'erlang',
    '.hs': 'haskell',
    '.clj': 'clojure',
    '.cljs': 'clojure',
    '.tex': 'latex',
    '.asm': 'x86asm',
    '.s': 'x86asm',
    '.yaml': 'yaml',
    '.yml': 'yaml',
    '.json': 'json',
    '.json5': 'json',
    '.jsonc': 'json',
    '.arb': 'json',
    '.jsonl': 'json',
    '.code-workspace': 'json',
    '.ini': 'ini',
    '.toml': 'ini',
    '.cfg': 'ini',
    '.conf': 'ini',
    '.properties': 'properties',
    '.env': 'ini',
    '.dockerfile': 'dockerfile',
    '.mk': 'makefile',
    '.mak': 'makefile',
    '.cmake': 'cmake',
    '.nginx': 'nginx',
    '.diff': 'diff',
    '.patch': 'diff',
    '.md': 'markdown',
    '.markdown': 'markdown',
    '.mdx': 'markdown',
  };

  /// 精确文件名（含无后缀名与点文件）→ 语言 key，匹配时忽略大小写。
  static const _fileToLang = {
    'dockerfile': 'dockerfile',
    'makefile': 'makefile',
    'gnumakefile': 'makefile',
    'justfile': 'makefile',
    'cmakelists.txt': 'cmake',
    'nginx.conf': 'nginx',
    'gemfile': 'ruby',
    'rakefile': 'ruby',
    'podfile': 'ruby',
    'fastfile': 'ruby',
    'vagrantfile': 'ruby',
    'jenkinsfile': 'groovy',
    '.bashrc': 'bash',
    '.bash_profile': 'bash',
    '.zshrc': 'bash',
    '.profile': 'bash',
    '.eslintrc': 'json',
    '.prettierrc': 'json',
    '.babelrc': 'json',
    '.swcrc': 'json',
    '.env': 'ini',
    '.editorconfig': 'ini',
    '.gitconfig': 'ini',
    '.npmrc': 'ini',
    '.yarnrc': 'ini',
    '.gitignore': 'ini',
    '.dockerignore': 'ini',
    '.gitattributes': 'ini',
  };

  /// 文件名前缀 → 语言 key（忽略大小写）。覆盖 Dockerfile.*（如
  /// Dockerfile.dev）与 .env.*（如 .env.example）两个家族。
  static const _filePrefixToLang = {
    'dockerfile.': 'dockerfile',
    '.env.': 'ini',
  };

  static const tokenLabels = {
    'keyword': '关键字',
    'string': '字符串',
    'comment': '注释',
    'number': '数字',
    'title': '函数与类型',
    'tag': 'HTML 标签',
    'name': '标签名称',
    'attr': 'HTML 属性',
    'attribute': 'CSS 属性',
    'selector-class': 'CSS 类选择器',
    'selector-tag': 'CSS 标签选择器',
  };

  static const _tokenScopes = {
    'keyword': 'keyword.control',
    'string': 'string.quoted',
    'comment': 'comment.line',
    'number': 'constant.numeric',
    'literal': 'constant.language',
    'title': 'entity.name.function',
    'type': 'entity.name.type',
    'built_in': 'support.function',
    'tag': 'entity.name.tag',
    'name': 'entity.name.tag',
    'attr': 'entity.other.attribute-name',
    'attribute': 'support.type.property-name',
    'selector-class': 'entity.other.attribute-name.class.css',
    'selector-id': 'entity.other.attribute-name.id.css',
    'selector-tag': 'entity.name.tag.css',
    'selector-pseudo': 'entity.other.attribute-name.pseudo-class.css',
    'variable': 'variable.other',
    'params': 'variable.parameter',
    'meta': 'meta.preprocessor',
    'regexp': 'string.regexp',
  };

  static SettingsStore? _cachedSettings;
  static int _cachedRevision = -1;
  static Brightness? _cachedBrightness;
  static final Map<String, CodeHighlightTheme> _cache = {};

  static Mode _htmlMode() {
    // XML 自带的 <style>/<script> 使用自动识别列表。已知语言直接指定，
    // 同时注册两个嵌入语法，避免缺失 CSS/JS 或重复猜测整个片段。
    final mode = langXml.copyWith();
    mode.contains = [
      for (final item in (langXml.contains as List<Mode>))
        if (item.starts?.subLanguage is List &&
            (item.starts!.subLanguage as List).contains('css'))
          item.copyWith(
            Mode(starts: item.starts!.copyWith(Mode(subLanguage: 'css'))),
          )
        else if (item.starts?.subLanguage is List &&
            (item.starts!.subLanguage as List).contains('javascript'))
          item.copyWith(
            Mode(
              starts: item.starts!.copyWith(Mode(subLanguage: 'javascript')),
            ),
          )
        else
          item,
    ];
    return mode;
  }

  static Map<String, TextStyle> paletteFor(
    BuildContext context,
    SettingsStore? settings,
  ) {
    final choice = settings?.highlightTheme ?? 'system';
    final dark =
        choice == 'dark' ||
        (choice != 'light' && Theme.of(context).brightness == Brightness.dark);
    final palette = <String, TextStyle>{...(dark ? githubDarkTheme : vsTheme)};
    final imported = choice == 'custom'
        ? settings?.importedHighlightTheme
        : null;
    if (imported != null) {
      for (final entry in _tokenScopes.entries) {
        palette[entry.key] = imported.styleFor(
          entry.value,
          palette[entry.key] ?? const TextStyle(),
        );
      }
      palette['root'] = (palette['root'] ?? const TextStyle()).copyWith(
        color: _color(imported.editorColors['editor.foreground']),
        backgroundColor: _color(imported.editorColors['editor.background']),
      );
    }
    for (final entry
        in settings?.highlightColors.entries ?? <MapEntry<String, String>>[]) {
      palette[entry.key] = (palette[entry.key] ?? const TextStyle()).copyWith(
        color: parseHighlightColor(entry.value),
      );
    }
    return palette;
  }

  /// Returns true when the resolved syntax palette matches the active app
  /// surface brightness and does not specify a custom `editor.background`.
  static bool matchesAppSurface(BuildContext context, SettingsStore? settings) {
    final choice = settings?.highlightTheme ?? 'system';
    if (choice == 'system') return true;
    if (choice == 'light') {
      return Theme.of(context).brightness == Brightness.light;
    }
    if (choice == 'dark') {
      return Theme.of(context).brightness == Brightness.dark;
    }
    if (choice == 'custom') {
      return settings == null ||
          editorColor(settings, 'editor.background') == null;
    }
    return true;
  }

  static Color? editorColor(SettingsStore settings, String key) {
    if (settings.highlightTheme != 'custom') return null;
    return _color(settings.importedHighlightTheme?.editorColors[key]);
  }

  static Color? _color(String? value) =>
      value == null ? null : parseHighlightColor(value);

  /// 内容只用于独立预览的限制检查。编辑器传 null，由 worker 检查 CodeLines，
  /// 避免在 UI build 中重复拼接整份源码。
  /// [ownerType] is the file owner's project type, including for foreign tabs.
  /// It disambiguates .h only; explicit extensions and custom grammars win.
  static CodeHighlightTheme? themeFor(
    BuildContext context,
    String fileName,
    String? content, {
    SettingsStore? settings,
    String ownerType = '',
  }) {
    if (settings?.syntaxHighlighting == false) return null;
    if (content != null &&
        (content.length > maxFileSize || _hasLongLine(content))) {
      return null;
    }
    final brightness = Theme.of(context).brightness;
    final revision = settings?.highlightRevision ?? 0;
    if (!identical(settings, _cachedSettings) ||
        _cachedRevision != revision ||
        _cachedBrightness != brightness) {
      _cache.clear();
      _cachedSettings = settings;
      _cachedRevision = revision;
      _cachedBrightness = brightness;
    }
    TextMateGrammar? grammar;
    if (settings?.textMateEnabled == true) {
      for (final candidate in settings!.customGrammars) {
        if (candidate.matchesFile(fileName)) {
          grammar = candidate;
          break;
        }
      }
    }
    final language =
        grammar?.scopeName ?? languageForFile(fileName, ownerType: ownerType);
    if (language == null) return null;
    final cacheKey = grammar == null ? language : 'tm:$language';
    if (_cache[cacheKey] case final cached?) return cached;
    final palette = paletteFor(context, settings);
    final modes = <String, CodeHighlightThemeMode>{};
    void register(String key, Mode mode) {
      modes[key] = CodeHighlightThemeMode(
        mode: mode,
        maxSize: maxFileSize,
        maxLineLength: maxLineLength,
      );
    }

    if (grammar != null) {
      register(language, grammar.mode);
      for (final entry in grammar.scopes.entries) {
        final token = _tokenForScope(entry.value);
        var style = palette[token] ?? palette['root'] ?? const TextStyle();
        if (settings!.highlightTheme == 'custom') {
          style = settings.importedHighlightTheme!.styleFor(entry.value, style);
        }
        // 手动调色优先于导入配色。
        final override = settings.highlightColors[token];
        if (override != null) {
          style = style.copyWith(color: parseHighlightColor(override));
        }
        palette[entry.key] = style.copyWith(
          backgroundColor: Colors.transparent,
        );
      }
    } else {
      // 只注册当前语言及其嵌入子语言（闭包），每个打开的文件保持最小的
      // 语法集合，高亮性能零退化。
      _registerLanguageClosure(language, register);
    }
    return _cache[cacheKey] = CodeHighlightTheme(
      languages: modes,
      language: language,
      theme: palette,
    );
  }

  /// Resolves the re_highlight language key for [fileName], or null when no
  /// built-in grammar matches. [ownerType] disambiguates `.h` only (C vs
  /// C++); explicit extensions and custom grammars win.
  ///
  /// Order: exact file name / extensionless dotfile (case-insensitive) →
  /// file-name prefix (Dockerfile.*, .env.*) → extension.
  static String? languageForFile(String fileName, {String ownerType = ''}) {
    final base = p.basename(fileName).toLowerCase();
    final byName = _fileToLang[base];
    if (byName != null) return byName;
    for (final entry in _filePrefixToLang.entries) {
      if (base.startsWith(entry.key)) return entry.value;
    }
    final extension = p.extension(base).toLowerCase();
    if (extension == '.h') {
      final owner = ownerType.trim().toLowerCase();
      return (owner == 'cpp' || owner == 'c++') ? 'cpp' : 'c';
    }
    return _extToLang[extension];
  }

  /// Registers [language] plus every embedded grammar it can reach, so a
  /// subLanguage reference never resolves to a missing key.
  static void _registerLanguageClosure(
    String language,
    void Function(String key, Mode mode) register,
  ) {
    final seen = <String>{};
    void visit(String key) {
      if (!seen.add(key)) return;
      final mode = _languages[key];
      if (mode == null) return;
      register(key, mode);
      for (final sub in _subLanguages[key] ?? const <String>[]) {
        visit(sub);
      }
    }

    visit(language);
  }

  static String _tokenForScope(String scope) {
    if (scope.startsWith('comment')) return 'comment';
    if (scope.startsWith('string')) return 'string';
    if (scope.startsWith('constant.numeric')) return 'number';
    if (scope.startsWith('constant')) return 'literal';
    if (scope.startsWith('keyword') || scope.startsWith('storage')) {
      return 'keyword';
    }
    if (scope.startsWith('entity.name.tag')) return 'name';
    if (scope.startsWith('entity.other.attribute-name')) return 'attr';
    if (scope.startsWith('entity.name')) return 'title';
    if (scope.startsWith('support.type.property-name')) return 'attribute';
    if (scope.startsWith('support')) return 'built_in';
    if (scope.startsWith('variable')) return 'variable';
    return 'root';
  }

  static bool _hasLongLine(String content) {
    var start = 0;
    for (var index = 0; index < content.length; index++) {
      if (content.codeUnitAt(index) == 10) start = index + 1;
      if (index - start >= maxLineLength) return true;
    }
    return false;
  }
}
