import 'package:flutter/widgets.dart';

/// 共享内核使用的轻量本地化层。
///
/// 产品名保持品牌原文；界面文案按系统语言切换，避免页面组件直接写死文本。
class StudioLocalizations {
  const StudioLocalizations(this.locale);

  final Locale locale;

  static const supportedLocales = <Locale>[
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en'),
  ];

  static const delegate = _StudioLocalizationsDelegate();

  static StudioLocalizations of(BuildContext context) =>
      Localizations.of<StudioLocalizations>(context, StudioLocalizations) ??
      const StudioLocalizations(Locale('zh', 'CN'));

  static Locale resolveLocale(Locale platform) {
    if (platform.languageCode == 'zh' &&
        const {'TW', 'HK', 'MO'}.contains(platform.countryCode)) {
      return const Locale('zh', 'TW');
    }
    if (platform.languageCode == 'en') return const Locale('en');
    return const Locale('zh', 'CN');
  }

  bool get isEnglish => locale.languageCode == 'en';
  bool get isTraditionalChinese =>
      locale.languageCode == 'zh' && locale.countryCode == 'TW';

  String _text(String key) {
    final values = isEnglish
        ? _en
        : isTraditionalChinese
        ? _zhTw
        : _zhCn;
    return values[key] ?? _zhCn[key] ?? key;
  }

