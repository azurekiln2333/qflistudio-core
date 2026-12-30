import 'package:flutter/material.dart';

import '../layout/breakpoints.dart';
import '../store/settings_store.dart';
import '../widgets/material_symbols.dart';

/// 左右两栏的拖宽控制（所有者第 13 条）。
///
/// 数值只从 [Breakpoints] 取：左栏 180/208/320，右栏 260/292/420，中间主区
/// 最小 640，分隔线可抓 6。拖到任何一个限度就停住，不盖住别的栏也不溢出。
///
/// 窗口变窄先把右栏缩到最小，再缩左栏，还不够（主区保不住 640）就由接线方
/// 按四档收起；窗口变宽后恢复用户拖过的宽度。64 图标条和抽屉不由这里管，
/// 它们不能拖。宽度经 [attachStore] 存进本机 settings.json，下次打开还在，
/// 读出来先按当前窗口重新限一遍。
///
/// 编辑器文件树的 220–480 拖宽在 `LargeScreenController`，与这里无关。
/// 窗口限宽后的状态：
/// - [fits]：两栏按用户拖的宽度都容得下。
/// - [shrinkRight]：右栏被压到最小，左栏还是用户拖的宽度。
/// - [shrinkLeft]：右栏已到最小，左栏也被压小。
/// - [collapse]：主区保不住 640，接线方按四档收起。
enum PaneFit { fits, shrinkRight, shrinkLeft, collapse }

class DesktopPaneLayout extends ChangeNotifier {
  /// 用户拖过的宽度。窗口限宽不改这两个值，所以窗口变宽能恢复。
  double _leftUser = Breakpoints.railDefault;
  double _rightUser = Breakpoints.sideDefault;

  /// 当前窗口下实际显示的宽度，由 [_applyWindowWidth] 算出。
  double _left = Breakpoints.railDefault;
  double _right = Breakpoints.sideDefault;
  double _windowWidth = 0;

  SettingsStore? _store;

  /// 左栏当前显示宽度。
  double get leftWidth => _left;

  /// 右栏当前显示宽度。
  double get rightWidth => _right;

  /// 左栏用户拖的宽度（未限窗口前）。
  double get leftUserWidth => _leftUser;

  /// 右栏用户拖的宽度（未限窗口前）。
  double get rightUserWidth => _rightUser;

  /// 窗口宽度是否还容得下两栏（主区保得住 640）。false 时接线方按四档收起。
  bool get fits => _fit != PaneFit.collapse;

  PaneFit _fit = PaneFit.fits;

  /// 当前窗口限宽后的状态。
  PaneFit get fit => _fit;

  /// 从本机读出存的宽度，按当前窗口重新限一遍。窗口宽度未知时只限自身范围。
  void attachStore(SettingsStore store) {
    _store = store;
    _leftUser = _clampLeft(store.paneSidebarWidth);
    _rightUser = _clampRight(store.paneSideStackWidth);
    _applyWindowWidth(_windowWidth);
  }

  /// 拖动左栏分隔线。dx 为水平增量（向右为正，左栏变宽）。
  ///
  /// 拖到最小或最大停住；同时不许把主区压到 640 以下。返回是否有变化。
  bool dragLeftBy(double dx) {
    final next = _clampLeft(_leftUser + dx);
    final limited = _limitLeftForCenter(next);
    if ((limited - _leftUser).abs() < 0.1) return false;
    _leftUser = limited;
    // 用户手势必须立刻反映到界面上，这里要通知监听方重建。
    _applyWindowWidth(_windowWidth, notify: true);
    _persist();
    return true;
  }

  /// 拖动右栏分隔线。dx 为水平增量（向左为正，右栏变宽；接线方把方向调好）。
  bool dragRightBy(double dx) {
    final next = _clampRight(_rightUser + dx);
    final limited = _limitRightForCenter(next);
    if ((limited - _rightUser).abs() < 0.1) return false;
    _rightUser = limited;
    // 用户手势必须立刻反映到界面上，这里要通知监听方重建。
    _applyWindowWidth(_windowWidth, notify: true);
    _persist();
    return true;
  }

  /// 双击左栏分隔线恢复默认宽度。
  void resetLeft() {
    if ((_leftUser - Breakpoints.railDefault).abs() < 0.1) return;
    _leftUser = Breakpoints.railDefault;
    _applyWindowWidth(_windowWidth, notify: true);
    _persist();
  }

