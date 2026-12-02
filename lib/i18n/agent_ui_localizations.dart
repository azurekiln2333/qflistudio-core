import 'package:flutter/widgets.dart';

import 'studio_localizations.dart';

/// Adds Agent-specific copy without changing the shared localization catalog.
extension AgentUiLocalizationAccess on StudioLocalizations {
  AgentUiCopy get agentUi => AgentUiCopy(this);
}

/// Translations derived from the host's registered Studio locale.
class AgentUiCopy {
  const AgentUiCopy(this._locale);

  final StudioLocalizations _locale;

  String _text(String cn, String tw, String en) => _locale.isEnglish
      ? en
      : _locale.isTraditionalChinese
      ? tw
      : cn;

  String get agentLoadFailed =>
      _text('Agent 加载失败', 'Agent 載入失敗', 'Agent loading failed.');
  String get agentRetry => _text('重试', '重試', 'Retry');
  String get agentRefresh => _text('刷新', '重新整理', 'Refresh');
  String get agentSessionListFailed => _text(
    '会话列表读取失败，请刷新',
    '工作階段清單讀取失敗，請重新整理',
    'Session list loading failed. Refresh the list.',
  );
  String get agentSessionManagementUnavailable => _text(
    '当前主机的会话管理不可用',
    '目前主機的工作階段管理無法使用',
    'Session management is unavailable for this host.',
  );
  String get agentHostConnecting => _text('正在连接…', '正在連線…', 'Connecting…');
  String get agentHostOffline =>
      _text('电脑未连接。', '電腦未連線。', 'Computer disconnected.');
  String get agentHostSessionsEmpty => _text(
    '还没有会话，用右上角的新建按钮启动一个 harness。',
    '還沒有工作階段，請用右上角的新增按鈕啟動 harness。',
    'No sessions yet. Start a harness with the new-session button above.',
  );
  String get agentModelsLoading =>
      _text('模型列表加载中', '模型清單載入中', 'Loading models.');
  String get agentModelsEmpty =>
      _text('模型列表为空', '模型清單為空', 'The model list is empty.');
  String get agentModelsLoadFailed => _text(
    '模型列表读取失败，请重试',
    '模型清單讀取失敗，請重試',
    'Model list loading failed. Try again.',
  );
  String get agentModelsSignInRequired => _text(
    '登录后才能读取模型列表。',
    '登入後才能讀取模型清單。',
    'Sign in to load the model list.',
  );
  String agentCurrentModel(String modelId) => _text(
    '当前模型：$modelId',
    '目前模型：$modelId',
    'Current model: $modelId',
  );
  String get agentModelDefault =>
      _text('使用默认模型', '使用預設模型', 'Using the default model.');
  String get agentModelFromServer => _text(
    '使用服务端默认模型',
    '使用伺服器預設模型',
    'Using the server default model.',
  );
  String get agentModelFromSettings => _text(
    '使用设置中的默认模型',
    '使用設定中的預設模型',
    'Using the model from settings.',
  );
}

extension AgentUiBuildContextCopy on BuildContext {
  AgentUiCopy get agentUi => AgentUiCopy(StudioLocalizations.of(this));
}