  // R1: GitHub authentication and repository selection.
  String get githubRepositories =>
      _pick('GitHub 仓库', 'GitHub 儲存庫', 'GitHub repositories');
  String get githubCloneSelected =>
      _pick('克隆所选仓库', '複製所選儲存庫', 'Clone selected repositories');
  String githubSelectedCount(int count) => _pick(
    '已选择 $count 个仓库',
    '已選擇 $count 個儲存庫',
    '$count repositories selected',
  );
  String githubLoadedCount(int count) =>
      _pick('已加载 $count 个仓库', '已載入 $count 個儲存庫', '$count repositories loaded');
  String get githubOAuth =>
      _pick('OAuth 授权（默认）', 'OAuth 授權（預設）', 'OAuth (default)');
  String get githubPat => _pick('个人访问令牌', '個人存取權杖', 'Personal access token');
  String get githubConnect => _pick('连接 GitHub', '連接 GitHub', 'Connect GitHub');
  String get githubDisconnect =>
      _pick('断开 GitHub', '中斷 GitHub', 'Disconnect GitHub');
  String get githubPatHint =>
      _pick('粘贴 GitHub PAT', '貼上 GitHub PAT', 'Paste a GitHub PAT');
  String get githubPatPrivacy => _pick(
    '令牌仅用于 GitHub 和本次克隆。仅系统安全存储可保存令牌。',
    '權杖僅用於 GitHub 和本次複製。僅系統安全儲存可保存權杖。',
    'Used only for GitHub and cloning. Tokens are stored only in the system secure vault.',
  );
  String get githubOAuthHint => _pick(
    '在浏览器完成 GitHub 授权，无需输入密码。',
    '在瀏覽器完成 GitHub 授權，無需輸入密碼。',
    'Authorize GitHub in your browser without entering a password here.',
  );
  String get githubAuthorizationCode =>
      _pick('在 GitHub 输入此代码', '在 GitHub 輸入此代碼', 'Enter this code on GitHub');
  String get githubOpenBrowser =>
      _pick('打开授权页面', '開啟授權頁面', 'Open authorization page');
  String get githubCopyCode =>
      _pick('复制授权代码', '複製授權代碼', 'Copy authorization code');
  String get githubWaiting =>
      _pick('等待浏览器授权…', '等待瀏覽器授權…', 'Waiting for browser authorization…');
  String get githubSearch =>
      _pick('筛选已加载仓库', '篩選已載入儲存庫', 'Filter loaded repositories');
  String get githubNoRepositories =>
      _pick('没有可显示的仓库', '沒有可顯示的儲存庫', 'No repositories to display');
  String get githubRepositoryScope => _pick(
    '仅显示凭据获准访问的仓库，可继续加载下一页。',
    '僅顯示憑據獲准存取的儲存庫，可繼續載入下一頁。',
    'Shows repositories granted to these credentials. Load more to fetch the next page.',
  );
  String get githubLoadMore =>
      _pick('加载更多仓库', '載入更多儲存庫', 'Load more repositories');
  String get githubSelectLoaded =>
      _pick('选择已加载仓库', '選擇已載入儲存庫', 'Select loaded repositories');
  String get githubClearSelection => _pick('清除选择', '清除選取', 'Clear selection');
  String get githubPrivate => _pick('私有', '私人', 'Private');
  String get githubPublic => _pick('公开', '公開', 'Public');
  String get githubArchived => _pick('已归档', '已封存', 'Archived');
  String get githubClone => _pick('克隆', '複製', 'Clone');
  String get githubCloned => _pick('已克隆', '已複製', 'Cloned');
  String get githubNotCloned => _pick('未克隆', '未複製', 'Not cloned');
  String get githubCloneStatus => _pick('克隆状态', '複製狀態', 'Clone status');
  String get githubMoreDetails => _pick('更多详情', '更多詳情', 'More details');
  String get githubDescription => _pick('描述', '描述', 'Description');
  String get githubNoDescription => _pick('暂无描述', '暫無描述', 'No description');
  String get githubVisibility => _pick('可见性', '可見性', 'Visibility');
  String get githubDefaultBranch => _pick('默认分支', '預設分支', 'Default branch');
  String get githubLanguage => _pick('语言', '語言', 'Language');
  String get githubStars => _pick('星标', '星標', 'Stars');
  String get githubSize => _pick('大小', '大小', 'Size');
  String get githubUpdatedAt => _pick('更新时间', '更新時間', 'Updated');
  String get githubRepositoryUrl => _pick('仓库地址', '儲存庫網址', 'Repository URL');
  String get githubRequestFailed => _pick(
    'GitHub 请求失败，请重试',
    'GitHub 要求失敗，請重試',
    'GitHub request failed. Try again.',
  );
  String get githubAccountsTitle =>
      _pick('GitHub 账号管理', 'GitHub 帳號管理', 'GitHub Accounts');
  String get githubAccountEntryTitle =>
      _pick('GitHub 账号', 'GitHub 帳號', 'GitHub Account');
  String get githubNotConnected => _pick('未连接', '未連接', 'Not connected');
  String get githubConnected => _pick('已连接', '已連接', 'Connected');
  String get githubAwaitingAuthSummary =>
      _pick('等待授权中，点击继续', '等待授權中，點擊繼續', 'Authorization in progress');
  String get githubReauthRequiredSummary =>
      _pick('登录已过期，点击管理', '登入已過期，點擊管理', 'Sign-in expired, tap to manage');
  String githubConnectedCountSummary(int count) => _pick(
    '当前活跃 · 已连接 $count 个账号',
    '目前啟用 · 已連接 $count 個帳號',
    'Active · $count accounts connected',
  );
  String githubBoundAccountsHeader(int count) =>
      _pick('已绑定账号（$count）', '已綁定帳號（$count）', 'Connected Accounts ($count)');
  String get githubActiveAccountBadge => _pick('当前活跃', '目前啟用', 'Active');
  String get githubNeedsReauthBadge =>
      _pick('需要重新授权', '需要重新授權', 'Re-auth required');
  String get githubSwitchAccount => _pick('切换', '切換', 'Switch');
  String get githubReauthorize => _pick('重新授权', '重新授權', 'Re-authorize');
  String get githubUnbind => _pick('解绑', '解除綁定', 'Unbind');
  String get githubAddAccount =>
      _pick('绑定新 GitHub 账号', '綁定新 GitHub 帳號', 'Add GitHub Account');
  String githubSwitchedToAccount(String login) =>
      _pick('已切换至 @$login', '已切換至 @$login', 'Switched to @$login');
  String githubUnbindConfirmTitle(String login) =>
      _pick('解绑 @$login？', '解除綁定 @$login？', 'Unbind @$login?');
  String get githubUnbindConfirmBody => _pick(
    '解绑后将从本机安全存储移除该账号凭据，本地项目保留。',
    '解除綁定後將從本機安全儲存移除該帳號憑據，本機專案保留。',
    'This removes the account credentials from secure storage. Local projects are kept.',
  );
  String githubUnboundAccount(String login) =>
      _pick('已解绑 @$login', '已解除綁定 @$login', 'Unbound @$login');
  String githubCodeCopied(String code) =>
      _pick('已复制配对码 $code', '已複製配對碼 $code', 'Copied code $code');
  String githubCodeCopiedOpeningBrowser(String code) => _pick(
    '已复制配对码 $code，正在打开浏览器',
    '已複製配對碼 $code，正在開啟瀏覽器',
    'Copied code $code. Opening browser…',
  );
  String get githubRetryCheckAuth =>
      _pick('继续检查授权状态', '繼續檢查授權狀態', 'Check authorization status');
  String get githubRestartDeviceFlow =>
      _pick('重新获取配对码', '重新取得配對碼', 'Get a new code');
  String get githubTransientNetworkNotice => _pick(
    '网络波动，配对码仍有效。完成网页授权后会自动重试，也可手动点击检查。',
    '網路波動，配對碼仍有效。完成網頁授權後會自動重試，也可手動點擊檢查。',
    'Network interrupted; your code is still active. Retrying automatically, or tap to check now.',
  );
  String get githubAuthMethodOAuth =>
      _pick('OAuth 设备授权', 'OAuth 裝置授權', 'OAuth Device');
  String get githubAuthMethodPat => _pick('个人访问令牌', '個人存取權杖', 'PAT');
  String get refresh => _pick('刷新', '重新整理', 'Refresh');

  // R3: cloud deletion is permanent, unlike local recycle-bin deletion.
  String get deletingCloudProject =>
      _pick('正在删除云端项目…', '正在刪除雲端專案…', 'Deleting cloud project…');
  String cloudDeleteTitle(String name) => _pick(
    '永久删除云端项目「$name」？',
    '永久刪除雲端專案「$name」？',
    'Permanently delete cloud project “$name”?',
  );
  String get cloudDeleteWarning => _pick(
    '此操作删除服务器上的项目，无法从本地回收站恢复。本机缓存另行管理。',
    '此操作刪除伺服器上的專案，無法從本機資源回收筒復原。本機快取另行管理。',
    'This permanently deletes the server project. The local recycle bin cannot restore it. Local cache is managed separately.',
  );
  String get cloudDeleteAction => _pick('永久删除', '永久刪除', 'Delete permanently');
  String cloudDeleteSucceeded(String name) => _pick(
    '已永久删除云端项目「$name」',
    '已永久刪除雲端專案「$name」',
    'Permanently deleted cloud project “$name”.',
  );
  String get cloudDeleteFailed => _pick(
    '云端删除失败，项目和缓存已保留',
    '雲端刪除失敗，專案和快取已保留',
    'Cloud deletion failed. The project and cache were kept.',
  );
  String get cloudDeleteCleanupWarning => _pick(
    '云端项目已删除，但本机记录清理失败。请刷新后重试清理。',
    '雲端專案已刪除，但本機記錄清理失敗。請重新整理後重試清理。',
    'The server project was deleted, but local cleanup failed. Refresh and retry cleanup.',
  );

