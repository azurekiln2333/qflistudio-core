// 玻璃启用判定：用户偏好、平台能力、系统无障碍开关。
//
// 规则见 qflistudio-next `.trellis/tasks/12-26-workbench-ui/design.md`。
// 回退条件（任一成立即纯色）：
//   1. 用户在「设置 > 外观 > 玻璃效果」里选「关」。
//   2. 系统开了高对比度（MediaQuery.highContrastOf）。
//   3. 系统开了「降低透明度」。Flutter MediaQuery 没这一项，走原生通道
//      `qflistudio/accessibility` 的 `getReduceTransparency`，做法与
//      `lib/layout/app_form_factor.dart` 一致。
//   4. 低内存设备，或者滚动时连续掉帧（运行时降级信号，由调用方注入）。
//   5. HarmonyOS：auto 按关处理，用户明确选「开」才启用。
//   6. 桌面（Windows / macOS / Linux）：一律关（t15，磨砂半透明既丑又卡，
//      也是侧边栏卡死的第一根因），用户选「开」也不放宽。
//   7. 安卓 API 29 以下（这些机器不走 Impeller，模糊成本不可控），SDK
//      版本由 `qflistudio/accessibility` 的 `getSdkInt` 读出。API 级别
//      未知（探针失败、原生未实现或回了无法识别的值）时同样按关处理。

import 'dart:async' show TimeoutException;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// 「无障碍能力」原生通道。
///
/// 承载两个方法：
///   - `getReduceTransparency`：系统「降低透明度」开关，三端都该实现。
///   - `getSdkInt`：安卓 API 级别，只有安卓实现有意义；其它端返回 null 即可。
///
/// 与 `qflistudio/form_factor` 一个做法：原生能读就读，读不到按安全值回退。
const MethodChannel qfliAccessibilityChannel = MethodChannel(
  'qflistudio/accessibility',
);

/// 等原生回值的上限。原生卡住不该拖住首帧，到点就用 false 回退。
const Duration _nativeProbeTimeout = Duration(milliseconds: 200);

/// 用户在「设置 > 外观 > 玻璃效果」里的选择。
enum QfliGlassPreference {
  /// 默认。跟随系统能力与无障碍开关，HarmonyOS 上按关处理。
  auto,

  /// 强制开。系统能模糊就模糊，忽略 HarmonyOS 默认关。
  on,

  /// 强制关。任何设备都用纯色。
  off,
}

/// 解析当前是否启用玻璃（同步部分）。
///
/// [preference] 是用户设置；[highContrast] 与 [reduceTransparency] 来自系统
/// （后者由原生通道读出后传入，测试时直接注入）；[lowMemory] 是运行时降级
/// 信号（低内存设备或滚动连续掉帧），由调用方注入，默认 false。
/// [operatingSystem] 与 [androidSdkInt] 用来判定平台能力，测试时注入，
/// 默认从 `Platform` 读。
///
/// 返回 true 才允许模糊；false 一律纯色。
///
/// 安卓 SDK 版本是异步读到的，调用方要在 [androidSdkInt] 里传入
/// [probeAndroidSdkInt] 的结果；传 null 视为「未知」，按关处理。
bool resolveQfliGlassEnabled({
  required QfliGlassPreference preference,
  required bool highContrast,
  required bool reduceTransparency,
  bool lowMemory = false,
  String? operatingSystem,
  int? androidSdkInt,
}) {
  if (preference == QfliGlassPreference.off) return false;
  if (highContrast || reduceTransparency || lowMemory) return false;

  if (kIsWeb) return true; // Web 上没有 Impeller 差别，交给浏览器。
  final os = (operatingSystem ?? Platform.operatingSystem).toLowerCase();

  // HarmonyOS：首版默认纯色，只有用户明确选「开」才启用。
  if (os == 'ohos' || os == 'harmonyos') {
    return preference == QfliGlassPreference.on;
  }

  // 桌面：磨砂已停用（t15）。任何偏好都纯色，界面不再走半透明分支，
  // setWindowBackdrop 只发 material: 'none'（见 window_title_bar.dart）。
  if (os == 'windows' || os == 'macos' || os == 'linux') {
    return false;
  }

  // 安卓：API 29 以下不走 Impeller，模糊成本不可控，退回纯色。API 级别
  // 未知（探针失败、原生未实现、回了无法识别的值，或探针还没返回）也按
  // 关处理：宁可在能模糊的机器上先纯色，也不在不能模糊的机器上掉帧。
  // 即使用户选「开」也不放宽——系统能力优先于用户偏好。
  if (os == 'android') {
    final sdk = androidSdkInt;
    if (sdk == null || sdk < 29) return false;
  }

  return true;
}

/// 异步探安卓 SDK 版本。
///
/// [channel] 供测试注入，默认用 [qfliAccessibilityChannel]。
/// 原生缺席、抛错、超时或回无法识别的值时按 null 处理，调用方据此按
/// 「未知 API」回退纯色。
Future<int?> probeAndroidSdkInt({MethodChannel? channel}) async {
  final probe = channel ?? qfliAccessibilityChannel;
  try {
    final reported = await probe
        .invokeMethod<Object?>('getSdkInt')
        .timeout(_nativeProbeTimeout);
    if (reported is int) return reported;
    return null;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  } on TimeoutException {
    return null;
  }
}

/// 异步探「降低透明度」。
///
/// [channel] 供测试注入，默认用 [qfliAccessibilityChannel]。
/// 原生缺席、抛错、超时或回无法识别的值时按 false 处理。
Future<bool> probeReduceTransparency({MethodChannel? channel}) async {
  final probe = channel ?? qfliAccessibilityChannel;
  try {
    final reported = await probe
        .invokeMethod<Object?>('getReduceTransparency')
        .timeout(_nativeProbeTimeout);
    return reported == true;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  } on TimeoutException {
    return false;
  }
}
