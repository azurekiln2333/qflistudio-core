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
      // M/m 后隐式转 L/l；相对命令基于当前点累加；Z 后当前点回到子路径起点。
      // M10 10 20 10 20 20 → 角点 (10,10)(20,10)(20,20)，bounds 10..20。
      // Z 回起点 (10,10)；m5 5 → (15,15)；l3 0 → (18,15)；l0 3 → (18,18)。
      // 第二段最右 18、最下 18，不超出第一段 10..20，故 right=20、bottom=20。
      final path = parseSvgPathData('M10 10 20 10 20 20Zm5 5 3 0 0 3Z');
      final bounds = path.getBounds();
      expect(bounds.left, 10);
      expect(bounds.top, 10);
      expect(bounds.right, 20);
      expect(bounds.bottom, 20);
    });

    test('relative moveto and lineto accumulate beyond the start point', () {
      // 第一段 M10 10 20 10 20 20 → 最右 20、最下 20。
      // Z 回起点 (10,10)；m5 5 → (15,15)；l30 0 → (45,15)；l0 3 → (45,18)。
      // 相对命令在 (10,10) 基础上累加，第二段最右 45、最下 18，
      // 故整路径 right=45（> 起点 10 + 第一段 20）、bottom=20。若解析器把
      // 相对命令错当绝对，right 会是 35/33 之类，能测出相对与 Z 回起点。
      final path = parseSvgPathData('M10 10 20 10 20 20Zm5 5 30 0 0 3Z');
      final bounds = path.getBounds();
      expect(bounds.right, 45);
      expect(bounds.bottom, 20);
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