  // R5/R6: ZIP share is separate from the existing .qsz export.
  String get shareProjectZip =>
      _pick('导出并分享 ZIP', '匯出並分享 ZIP', 'Export and share ZIP');
  String get preparingProjectShare =>
      _pick('正在准备项目 ZIP…', '正在準備專案 ZIP…', 'Preparing project ZIP…');
  String get preparingCloudShare => _pick(
    '正在更新云端快照并准备 ZIP…',
    '正在更新雲端快照並準備 ZIP…',
    'Updating cloud snapshot and preparing ZIP…',
  );
  String get projectShareHandedOff => _pick(
    '已交给系统分享。是否发送由系统决定。',
    '已交給系統分享。是否傳送由系統決定。',
    'Handed off to system sharing. Sending is controlled by the system.',
  );
  String get projectShareFailed =>
      _pick('无法导出或分享项目', '無法匯出或分享專案', 'Could not export or share the project');
  String get shareUnsupportedTitle =>
      _pick('系统文件分享不可用', '系統檔案分享無法使用', 'File sharing is unavailable');
  String get shareUnsupportedMessage => _pick(
    'ZIP 已准备好。可以将其保存到文件，不会删除源项目。',
    'ZIP 已準備好。可以將其儲存至檔案，不會刪除來源專案。',
    'The ZIP is ready. Save it to a file instead. The source project will not be deleted.',
  );
  String get saveZip => _pick('保存 ZIP', '儲存 ZIP', 'Save ZIP');
  String get zipSaved => _pick('ZIP 已保存', 'ZIP 已儲存', 'ZIP saved');

  // R8: cache metadata describes the last complete snapshot, not freshness.
  String get cacheNotCached => _pick('未缓存', '尚未快取', 'Not cached');
  String get cacheCaching => _pick('缓存中', '快取中', 'Caching');
  String get cacheCached => _pick('已缓存', '已快取', 'Cached');
  String get cacheFailed => _pick('同步失败', '同步失敗', 'Sync failed');
  String get cacheProject => _pick('缓存项目', '快取專案', 'Cache project');
  String get updateProjectCache => _pick('更新缓存', '更新快取', 'Update cache');
  String get clearProjectCache => _pick('清理缓存', '清除快取', 'Clear cache');
  String get cacheClearTitle =>
      _pick('清理本机缓存？', '清除本機快取？', 'Clear local cache?');
  String get cacheClearMessage => _pick(
    '仅清理本机缓存，不删除云端项目。有未上传修改时不能清理。',
    '僅清除本機快取，不刪除雲端專案。有未上傳修改時不能清除。',
    'Removes only local cache, not the cloud project. Unuploaded changes prevent clearing.',
  );
  String get cacheActionFailed =>
      _pick('缓存操作失败，请重试', '快取操作失敗，請重試', 'Cache operation failed. Try again.');
  String get cacheCleared => _pick(
    '本机缓存已清理，云端项目不变',
    '本機快取已清除，雲端專案不變',
    'Local cache cleared. The cloud project is unchanged.',
  );
  String cacheFileCount(int count) =>
      _pick('$count 个文件', '$count 個檔案', '$count files');
  String cacheFileProgress(int completed, int total) => _pick(
    '$completed / $total 个文件',
    '$completed / $total 個檔案',
    '$completed / $total files',
  );
  String cacheTime(String time) =>
      _pick('缓存时间 $time', '快取時間 $time', 'Cached $time');
  String get cacheSnapshotHint =>
      _pick('显示上次完整缓存', '顯示上次完整快取', 'Showing the last complete cache.');

  String get huaweiAccountPhoneLabel =>
      _pick('华为账号手机号', '華為帳號手機號碼', 'Huawei account phone number');
  String get backupDirectoryPathUnavailable =>
      _pick('未取得备份目录路径', '未取得備份目錄路徑', 'Backup directory path unavailable.');
  String get backupDirectoryPathLoading => _pick('正在读取…', '正在讀取…', 'Reading…');
  String externalFolderReadFailed(String name) => _pick(
    '无法读取外部文件夹：$name',
    '無法讀取外部資料夾：$name',
    'Could not read external folder: $name',
  );
  String localAnalysisFailed(String reason) => _pick(
    '本地检查失败：$reason',
    '本機檢查失敗：$reason',
    'Local analysis failed: $reason',
  );

  String _pick(String cn, String tw, String en) => isEnglish
      ? en
      : isTraditionalChinese
      ? tw
      : cn;

  /// 首页 Agents 标签。
  String get agentsTab => _pick('Agents', 'Agents', 'Agents');