  /// 双击右栏分隔线恢复默认宽度。
  void resetRight() {
    if ((_rightUser - Breakpoints.sideDefault).abs() < 0.1) return;
    _rightUser = Breakpoints.sideDefault;
    _applyWindowWidth(_windowWidth, notify: true);
    _persist();
  }

  /// 窗口宽度变了。先缩右栏到最小，再缩左栏，还不够返回 [PaneFit.collapse]。
  /// 窗口变宽时 [_leftUser]/[_rightUser] 没变，自然恢复用户拖过的宽度。
  PaneFit applyWindowWidth(double windowWidth, {bool notify = true}) =>
      _applyWindowWidth(windowWidth, notify: notify);

  PaneFit _applyWindowWidth(double windowWidth, {bool notify = false}) {
    _windowWidth = windowWidth;
    var left = _leftUser;
    var right = _rightUser;
    var fit = PaneFit.fits;
    if (windowWidth > 0) {
      // 主区至少 640。先缩右到最小，再缩左到最小。
      final limitedRight = _limitRightForCenter(right, left: left);
      if (limitedRight < right - 0.1) fit = PaneFit.shrinkRight;
      right = limitedRight;
      final limitedLeft = _limitLeftForCenter(left, right: right);
      if (limitedLeft < left - 0.1) fit = PaneFit.shrinkLeft;
      left = limitedLeft;
      if (windowWidth - left - right < Breakpoints.mainMin) {
        fit = PaneFit.collapse;
      }
    }
    final changed =
        (left - _left).abs() >= 0.1 ||
        (right - _right).abs() >= 0.1 ||
        fit != _fit;
    _left = left;
    _right = right;
    _fit = fit;
    if (notify && changed) notifyListeners();
    return fit;
  }

  double _clampLeft(double width) =>
      width.clamp(Breakpoints.railMin, Breakpoints.railMax);

  double _clampRight(double width) =>
      width.clamp(Breakpoints.sideMin, Breakpoints.sideMax);

  /// 不让右栏把主区压到 640 以下。窗口未知时不限；窗口过窄（连最小都放不
  /// 下）时保持最小，由 [PaneFit.collapse] 交给接线方收起。
  double _limitRightForCenter(double width, {double? left}) {
    if (_windowWidth <= 0) return width;
    final l = left ?? _leftUser;
    final maxRight = (_windowWidth - l - Breakpoints.mainMin)
        .clamp(Breakpoints.sideMin, double.infinity)
        .toDouble();
    return width.clamp(Breakpoints.sideMin, maxRight).toDouble();
  }

  /// 不让左栏把主区压到 640 以下。窗口未知时不限；窗口过窄时保持最小。
  double _limitLeftForCenter(double width, {double? right}) {
    if (_windowWidth <= 0) return width;
    final r = right ?? _rightUser;
    final maxLeft = (_windowWidth - r - Breakpoints.mainMin)
        .clamp(Breakpoints.railMin, double.infinity)
        .toDouble();
    return width.clamp(Breakpoints.railMin, maxLeft).toDouble();
  }

  void _persist() {
    final store = _store;
    if (store == null) return;
    store.setPaneWidths(sidebar: _leftUser, sideStack: _rightUser);
  }
}

/// 左右栏之间的分隔线。平时不显眼，鼠标移上去变成左右箭头，可抓范围
/// [Breakpoints.paneDividerHitWidth]。双击恢复默认宽度。64 图标条和抽屉不
/// 渲染它（不能拖）。
class PaneDivider extends StatefulWidget {
  const PaneDivider({super.key, required this.onDragBy, required this.onReset});

  /// 拖动了多少水平增量。右栏分隔线由调用方把方向调好再传。
  final ValueChanged<double> onDragBy;

  /// 双击恢复默认。
  final VoidCallback onReset;

  static const ValueKey<String> hitKey = ValueKey<String>('pane-divider-hit');

  @override
  State<PaneDivider> createState() => _PaneDividerState();
}

class _PaneDividerState extends State<PaneDivider> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        key: PaneDivider.hitKey,
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) => widget.onDragBy(details.delta.dx),
        onDoubleTap: widget.onReset,
        child: SizedBox(
          width: Breakpoints.paneDividerHitWidth,
          height: double.infinity,
          child: Center(
            child: AnimatedOpacity(
              opacity: _hover ? 1 : 0,
              duration: const Duration(milliseconds: 100),
              child: SymbolIcon(
                MaterialSymbols.swapHoriz,
                size: 14,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
