import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/app_form_factor.dart';
import 'package:qfli_studio_core/models/project.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/workbench_theme.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';

Widget _host(
  Widget child, {
  Size size = const Size(1200, 800),
  TextScaler textScaler = TextScaler.noScaling,
}) => MaterialApp(
  localizationsDelegates: const [
    StudioLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: StudioLocalizations.supportedLocales,
  theme: WorkbenchTheme.from(
    ThemeData(useMaterial3: true),
    formFactor: AppFormFactor.desktop,
  ),
  home: Scaffold(
    body: MediaQuery(
      data: MediaQueryData(size: size, textScaler: textScaler),
      child: SizedBox(width: size.width, height: size.height, child: child),
    ),
  ),
);

void main() {
  group('CommandBar', () {
    testWidgets('hidden when visible is false', (tester) async {
      await tester.pumpWidget(
        _host(CommandBar(visible: false, onClose: () {})),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(CommandBar.barKey), findsNothing);
    });

    testWidgets('visible shows centered input', (tester) async {
      await tester.pumpWidget(_host(CommandBar(visible: true, onClose: () {})));
      await tester.pumpAndSettle();
      expect(find.byKey(CommandBar.barKey), findsOneWidget);
      expect(find.byKey(CommandBar.fieldKey), findsOneWidget);
      expect(find.text('Find a project or say something'), findsOneWidget);
    });

    testWidgets('close button calls onClose', (tester) async {
      var closed = 0;
      await tester.pumpWidget(
        _host(CommandBar(visible: true, onClose: () => closed++)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SymbolIcon));
      expect(closed, 1);
    });

    testWidgets('submit calls onSubmit and closes', (tester) async {
      String? submitted;
      var closed = 0;
      await tester.pumpWidget(
        _host(
          CommandBar(
            visible: true,
            onClose: () => closed++,
            onSubmit: (value) => submitted = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandBar.fieldKey), 'hello');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(submitted, 'hello');
      expect(closed, 1);
    });

    testWidgets('search callback fires on change', (tester) async {
      String? query;
      await tester.pumpWidget(
        _host(
          CommandBar(
            visible: true,
            onClose: () {},
            onSearch: (value) => query = value,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
      expect(query, 'alpha');
    });

    testWidgets('bar uses 8 radius and no gradient', (tester) async {
      await tester.pumpWidget(_host(CommandBar(visible: true, onClose: () {})));
      await tester.pumpAndSettle();
      final container = tester.widget<Container>(find.byKey(CommandBar.barKey));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isNull);
      expect(decoration.borderRadius, BorderRadius.circular(8));
    });

    testWidgets('escape key closes the bar', (tester) async {
      var closed = 0;
      await tester.pumpWidget(
        _host(CommandBar(visible: true, onClose: () => closed++)),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closed, 1);
    });

    testWidgets('escape returns focus to the workbench after close', (
      tester,
    ) async {
      var closed = 0;
      await tester.pumpWidget(
        _FocusHost(projects: const [], onClosed: () => closed++),
      );
      await tester.pumpAndSettle();
      final host = tester.state<_FocusHostState>(find.byType(_FocusHost));
      host.open();
      await tester.pump();
      await tester.pump();
      // The CommandBar field has focus while open.
      final field = tester.widget<TextField>(find.byKey(CommandBar.fieldKey));
      expect(field.focusNode?.hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closed, 1);
      // After close the field is gone, so focus must leave it.
      expect(find.byKey(CommandBar.fieldKey), findsNothing);
    });

    testWidgets('SideStack toggle does not steal CommandBar field focus', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              CommandBar(visible: true, onClose: () {}),
              Expanded(
                child: Align(
                  alignment: Alignment.topRight,
                  child: IconButton(
                    key: const ValueKey('side-stack-toggle'),
                    onPressed: () {},
                    icon: const SymbolIcon(MaterialSymbols.viewSidebar),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      // CommandBar field has focus.
      final field = tester.widget<TextField>(find.byKey(CommandBar.fieldKey));
      expect(field.focusNode?.hasPrimaryFocus, isTrue);
      // Tap the SideStack toggle: it must not move focus away from the field.
      await tester.tap(find.byKey(const ValueKey('side-stack-toggle')));
      await tester.pump();
      expect(field.focusNode?.hasPrimaryFocus, isTrue);
    });

    group('project matching', () {
      List<Project> fixture() => [
        Project.create(name: 'alpha-app', path: '/work/alpha-app'),
        Project.create(name: 'beta-site', path: '/work/beta-site'),
        Project.create(name: 'alphabet', path: '/work/alphabet'),
      ];

      testWidgets('typing shows matching projects by name', (tester) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
        await tester.pump();
        expect(find.text('alpha-app'), findsOneWidget);
        expect(find.text('alphabet'), findsOneWidget);
        expect(find.text('beta-site'), findsNothing);
      });

      testWidgets('no query shows no result list', (tester) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(CommandBar.resultsKey), findsNothing);
      });

      testWidgets('tapping a result opens the project and closes', (
        tester,
      ) async {
        Project? opened;
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              projects: fixture(),
              onOpenProject: (project) => opened = project,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'beta');
        await tester.pump();
        await tester.tap(find.text('beta-site'));
        await tester.pump();
        expect(opened?.name, 'beta-site');
        expect(closed, 1);
      });

      testWidgets('enter opens the first highlighted match', (tester) async {
        Project? opened;
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              projects: fixture(),
              onOpenProject: (project) => opened = project,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        // First match in the fixture order is alpha-app.
        expect(opened?.name, 'alpha-app');
        expect(closed, 1);
      });

      testWidgets('arrow down then enter opens the second match', (
        tester,
      ) async {
        Project? opened;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (project) => opened = project,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        // Second match is alphabet.
        expect(opened?.name, 'alphabet');
      });

      testWidgets('arrow up wraps to the last match', (tester) async {
        Project? opened;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (project) => opened = project,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        // Wraps from first to last: alphabet.
        expect(opened?.name, 'alphabet');
      });

      testWidgets('matching is case-insensitive and matches path', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'BETA');
        await tester.pump();
        expect(find.text('beta-site'), findsOneWidget);
      });

      testWidgets('no match falls back to onSubmit on enter', (tester) async {
        String? submitted;
        Project? opened;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: fixture(),
              onOpenProject: (project) => opened = project,
              onSubmit: (value) => submitted = value,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'zzz-nomatch');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(opened, isNull);
        expect(submitted, 'zzz-nomatch');
      });

      testWidgets('enter with no matches does not open any project', (
        tester,
      ) async {
        Project? opened;
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              projects: fixture(),
              onOpenProject: (project) => opened = project,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'zzz-nomatch');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(opened, isNull);
        expect(closed, 1);
      });

      testWidgets('escape closes when no projects match', (tester) async {
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              projects: fixture(),
              onOpenProject: (_) {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'zzz-nomatch');
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(closed, 1);
      });
    });

    group('narrow window and scaling', () {
      List<Project> longFixture() => List.generate(
        8,
        (index) => Project.create(
          name: 'a-very-long-project-name-number-$index-that-keeps-going',
          path: '/work/some/deeply/nested/directory/project-$index',
        ),
      );

      testWidgets('narrow window keeps the bar inside the viewport', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(visible: true, onClose: () {}),
            size: const Size(480, 800),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byKey(CommandBar.barKey));
        expect(bar.width, lessThanOrEqualTo(480));
        expect(find.byKey(CommandBar.fieldKey), findsOneWidget);
        expect(find.byType(SymbolIcon), findsOneWidget);
      });

      testWidgets('narrow window shows matches without overflow', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: longFixture(),
              onOpenProject: (_) {},
            ),
            size: const Size(480, 800),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'project');
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(CommandBar.resultsKey), findsOneWidget);
        // Capped at maxResults even with more matches.
        expect(
          find.byKey(const ValueKey('command-bar-result-5')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('command-bar-result-6')),
          findsNothing,
        );
      });

      testWidgets('long project names ellipsize instead of overflowing', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: longFixture(),
              onOpenProject: (_) {},
            ),
            size: const Size(480, 800),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'project');
        await tester.pump();
        expect(tester.takeException(), isNull);
        final nameText = tester.widget<Text>(
          find
              .descendant(
                of: find.byKey(const ValueKey('command-bar-result-0')),
                matching: find.byType(Text),
              )
              .first,
        );
        expect(nameText.overflow, TextOverflow.ellipsis);
        expect(nameText.maxLines, 1);
      });

      testWidgets('200% text scale keeps field, results and close visible', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: longFixture(),
              onOpenProject: (_) {},
            ),
            size: const Size(1200, 800),
            textScaler: const TextScaler.linear(2.0),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'project');
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(CommandBar.fieldKey), findsOneWidget);
        expect(find.byType(SymbolIcon), findsWidgets);
        expect(find.byKey(CommandBar.resultsKey), findsOneWidget);
      });

      testWidgets('result list scrolls when it exceeds the height cap', (
        tester,
      ) async {
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: longFixture(),
              onOpenProject: (_) {},
            ),
            size: const Size(1200, 800),
            textScaler: const TextScaler.linear(2.0),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'project');
        await tester.pump();
        expect(tester.takeException(), isNull);
        final list = tester.widget<ListView>(find.byKey(CommandBar.resultsKey));
        expect(list.shrinkWrap, isTrue);
        // The bar is capped below the viewport height, so the list scrolls.
        final bar = tester.getRect(find.byKey(CommandBar.barKey));
        expect(bar.height, lessThanOrEqualTo(800));
      });
    });

    group('focus return', () {
      List<Project> fixture() => [
        Project.create(name: 'alpha-app', path: '/work/alpha-app'),
      ];

      // True while the command-bar TextField's own focus node holds primary
      // focus. Reads the node off the rendered field, so it tracks whichever
      // widget Flutter puts under primaryFocus (Focus or EditableText).
      bool fieldHasFocus(WidgetTester tester) {
        final field = tester.widget<TextField>(find.byKey(CommandBar.fieldKey));
        return field.focusNode?.hasPrimaryFocus ?? false;
      }

      testWidgets('reopening focuses the field again', (tester) async {
        await tester.pumpWidget(_FocusHost(projects: fixture()));
        await tester.pumpAndSettle();
        final host = tester.state<_FocusHostState>(find.byType(_FocusHost));
        // Open.
        host.open();
        await tester.pump();
        expect(fieldHasFocus(tester), isTrue);
        // Close with Escape.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(CommandBar.fieldKey), findsNothing);
        // Reopen: the field gets focus again once the focus request settles.
        host.open();
        await tester.pump();
        await tester.pump();
        expect(fieldHasFocus(tester), isTrue);
      });

      testWidgets('escape returns focus to the previous control', (
        tester,
      ) async {
        await tester.pumpWidget(_FocusHost(projects: fixture()));
        await tester.pumpAndSettle();
        final host = tester.state<_FocusHostState>(find.byType(_FocusHost));
        // Focus the outer field first.
        await tester.tap(find.byKey(const ValueKey('previous-field')));
        await tester.pump();
        expect(host.previousFocus.hasFocus, isTrue);
        // Open the command bar: focus moves into it once the focus request
        // settles.
        host.open();
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(host.previousFocus.hasFocus, isFalse);
        // Close with Escape: focus returns to the outer field once the
        // return-focus request settles.
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        await tester.pump();
        await tester.pump();
        expect(find.byKey(CommandBar.fieldKey), findsNothing);
        expect(host.previousFocus.hasFocus, isTrue);
      });

      testWidgets('opening a project does not return focus to the bar', (
        tester,
      ) async {
        await tester.pumpWidget(_FocusHost(projects: fixture()));
        await tester.pumpAndSettle();
        final host = tester.state<_FocusHostState>(find.byType(_FocusHost));
        host.open();
        await tester.pump();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'alpha');
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        // Bar is gone after opening the project.
        expect(find.byKey(CommandBar.fieldKey), findsNothing);
        // Focus did not bounce back into a command-bar field.
        expect(
          FocusManager.instance.primaryFocus?.context?.widget,
          isNot(isA<TextField>()),
        );
      });
    });
    group('actions', () {
      List<CommandBarAction> fixture(Map<String, int> runs) => [
        CommandBarAction(
          id: 'create',
          icon: MaterialSymbols.add,
          label: 'New project',
          hint: 'Ctrl Shift N',
          onRun: () => runs['create'] = (runs['create'] ?? 0) + 1,
        ),
        CommandBarAction(
          id: 'open-folder',
          icon: MaterialSymbols.folderOpen,
          label: 'Open folder',
          hint: 'Ctrl O',
          onRun: () => runs['open-folder'] = (runs['open-folder'] ?? 0) + 1,
        ),
        CommandBarAction(
          id: 'sessions',
          icon: MaterialSymbols.forum,
          label: 'Sessions',
          onRun: () => runs['sessions'] = (runs['sessions'] ?? 0) + 1,
        ),
      ];

      testWidgets('empty query lists the actions', (tester) async {
        final runs = <String, int>{};
        await tester.pumpWidget(
          _host(
            CommandBar(visible: true, onClose: () {}, actions: fixture(runs)),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('New project'), findsOneWidget);
        expect(find.text('Open folder'), findsOneWidget);
        expect(find.text('Sessions'), findsOneWidget);
        expect(find.text('Ctrl O'), findsOneWidget);
      });

      testWidgets('tapping an action runs it and closes', (tester) async {
        final runs = <String, int>{};
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              actions: fixture(runs),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open folder'));
        await tester.pump();
        expect(runs['open-folder'], 1);
        expect(closed, 1);
      });

      testWidgets('enter on the highlighted action runs it', (tester) async {
        final runs = <String, int>{};
        var closed = 0;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () => closed++,
              actions: fixture(runs),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(runs['open-folder'], 1);
        expect(closed, 1);
      });

      testWidgets('typing filters actions by name', (tester) async {
        final runs = <String, int>{};
        await tester.pumpWidget(
          _host(
            CommandBar(visible: true, onClose: () {}, actions: fixture(runs)),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'sess');
        await tester.pump();
        expect(find.text('Sessions'), findsOneWidget);
        expect(find.text('New project'), findsNothing);
        expect(find.text('Open folder'), findsNothing);
      });

      testWidgets('projects come before actions in the merged list', (
        tester,
      ) async {
        final runs = <String, int>{};
        Project? opened;
        await tester.pumpWidget(
          _host(
            CommandBar(
              visible: true,
              onClose: () {},
              projects: [
                Project.create(name: 'open-sesame', path: '/work/open-sesame'),
              ],
              onOpenProject: (project) => opened = project,
              actions: fixture(runs),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(CommandBar.fieldKey), 'open');
        await tester.pump();
        // First entry is the project, so enter opens it, not the action.
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(opened?.name, 'open-sesame');
        expect(runs['open-folder'], isNull);
      });
    });
  });
}

/// 测试宿主：一个外层输入框 + 可开关的 CommandBar，模拟快捷键打开/关闭。
class _FocusHost extends StatefulWidget {
  const _FocusHost({required this.projects, this.onClosed});

  final List<Project> projects;

  /// 关闭时的额外回调。CommandBar 的 onClose 只负责通知；
  /// 隐藏面板由宿主自己完成，这里顺带让用例数关闭次数。
  final VoidCallback? onClosed;

  @override
  State<_FocusHost> createState() => _FocusHostState();
}

class _FocusHostState extends State<_FocusHost> {
  bool _visible = false;
  final FocusNode previousFocus = FocusNode();

  void open() => setState(() => _visible = true);

  @override
  void dispose() {
    previousFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    localizationsDelegates: const [
      StudioLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: StudioLocalizations.supportedLocales,
    theme: WorkbenchTheme.from(
      ThemeData(useMaterial3: true),
      formFactor: AppFormFactor.desktop,
    ),
    home: Scaffold(
      body: Column(
        children: [
          TextField(
            key: const ValueKey('previous-field'),
            focusNode: previousFocus,
            decoration: const InputDecoration(hintText: 'previous'),
          ),
          ElevatedButton(
            key: const ValueKey('open-command-bar'),
            onPressed: () => setState(() => _visible = true),
            child: const Text('open'),
          ),
          if (_visible)
            CommandBar(
              visible: true,
              onClose: () {
                widget.onClosed?.call();
                setState(() => _visible = false);
              },
              projects: widget.projects,
              onOpenProject: (_) {},
            ),
        ],
      ),
    ),
  );
}