  // 手机首页筛选条上的短名字。
  String get homeScopeAll => _pick('全部', '全部', 'All');
  String get homeScopeFavorites => _pick('收藏', '收藏', 'Favorites');
  String get homeScopeByLanguage => _pick('按语言', '依語言', 'By language');
  String get homeScopeByName => _pick('按名称', '依名稱', 'By name');
  String get homeNavProjects => _pick('项目', '專案', 'Projects');
  String get homeScopeCloud => _pick('云项目', '雲端專案', 'Cloud');
  String get agentsTitle => _pick('全部会话', '全部工作階段', 'All sessions');
  String get agentsEmpty => _pick('还没有会话', '還沒有工作階段', 'No sessions yet');
  String get agentsEmptyHint => _pick(
    '在编辑器里让 Agent 跑起来，会话会出现在这里',
    '在編輯器裡讓 Agent 跑起來，工作階段會出現在這裡',
    'Start an agent in the editor and its sessions show up here',
  );
  String get agentsRefreshFailed => _pick(
    '刷新失败，下面是上次的列表',
    '重新整理失敗，下面是上次的清單',
    'Refresh failed; showing the previous list',
  );
  String get agentsDetails => _pick('会话详情', '工作階段詳情', 'Session details');
  String get agentsUnknown => _pick('未知', '未知', 'Unknown');
  String get agentsDeviceName => _pick('设备名', '裝置名稱', 'Device name');
  String get agentsDeviceOs => _pick('系统', '系統', 'System');
  String get agentsDeviceOsVersion => _pick('系统版本', '系統版本', 'System version');
  String get agentsHostKind => _pick('主机类型', '主機類型', 'Host type');
  String get agentsSessionPath => _pick('会话路径', '工作階段路徑', 'Session path');

  // 桌面标题栏窗口控制按钮的提示与无障碍标签。
  String get windowMinimize => _pick('最小化', '最小化', 'Minimize');
  String get windowMaximize => _pick('最大化', '最大化', 'Maximize');
  String get windowRestore => _pick('还原', '還原', 'Restore');
  String get windowClose => _pick('关闭', '關閉', 'Close');

  String get home => _text('home');
  String get functions => _text('functions');
  String get tools => _text('tools');
  String get quickTools => _text('quickTools');
  String get examples => _text('examples');
  String get discussion => _text('discussion');
  String get profile => _text('profile');
  String get tutorial => _text('tutorial');
  String get tutorialSubtitle => _text('tutorialSubtitle');
  String get terminal => _text('terminal');
  String get terminalSubtitle => _text('terminalSubtitle');
  String get close => _text('close');
  String get execute => _text('execute');
  String get runExample => _text('runExample');
  String get clear => _text('clear');
  String get copyTerminal => _text('copyTerminal');
  String get loading => _text('loading');
  String get noWorkingDirectory => _text('noWorkingDirectory');
  String get localTutorialMissing => _text('localTutorialMissing');
  String get localExamplesMissing => _text('localExamplesMissing');
  String get savedExamplesUnavailable => _text('savedExamplesUnavailable');
  String get copyExample => _text('copyExample');
  String get exampleCopied => _text('exampleCopied');
  String get importExampleProject => _text('importExampleProject');
  String get tryIt => _text('tryIt');
  String get importCodeEditor => _text('importCodeEditor');
  String get importCodeProject => _text('importCodeProject');
  String get importAndOpen => _text('importAndOpen');
  String get targetProject => _text('targetProject');
  String get fileName => _text('fileName');
  String get className => _text('className');
  String get invalidFileName => _text('invalidFileName');
  String get fileAlreadyExists => _text('fileAlreadyExists');
  String get projectUnavailable => _text('projectUnavailable');
  String get codeStorageUnavailable => _text('codeStorageUnavailable');
  String codeImportFailed(String reason) =>
      _text('codeImportFailed').replaceAll('{reason}', reason);
  String get restoreDefault => _text('restoreDefault');
  String get saveExample => _text('saveExample');
  String get exampleSaved => _text('exampleSaved');
  String get projectImported => _text('projectImported');
  String get sampleCode => _text('sampleCode');
  String get expectedOutput => _text('expectedOutput');
  String get practice => _text('practice');
  String get objective => _text('objective');
  String get prerequisites => _text('prerequisites');
  String get pitfalls => _text('pitfalls');
  String get exitSearch => _text('exitSearch');
  String get searchProjects => _text('searchProjects');
  String get more => _text('more');
  String get addExistingProject => _text('addExistingProject');
  String get newCloudProject => _text('newCloudProject');
  String get removeMissingProjects => _text('removeMissingProjects');
  String get createProject => _text('createProject');
  String get allProjects => _text('allProjects');
  String get historyProjects => _text('historyProjects');
  String get favoriteProjects => _text('favoriteProjects');
  String get cloudProjects => _text('cloudProjects');
  String get favoriteProjectHint => _text('favoriteProjectHint');
  String get cloudProjectHint => _text('cloudProjectHint');
  String get searchProjectHint => _text('searchProjectHint');

  /// Label of the collapsed search field on the tutorial page.
  String get searchContent => _text('searchContent');

  /// Cloud empty-state hint that points at the FAB instead of the old menu item.
  String get cloudProjectHintFab => _text('cloudProjectHintFab');

  /// Shown when the FAB is tapped on the cloud tab without a session.
  String get cloudSignInRequired => _text('cloudSignInRequired');
  String get allLanguages => _text('allLanguages');
  String get removeFromList => _text('removeFromList');
  String get backupAndDelete => _text('backupAndDelete');
  String get noMissingProjects => _text('noMissingProjects');
  String get removeMissingTitle => _text('removeMissingTitle');
  String get cancel => _text('cancel');
  String get remove => _text('remove');
  String get projectName => _text('projectName');
  String get projectType => _text('projectType');
  String get create => _text('create');
  String get invalidProjectName => _text('invalidProjectName');
  String get creatingCloudProject => _text('creatingCloudProject');
  String get cloudProjectCreated => _text('cloudProjectCreated');
  String get noMatchingProjects => _text('noMatchingProjects');
  String get searchProjectsHint => _text('searchProjectsHint');
  String get noProjects => _text('noProjects');
  String get desktopCreateProjectHint => _text('desktopCreateProjectHint');
  String get mobileCreateProjectHint => _text('mobileCreateProjectHint');
  String get importResource => _text('importResource');
  String get importPhoto => _text('importPhoto');
  String get replaceExistingResource => _text('replaceExistingResource');
  String importFinished(int count) =>
      _text('importFinished').replaceAll('{count}', '$count');
  String get replaceResource => _text('replaceResource');
  String get importFailed => _text('importFailed');

