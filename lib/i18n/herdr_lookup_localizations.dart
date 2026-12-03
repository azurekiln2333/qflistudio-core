import 'dart:ui' show Locale, PlatformDispatcher;

import 'package:flutter/services.dart' show ServicesBinding;

import 'studio_localizations.dart';

export 'studio_localizations.dart' show StudioLocalizations;

/// Resolve lookup failures when they occur, using the same locale as StudioApp.
StudioLocalizations get currentHerdrLookupLocalizations => StudioLocalizations(
  StudioLocalizations.resolveLocale(_activeHerdrLookupLocale),
);

Locale get _activeHerdrLookupLocale {
  ServicesBinding? binding;
  try {
    binding = ServicesBinding.instance;
  } on Error {
    // CLI/service callers can report lookup failures before a binding exists.
  }
  return (binding?.platformDispatcher ?? PlatformDispatcher.instance).locale;
}

/// Lookup copy shares Studio's locale and delegate without another registry.
extension HerdrLookupLocalizations on StudioLocalizations {
  String _lookupText(String cn, String tw, String en) => isEnglish
      ? en
      : isTraditionalChinese
      ? tw
      : cn;

  String get herdrAgentNotFound => _lookupText(
    '未找到该 Agent，请刷新列表',
    '找不到此 Agent，請重新整理清單',
    'Agent not found. Refresh the list.',
  );
  String get herdrPaneNotFound => _lookupText(
    '未找到该 Herdr 面板，请刷新列表',
    '找不到此 Herdr 面板，請重新整理清單',
    'Herdr pane not found. Refresh the list.',
  );
  String get remoteSessionNotFound => _lookupText(
    '当前电脑的会话列表中没有此会话',
    '目前電腦的工作階段清單沒有此工作階段',
    'This session is absent from this computer’s session list.',
  );
  String get codexThreadNotInLoadedList => _lookupText(
    '已加载的 Codex 会话列表中没有此会话',
    '已載入的 Codex 工作階段清單沒有此工作階段',
    'This session is absent from the loaded Codex thread list.',
  );
}
