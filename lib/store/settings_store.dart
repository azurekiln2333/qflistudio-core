import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../services/app_paths.dart';
import '../services/ai_service.dart';
import '../editor/highlight_import.dart';
import '../editor/textmate_grammar.dart';
import '../editor/editor_fonts.dart';
import '../network/doh_config.dart';
import '../network/doh_http_overrides.dart';
import '../theme/qfli_glass_preference.dart';

ImportedHighlightTheme _parseHighlightTheme(
  ({String source, String name}) input,
) => ImportedHighlightTheme.parse(input.source, name: input.name);

TextMateGrammar _parseTextMateGrammar(
  ({String source, String? fileTypes}) input,
) => TextMateGrammar.parse(input.source, fileTypes: input.fileTypes);

({ImportedHighlightTheme? theme, List<TextMateGrammar> grammars})
_restoreHighlightImports(Map<String, dynamic> data) {
  ImportedHighlightTheme? theme;
  final savedTheme = data['importedHighlightTheme'];
  if (savedTheme is Map && savedTheme['source'] is String) {
    try {
      theme = ImportedHighlightTheme.parse(
        savedTheme['source'] as String,
        name: savedTheme['name'] as String? ?? '自定义配色',
      );
    } catch (_) {
      // 损坏的导入配置退回内置配色。
    }
  }
  final grammars = <TextMateGrammar>[];
  final savedGrammars = data['textMateGrammars'];
  if (savedGrammars is List) {
    for (final saved in savedGrammars.take(12)) {
      if (saved is! Map || saved['source'] is! String) continue;
      try {
        grammars.add(
          TextMateGrammar.parse(
            saved['source'] as String,
            fileTypes: saved['fileTypes'] as String?,
          ),
        );
      } catch (_) {
        // 一份语法失败不影响其他语法。
      }
    }
  }
  return (theme: theme, grammars: grammars);
}

/// 应用设置（settings.json），设置页修改后立即持久化。
class SettingsStore extends ChangeNotifier {
  SettingsStore({File? storageFile}) : _storageOverride = storageFile;

  final File? _storageOverride;
  File? _storage;
  bool _loaded = false;
  Future<void>? _writes;

  /// 编辑器代码鸟瞰图可见。
  bool minimap = true;

  /// 编辑器顶部的打开文件标签栏可见。
  bool showEditorTabs = true;

  /// 平板与桌面工作台显示符号栏。手机不读这个开关，始终显示。
  bool largeScreenSymbolBar = false;

  /// 界面缩放倍数，范围见 [minUiScale] 与 [maxUiScale]。
  double uiScale = 1.0;

  static const double minUiScale = 0.5;
  static const double maxUiScale = 2.0;

  /// 自动保存：每次内容修改后立即排队写盘，覆盖前备份上一版本。
  bool autoSave = false;

  String editorFont = EditorFonts.defaultFont;
  double editorFontSize = EditorFonts.defaultSize;
  double editorLineHeight = 1.4;
  bool editorBold = true;
  bool editorItalic = false;

  TextStyle get editorTextStyle => EditorFonts.style(
    font: editorFont,
    size: editorFontSize,
    height: editorLineHeight,
    bold: editorBold,
    italic: editorItalic,
  );

  /// 外观主题：system / light / dark。
  String themeMode = 'system';

  /// 玻璃效果：auto / on / off，默认 auto。
  ///
  /// auto 跟随系统能力与无障碍开关，HarmonyOS 上按关处理；on 强制开；
  /// off 任何设备都用纯色。取值与 `QfliGlassPreference` 的 name 一一对应。
  String glassPreference = 'auto';

  /// 减弱动态效果，默认关。
  ///
  /// 与系统的「减弱动态效果」开关并列：系统开关走 `MediaQuery.disableAnimationsOf`，
  /// 这个开关是应用内的同效设置。开启后所有动效按 `QfliMotion.tap` 淡入淡出处理，
  /// 并且玻璃强制纯色（见 [effectiveGlassPreference]）。
  bool reduceMotion = false;