  String replaceResourceMessage(String name) =>
      _text('replaceResourceMessage').replaceAll('{name}', name);

  String missingProjectPath(String path) =>
      '${_text('missingProjectPath')}$path';
  String deletedProject(String name) =>
      _text('deletedProject').replaceAll('{name}', name);
  String removeMissingMessage(int count, String names) => _text(
    'removeMissingMessage',
  ).replaceAll('{count}', '$count').replaceAll('{names}', names);
  String cloudRefreshFailed(String message) =>
      _text('cloudRefreshFailed').replaceAll('{message}', message);
  String get refreshProjectsFailed => _text('refreshProjectsFailed');

  String examplesCount(int count) =>
      _text('examplesCount').replaceAll('{count}', count.toString());

  String runMode(String engine) => '${_text('runMode')}$engine';
  String limits(String value) => '${_text('limits')}$value';
  String hint(String value) => '${_text('hint')}$value';
  String reference(String value) => '${_text('reference')}$value';

  String terminalStarted(String cwd) => isEnglish
      ? 'Local shell. Working directory: $cwd'
      : isTraditionalChinese
      ? '本機終端機。工作目錄：$cwd'
      : '本地终端。工作目录：$cwd';

  String terminalShellHint(String commandExample) =>
      '${_text('shellHintPrefix')}$commandExample';

  String get terminalCollapsed => _text('terminalCollapsed');
  String get terminalHeader => _text('terminalHeader');
  String get newTerminal => _text('newTerminal');
  String get jsonTools => _text('jsonTools');
  String get jsonSource => _text('jsonSource');
  String get jsonFormat => _text('jsonFormat');
  String get jsonValidate => _text('jsonValidate');
  String get jsonValid => _text('jsonValid');
  String get jsonInvalid => _text('jsonInvalid');
  String get jsonRootType => _text('jsonRootType');
  String get jsonStructure => _text('jsonStructure');
  String get markdownTools => _text('markdownTools');
  String get markdownEdit => _text('markdownEdit');
  String get markdownPreview => _text('markdownPreview');
  String get markdownSource => _text('markdownSource');
  String get sqlTools => _text('sqlTools');
  String get sqlSource => _text('sqlSource');
  String get executeQuery => _text('executeQuery');
  String get applyToEditor => _text('applyToEditor');
  String exitCode(int code) => _text('exitCode').replaceAll('{code}', '$code');
  String runEnded(int code) => _text('runEnded').replaceAll('{code}', '$code');
  String unableToExecute(String message) =>
      '${_text('unableToExecute')}$message';

