import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../i18n/studio_localizations.dart';
import '../layout/breakpoints.dart';
import '../store/settings_store.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';
import 'shortcut_label.dart';
import 'ui_zoom.dart';

/// 标题栏与窗口背景共用的原生通道。与 qflistudio-next runner 约定：
///   - `setMaximizeButtonRect`：Windows Snap Layouts 命中矩形。
///   - `setWindowBackdrop`：切换原生窗口磨砂材质（见 [setWindowBackdrop]）。
const MethodChannel qfliTitleBarChannel = MethodChannel('qflistudio/title_bar');

bool get _isWindows => debugDefaultTargetPlatformOverride != null
    ? debugDefaultTargetPlatformOverride == TargetPlatform.windows
    : Platform.isWindows;

bool get _isMacOS => debugDefaultTargetPlatformOverride != null
    ? debugDefaultTargetPlatformOverride == TargetPlatform.macOS
    : Platform.isMacOS;

bool get _isLinux => debugDefaultTargetPlatformOverride != null
    ? debugDefaultTargetPlatformOverride == TargetPlatform.linux
    : Platform.isLinux;

bool get _isDesktopPlatform => _isWindows || _isMacOS || _isLinux;

Future<T?> _runWindowManager<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// 切换桌面窗口背景材质。
///
/// 桌面磨砂已停用（t15）：调用方只发 `material: 'none'` 加当前深浅色，
/// 通知 runner 别挂 Mica/Acrylic。保留 `material` 参数兼容旧调用与
/// 通道契约。
///
/// 返回原生是否受理：旧 runner 没实现该通道或不认识该材质时返回 false；
/// 异常在内部吞掉，不影响界面。无论返回什么，界面都保持不透明。
Future<bool> setWindowBackdrop({
  required String material,
  required bool dark,
  MethodChannel? channel,
}) async {
  if (!_isDesktopPlatform) return false;
  try {
    await (channel ?? qfliTitleBarChannel).invokeMethod<void>(
      'setWindowBackdrop',
      <String, Object?>{'material': material, 'dark': dark},
    );
    return true;
  } on MissingPluginException {
    // 没有桌面 runner：按不受理处理。
    return false;
  } on PlatformException {
    // runner 不认识该材质：按不受理处理。
    return false;
  }
}

/// 把窗口深浅色同步给原生窗口背景，并向标题栏与根桌面背景声明磨砂已
/// 停用（[WindowBackdropSync.frostedOf] 恒为 false）。
///
/// 桌面端已取消磨砂（t15）：初始化与 [dark] 变化时各发一次
/// `material: 'none'`，旧 runner 不认识该材质也不影响不透明界面。
/// [frosted] 保留只为兼容调用方签名，取值被忽略。
class WindowBackdropSync extends StatefulWidget {
  const WindowBackdropSync({
    super.key,
    required this.frosted,
    required this.dark,
    required this.child,
  });

  /// 兼容旧签名，已忽略：桌面磨砂停用后统一发 `material: 'none'`。
  final bool frosted;

  /// 当前深色模式，一并告知 runner 选合适的磨砂底色。
  final bool dark;

  final Widget child;

  /// 桌面磨砂已停用，恒为 false：标题栏与根背景始终走不透明分支。
  static bool frostedOf(BuildContext context) => false;

  @override
  State<WindowBackdropSync> createState() => _WindowBackdropSyncState();
}

