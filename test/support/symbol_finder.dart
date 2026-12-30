// 测试用的 Material Symbols 图标定位。
//
// 桌面壳层图标是 [SymbolIcon] 自绘（Material Symbols Rounded），不能再用
// `find.byIcon(Icons.x)` 找。同一个画面常有多个 SymbolIcon，按 `symbol`
// 字段精确定位某一个，避免 `find.byType(SymbolIcon)` 命中多个或强转失败。

import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';

/// 按 [MaterialSymbols] 的图标名找一个 [SymbolIcon]，例如
/// `findSymbol(MaterialSymbols.chevronRight)`。
Finder findSymbol(String symbol) => find.byWidgetPredicate(
  (widget) => widget is SymbolIcon && widget.symbol == symbol,
  description: 'SymbolIcon($symbol)',
);