  /// 动效是否处于减弱状态：应用内开关或系统开关任一成立。
  ///
  /// 系统侧由 `MediaQuery.disableAnimationsOf` 在各 widget 处读取，
  /// 这里只汇总应用内开关。玻璃启用判定不读系统减弱动态——模糊本身
  /// 不是动效——但应用内「减弱动态效果」会同时强制纯色，避免磨砂背景
  /// 下的内容淡入淡出显得粘滞。
  bool get motionReduced => reduceMotion;

  /// 实际生效的玻璃偏好。
  ///
  /// 减弱动态效果开启时强制 [QfliGlassPreference.off]，否则跟随
  /// [glassPreference] 存储值。系统的「降低透明度」「高对比度」
  /// 不在此合并——它们由 `QfliGlassEnabledBuilder` / `resolveQfliGlassEnabled`
  /// 在 widget 层合并，本 getter 只管应用内设置。
  QfliGlassPreference get effectiveGlassPreference {
    if (motionReduced) return QfliGlassPreference.off;
    return QfliGlassPreference.values.byName(glassPreference);
  }

  bool syntaxHighlighting = true;
  bool textMateEnabled = true;
  String highlightTheme = 'system';
  Map<String, String> highlightColors = {};
  ImportedHighlightTheme? importedHighlightTheme;
  List<TextMateGrammar> customGrammars = [];
  int highlightRevision = 0;

  ThemeMode get themeModeValue => switch (themeMode) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  /// 新建文件对话框的自定义后缀（含点，如 ".md"）。
  List<String> customFileExts = [];

  /// 备份总开关：关闭后自动保存/同步不再生成历史版本备份。
  bool backupEnabled = true;

  /// 快捷符号栏：语言 → 空格分隔的符号串（用户自定义后覆盖默认）。
  Map<String, String> symbolBars = {};

  /// 电脑工作台左右栏用户拖过的宽度。读出后由 DesktopPaneLayout 按当前窗口
  /// 重新限一遍。默认与 Breakpoints 的默认值一致。
  double paneSidebarWidth = 208;
  double paneSideStackWidth = 292;

  /// AI 接口（OpenAI 兼容）：地址 / 密钥 / 模型。
  String aiBaseUrl = '';
  String aiApiKey = '';
  String aiModel = '';

  /// AI 接口协议：chat / responses / messages。
  ///
  /// 旧设置文件没有这个字段，读取时回落到 [AiProtocol.chat]，
  /// 与引入本字段前的行为一致，无需破坏性迁移。
  AiProtocol aiProtocol = AiProtocol.chat;

  /// 直连时是否请求思考过程。只影响 Responses 与 Messages 协议的请求字段。
  ///
  /// 默认关闭：不支持思考的模型收到思考参数会返回 400。
  /// 旧设置文件没有这个字段，按 false 读取。
  bool aiThinking = false;

  /// 上次桌面窗口的位置与大小（逻辑像素）。下次打开时落回屏幕内。
  double? windowLeft;
  double? windowTop;
  double? windowWidth;
  double? windowHeight;

  /// 全局 DoH (DNS-over-HTTPS) DNS 配置，默认启用并预置可靠节点。
  DohConfig dohConfig = DohConfig.defaults();
  int _customDohCounter = 0;

  bool get loaded => _loaded;