class _WindowBackdropSyncState extends State<WindowBackdropSync> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(WindowBackdropSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dark != widget.dark) {
      unawaited(_sync());
    }
  }

  /// 桌面磨砂已停用：只同步深浅色，材质恒为 `'none'`。runner 受理与否
  /// 都不改变界面——界面始终不透明（t15，t10 卡死根因）。
  Future<void> _sync() async {
    await setWindowBackdrop(material: 'none', dark: widget.dark);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 同步桌面窗口的位置与尺寸：启动时恢复已保存边界，移动或调整大小后防抖写入。
///
/// 恢复时跳过非有限值并钳位到 [Breakpoints.windowMinWidth] /
/// [Breakpoints.windowMinHeight]；最大化或最小化时跳过写入，避免覆盖正常边界。
class DesktopWindowPlacementSync extends StatefulWidget {
  const DesktopWindowPlacementSync({
    super.key,
    required this.settings,
    required this.child,
    this.enabled = true,
    this.restoreOnStart = true,
    this.debounceDuration = const Duration(milliseconds: 400),
  });

  final SettingsStore settings;
  final Widget child;
  final bool enabled;

  /// Off when the app places its window itself before the first frame.
  final bool restoreOnStart;
  final Duration debounceDuration;

  @override
  State<DesktopWindowPlacementSync> createState() =>
      _DesktopWindowPlacementSyncState();
}

class _DesktopWindowPlacementSyncState extends State<DesktopWindowPlacementSync>
    with WindowListener {
  Timer? _saveTimer;
  bool _listening = false;
  bool _restoring = false;

  bool get _active => widget.enabled && _isDesktopPlatform;

  @override
  void initState() {
    super.initState();
    if (_active) {
      _attach();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_restorePlacement()),
      );
    }
  }

  @override
  void didUpdateWidget(DesktopWindowPlacementSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_active && !_listening) {
      _attach();
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(_restorePlacement()),
      );
    } else if (!_active && _listening) {
      _saveTimer?.cancel();
      _detach();
    }
  }

  void _attach() {
    if (_listening) return;
    windowManager.addListener(this);
    _listening = true;
  }

  void _detach() {
    if (!_listening) return;
    windowManager.removeListener(this);
    _listening = false;
  }

  Future<void> _restorePlacement() async {
    if (!mounted || !_active || !widget.restoreOnStart) return;
    final left = widget.settings.windowLeft;
    final top = widget.settings.windowTop;
    final width = widget.settings.windowWidth;
    final height = widget.settings.windowHeight;
    if (left == null || top == null || width == null || height == null) return;
    if (!left.isFinite ||
        !top.isFinite ||
        !width.isFinite ||
        !height.isFinite) {
      return;
    }
    final clampedWidth = math.max(width, Breakpoints.windowMinWidth);
    final clampedHeight = math.max(height, Breakpoints.windowMinHeight);
    _restoring = true;
    try {
      await _runWindowManager(
        () => windowManager.setBounds(
          Rect.fromLTWH(left, top, clampedWidth, clampedHeight),
        ),
      );
    } finally {
      _restoring = false;
    }
  }

  void _scheduleSave() {
    if (!_active || _restoring) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(widget.debounceDuration, () {
      unawaited(_savePlacement());
    });
  }

  Future<void> _savePlacement() async {
    if (!mounted || !_active) return;
    final maximized = await _runWindowManager(windowManager.isMaximized);
    if (!mounted || maximized != false) return;
    final minimized = await _runWindowManager(windowManager.isMinimized);
    if (!mounted || minimized != false) return;
    final bounds = await _runWindowManager(windowManager.getBounds);
    if (!mounted || bounds == null) return;
    if (!bounds.left.isFinite ||
        !bounds.top.isFinite ||
        !bounds.width.isFinite ||
        !bounds.height.isFinite ||
        bounds.width <= 0 ||
        bounds.height <= 0) {
      return;
    }
    if (widget.settings.windowLeft == bounds.left &&
        widget.settings.windowTop == bounds.top &&
        widget.settings.windowWidth == bounds.width &&
        widget.settings.windowHeight == bounds.height) {
      return;
    }
    await widget.settings.setWindowPlacement(
      left: bounds.left,
      top: bounds.top,
      width: bounds.width,
      height: bounds.height,
    );
  }

  @override
  void onWindowMoved() => _scheduleSave();

  @override
  void onWindowResized() => _scheduleSave();

  @override
  void onWindowClose() {
    if (!_active) return;
    _saveTimer?.cancel();
    unawaited(_savePlacement());
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 桌面自绘标题栏。
///
/// 顶上一行高 52。左边标志，左栏右边那段正中 [center] 放输入框，右边最小化、
/// 最大化、关闭。空白处拖动窗口，双击最大化或还原。Windows 鼠标停在最
/// 大化按钮上弹出系统分屏（runner 对按钮区域返回 HTMAXBUTTON），Mac 保
/// 留系统红黄绿，Linux 按钮位置跟桌面设置，默认右上。
///
/// 只接桌面平台（Windows / macOS / Linux）；移动与 Web 不显示这一行。
class WindowTitleBar extends StatefulWidget implements PreferredSizeWidget {
  const WindowTitleBar({
    super.key,
    this.center,
    this.trailingAction,
    this.leadingWidth = Breakpoints.sidebarExpandedWidth,
  });

  /// 中间槽位，由接线方放搜索 / 命令输入框。
  final Widget? center;

  /// 左边标志区的宽，跟下面左栏同宽。输入框在它右边那一段里居中
  /// （preview app.css .tbar 占第 2、3 列），不是在标志和按钮之间居中。
  /// 左栏收成图标条时标志区仍留够放下标志和名字的宽。
  final double leadingWidth;

  /// 右侧窗口按钮左边的附加动作（例如 1100–1280 时的右栏浮层按钮）。
  final Widget? trailingAction;

  static const double barHeight = 52;

  /// 窗口按钮的高。贴着窗口顶边，比整行矮（preview app.css .wc 高 40）。
  static const double buttonHeight = 40;

  /// 标志加名字需要的最小宽。
  static const double _logoMinWidth = 148;

  /// Windows runner 需要知道最大化按钮的命中区域，用来对 WM_NCHITTEST
  /// 返回 HTMAXBUTTON，系统据此弹出 Snap Layouts。单位是逻辑像素，
  /// 相对窗口右上角。
  static const double maximizeButtonWidth = 46;
  static const double minimizeButtonWidth = 46;
  static const double closeButtonWidth = 46;

  @override
  Size get preferredSize => const Size.fromHeight(barHeight);

  @override
  State<WindowTitleBar> createState() => _WindowTitleBarState();
}

class _WindowTitleBarState extends State<WindowTitleBar> with WindowListener {
  /// Linux 按钮在左边还是右边。跟 gtk-decoration-layout，默认右边。
  bool _linuxButtonsLeft = false;
  bool _maximized = false;
  bool _listening = false;

  static const _platform = MethodChannel('qflistudio/platform');

  @override
  void initState() {
    super.initState();
    if (_isDesktop) {
      windowManager.addListener(this);
      _listening = true;
      unawaited(_syncMaximized());
    }
    if (_isLinux) _loadLinuxButtonLayout();
  }

  Future<void> _syncMaximized() async {
    final maximized = await _runWindowManager(windowManager.isMaximized);
    if (!mounted || maximized == null || _maximized == maximized) return;
    setState(() => _maximized = maximized);
  }

  @override
  void onWindowMaximize() {
    if (!mounted || _maximized) return;
    setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (!mounted || !_maximized) return;
    setState(() => _maximized = false);
  }

  @override
  void dispose() {
    if (_listening) {
      windowManager.removeListener(this);
      _listening = false;
    }
    super.dispose();
  }

  Future<void> _loadLinuxButtonLayout() async {
    try {
      final layout = await _platform.invokeMethod<String>('windowButtonLayout');
      if (!mounted || layout == null) return;
      // "menu:minimize,maximize,close" 冒号左边是左侧按钮，右边是右侧。
      // 只要左侧段含 minimize/maximize/close 就认为按钮在左。
      final colon = layout.indexOf(':');
      final left = colon < 0 ? '' : layout.substring(0, colon);
      setState(() {
        _linuxButtonsLeft =
            left.contains('close') ||
            left.contains('minimize') ||
            left.contains('maximize');
      });
    } on PlatformException {
      // 通道没实现：默认右上。
    } on MissingPluginException {
      // 没有 Linux runner：默认右上。
    }
  }

  static bool get _isDesktop => _isDesktopPlatform;

  @override
  Widget build(BuildContext context) {
    if (!_isDesktop) return const SizedBox.shrink();
    final tokens = qfliTokens(context);
    final isMac = _isMacOS;
    // Mac 留系统红黄绿在左；Linux 跟桌面设置，默认右；Windows 固定右。
    final buttonsLeft = isMac || (_isLinux && _linuxButtonsLeft);
    final buttons = [
      _WindowButton.minimize(tokens: tokens),
      _MaximizeButtonSlot(tokens: tokens, maximized: _maximized),
      _WindowButton.close(tokens: tokens),
      const SizedBox(width: 6),
    ];
    // 桌面磨砂已停用：标题栏始终是不透明桌面底色。
    final barColor = tokens.bgDesktop;
    final leading = Row(
      children: [
        if (buttonsLeft) ...[
          if (isMac) const SizedBox(width: 76) else ...buttons,
        ],
        if (!isMac) ...[
          SizedBox(width: buttonsLeft ? 12 : 18),
          // 标志不收指针，按在它上面也能拖动窗口。
          Flexible(
            child: IgnorePointer(child: _Logo(tokens: tokens)),
          ),
        ],
      ],
    );
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.trailingAction != null) ...[
          SizedBox(
            height: WindowTitleBar.barHeight,
            child: Center(child: widget.trailingAction!),
          ),
          const SizedBox(width: 6),
        ],
        if (!buttonsLeft) ...buttons else const SizedBox(width: 16),
      ],
    );
    final buttonsWidth =
        WindowTitleBar.minimizeButtonWidth +
        WindowTitleBar.maximizeButtonWidth +
        WindowTitleBar.closeButtonWidth +
        6;
    final leadingWidth = math.max(
      widget.leadingWidth,
      buttonsLeft
          ? (isMac ? 88.0 : buttonsWidth + WindowTitleBar._logoMinWidth)
          : WindowTitleBar._logoMinWidth,
    );
    final trailingWidth =
        (buttonsLeft ? 16.0 : buttonsWidth) +
        (widget.trailingAction == null ? 0 : 48);
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: barColor),
      duration: QfliMotion.duration(context, QfliMotion.swap),
      builder: (context, color, child) => Material(color: color, child: child),
      child: SizedBox(
        height: WindowTitleBar.barHeight,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: leadingWidth,
              child: Stack(
                fit: StackFit.expand,
                children: [const _DragArea(), leading],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // 输入框在左栏右边整段里居中，两侧各让出按钮的宽，窗口
                  // 变窄时输入框跟着变窄，不压按钮。
                  final fieldMax = math.max(
                    0.0,
                    constraints.maxWidth - 2 * (trailingWidth + 8),
                  );
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      const _DragArea(),
                      Center(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: fieldMax),
                          child: widget.center ?? const _DefaultCenterSlot(),
                        ),
                      ),
                      Align(alignment: Alignment.topRight, child: trailing),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 默认中间槽：参考图里居中的搜索输入框（.cmd，圆角 8 矩形）。
