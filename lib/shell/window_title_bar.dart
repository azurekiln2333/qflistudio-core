import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../i18n/studio_localizations.dart';
import '../layout/breakpoints.dart';
import '../theme/qfli_motion.dart';
import '../theme/qfli_tokens.dart';
import '../widgets/material_symbols.dart';

/// 标题栏与窗口背景共用的原生通道。与 qflistudio-next runner 约定：
///   - `setMaximizeButtonRect`：Windows Snap Layouts 命中矩形。
///   - `setWindowBackdrop`：切换原生窗口磨砂材质（见 [setWindowBackdrop]）。
const MethodChannel qfliTitleBarChannel = MethodChannel('qflistudio/title_bar');

bool get _isDesktopPlatform =>
    Platform.isWindows || Platform.isMacOS || Platform.isLinux;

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

class _WindowTitleBarState extends State<WindowTitleBar> {
  /// Linux 按钮在左边还是右边。跟 gtk-decoration-layout，默认右边。
  bool _linuxButtonsLeft = false;

  static const _platform = MethodChannel('qflistudio/platform');

  @override
  void initState() {
    super.initState();
    if (Platform.isLinux) _loadLinuxButtonLayout();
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
    final isMac = Platform.isMacOS;
    // Mac 留系统红黄绿在左；Linux 跟桌面设置，默认右；Windows 固定右。
    final buttonsLeft = isMac || (Platform.isLinux && _linuxButtonsLeft);
    final buttons = [
      _WindowButton.minimize(tokens: tokens),
      _MaximizeButtonSlot(tokens: tokens),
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
                'Ctrl K',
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
      // DragStartDetails 不带按键信息，先在指针落下时记下按键。
      onPointerDown: (event) => _downButtons = event.buttons,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // startDragging 进入 Windows 模态移动循环后不再归还输入。只认主键：
        // 右键/中键划过标题栏不该把窗口扔进拖动而吃掉之后的点击。
        onPanStart: (_) {
          if (_downButtons & kPrimaryButton == 0) return;
          windowManager.startDragging();
        },
        onDoubleTap: () async {
          final maximized = await windowManager.isMaximized();
          if (maximized) {
            await windowManager.unmaximize();
          } else {
            await windowManager.maximize();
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
class _MaximizeButtonSlot extends StatelessWidget {
  const _MaximizeButtonSlot({required this.tokens});

  final QfliTokens tokens;

  /// 上一次上报的命中矩形。没变化就不再发通道消息：每次重建后重复上报
  /// 会让 runner 在 WM_NCHITTEST 热点期反复处理同一块区域。
  static Rect? _lastReported;

  void _reportRect(BuildContext context, Rect rect) {
    if (!Platform.isWindows) return;
    if (_lastReported == rect) return;
    _lastReported = rect;
    final size = MediaQuery.sizeOf(context);
    // 相对窗口右上角的偏移：right 是按钮左边缘到窗口右边缘的距离。
    final right = size.width - rect.left;
    unawaited(
      qfliTitleBarChannel.invokeMethod<void>('setMaximizeButtonRect', {
        'right': right,
        'top': rect.top,
        'width': rect.width,
        'height': rect.height,
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isWindows) return _WindowButton.maximize(tokens: tokens);
    return LayoutBuilder(
      builder: (context, constraints) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          final origin = box.localToGlobal(Offset.zero);
          _reportRect(context, origin & box.size);
        });
        return _WindowButton.maximize(tokens: tokens);
      },
    );
  }
}

enum _WindowButtonKind { minimize, maximize, close }

/// 一个自绘窗口按钮：46×40，贴窗口顶边，悬停换底色。关闭按钮悬停用主题错误色。
class _WindowButton extends StatefulWidget {
  const _WindowButton._(this.kind, {required this.tokens});

  factory _WindowButton.minimize({required QfliTokens tokens}) =>
      _WindowButton._(_WindowButtonKind.minimize, tokens: tokens);
  factory _WindowButton.maximize({required QfliTokens tokens}) =>
      _WindowButton._(_WindowButtonKind.maximize, tokens: tokens);
  factory _WindowButton.close({required QfliTokens tokens}) =>
      _WindowButton._(_WindowButtonKind.close, tokens: tokens);

  final _WindowButtonKind kind;
  final QfliTokens tokens;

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
        await windowManager.minimize();
      case _WindowButtonKind.maximize:
        final maximized = await windowManager.isMaximized();
        if (maximized) {
          await windowManager.unmaximize();
        } else {
          await windowManager.maximize();
        }
      case _WindowButtonKind.close:
        await windowManager.close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isClose = widget.kind == _WindowButtonKind.close;
    final hoverBg = isClose
        ? widget.tokens.error
        : widget.tokens.ink.withValues(alpha: 0.06);
    // 关闭按钮悬停是红底，图标用 onError 角色保证看得清。
    final iconColor = _hover && isClose
        ? Theme.of(context).colorScheme.onError
        : widget.tokens.ink;
    return MouseRegion(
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
            _icon(widget.kind),
            size: widget.kind == _WindowButtonKind.maximize ? 14 : 16,
            color: iconColor,
          ),
        ),
      ),
    );
  }

  static String _icon(_WindowButtonKind kind) => switch (kind) {
    _WindowButtonKind.minimize => MaterialSymbols.minimize,
    _WindowButtonKind.maximize => MaterialSymbols.cropSquare,
    _WindowButtonKind.close => MaterialSymbols.close,
  };
}
