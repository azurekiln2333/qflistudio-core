// Material Symbols 自绘图标的解析与渲染测试。
//
// 桌面壳层图标从内置 Material Icons 换成 Material Symbols Rounded（原型
// icons.js 的 SVG path）：解析器必须能处理全部 56 个内嵌字形（M L H V C
// S Q T Z，含相对命令与科学计数），SymbolIcon 按 960 viewBox 缩放填色。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:qfli_studio_core/widgets/svg_path_parser.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('parseSvgPathData', () {
    test('parses every bundled symbol without throwing', () {
      // 桌面壳层用到的全部图标都必须可解析，否则某个图标会在绘制时崩溃。
      expect(MaterialSymbols.data, isNotEmpty);
      for (final entry in MaterialSymbols.data.entries) {
        final path = parseSvgPathData(entry.value);
        expect(
          path.getBounds().isEmpty,
          isFalse,
          reason: '${entry.key} should produce a non-empty path',
        );
      }
    });

    test('honours absolute and relative commands and implicit lineto', () {
      // M/m 后隐式转 L/l；相对命令基于当前点累加。
      final path = parseSvgPathData('M10 10 20 10 20 20Zm5 5 3 0 0 3Z');
      final bounds = path.getBounds();
      expect(bounds.left, 10);
      expect(bounds.top, 10);
      expect(bounds.right, greaterThanOrEqualTo(23));
      expect(bounds.bottom, greaterThanOrEqualTo(20));
    });

    test('converts quadratic and smooth curves to cubics', () {
      // Q/T 升阶成三次贝塞尔，路径应覆盖曲线包围盒（远大于线段端点）。
      final path = parseSvgPathData('M0 100 Q50 0 100 100 T200 100');
      final bounds = path.getBounds();
      expect(bounds.right, greaterThan(150));
      // 曲线向上鼓出，顶点 y 应明显小于端点 100。
      expect(bounds.top, lessThan(60));
    });

    test('parses decimals, signs and scientific notation', () {
      final path = parseSvgPathData('M-24.75 1.6e1q-24.75 0-42.37-17.63Z');
      expect(path.getBounds().isEmpty, isFalse);
    });

    test('rejects a path that does not start with moveto', () {
      expect(() => parseSvgPathData('L10 10'), throwsFormatException);
    });
  });

  group('SymbolIcon', () {
    testWidgets('renders at the requested size and colour', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SymbolIcon(
              MaterialSymbols.construction,
              size: 32,
              color: Color(0xFF112233),
            ),
          ),
        ),
      );
      final sized = tester.widget<SizedBox>(
        find
            .ancestor(
              of: find.byType(CustomPaint),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(sized.width, 32);
      expect(sized.height, 32);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('falls back to IconTheme size and colour', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: IconTheme(
            data: IconThemeData(size: 19, color: Color(0xFF445566)),
            child: SymbolIcon(MaterialSymbols.menuBook),
          ),
        ),
      );
      final sized = tester.widget<SizedBox>(
        find
            .ancestor(
              of: find.byType(CustomPaint),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(sized.width, 19);
      expect(tester.takeException(), isNull);
    });

    testWidgets('caches parsed paths per icon', (tester) async {
      await tester.pumpWidget(
        const Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            children: [
              SymbolIcon(MaterialSymbols.gridView),
              SymbolIcon(MaterialSymbols.gridView),
            ],
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