  static const _zhCn = <String, String>{
    'home': '主页',
    'functions': '功能',
    'tools': '工具',
    'quickTools': '快捷功能',
    'examples': '示例代码',
    'discussion': '讨论',
    'profile': '我的',
    'tutorial': '教程',
    'tutorialSubtitle': '打开当前版本的教程内容',
    'terminal': '内置终端',
    'terminalSubtitle': '在本地工作目录执行命令',
    'close': '关闭',
    'execute': '执行',
    'runExample': '运行示例',
    'clear': '清屏',
    'copyTerminal': '复制终端内容',
    'loading': '正在加载…',
    'noWorkingDirectory': '没有可用的本地工作目录。',
    'localTutorialMissing': '本地教程文件不存在或无法读取。',
    'localExamplesMissing': '本地示例代码不存在或无法读取。',
    'savedExamplesUnavailable': '已保存的示例读取失败。显示已载入的示例。',
    'copyExample': '复制示例代码',
    'exampleCopied': '示例代码已复制',
    'importExampleProject': '导入新建项目',
    'tryIt': '试一试',
    'importCodeEditor': '导入编辑器',
    'codeImportFailed': '代码导入失败：{reason}',
    'importCodeProject': '导入项目',
    'importAndOpen': '导入并打开',
    'targetProject': '目标项目',
    'fileName': '文件名',
    'className': '类名',
    'invalidFileName': '请输入有效的文件名，不能包含路径或特殊字符',
    'fileAlreadyExists': '同名文件已存在，请修改文件名',
    'projectUnavailable': '项目目录不可用，请重新选择项目',
    'codeStorageUnavailable': '未找到可写的代码目录',
    'restoreDefault': '恢复默认',
    'saveExample': '保存示例',
    'exampleSaved': '示例已保存',
    'projectImported': '示例已导入新项目',
    'sampleCode': '示例代码',
    'expectedOutput': '预期输出',
    'practice': '练习',
    'objective': '学习目标',
    'prerequisites': '前置知识',
    'pitfalls': '易错点',
    'exitSearch': '退出搜索',
    'searchProjects': '搜索项目',
    'more': '更多',
    'addExistingProject': '添加现有项目',
    'newCloudProject': '新建云端项目',
    'removeMissingProjects': '移除失效项目',
    'createProject': '新建项目',
    'allProjects': '全部项目',
    'historyProjects': '历史项目',
    'favoriteProjects': '收藏项目',
    'cloudProjects': '云端项目',
    'favoriteProjectHint': '在项目卡片菜单中选择「收藏」',
    'cloudProjectHint': '登录后在更多菜单中「新建云端项目」，源码自动同步到服务器',
    'searchProjectHint': '搜索项目名称或路径',
    'searchContent': '搜索标题、简介或知识点',
    'allLanguages': '全部语言',
    'removeFromList': '从列表移除',
    'backupAndDelete': '正在压缩备份并删除…',
    'noMissingProjects': '没有失效项目，列表一切正常',
    'removeMissingTitle': '移除失效项目？',
    'cancel': '取消',
    'remove': '移除',
    'projectName': '项目名称',
    'projectType': '项目类型',
    'create': '创建',
    'invalidProjectName': r'名称不能包含 \\ / : * ? " < > |',
    'creatingCloudProject': '正在创建云端项目…',
    'cloudProjectCreated': '云端项目已创建，编辑内容将自动同步到服务器',
    'noMatchingProjects': '未找到匹配的项目',
    'searchProjectsHint': '换个关键词试试，支持按名称和路径搜索',
    'noProjects': '还没有项目',
    'desktopCreateProjectHint': '创建一个新项目，或添加磁盘上已有的文件夹',
    'mobileCreateProjectHint': '点击下方按钮，创建你的第一个项目',
    'importResource': '从文件导入资源',
    'importPhoto': '从相册导入图片',
    'replaceExistingResource': '资源已存在',
    'replaceResource': '覆盖',
    'replaceResourceMessage': '“{name}”已存在，是否覆盖？',
    'importFinished': '已导入 {count} 个资源',
    'importFailed': '部分资源导入失败：',
    'missingProjectPath': '项目目录不存在：',
    'deletedProject': '已删除“{name}”，备份可在应用数据 recyclebin/projects_bin 找回',
    'removeMissingMessage': '以下 {count} 个项目的目录已不存在，将仅从列表移除：\n\n{names}',
    'cloudRefreshFailed': '云端列表刷新失败：{message}',
    'refreshProjectsFailed': '项目列表刷新失败，请重试',
    'examplesCount': '{count} 个示例',
    'runMode': '运行方式：',
    'limits': '限制：',
    'hint': '提示：',
    'reference': '参考：',
    'shellHintPrefix': '输入命令，回车执行（如 ',
    'terminalCollapsed': '本地终端（已收起，点击展开）',
    'terminalHeader': '本地终端（沙箱）',
    'newTerminal': '新建终端',
    'exitCode': '（退出码 {code}）',
    'runEnded': '（运行结束，退出码 {code}）',
    'unableToExecute': '无法执行：',
    'jsonTools': 'JSON 工具',
    'jsonSource': 'JSON 内容',
    'jsonFormat': '格式化 JSON',
    'jsonValidate': '校验 JSON',
    'jsonValid': 'JSON 有效',
    'jsonInvalid': 'JSON 无效',
    'jsonRootType': '根类型',
    'jsonStructure': '结构预览',
    'markdownTools': 'Markdown 编辑与预览',
    'markdownEdit': '编辑',
    'markdownPreview': '预览',
    'markdownSource': 'Markdown 内容',
    'sqlTools': 'SQL 查询',
    'sqlSource': 'SQL 语句',
    'executeQuery': '执行查询',
    'applyToEditor': '应用到编辑器',
    'cloudProjectHintFab': '点击下方按钮新建云端项目，源码自动同步到服务器',
    'cloudSignInRequired': '请先在「我的」页登录，再新建云端项目',
  };