  Future<void> load() async {
    try {
      _storage = _storageOverride ?? await _resolveStorage();
      if (await _storage!.exists()) {
        final data = jsonDecode(await _storage!.readAsString());
        if (data is Map) {
          minimap = data['minimap'] as bool? ?? minimap;
          showEditorTabs = data['showEditorTabs'] as bool? ?? showEditorTabs;
          largeScreenSymbolBar =
              data['largeScreenSymbolBar'] as bool? ?? largeScreenSymbolBar;
          final scale = data['uiScale'];
          if (scale is num && scale.isFinite) {
            uiScale = scale.toDouble().clamp(minUiScale, maxUiScale);
          }
          autoSave = data['autoSave'] as bool? ?? autoSave;
          final font = data['editorFont'] == 'systemMono'
              ? EditorFonts.defaultFont
              : data['editorFont'];
          if (font is String && EditorFonts.choices.containsKey(font)) {
            editorFont = font;
          }
          final size = data['editorFontSize'];
          if (size is num && size.isFinite) {
            editorFontSize = size.toDouble().clamp(
              EditorFonts.minSize,
              EditorFonts.maxSize,
            );
          }
          final height = data['editorLineHeight'];
          if (height is num && height.isFinite) {
            editorLineHeight = height.toDouble().clamp(1.0, 2.0);
          }
          editorBold = data['editorBoldDefaultVersion'] == 1
              ? data['editorBold'] as bool? ?? true
              : true;
          editorItalic = data['editorItalic'] as bool? ?? false;
          themeMode = data['themeMode'] as String? ?? themeMode;
          final glass = data['glassPreference'];
          if (glass is String && const {'auto', 'on', 'off'}.contains(glass)) {
            glassPreference = glass;
          }
          reduceMotion = data['reduceMotion'] == true;
          syntaxHighlighting = data['syntaxHighlighting'] as bool? ?? true;
          textMateEnabled = data['textMateEnabled'] as bool? ?? true;
          final selectedTheme = data['highlightTheme'];
          if (['system', 'light', 'dark', 'custom'].contains(selectedTheme)) {
            highlightTheme = selectedTheme as String;
          }
          final colors = data['highlightColors'];
          if (colors is Map) {
            for (final entry in colors.entries) {
              if (entry.key is! String || entry.value is! String) continue;
              try {
                parseHighlightColor(entry.value as String);
                highlightColors[entry.key as String] = entry.value as String;
              } on FormatException {
                // 单个无效颜色不影响其他设置。
              }
            }
          }
          if (data['importedHighlightTheme'] is Map ||
              (data['textMateGrammars'] is List &&
                  (data['textMateGrammars'] as List).isNotEmpty)) {
            final imported = await compute(
              _restoreHighlightImports,
              Map<String, dynamic>.from(data),
            );
            importedHighlightTheme = imported.theme;
            customGrammars = imported.grammars;
          }
          if (highlightTheme == 'custom' && importedHighlightTheme == null) {
            highlightTheme = 'system';
          }
          highlightRevision++;
          aiBaseUrl = data['aiBaseUrl'] as String? ?? aiBaseUrl;
          aiApiKey = data['aiApiKey'] as String? ?? aiApiKey;
          aiModel = data['aiModel'] as String? ?? aiModel;
          aiProtocol = AiProtocol.parse(data['aiProtocol'] as String?);
          aiThinking = data['aiThinking'] == true;
          windowLeft = (data['windowLeft'] as num?)?.toDouble();
          windowTop = (data['windowTop'] as num?)?.toDouble();
          windowWidth = (data['windowWidth'] as num?)?.toDouble();
          windowHeight = (data['windowHeight'] as num?)?.toDouble();
          customFileExts = [
            for (final e in (data['customFileExts'] as List? ?? []))
              e as String,
          ];
          backupEnabled = data['backupEnabled'] as bool? ?? backupEnabled;
          final paneSidebar = data['paneSidebarWidth'];
          if (paneSidebar is num && paneSidebar.isFinite) {
            paneSidebarWidth = paneSidebar.toDouble();
          }
          final paneSideStack = data['paneSideStackWidth'];
          if (paneSideStack is num && paneSideStack.isFinite) {
            paneSideStackWidth = paneSideStack.toDouble();
          }
          if (data['symbolBars'] is Map) {
            symbolBars = Map<String, String>.from(
              (data['symbolBars'] as Map).map(
                (k, v) => MapEntry(k as String, v as String),
              ),
            );
          }
          if (data['dohConfig'] is Map) {
            dohConfig = DohConfig.fromJson(data['dohConfig']);
          }
        }
      }
    } catch (_) {
      // 配置损坏时用默认值。
    }
    _loaded = true;
    GlobalDohManager.instance.applyConfig(dohConfig);
    notifyListeners();
  }

  Future<File> _resolveStorage() async {
    final base = await AppPaths.storageDirectory();
    if (base == null) throw const FileSystemException('未找到可写的存储目录');
    return File(p.join(base, 'settings.json'));
  }

