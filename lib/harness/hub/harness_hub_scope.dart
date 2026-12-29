// 把一份共享的 HarnessHub 暴露给整棵子树。
//
// 工作台（LargeScreenScope）在页面外装配好 hub，页面里任何「按项目找会话」
// 的逻辑（打开项目时直接选中对应会话）从这里取，不再各自建第二份连接。

import 'package:flutter/widgets.dart';

import 'harness_hub.dart';

/// 共享 [HarnessHub] 的作用域。
///
/// 与 GitHubScope 同一模式：[maybeOf] 找不到时返回 null，调用方退回
/// 「没有共享 hub」的旧行为，独立路由与测试依然可用。
class HarnessHubScope extends InheritedNotifier<HarnessHub> {
  const HarnessHubScope({
    super.key,
    required HarnessHub hub,
    required super.child,
  }) : super(notifier: hub);

  /// 共享的 hub；子树里没有作用域时为 null。
  static HarnessHub? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<HarnessHubScope>()
      ?.notifier;

  /// 只读 hub 不订阅重建：打开项目这类一次性动作用它。
  static HarnessHub? read(BuildContext context) {
    final element =
        context.getElementForInheritedWidgetOfExactType<HarnessHubScope>();
    final widget = element?.widget;
    return widget is HarnessHubScope ? widget.notifier : null;
  }
}
