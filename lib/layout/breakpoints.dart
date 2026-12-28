/// 工作台断点。
///
/// 新代码只能从这里取断点数值，不得在别处另写。见 design.md §3。
abstract final class Breakpoints {
  /// 侧边栏由抽屉改为常驻的最小宽度。
  static const double sidebarPersistent = 720;

  /// 主体由单区改为「编辑器 + 对话流」并排的最小宽度。
  static const double threePane = 1100;

  /// 侧栏展开为 208 宽并保留右栏的最小宽度。
  static const double sidebarExpanded = 1280;

  /// 侧边栏常驻时的宽度。
  ///
  /// 300 而不是 280：280 下深层文件的文件名经常被截成省略号。
  static const double sidebarWidth = 300;

  /// 侧栏展开时的宽度。
  static const double sidebarExpandedWidth = 208;

  /// 侧栏收起为纯图标时的宽度。
  static const double sidebarCollapsedWidth = 64;

  /// 右栏展开时的宽度。
  static const double sideStackWidth = 292;

  /// 宽屏下对话流栏的宽度。
  ///
  /// 400 而不是 360：360 时输入卡片的权限与推理强度只剩图标。
  static const double agentPaneWidth = 400;

  /// 桌面窗口最小宽度。屏幕可用区域更小时以屏幕为准。
  static const double windowMinWidth = 900;

  /// 桌面窗口最小高度。屏幕可用区域更小时以屏幕为准。
  static const double windowMinHeight = 560;
}

/// 工作台的三种宽度形态。
enum WorkbenchLayout { narrow, medium, wide }

/// 按可用宽度判定形态。布局只读此结果，不另外判断宽度。
WorkbenchLayout layoutOf(double width) {
  if (width < Breakpoints.sidebarPersistent) return WorkbenchLayout.narrow;
  if (width < Breakpoints.threePane) return WorkbenchLayout.medium;
  return WorkbenchLayout.wide;
}

/// 桌面侧栏宽度。只读此结果，不另外判断宽度。
double railWidthOf(double width) {
  if (width < Breakpoints.sidebarPersistent) return 0;
  if (width < Breakpoints.threePane) return Breakpoints.sidebarCollapsedWidth;
  return Breakpoints.sidebarExpandedWidth;
}

/// 桌面右栏是否常驻展开。只读此结果，不另外判断宽度。
bool sideStackAlwaysVisible(double width) =>
    width >= Breakpoints.sidebarExpanded;