  Future<void> _persist() {
    final file = _storage;
    if (file == null) return Future.value();
    final encoded = const JsonEncoder.withIndent('  ').convert({
      'version': 1,
      'minimap': minimap,
      'showEditorTabs': showEditorTabs,
      'largeScreenSymbolBar': largeScreenSymbolBar,
      'uiScale': uiScale,
      'autoSave': autoSave,
      'editorFont': editorFont,
      'editorFontSize': editorFontSize,
      'editorLineHeight': editorLineHeight,
      'editorBold': editorBold,
      'editorBoldDefaultVersion': 1,
      'editorItalic': editorItalic,
      'themeMode': themeMode,
      'glassPreference': glassPreference,
      'reduceMotion': reduceMotion,
      'syntaxHighlighting': syntaxHighlighting,
      'textMateEnabled': textMateEnabled,
      'highlightTheme': highlightTheme,
      'highlightColors': highlightColors,
      if (importedHighlightTheme case final imported?)
        'importedHighlightTheme': {
          'name': imported.name,
          'source': imported.source,
        },
      'textMateGrammars': [
        for (final grammar in customGrammars)
          {'source': grammar.source, 'fileTypes': grammar.fileTypes.join(',')},
      ],
      'aiBaseUrl': aiBaseUrl,
      'aiApiKey': aiApiKey,
      'aiModel': aiModel,
      'aiProtocol': aiProtocol.id,
      'aiThinking': aiThinking,
      if (windowLeft != null) 'windowLeft': windowLeft,
      if (windowTop != null) 'windowTop': windowTop,
      if (windowWidth != null) 'windowWidth': windowWidth,
      if (windowHeight != null) 'windowHeight': windowHeight,
      'customFileExts': customFileExts,
      'backupEnabled': backupEnabled,
      'symbolBars': symbolBars,
      'paneSidebarWidth': paneSidebarWidth,
      'paneSideStackWidth': paneSideStackWidth,
      'dohConfig': dohConfig.toJson(),
    });
    Future<void> write() async {
      await file.parent.create(recursive: true);
      await file.writeAsString(encoded);
    }

    final previous = _writes;
    return _writes = previous == null
        ? write()
        : previous.catchError((Object _) {}).then((_) => write());
  }

  Future<void> _highlightChanged() {
    highlightRevision++;
    notifyListeners();
    return _persist();
  }

  Future<void> setSyntaxHighlighting(bool value) {
    syntaxHighlighting = value;
    return _highlightChanged();
  }

  Future<void> setTextMateEnabled(bool value) {
    textMateEnabled = value;
    return _highlightChanged();
  }

  Future<void> setHighlightTheme(String value) {
    if (!['system', 'light', 'dark', 'custom'].contains(value) ||
        (value == 'custom' && importedHighlightTheme == null)) {
      throw ArgumentError.value(value, 'value', '无效的高亮主题');
    }
    highlightTheme = value;
    return _highlightChanged();
  }

  Future<void> setHighlightColor(String token, String? color) {
    if (color == null || color.trim().isEmpty) {
      highlightColors = {...highlightColors}..remove(token);
    } else {
      parseHighlightColor(color);
      highlightColors = {...highlightColors, token: color.trim()};
    }
    return _highlightChanged();
  }

  Future<void> resetHighlightColors() {
    highlightColors = {};
    return _highlightChanged();
  }

  Future<String> importHighlightTheme(
    String source, {
    String name = '自定义配色',
  }) async {
    final imported = await compute(_parseHighlightTheme, (
      source: source,
      name: name,
    ));
    importedHighlightTheme = imported;
    highlightTheme = 'custom';
    await _highlightChanged();
    return imported.name;
  }

  Future<void> removeHighlightTheme() {
    importedHighlightTheme = null;
    if (highlightTheme == 'custom') highlightTheme = 'system';
    return _highlightChanged();
  }

  Future<String> importTextMateGrammar(
    String source, {
    String? fileTypes,
  }) async {
    final grammar = await compute(_parseTextMateGrammar, (
      source: source,
      fileTypes: fileTypes,
    ));
    if (customGrammars.length >= 12 &&
        !customGrammars.any((item) => item.scopeName == grammar.scopeName)) {
      throw const FormatException('最多导入 12 份语法，请先移除不再使用的语法');
    }
    customGrammars = [
      grammar,
      ...customGrammars.where((item) => item.scopeName != grammar.scopeName),
    ];
    textMateEnabled = true;
    await _highlightChanged();
    return grammar.name;
  }