  static const _zhTw = <String, String>{
    'home': '首頁',
    'functions': '功能',
    'tools': '工具',
    'quickTools': '快速功能',
    'examples': '範例程式碼',
    'discussion': '討論',
    'profile': '我的',
    'tutorial': '教學',
    'tutorialSubtitle': '開啟目前版本的教學內容',
    'terminal': '內建終端機',
    'terminalSubtitle': '在本機工作目錄執行指令',
    'close': '關閉',
    'execute': '執行',
    'runExample': '執行範例',
    'clear': '清除畫面',
    'copyTerminal': '複製終端內容',
    'loading': '載入中…',
    'noWorkingDirectory': '沒有可用的本機工作目錄。',
    'localTutorialMissing': '本機教學檔案不存在或無法讀取。',
    'localExamplesMissing': '本機範例程式碼不存在或無法讀取。',
    'savedExamplesUnavailable': '已儲存的範例讀取失敗。顯示已載入的範例。',
    'copyExample': '複製範例程式碼',
    'exampleCopied': '範例程式碼已複製',
    'importExampleProject': '匯入並建立專案',
    'tryIt': '試一試',
    'importCodeEditor': '匯入編輯器',
    'codeImportFailed': '程式碼匯入失敗：{reason}',
    'importCodeProject': '匯入專案',
    'importAndOpen': '匯入並開啟',
    'targetProject': '目標專案',
    'fileName': '檔名',
    'className': '類別名稱',
    'invalidFileName': '請輸入有效的檔名，不能包含路徑或特殊字元',
    'fileAlreadyExists': '同名檔案已存在，請修改檔名',
    'projectUnavailable': '專案目錄無法使用，請重新選擇專案',
    'codeStorageUnavailable': '找不到可寫入的程式碼目錄',
    'restoreDefault': '還原預設',
    'saveExample': '儲存範例',
    'exampleSaved': '範例已儲存',
    'projectImported': '範例已匯入新專案',
    'sampleCode': '範例程式碼',
    'expectedOutput': '預期輸出',
    'practice': '練習',
    'objective': '學習目標',
    'prerequisites': '前置知識',
    'pitfalls': '易錯點',
    'exitSearch': '離開搜尋',
    'searchProjects': '搜尋專案',
    'more': '更多',
    'addExistingProject': '加入現有專案',
    'newCloudProject': '建立雲端專案',
    'removeMissingProjects': '移除失效專案',
    'createProject': '建立專案',
    'allProjects': '全部專案',
    'historyProjects': '歷史專案',
    'favoriteProjects': '收藏專案',
    'cloudProjects': '雲端專案',
    'favoriteProjectHint': '在專案卡片選單中選擇「收藏」',
    'cloudProjectHint': '登入後在更多選單中「建立雲端專案」，原始碼會自動同步到伺服器',
    'searchProjectHint': '搜尋專案名稱或路徑',
    'searchContent': '搜尋標題、簡介或知識點',
    'allLanguages': '全部語言',
    'removeFromList': '從清單移除',
    'backupAndDelete': '正在壓縮備份並刪除…',
    'noMissingProjects': '沒有失效專案，清單一切正常',
    'removeMissingTitle': '移除失效專案？',
    'cancel': '取消',
    'remove': '移除',
    'projectName': '專案名稱',
    'projectType': '專案類型',
    'create': '建立',
    'invalidProjectName': r'名稱不能包含 \\ / : * ? " < > |',
    'creatingCloudProject': '正在建立雲端專案…',
    'cloudProjectCreated': '雲端專案已建立，編輯內容會自動同步到伺服器',
    'noMatchingProjects': '找不到符合的專案',
    'searchProjectsHint': '換個關鍵字試試，支援依名稱和路徑搜尋',
    'noProjects': '還沒有專案',
    'desktopCreateProjectHint': '建立新專案，或加入磁碟上已有的資料夾',
    'mobileCreateProjectHint': '點擊下方按鈕，建立你的第一個專案',
    'importResource': '從檔案匯入資源',
    'importPhoto': '從相簿匯入圖片',
    'replaceExistingResource': '資源已存在',
    'replaceResource': '覆蓋',
    'replaceResourceMessage': '「{name}」已存在，是否覆蓋？',
    'importFinished': '已匯入 {count} 個資源',
    'importFailed': '部分資源匯入失敗：',
    'missingProjectPath': '專案目錄不存在：',
    'deletedProject': '已刪除「{name}」，備份可在應用程式資料 recyclebin/projects_bin 找回',
    'removeMissingMessage': '以下 {count} 個專案的目錄已不存在，只會從清單移除：\n\n{names}',
    'cloudRefreshFailed': '雲端清單更新失敗：{message}',
    'refreshProjectsFailed': '專案清單更新失敗，請重試',
    'examplesCount': '{count} 個範例',
    'runMode': '執行方式：',
    'limits': '限制：',
    'hint': '提示：',
    'reference': '參考：',
    'shellHintPrefix': '輸入指令，按 Enter 執行（例如 ',
    'terminalCollapsed': '本機終端機（已收起，點擊展開）',
    'terminalHeader': '本機終端機（沙盒）',
    'newTerminal': '新增終端機',
    'exitCode': '（結束碼 {code}）',
    'runEnded': '（執行結束，結束碼 {code}）',
    'unableToExecute': '無法執行：',
    'jsonTools': 'JSON 工具',
    'jsonSource': 'JSON 內容',
    'jsonFormat': '格式化 JSON',
    'jsonValidate': '驗證 JSON',
    'jsonValid': 'JSON 有效',
    'jsonInvalid': 'JSON 無效',
    'jsonRootType': '根類型',
    'jsonStructure': '結構預覽',
    'markdownTools': 'Markdown 編輯與預覽',
    'markdownEdit': '編輯',
    'markdownPreview': '預覽',
    'markdownSource': 'Markdown 內容',
    'sqlTools': 'SQL 查詢',
    'sqlSource': 'SQL 語句',
    'executeQuery': '執行查詢',
    'applyToEditor': '套用到編輯器',
    'cloudProjectHintFab': '點擊下方按鈕建立雲端專案，原始碼會自動同步到伺服器',
    'cloudSignInRequired': '請先在「我的」頁登入，再建立雲端專案',
  };

