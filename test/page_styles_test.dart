import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/shell/large_screen_controller.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/page_styles.dart';
import 'package:qfli_studio_core/widgets/tool_widgets.dart';

/// The tutorial and tools pages follow the home page's type and filter states.
void main() {
  Future<BuildContext> pump(
    WidgetTester tester, {
    required bool desktop,
    ThemeData? theme,
    Widget child = const SizedBox.expand(key: ValueKey('page')),
  }) async {
    Widget body = child;
    if (desktop) {
      final controller = LargeScreenController();
      addTearDown(controller.dispose);
      body = LargeScreenScope(controller: controller, child: child);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        home: Material(child: body),
      ),
    );
    return tester.element(find.byWidget(child));
  }

  for (final theme in [AppTheme.light, AppTheme.dark]) {
    final name = theme.brightness.name;

    testWidgets('phone text and filters match the home, $name', (tester) async {
      final context = await pump(tester, desktop: false, theme: theme);
      final tokens = qfliTokens(context);
      expect(PageText.group(context)?.fontSize, 22);
      expect(PageText.group(context)?.color, tokens.ink);
      expect(PageText.caption(context)?.fontSize, 14);
      expect(PageText.caption(context)?.color, tokens.mute);

      final on = PageChipStyle.of(context, selected: true);
      expect(on.selectedColor, tokens.tonal);
      expect(on.label?.color, tokens.onTonal);
      expect(on.showCheckmark, isTrue);
      final off = PageChipStyle.of(context, selected: false);
      expect(off.background, tokens.bg);
      expect(off.side.color, tokens.outline);
      expect(off.label?.color, tokens.mute);
      expect(off.showCheckmark, isFalse);
    });

    testWidgets('desktop text and filters match the home, $name', (
      tester,
    ) async {
      final context = await pump(tester, desktop: true, theme: theme);
      final tokens = qfliTokens(context);
      expect(PageText.group(context)?.fontSize, 12);
      expect(PageText.group(context)?.color, tokens.mute);
      expect(PageText.caption(context)?.fontSize, 12.5);

      final on = PageChipStyle.of(context, selected: true);
      expect(on.selectedColor, tokens.sunk);
      expect(on.label?.color, tokens.ink);
      expect(on.showCheckmark, isFalse);
      final off = PageChipStyle.of(context, selected: false);
      expect(off.background, tokens.card);
      expect(off.side, BorderSide.none);
      expect(off.label?.color, tokens.mute);
    });
  }

  testWidgets('compact tool rows round only the corners of the block', (
    tester,
  ) async {
    Widget row(String title, {bool first = false, bool last = false}) =>
        ToolRow(
          icon: Icons.tag,
          title: title,
          subtitle: 'subtitle',
          onTap: () {},
          first: first,
          last: last,
        );
    await pump(
      tester,
      desktop: false,
      child: Column(
        children: [row('a', first: true), row('b'), row('c', last: true)],
      ),
    );
    const corner = Radius.circular(QfliTokens.radius);
    final shapes = [
      for (final card in tester.widgetList<Card>(find.byType(Card)))
        (card.shape! as RoundedRectangleBorder).borderRadius,
    ];
    expect(shapes, const [
      BorderRadius.vertical(top: corner),
      BorderRadius.zero,
      BorderRadius.vertical(bottom: corner),
    ]);
    expect(tester.getSize(find.byType(Card).first).height, 72);
  });
}
