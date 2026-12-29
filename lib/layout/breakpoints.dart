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

  /// 侧栏展开时的宽度。
  static const double sidebarExpandedWidth = 208;

  /// 侧栏收起为纯图标时的宽度。
  static const double sidebarCollapsedWidth = 64;

  /// 右栏展开时的宽度。
  static const double sideStackWidth = 292;

  /// 顶部标题栏的高度。左标志、中间输入框、右窗口按钮。
  static const double titleBarHeight = 52;

  /// 顶部常显输入框的高度。
  static const double commandFieldHeight = 34;

  // ---- 左右栏拖宽（所有者第 13 条）。数值只放这里。 ----

  /// 左栏可拖宽度：最小、默认、最大。
  static const double railMin = 180;
  static const double railDefault = 208;
  static const double railMax = 320;

  /// 右栏可拖宽度：最小、默认、最大。
  static const double sideMin = 260;
  static const double sideDefault = 292;
  static const double sideMax = 420;

  /// 中间主区最小宽度。拖到它之前任何栏都先停住。
  static const double mainMin = 640;

  /// 分隔线可抓的宽度（悬停命中区）。
  static const double paneDividerHitWidth = 6;

  // ---- 四档窗口宽度（values live here）。 ----
  // tier4 >=1280：rail + center + right；tier3 1100–1280：rail + center，
  // 右栏收成右上角按钮；tier2 720–1100：rail 收成 64 图标条；tier1 <720：
  // rail 变抽屉。边界沿用上面的 sidebarPersistent / threePane /
  // sidebarExpanded，不另写数值。
  static const double tier1Max = sidebarPersistent; // <720
  static const double tier2Max = threePane; // 720–1100
  static const double tier3Max = sidebarExpanded; // 1100–1280
  // tier4：>= sidebarExpanded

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