  static const _en = <String, String>{
    'home': 'Home',
    'functions': 'Functions',
    'tools': 'Tools',
    'quickTools': 'Quick tools',
    'examples': 'Examples',
    'discussion': 'Discussion',
    'profile': 'Profile',
    'tutorial': 'Tutorials',
    'tutorialSubtitle': 'Open tutorials for this product',
    'terminal': 'Built-in terminal',
    'terminalSubtitle': 'Run commands in a local working directory',
    'close': 'Close',
    'execute': 'Run',
    'runExample': 'Run example',
    'clear': 'Clear',
    'copyTerminal': 'Copy terminal output',
    'loading': 'Loading…',
    'noWorkingDirectory': 'No local working directory is available.',
    'localTutorialMissing': 'The local tutorial file is missing or unreadable.',
    'localExamplesMissing': 'Local examples are missing or unreadable.',
    'savedExamplesUnavailable':
        'Saved examples could not be loaded. Showing loaded examples.',
    'copyExample': 'Copy example code',
    'exampleCopied': 'Example code copied',
    'importExampleProject': 'Import into new project',
    'tryIt': 'Try it',
    'importCodeEditor': 'Import into editor',
    'codeImportFailed': 'Code import failed: {reason}',
    'importCodeProject': 'Import into project',
    'importAndOpen': 'Import and open',
    'targetProject': 'Destination project',
    'fileName': 'File name',
    'className': 'Class name',
    'invalidFileName':
        'Enter a valid file name without paths or special characters',
    'fileAlreadyExists':
        'A file with this name already exists. Choose another name.',
    'projectUnavailable':
        'The project directory is unavailable. Choose another project.',
    'codeStorageUnavailable': 'No writable code directory is available.',
    'restoreDefault': 'Restore default',
    'saveExample': 'Save example',
    'exampleSaved': 'Example saved',
    'projectImported': 'Example imported into a new project',
    'sampleCode': 'Example code',
    'expectedOutput': 'Expected output',
    'practice': 'Practice',
    'objective': 'Objective',
    'prerequisites': 'Prerequisites',
    'pitfalls': 'Pitfalls',
    'exitSearch': 'Exit search',
    'searchProjects': 'Search projects',
    'more': 'More',
    'addExistingProject': 'Add existing project',
    'newCloudProject': 'New cloud project',
    'removeMissingProjects': 'Remove missing projects',
    'createProject': 'New project',
    'allProjects': 'All projects',
    'historyProjects': 'Recent projects',
    'favoriteProjects': 'Favorite projects',
    'cloudProjects': 'Cloud projects',
    'favoriteProjectHint': 'Choose “Favorite” from a project card menu',
    'cloudProjectHint':
        'Sign in, then create a cloud project from More; source syncs automatically.',
    'searchProjectHint': 'Search project name or path',
    'searchContent': 'Search titles, summaries or concepts',
    'allLanguages': 'All languages',
    'removeFromList': 'Remove from list',
    'backupAndDelete': 'Compressing a backup and deleting…',
    'noMissingProjects': 'No missing projects. The list is healthy.',
    'removeMissingTitle': 'Remove missing projects?',
    'cancel': 'Cancel',
    'remove': 'Remove',
    'projectName': 'Project name',
    'projectType': 'Project type',
    'create': 'Create',
    'invalidProjectName': r'Name cannot contain \\ / : * ? " < > |',
    'creatingCloudProject': 'Creating cloud project…',
    'cloudProjectCreated':
        'Cloud project created. Edits will sync to the server automatically.',
    'noMatchingProjects': 'No matching projects',
    'searchProjectsHint': 'Try another keyword. Names and paths are supported.',
    'noProjects': 'No projects yet',
    'desktopCreateProjectHint':
        'Create a project or add a folder already on disk',
    'mobileCreateProjectHint':
        'Tap the button below to create your first project',
    'importResource': 'Import resource from files',
    'importPhoto': 'Import image from photos',
    'replaceExistingResource': 'Resource already exists',
    'replaceResource': 'Replace',
    'replaceResourceMessage': '“{name}” already exists. Replace it?',
    'importFinished': 'Imported {count} resources',
    'importFailed': 'Some resources failed to import: ',
    'missingProjectPath': 'Project directory does not exist: ',
    'deletedProject':
        'Deleted “{name}”. The backup is in app data at recyclebin/projects_bin.',
    'removeMissingMessage':
        'The directories for these {count} projects no longer exist. Only remove them from the list:\n\n{names}',
    'cloudRefreshFailed': 'Cloud project refresh failed: {message}',
    'refreshProjectsFailed': 'Project refresh failed. Try again.',
    'examplesCount': '{count} examples',
    'runMode': 'Runtime: ',
    'limits': 'Limits: ',
    'hint': 'Hint: ',
    'reference': 'Reference: ',
    'shellHintPrefix': 'Enter a command and press Enter (for example ',
    'terminalCollapsed': 'Local terminal (collapsed, tap to expand)',
    'terminalHeader': 'Local terminal (sandbox)',
    'newTerminal': 'New terminal',
    'exitCode': '(exit code {code})',
    'runEnded': '(finished, exit code {code})',
    'unableToExecute': 'Unable to execute: ',
    'jsonTools': 'JSON tools',
    'jsonSource': 'JSON source',
    'jsonFormat': 'Format JSON',
    'jsonValidate': 'Validate JSON',
    'jsonValid': 'Valid JSON',
    'jsonInvalid': 'Invalid JSON',
    'jsonRootType': 'Root type',
    'jsonStructure': 'Structure preview',
    'markdownTools': 'Markdown editor and preview',
    'markdownEdit': 'Edit',
    'markdownPreview': 'Preview',
    'markdownSource': 'Markdown source',
    'sqlTools': 'SQL query',
    'sqlSource': 'SQL statement',
    'executeQuery': 'Run query',
    'applyToEditor': 'Apply to editor',
    'cloudProjectHintFab':
        'Tap the button below to create a cloud project; source syncs automatically.',
    'cloudSignInRequired':
        'Sign in from the Profile tab before creating a cloud project.',
  };
}

class _StudioLocalizationsDelegate
    extends LocalizationsDelegate<StudioLocalizations> {
  const _StudioLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => {'zh', 'en'}.contains(locale.languageCode);

  @override
  Future<StudioLocalizations> load(Locale locale) async =>
      StudioLocalizations(StudioLocalizations.resolveLocale(locale));

  @override
  bool shouldReload(_StudioLocalizationsDelegate old) => false;
}
