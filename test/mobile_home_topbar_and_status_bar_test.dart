import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/theme/qfli_tokens.dart';
import 'package:qfli_studio_core/widgets/collapsed_search_field.dart';

void main() {
  group('Mobile top bar search field hint layout', () {
    for (final spec
        in const <({String label, double width, double scale, String hint})>[
          (label: 'zh 360px 100%', width: 360, scale: 1.0, hint: '搜索项目名称或路径'),
          (label: 'zh 340px 100%', width: 340, scale: 1.0, hint: '搜索项目名称或路径'),
          (label: 'zh 390px 200%', width: 390, scale: 2.0, hint: '搜索项目名称或路径'),
          (
            label: 'en 390px 100%',
            width: 390,
            scale: 1.0,
            hint: 'Search project name or path',
          ),
        ]) {
      testWidgets(
        'hint is not clipped vertically or horizontally (${spec.label})',
        (tester) async {
          tester.view.physicalSize = Size(spec.width, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(spec.scale)),
                child: child!,
              ),
              home: Builder(
                builder: (context) => Scaffold(
                  appBar: AppBar(
                    toolbarHeight: collapsedSearchToolbarHeight(context),
                    titleSpacing: 0,
                    backgroundColor: Colors.transparent,
                    leading: IconButton(
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () {},
                    ),
                    title: CollapsedSearchField(
                      fieldKey: const ValueKey('home-project-search-field'),
                      label: spec.hint,
                      clearTooltip: 'Clear',
                      clearIcon: Icons.clear,
                      onChanged: (_) {},
                    ),
                    actions: [
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {},
                      ),
                    ],
                  ),
                  body: const SizedBox.shrink(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final barRect = tester.getRect(find.byType(AppBar));
          final fieldFinder = find.byKey(
            const ValueKey('home-project-search-field'),
          );
          final fieldRect = tester.getRect(fieldFinder);
          final hintFinder = find.text(spec.hint);
          expect(hintFinder, findsOneWidget);
          expect(find.bySemanticsLabel(spec.hint), findsWidgets);

          final hintRect = tester.getRect(hintFinder);
          expect(hintRect.height, greaterThan(0));
          expect(hintRect.width, greaterThan(0));

          // The search field and its hint must remain fully inside the AppBar
          // vertically without the floating-label top-edge clipping.
          expect(fieldRect.top, greaterThanOrEqualTo(barRect.top));
          expect(fieldRect.bottom, lessThanOrEqualTo(barRect.bottom));
          expect(hintRect.top, greaterThanOrEqualTo(fieldRect.top));
          expect(hintRect.bottom, lessThanOrEqualTo(fieldRect.bottom));
          expect(hintRect.left, greaterThanOrEqualTo(fieldRect.left));
          expect(hintRect.right, lessThanOrEqualTo(fieldRect.right));

          // Flat 8px radius contract preserved.
          final textField = tester.widget<TextField>(fieldFinder);
          final border = textField.decoration!.border! as OutlineInputBorder;
          expect(border.borderRadius, QfliTokens.radiusAll);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Mobile Home transparent AppBar SystemUiOverlayStyle contrast', () {
    for (final entry
        in <
          ({
            String name,
            ThemeData theme,
            Brightness expectedIconBrightness,
            Brightness expectedStatusBarBrightness,
          })
        >[
          (
            name: 'light theme uses dark status bar icons',
            theme: AppTheme.light,
            expectedIconBrightness: Brightness.dark,
            expectedStatusBarBrightness: Brightness.light,
          ),
          (
            name: 'dark theme uses light status bar icons',
            theme: AppTheme.dark,
            expectedIconBrightness: Brightness.light,
            expectedStatusBarBrightness: Brightness.dark,
          ),
        ]) {
      testWidgets(entry.name, (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: entry.theme,
            home: Scaffold(
              appBar: AppBar(
                backgroundColor: Colors.transparent,
                title: const Text('QFLIStudioN'),
              ),
              body: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
          ),
        );
        expect(region.value.statusBarColor, Colors.transparent);
        expect(
          region.value.statusBarIconBrightness,
          entry.expectedIconBrightness,
        );
        expect(
          region.value.statusBarBrightness,
          entry.expectedStatusBarBrightness,
        );
      });
    }
  });
}