  Future<void> removeTextMateGrammar(String scopeName) {
    customGrammars = customGrammars
        .where((item) => item.scopeName != scopeName)
        .toList();
    return _highlightChanged();
  }

  Future<void> setThemeMode(String value) async {
    if (themeMode == value) return;
    themeMode = value;
    await _persist();
    notifyListeners();
  }

  /// 设置玻璃效果偏好。只接受 auto / on / off。
  Future<void> setGlassPreference(String value) async {
    if (!const {'auto', 'on', 'off'}.contains(value)) {
      throw ArgumentError.value(value, 'value', '无效的玻璃效果偏好');
    }
    if (glassPreference == value) return;
    glassPreference = value;
    await _persist();
    notifyListeners();
  }

  /// 设置应用内「减弱动态效果」开关。
  ///
  /// 开启后玻璃强制纯色，动效时长在 widget 层按 `QfliMotion.tap`
  /// 淡入淡出处理（与系统「减弱动态效果」同效，见 design.md 动效表）。
  Future<void> setReduceMotion(bool value) async {
    if (reduceMotion == value) return;
    reduceMotion = value;
    await _persist();
    notifyListeners();
  }

  Future<void> addCustomFileExt(String ext) async {
    var normalized = ext.trim();
    if (!normalized.startsWith('.')) normalized = '.$normalized';
    if (normalized.length < 2) return;
    if (customFileExts.contains(normalized)) return;
    customFileExts = [normalized, ...customFileExts];
    await _persist();
    notifyListeners();
  }

  Future<void> setBackupEnabled(bool value) async {
    if (backupEnabled == value) return;
    backupEnabled = value;
    await _persist();
    notifyListeners();
  }

  Future<void> setSymbolBar(String language, String tokens) async {
    symbolBars = {...symbolBars, language: tokens};
    await _persist();
    notifyListeners();
  }

  /// 存左右栏用户拖过的宽度。null 的一边不动。限宽在 DesktopPaneLayout。
  Future<void> setPaneWidths({double? sidebar, double? sideStack}) async {
    if ((sidebar == null || sidebar == paneSidebarWidth) &&
        (sideStack == null || sideStack == paneSideStackWidth)) {
      return;
    }
    if (sidebar != null && sidebar.isFinite) paneSidebarWidth = sidebar;
    if (sideStack != null && sideStack.isFinite) {
      paneSideStackWidth = sideStack;
    }
    notifyListeners();
    await _persist();
  }

  Future<void> saveAi({
    required String baseUrl,
    required String apiKey,
    required String model,
    AiProtocol? protocol,
  }) async {
    aiBaseUrl = baseUrl;
    aiApiKey = apiKey;
    aiModel = model;
    aiProtocol = protocol ?? aiProtocol;
    await _persist();
    notifyListeners();
  }

  Future<void> setAiThinking(bool value) async {
    if (aiThinking == value) return;
    aiThinking = value;
    await _persist();
    notifyListeners();
  }

  /// 记住上次桌面窗口的位置与大小，下次打开时落回屏幕内。
  Future<void> setWindowPlacement({
    double? left,
    double? top,
    double? width,
    double? height,
  }) async {
    windowLeft = left;
    windowTop = top;
    windowWidth = width;
    windowHeight = height;
    await _persist();
  }

  Future<void> setLargeScreenSymbolBar(bool value) async {
    if (largeScreenSymbolBar == value) return;
    largeScreenSymbolBar = value;
    notifyListeners();
    await _persist();
  }

  /// 设置界面缩放。超出范围的值收进范围，按 0.1 取整，避免累加误差。
  Future<void> setUiScale(double value) async {
    if (!value.isFinite) return;
    final next = ((value.clamp(minUiScale, maxUiScale)) * 10).round() / 10;
    if (uiScale == next) return;
    uiScale = next;
    notifyListeners();
    await _persist();
  }