///
/// 接线方未提供 [WindowTitleBar.center] 时显示。占位，点击弹出命令面板；
/// 输入框正式接入后由 p16 / p9 用 command_field.dart 替换。空白处仍可拖动。
class _DefaultCenterSlot extends StatelessWidget {
  const _DefaultCenterSlot();

  @override
  Widget build(BuildContext context) {
    final tokens = qfliTokens(context);
    final l = StudioLocalizations.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 430),
      child: Container(
        height: 34,
        decoration: BoxDecoration(
          // .cmd 原型是 panel 色圆角 8 矩形，没有描边（t15 不透明）。
          color: tokens.panel,
          borderRadius: QfliTokens.radiusAll,
        ),
        padding: const EdgeInsets.only(left: 11, right: 6),
        child: Row(
          children: [
            SymbolIcon(MaterialSymbols.search, size: 18, color: tokens.mute),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                l.isEnglish
                    ? 'Find a project or say something'
                    : '找项目，或者说一件要做的事',
                style: TextStyle(color: tokens.mute, fontSize: 13.5),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // 右侧 kbd 键帽（原型无背景边框，纯灰字）。
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
              child: Text(
                shortcutLabel('Ctrl K'),
                style: TextStyle(
                  color: tokens.mute,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  height: 1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 空白处拖动窗口、双击最大化或还原。
class _DragArea extends StatefulWidget {
  const _DragArea();

  @override
  State<_DragArea> createState() => _DragAreaState();
}

class _DragAreaState extends State<_DragArea> {
  int _downButtons = 0;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      // DragStartDetails 不带按键信息，先在指针落下时记下按键。
      onPointerDown: (event) => _downButtons = event.buttons,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // startDragging 进入 Windows 模态移动循环后不再归还输入。只认主键：
        // 右键/中键划过标题栏不该把窗口扔进拖动而吃掉之后的点击。
        onPanStart: (_) {
          if (_downButtons & kPrimaryButton == 0) return;
          unawaited(_runWindowManager(windowManager.startDragging));
        },
        onDoubleTap: () async {
          final maximized = await _runWindowManager(windowManager.isMaximized);
          if (maximized == null) return;
          if (maximized) {
            await _runWindowManager(windowManager.unmaximize);
          } else {
            await _runWindowManager(windowManager.maximize);
          }
        },
      ),
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo({required this.tokens});

  final QfliTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: QfliTokens.radiusAll,
          child: Image.asset(
            'assets/product_icons/studio.png',
            package: 'qfli_studio_core',
            width: 26,
            height: 26,
            errorBuilder: (context, error, stackTrace) => Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: tokens.brand,
                borderRadius: QfliTokens.radiusAll,
              ),
              alignment: Alignment.center,
              child: Text(
                'Q',
                style: TextStyle(
                  color: tokens.onBrand,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        Flexible(
          child: Text(
            'QFLIStudioN',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: TextStyle(
              color: tokens.ink,
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// 最大化按钮槽：上报命中矩形给 Windows runner，用于 Snap Layouts。
///
/// 其他平台直接画 [_WindowButton.maximize]，Windows 先用 LayoutBuilder
/// 把按钮相对窗口右上角的矩形经方法通道发给 runner，runner 在
/// WM_NCHITTEST 里对这块区域返回 HTMAXBUTTON，系统弹出 Snap Layouts。
class _MaximizeButtonSlot extends StatefulWidget {
  const _MaximizeButtonSlot({required this.tokens, required this.maximized});

  final QfliTokens tokens;
  final bool maximized;

  @override
  State<_MaximizeButtonSlot> createState() => _MaximizeButtonSlotState();
}

class _MaximizeButtonSlotState extends State<_MaximizeButtonSlot> {
  /// 上一次上报的命中矩形载荷。没变化就不再发通道消息：每次重建后重复上报
  /// 会让 runner 在 WM_NCHITTEST 热点期反复处理同一块区域。
  ({double right, double top, double width, double height})? _lastReported;

  Future<void> _sendMaximizeRect(
    ({double right, double top, double width, double height}) payload,
  ) async {
    try {
      await qfliTitleBarChannel.invokeMethod<void>('setMaximizeButtonRect', {
        'right': payload.right,
        'top': payload.top,
        'width': payload.width,
        'height': payload.height,
      });
    } on MissingPluginException {
      // 没有桌面 runner：忽略。
    } on PlatformException {
      // runner 不支持或报错：忽略。
    }
  }

  void _reportRect(Size mediaSize, double scale, Rect unscaledRect) {
    if (!_isWindows) return;
    final windowWidth = mediaSize.width * scale;
    // 相对窗口右上角的偏移：right 是按钮左边缘到窗口右边缘的距离（未缩放窗口逻辑像素）。
    final payload = (
      right: windowWidth - unscaledRect.left,
      top: unscaledRect.top,
      width: unscaledRect.width,
      height: unscaledRect.height,
    );
    if (_lastReported == payload) return;
    _lastReported = payload;
    unawaited(_sendMaximizeRect(payload));
  }

  @override
  Widget build(BuildContext context) {
    final button = _WindowButton.maximize(
      tokens: widget.tokens,
      maximized: widget.maximized,
    );
    if (!_isWindows) return button;
    final scale = UiZoom.scaleOf(context);
    final mediaSize = MediaQuery.sizeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !context.mounted) return;
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          final topLeft = box.localToGlobal(Offset.zero);
          final bottomRight = box.localToGlobal(
            box.size.bottomRight(Offset.zero),
          );
          _reportRect(mediaSize, scale, Rect.fromPoints(topLeft, bottomRight));
        });
        return button;
      },
    );
  }
}

enum _WindowButtonKind { minimize, maximize, close }

/// 一个自绘窗口按钮：46×40，贴窗口顶边，悬停换底色。关闭按钮悬停用主题错误色。
class _WindowButton extends StatefulWidget {
  const _WindowButton._(
    this.kind, {
    required this.tokens,
    this.maximized = false,
  });

  factory _WindowButton.minimize({required QfliTokens tokens}) =>
      _WindowButton._(_WindowButtonKind.minimize, tokens: tokens);
  factory _WindowButton.maximize({
    required QfliTokens tokens,
    required bool maximized,
  }) => _WindowButton._(
    _WindowButtonKind.maximize,
    tokens: tokens,
    maximized: maximized,
  );
  factory _WindowButton.close({required QfliTokens tokens}) =>
      _WindowButton._(_WindowButtonKind.close, tokens: tokens);

  final _WindowButtonKind kind;
  final QfliTokens tokens;
  final bool maximized;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hover = false;

  double get _width => switch (widget.kind) {
    _WindowButtonKind.minimize => WindowTitleBar.minimizeButtonWidth,
    _WindowButtonKind.maximize => WindowTitleBar.maximizeButtonWidth,
    _WindowButtonKind.close => WindowTitleBar.closeButtonWidth,
  };

  Future<void> _tap() async {
    switch (widget.kind) {
      case _WindowButtonKind.minimize:
        await _runWindowManager(windowManager.minimize);
      case _WindowButtonKind.maximize:
        final maximized = await _runWindowManager(windowManager.isMaximized);
        if (maximized == null) return;
        if (maximized) {
          await _runWindowManager(windowManager.unmaximize);
        } else {
          await _runWindowManager(windowManager.maximize);
        }
      case _WindowButtonKind.close:
        await _runWindowManager(windowManager.close);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = StudioLocalizations.of(context);
    final label = switch (widget.kind) {
      _WindowButtonKind.minimize => l.windowMinimize,
      _WindowButtonKind.maximize =>
        widget.maximized ? l.windowRestore : l.windowMaximize,
      _WindowButtonKind.close => l.windowClose,
    };
    final isClose = widget.kind == _WindowButtonKind.close;
    final hoverBg = isClose
        ? widget.tokens.error
        : widget.tokens.ink.withValues(alpha: 0.06);
    // 关闭按钮悬停是红底，图标用 onError 角色保证看得清。
    final iconColor = _hover && isClose
        ? Theme.of(context).colorScheme.onError
        : widget.tokens.ink;
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _tap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              width: _width,
              height: WindowTitleBar.buttonHeight,
              color: _hover ? hoverBg : Colors.transparent,
              alignment: Alignment.center,
              child: SymbolIcon(
                _icon(widget.kind, maximized: widget.maximized),
                size: widget.kind == _WindowButtonKind.maximize ? 14 : 16,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }

  static String _icon(_WindowButtonKind kind, {required bool maximized}) =>
      switch (kind) {
        _WindowButtonKind.minimize => MaterialSymbols.minimize,
        _WindowButtonKind.maximize =>
          maximized ? MaterialSymbols.filterNone : MaterialSymbols.cropSquare,
        _WindowButtonKind.close => MaterialSymbols.close,
      };
}