  Future<void> setMinimap(bool value) async {
    if (minimap == value) return;
    minimap = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setEditorFont({
    String? font,
    double? size,
    double? height,
    bool? bold,
    bool? italic,
  }) async {
    if (font != null && !EditorFonts.choices.containsKey(font)) {
      throw ArgumentError.value(font, 'font', '无效的编辑器字体');
    }
    if ((size != null && !size.isFinite) ||
        (height != null && !height.isFinite)) {
      throw ArgumentError('字号和行高必须为有限数值');
    }
    final nextFont = font ?? editorFont;
    final nextSize = (size ?? editorFontSize).clamp(
      EditorFonts.minSize,
      EditorFonts.maxSize,
    );
    final nextHeight = (height ?? editorLineHeight).clamp(1.0, 2.0);
    final nextBold = bold ?? editorBold;
    final nextItalic = italic ?? editorItalic;
    if (nextFont == editorFont &&
        nextSize == editorFontSize &&
        nextHeight == editorLineHeight &&
        nextBold == editorBold &&
        nextItalic == editorItalic) {
      return;
    }
    editorFont = nextFont;
    editorFontSize = nextSize;
    editorLineHeight = nextHeight;
    editorBold = nextBold;
    editorItalic = nextItalic;
    notifyListeners();
    await _persist();
  }

  Future<void> setShowEditorTabs(bool value) async {
    if (showEditorTabs == value) return;
    showEditorTabs = value;
    notifyListeners();
    await _persist();
  }

  Future<void> setAutoSave(bool value) async {
    if (autoSave == value) return;
    autoSave = value;
    notifyListeners();
    await _persist();
  }

  Future<void> _applyDohConfig(DohConfig next) async {
    if (dohConfig == next) return;
    dohConfig = next;
    GlobalDohManager.instance.applyConfig(dohConfig);
    notifyListeners();
    await _persist();
  }

  /// 全局启用或关闭 DoH DNS。
  Future<void> setDohEnabled(bool value) {
    return _applyDohConfig(dohConfig.copyWith(enabled: value));
  }

  /// 切换当前选中的 DoH 主节点。若目标节点处于停用状态，会自动一并启用。
  Future<void> selectDohEndpoint(String id) async {
    final index = dohConfig.endpoints.indexWhere((e) => e.id == id);
    if (index < 0) {
      throw ArgumentError.value(id, 'id', '未找到指定的 DoH 节点');
    }
    final nextEndpoints = <DohEndpoint>[
      for (final endpoint in dohConfig.endpoints)
        endpoint.id == id && !endpoint.enabled
            ? endpoint.copyWith(enabled: true)
            : endpoint,
    ];
    await _applyDohConfig(
      dohConfig.copyWith(selectedId: id, endpoints: nextEndpoints),
    );
  }

  /// 切换单个 DoH 节点的启用状态（用于控制是否参与解析与自动回退）。
  ///
  /// 至少保留 1 个启用节点；若尝试关闭最后一个启用节点，返回 `false` 且不做变更。
  Future<bool> setDohEndpointEnabled(String id, bool enabled) async {
    final index = dohConfig.endpoints.indexWhere((e) => e.id == id);
    if (index < 0) return false;
    final current = dohConfig.endpoints[index];
    if (current.enabled == enabled) return true;

    if (!enabled) {
      final remainingEnabled = dohConfig.endpoints
          .where((e) => e.id != id && e.enabled)
          .toList();
      if (remainingEnabled.isEmpty) {
        return false;
      }
    }

    final nextEndpoints = <DohEndpoint>[
      for (final endpoint in dohConfig.endpoints)
        endpoint.id == id ? endpoint.copyWith(enabled: enabled) : endpoint,
    ];
    var nextSelectedId = dohConfig.selectedId;
    if (!enabled && nextSelectedId == id) {
      final fallbackPreset = nextEndpoints.where(
        (e) => e.isPreset && e.enabled,
      );
      nextSelectedId = fallbackPreset.isNotEmpty
          ? fallbackPreset.first.id
          : nextEndpoints.firstWhere((e) => e.enabled).id;
    }
    await _applyDohConfig(
      dohConfig.copyWith(selectedId: nextSelectedId, endpoints: nextEndpoints),
    );
    return true;
  }

  /// 新增自定义 DoH 节点。
  Future<DohEndpoint> addCustomDohEndpoint({
    required String name,
    required String url,
    List<String> bootstrapIps = const <String>[],
  }) async {
    final nameError = DohEndpoint.validateName(name);
    if (nameError != null) throw ArgumentError.value(name, 'name', nameError);
    final urlError = DohEndpoint.validateUrl(url);
    if (urlError != null) throw ArgumentError.value(url, 'url', urlError);
    final parsedIps = DohEndpoint.parseBootstrapIps(bootstrapIps.join(','));
    if (parsedIps.error != null) {
      throw ArgumentError.value(bootstrapIps, 'bootstrapIps', parsedIps.error);
    }

    final id =
        'custom-${DateTime.now().microsecondsSinceEpoch}-${++_customDohCounter}';
    final endpoint = DohEndpoint(
      id: id,
      name: name.trim(),
      url: url.trim(),
      bootstrapIps: parsedIps.ips,
      isPreset: false,
      enabled: true,
    );
    await _applyDohConfig(
      dohConfig.copyWith(endpoints: [...dohConfig.endpoints, endpoint]),
    );
    return endpoint;
  }

  /// 编辑已有的自定义 DoH 节点（预置节点不可编辑）。
  Future<void> updateCustomDohEndpoint({
    required String id,
    required String name,
    required String url,
    List<String> bootstrapIps = const <String>[],
  }) async {
    final index = dohConfig.endpoints.indexWhere((e) => e.id == id);
    if (index < 0) {
      throw ArgumentError.value(id, 'id', '未找到指定的 DoH 节点');
    }
    final existing = dohConfig.endpoints[index];
    if (existing.isPreset) {
      throw StateError('预置 DoH 节点不可编辑');
    }
    final nameError = DohEndpoint.validateName(name);
    if (nameError != null) throw ArgumentError.value(name, 'name', nameError);
    final urlError = DohEndpoint.validateUrl(url);
    if (urlError != null) throw ArgumentError.value(url, 'url', urlError);
    final parsedIps = DohEndpoint.parseBootstrapIps(bootstrapIps.join(','));
    if (parsedIps.error != null) {
      throw ArgumentError.value(bootstrapIps, 'bootstrapIps', parsedIps.error);
    }

    final updated = existing.copyWith(
      name: name.trim(),
      url: url.trim(),
      bootstrapIps: parsedIps.ips,
    );
    final nextEndpoints = <DohEndpoint>[
      for (final endpoint in dohConfig.endpoints)
        endpoint.id == id ? updated : endpoint,
    ];
    await _applyDohConfig(dohConfig.copyWith(endpoints: nextEndpoints));
  }

  /// 删除自定义 DoH 节点（预置节点受保护不可删除）。
  ///
  /// 若删除的是当前选中的节点，自动切回可用的预置节点。
  Future<void> removeCustomDohEndpoint(String id) async {
    final index = dohConfig.endpoints.indexWhere((e) => e.id == id);
    if (index < 0) return;
    final existing = dohConfig.endpoints[index];
    if (existing.isPreset) {
      throw StateError('预置 DoH 节点不可删除');
    }
    final nextEndpoints = dohConfig.endpoints
        .where((e) => e.id != id)
        .toList();
    var nextSelectedId = dohConfig.selectedId;
    if (nextSelectedId == id) {
      final availablePreset = nextEndpoints.where(
        (e) => e.isPreset && e.enabled,
      );
      if (availablePreset.isNotEmpty) {
        nextSelectedId = availablePreset.first.id;
      } else {
        final firstPreset = nextEndpoints.firstWhere(
          (e) => e.isPreset,
          orElse: () => DohConfig.defaultPresets.first,
        );
        nextSelectedId = firstPreset.id;
        for (var i = 0; i < nextEndpoints.length; i++) {
          if (nextEndpoints[i].id == nextSelectedId &&
              !nextEndpoints[i].enabled) {
            nextEndpoints[i] = nextEndpoints[i].copyWith(enabled: true);
          }
        }
      }
    }
    await _applyDohConfig(
      dohConfig.copyWith(selectedId: nextSelectedId, endpoints: nextEndpoints),
    );
  }

  /// 一键恢复默认 DoH 配置与预置节点列表。
  Future<void> resetDohDefaults() {
    return _applyDohConfig(DohConfig.defaults());
  }
}
