import 'dart:io';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:qfli_studio_core/i18n/studio_localizations.dart';
import 'package:qfli_studio_core/layout/breakpoints.dart';
import 'package:qfli_studio_core/shell/command_bar.dart';
import 'package:qfli_studio_core/shell/command_field.dart';
import 'package:qfli_studio_core/shell/shortcut_label.dart';
import 'package:qfli_studio_core/shell/ui_zoom.dart';
import 'package:qfli_studio_core/shell/window_title_bar.dart';
import 'package:qfli_studio_core/store/settings_store.dart';
import 'package:qfli_studio_core/theme/app_theme.dart';
import 'package:qfli_studio_core/widgets/material_symbols.dart';
import 'package:window_manager/window_manager.dart';

const MethodChannel _windowManagerChannel = MethodChannel('window_manager');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Directory root;

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('window_title_bar_test_');
  });

  tearDownAll(() async {
    if (root.existsSync()) await root.delete(recursive: true);
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = null;
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(qfliTitleBarChannel, null);
    messenger.setMockMethodCallHandler(_windowManagerChannel, null);
  });

  Future<SettingsStore> createSettings(String name) async {
    final store = SettingsStore(storageFile: File(p.join(root.path, name)));
    await store.load();
    addTearDown(store.dispose);
    return store;
  }

  Future<void> emitWindowEvent(String eventName) async {
    final codec = const StandardMethodCodec();
    final data = codec.encodeMethodCall(
      MethodCall('onEvent', <String, Object?>{'eventName': eventName}),
    );
    await messenger.handlePlatformMessage(
      _windowManagerChannel.name,
      data,
      (_) {},
    );
  }

  Widget wrapTitleBar({
    required Widget child,
    Locale locale = const Locale('zh', 'CN'),
    SettingsStore? zoomSettings,
  }) {
    Widget body = Scaffold(body: Column(children: [child]));
    if (zoomSettings != null) {
      body = UiZoom(settings: zoomSettings, child: body);
    }
    return MaterialApp(
      locale: locale,
      supportedLocales: StudioLocalizations.supportedLocales,
      localizationsDelegates: const [
        StudioLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: AppTheme.light,
      home: body,
    );
  }

  Future<void> withPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  group('Snap Layouts maximize button rect under UiZoom', () {
    testWidgets(
      'reports unscaled window logical coordinates at 100%, 120%, and 150%',
      (tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final rectCalls = <Map<Object?, Object?>>[];
          messenger.setMockMethodCallHandler(qfliTitleBarChannel, (call) async {
            if (call.method == 'setMaximizeButtonRect') {
              rectCalls.add(Map<Object?, Object?>.from(call.arguments as Map));
            }
            return null;
          });
          messenger.setMockMethodCallHandler(_windowManagerChannel, (
            call,
          ) async {
            if (call.method == 'isMaximized') return false;
            return null;
          });

          final settings = await tester.runAsync(
            () => createSettings('zoom_rect.json'),
          );

          await tester.pumpWidget(
            wrapTitleBar(child: const WindowTitleBar(), zoomSettings: settings),
          );
          await tester.pump();

          for (final scale in <double>[1.0, 1.2, 1.5]) {
            await tester.runAsync(() => settings!.setUiScale(scale));
            await tester.pump();
            await tester.pump();

            expect(rectCalls, isNotEmpty);
            final last = rectCalls.last;

            final maxFinder = find.byTooltip('最大化');
            expect(maxFinder, findsOneWidget);
            final box = tester.renderObject<RenderBox>(maxFinder);
            final topLeft = box.localToGlobal(Offset.zero);
            final bottomRight = box.localToGlobal(
              box.size.bottomRight(Offset.zero),
            );

            const expectedUnscaledRight =
                (WindowTitleBar.maximizeButtonWidth +
                WindowTitleBar.closeButtonWidth +
                6);
            expect(
              last['right'] as double,
              closeTo(1200.0 - topLeft.dx, 0.01),
              reason:
                  'scale $scale: right should match distance from window right',
            );
            expect(
              last['right'] as double,
              closeTo(expectedUnscaledRight * scale, 0.01),
              reason: 'scale $scale: right should match scaled button offset',
            );
            expect(last['top'] as double, closeTo(topLeft.dy, 0.01));
            expect(
              last['width'] as double,
              closeTo(bottomRight.dx - topLeft.dx, 0.01),
            );
            expect(
              last['width'] as double,
              closeTo(WindowTitleBar.maximizeButtonWidth * scale, 0.01),
            );
            expect(
              last['height'] as double,
              closeTo(bottomRight.dy - topLeft.dy, 0.01),
            );
            expect(
              last['height'] as double,
              closeTo(WindowTitleBar.buttonHeight * scale, 0.01),
            );
          }

          // Rebuilding with unchanged payload does not re-send.
          final countBefore = rectCalls.length;
          await tester.pumpWidget(
            wrapTitleBar(child: const WindowTitleBar(), zoomSettings: settings),
          );
          await tester.pump();
          expect(rectCalls.length, countBefore);

          // A new WindowTitleBar instance has its own instance-level cache.
          await tester.pumpWidget(
            wrapTitleBar(
              child: const WindowTitleBar(key: ValueKey('fresh-title-bar')),
              zoomSettings: settings,
            ),
          );
          await tester.pump();
          expect(rectCalls.length, countBefore + 1);
        });
      },
    );

    testWidgets(
      'UiZoom.scaleOf defaults to 1.0 outside UiZoom or when disabled',
      (tester) async {
        double? outsideScale;
        double? disabledScale;
        final settings = await tester.runAsync(
          () => createSettings('zoom_scale_of.json'),
        );
        await tester.runAsync(() => settings!.setUiScale(1.4));

        await tester.pumpWidget(
          MaterialApp(
            home: Column(
              children: [
                Builder(
                  builder: (context) {
                    outsideScale = UiZoom.scaleOf(context);
                    return const SizedBox.shrink();
                  },
                ),
                UiZoom(
                  settings: settings!,
                  enabled: false,
                  child: Builder(
                    builder: (context) {
                      disabledScale = UiZoom.scaleOf(context);
                      return const SizedBox.shrink();
                    },
                  ),
                ),
              ],
            ),
          ),
        );
        expect(outsideScale, 1.0);
        expect(disabledScale, 1.0);
      },
    );
  });

  group('Unmount and plugin error guards', () {
    testWidgets('unmounting before post-frame callback throws no exception', (
      tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
        // Immediately unmount before pumping the post-frame callback.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets(
      'swallows MissingPluginException and PlatformException on all window actions',
      (tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          // No mock handlers registered => MissingPluginException.
          await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
          await tester.pump();

          await tester.tap(find.byTooltip('最小化'));
          await tester.tap(find.byTooltip('最大化'));
          await tester.tap(find.byTooltip('关闭'));
          await tester.pump();
          expect(tester.takeException(), isNull);

          // PlatformException on both channels.
          messenger.setMockMethodCallHandler(qfliTitleBarChannel, (_) async {
            throw PlatformException(code: 'UNSUPPORTED');
          });
          messenger.setMockMethodCallHandler(_windowManagerChannel, (_) async {
            throw PlatformException(code: 'ERROR');
          });

          await tester.pumpWidget(
            wrapTitleBar(child: const WindowTitleBar(key: ValueKey('err-bar'))),
          );
          await tester.pump();
          await tester.tap(find.byTooltip('最大化'));
          await tester.pump();
          expect(tester.takeException(), isNull);
        });
      },
    );
  });

  group('Maximize/restore state, Tooltip, and Semantics', () {
    testWidgets(
      'syncs icon, Tooltip, and Semantics on maximize/unmaximize events',
      (tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final semanticsHandle = tester.ensureSemantics();
          try {
            messenger.setMockMethodCallHandler(
              qfliTitleBarChannel,
              (_) async => null,
            );
            messenger.setMockMethodCallHandler(_windowManagerChannel, (
              call,
            ) async {
              if (call.method == 'isMaximized') return false;
              return null;
            });

            await tester.pumpWidget(
              wrapTitleBar(child: const WindowTitleBar()),
            );
            await tester.pump();

            bool hasSymbol(String symbol) => tester
                .widgetList<SymbolIcon>(find.byType(SymbolIcon))
                .any((icon) => icon.symbol == symbol);

            expect(hasSymbol(MaterialSymbols.cropSquare), isTrue);
            expect(hasSymbol(MaterialSymbols.filterNone), isFalse);
            expect(find.byTooltip('最小化'), findsOneWidget);
            expect(find.byTooltip('最大化'), findsOneWidget);
            expect(find.byTooltip('关闭'), findsOneWidget);
            expect(find.bySemanticsLabel('最小化'), findsOneWidget);
            expect(find.bySemanticsLabel('最大化'), findsOneWidget);
            expect(find.bySemanticsLabel('关闭'), findsOneWidget);

            // Maximize event immediately switches to restore icon and label.
            await emitWindowEvent('maximize');
            await tester.pump();
            expect(hasSymbol(MaterialSymbols.filterNone), isTrue);
            expect(hasSymbol(MaterialSymbols.cropSquare), isFalse);
            expect(find.byTooltip('还原'), findsOneWidget);
            expect(find.bySemanticsLabel('还原'), findsOneWidget);

            // Unmaximize event switches back.
            await emitWindowEvent('unmaximize');
            await tester.pump();
            expect(hasSymbol(MaterialSymbols.cropSquare), isTrue);
            expect(hasSymbol(MaterialSymbols.filterNone), isFalse);
            expect(find.byTooltip('最大化'), findsOneWidget);
            expect(find.bySemanticsLabel('最大化'), findsOneWidget);

            // Dispose removes WindowListener.
            await tester.pumpWidget(const SizedBox.shrink());
            expect(windowManager.hasListeners, isFalse);
          } finally {
            semanticsHandle.dispose();
          }
        });
      },
    );

    testWidgets('initializes maximized state and English localized labels', (
      tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        messenger.setMockMethodCallHandler(
          qfliTitleBarChannel,
          (_) async => null,
        );
        messenger.setMockMethodCallHandler(_windowManagerChannel, (call) async {
          if (call.method == 'isMaximized') return true;
          return null;
        });

        await tester.pumpWidget(
          wrapTitleBar(
            locale: const Locale('en'),
            child: const WindowTitleBar(),
          ),
        );
        await tester.pump();
        await tester.pump();

        final symbols = tester
            .widgetList<SymbolIcon>(find.byType(SymbolIcon))
            .map((icon) => icon.symbol)
            .toList();
        expect(symbols, contains(MaterialSymbols.filterNone));
        expect(find.byTooltip('Minimize'), findsOneWidget);
        expect(find.byTooltip('Restore'), findsOneWidget);
        expect(find.byTooltip('Close'), findsOneWidget);
      });
    });
  });

  group('macOS shortcutLabel consistency', () {
    testWidgets('shows ⌘ hints on macOS and Ctrl hints on Windows/Linux', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // macOS: _DefaultCenterSlot & CommandField show '⌘ K'.
      await withPlatform(TargetPlatform.macOS, () async {
        await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
        await tester.pump();
        expect(find.text('⌘ K'), findsOneWidget);
        expect(find.text('Ctrl K'), findsNothing);

        await tester.pumpWidget(
          wrapTitleBar(child: const WindowTitleBar(center: CommandField())),
        );
        await tester.pump();
        expect(find.text('⌘ K'), findsOneWidget);
        expect(find.text('Ctrl K'), findsNothing);
      });

      // Windows: _DefaultCenterSlot & CommandField show 'Ctrl K'.
      await withPlatform(TargetPlatform.windows, () async {
        await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
        await tester.pump();
        expect(find.text('Ctrl K'), findsOneWidget);
        expect(find.text('⌘ K'), findsNothing);

        await tester.pumpWidget(
          wrapTitleBar(child: const WindowTitleBar(center: CommandField())),
        );
        await tester.pump();
        expect(find.text('Ctrl K'), findsOneWidget);
        expect(find.text('⌘ K'), findsNothing);
      });
    });

    testWidgets(
      'command bar action hints render ⌘ on macOS and Ctrl on Windows/Linux',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        List<CommandBarAction> buildActions() => <CommandBarAction>[
          CommandBarAction(
            id: 'create',
            icon: MaterialSymbols.add,
            label: 'Create project',
            hint: shortcutLabel('Ctrl Shift N'),
            onRun: () {},
          ),
          CommandBarAction(
            id: 'open-folder',
            icon: MaterialSymbols.folderOpen,
            label: 'Open folder',
            hint: shortcutLabel('Ctrl O'),
            onRun: () {},
          ),
          CommandBarAction(
            id: 'clone',
            icon: MaterialSymbols.cloudDownload,
            label: 'Clone repository',
            hint: shortcutLabel('Ctrl Shift G'),
            onRun: () {},
          ),
          CommandBarAction(
            id: 'sessions',
            icon: MaterialSymbols.forum,
            label: 'All sessions',
            hint: shortcutLabel('Ctrl Shift A'),
            onRun: () {},
          ),
          CommandBarAction(
            id: 'settings',
            icon: MaterialSymbols.settings,
            label: 'Settings',
            hint: shortcutLabel('Ctrl ,'),
            onRun: () {},
          ),
        ];

        // macOS
        await withPlatform(TargetPlatform.macOS, () async {
          final macFocus = FocusNode();
          addTearDown(macFocus.dispose);
          await tester.pumpWidget(
            wrapTitleBar(
              child: WindowTitleBar(
                center: CommandField(
                  focusNode: macFocus,
                  actions: buildActions(),
                ),
              ),
            ),
          );
          macFocus.requestFocus();
          await tester.pumpAndSettle();

          expect(find.text('⌘ K'), findsOneWidget);
          expect(find.text('⌘ Shift N'), findsOneWidget);
          expect(find.text('⌘ O'), findsOneWidget);
          expect(find.text('⌘ Shift G'), findsOneWidget);
          expect(find.text('⌘ Shift A'), findsOneWidget);
          expect(find.text('⌘ ,'), findsOneWidget);
        });

        // Linux
        await withPlatform(TargetPlatform.linux, () async {
          final linuxFocus = FocusNode();
          addTearDown(linuxFocus.dispose);
          await tester.pumpWidget(
            wrapTitleBar(
              child: WindowTitleBar(
                key: const ValueKey('linux-bar'),
                center: CommandField(
                  focusNode: linuxFocus,
                  actions: buildActions(),
                ),
              ),
            ),
          );
          linuxFocus.requestFocus();
          await tester.pumpAndSettle();

          expect(find.text('Ctrl K'), findsOneWidget);
          expect(find.text('Ctrl Shift N'), findsOneWidget);
          expect(find.text('Ctrl O'), findsOneWidget);
          expect(find.text('Ctrl Shift G'), findsOneWidget);
          expect(find.text('Ctrl Shift A'), findsOneWidget);
          expect(find.text('Ctrl ,'), findsOneWidget);
        });
      },
    );
  });

  group('DesktopWindowPlacementSync', () {
    testWidgets('restores valid saved bounds and clamps to minimum size', (
      tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        final setBoundsCalls = <Map<Object?, Object?>>[];
        messenger.setMockMethodCallHandler(_windowManagerChannel, (call) async {
          if (call.method == 'setBounds') {
            setBoundsCalls.add(
              Map<Object?, Object?>.from(call.arguments as Map),
            );
          }
          return null;
        });

        final settings = await tester.runAsync(
          () => createSettings('placement_restore.json'),
        );
        await tester.runAsync(
          () => settings!.setWindowPlacement(
            left: 120,
            top: 80,
            width: 1360,
            height: 860,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: DesktopWindowPlacementSync(
              settings: settings!,
              child: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(setBoundsCalls, hasLength(1));
        expect(setBoundsCalls.single['x'], 120.0);
        expect(setBoundsCalls.single['y'], 80.0);
        expect(setBoundsCalls.single['width'], 1360.0);
        expect(setBoundsCalls.single['height'], 860.0);

        // Too-small bounds are clamped to Breakpoints.windowMinWidth x windowMinHeight.
        setBoundsCalls.clear();
        await tester.runAsync(
          () => settings.setWindowPlacement(
            left: 40,
            top: 50,
            width: 400,
            height: 300,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopWindowPlacementSync(
              key: const ValueKey('clamped'),
              settings: settings,
              child: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(setBoundsCalls, hasLength(1));
        expect(setBoundsCalls.single['x'], 40.0);
        expect(setBoundsCalls.single['y'], 50.0);
        expect(setBoundsCalls.single['width'], Breakpoints.windowMinWidth);
        expect(setBoundsCalls.single['height'], Breakpoints.windowMinHeight);

        // Non-finite values are skipped.
        setBoundsCalls.clear();
        settings.windowLeft = double.nan;
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopWindowPlacementSync(
              key: const ValueKey('non-finite'),
              settings: settings,
              child: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(setBoundsCalls, isEmpty);

        // An app that places its window itself keeps that place.
        settings.windowLeft = 40;
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopWindowPlacementSync(
              key: const ValueKey('placed-by-app'),
              settings: settings,
              restoreOnStart: false,
              child: const SizedBox.shrink(),
            ),
          ),
        );
        await tester.pump();
        expect(setBoundsCalls, isEmpty);
      });
    });

    testWidgets(
      'debounces move/resize persistence, skips maximized/minimized, and saves on close',
      (tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          var maximized = false;
          var minimized = false;
          var currentBounds = const Rect.fromLTWH(200, 120, 1280, 760);
          var getBoundsCount = 0;

          messenger.setMockMethodCallHandler(_windowManagerChannel, (
            call,
          ) async {
            switch (call.method) {
              case 'isMaximized':
                return maximized;
              case 'isMinimized':
                return minimized;
              case 'getBounds':
                getBoundsCount++;
                return <String, double>{
                  'x': currentBounds.left,
                  'y': currentBounds.top,
                  'width': currentBounds.width,
                  'height': currentBounds.height,
                };
              default:
                return null;
            }
          });

          final file = File(p.join(root.path, 'placement_save.json'));
          final settings = SettingsStore(storageFile: file);
          await tester.runAsync(settings.load);
          addTearDown(settings.dispose);

          await tester.pumpWidget(
            MaterialApp(
              home: DesktopWindowPlacementSync(
                settings: settings,
                child: const SizedBox.shrink(),
              ),
            ),
          );
          await tester.pump();

          // Rapid move/resize events debounce to a single save after 400ms.
          await emitWindowEvent('moved');
          await tester.pump(const Duration(milliseconds: 200));
          currentBounds = const Rect.fromLTWH(240, 140, 1320, 820);
          await emitWindowEvent('resized');
          await tester.pump(const Duration(milliseconds: 200));
          expect(getBoundsCount, 0);

          Future<void> flushDiskWrites() async {
            for (var i = 0; i < 3; i++) {
              await tester.pump();
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 10)),
              );
            }
          }

          await tester.pump(const Duration(milliseconds: 250));
          await flushDiskWrites();
          expect(getBoundsCount, 1);
          expect(settings.windowLeft, 240);
          expect(settings.windowTop, 140);
          expect(settings.windowWidth, 1320);
          expect(settings.windowHeight, 820);

          // Maximized window does not overwrite saved normal bounds.
          maximized = true;
          currentBounds = const Rect.fromLTWH(0, 0, 1920, 1080);
          await emitWindowEvent('resized');
          await tester.pump(const Duration(milliseconds: 450));
          expect(settings.windowLeft, 240);
          expect(settings.windowWidth, 1320);

          // Minimized window also does not overwrite saved normal bounds.
          maximized = false;
          minimized = true;
          currentBounds = const Rect.fromLTWH(-32000, -32000, 160, 28);
          await emitWindowEvent('moved');
          await tester.pump(const Duration(milliseconds: 450));
          expect(settings.windowLeft, 240);
          expect(settings.windowWidth, 1320);

          // Window close flushes normal bounds immediately without waiting debounce.
          minimized = false;
          currentBounds = const Rect.fromLTWH(300, 160, 1400, 880);
          await emitWindowEvent('close');
          await tester.pump(const Duration(milliseconds: 1));
          await flushDiskWrites();
          expect(getBoundsCount, 2);
          expect(settings.windowLeft, 300);
          expect(settings.windowTop, 160);
          expect(settings.windowWidth, 1400);
          expect(settings.windowHeight, 880);

          // Persisted bounds survive reload and are restored on next mount.
          final reloaded = SettingsStore(storageFile: file);
          await tester.runAsync(reloaded.load);
          addTearDown(reloaded.dispose);
          expect(reloaded.windowLeft, 300);
          expect(reloaded.windowTop, 160);
          expect(reloaded.windowWidth, 1400);
          expect(reloaded.windowHeight, 880);

          await tester.pumpWidget(const SizedBox.shrink());
          expect(windowManager.hasListeners, isFalse);
        });
      },
    );
  });

  group('Title bar drag and double-tap', () {
    testWidgets(
      'primary-button drag on empty area and leading/logo area triggers startDragging, secondary-button does not',
      (tester) async {
        await withPlatform(TargetPlatform.windows, () async {
          tester.view.physicalSize = const Size(1200, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          var startDraggingCalls = 0;
          messenger.setMockMethodCallHandler(
            qfliTitleBarChannel,
            (_) async => null,
          );
          messenger.setMockMethodCallHandler(_windowManagerChannel, (
            call,
          ) async {
            switch (call.method) {
              case 'isMaximized':
                return false;
              case 'startDragging':
                startDraggingCalls++;
                return null;
              default:
                return null;
            }
          });

          await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
          await tester.pump();

          final barRect = tester.getRect(find.byType(WindowTitleBar));
          final minRect = tester.getRect(find.byTooltip('最小化'));
          final emptyAreaPoint = Offset(minRect.left - 24, barRect.center.dy);
          final logoPoint = tester.getCenter(find.text('QFLIStudioN'));

          // Primary-button drag on empty title bar area triggers startDragging.
          final emptyPrimaryDrag = await tester.startGesture(
            emptyAreaPoint,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryButton,
          );
          await emptyPrimaryDrag.moveBy(const Offset(40, 0));
          await emptyPrimaryDrag.up();
          await tester.pump();
          expect(startDraggingCalls, 1);

          // Primary-button drag on leading/logo area triggers startDragging.
          final logoPrimaryDrag = await tester.startGesture(
            logoPoint,
            kind: PointerDeviceKind.mouse,
            buttons: kPrimaryButton,
          );
          await logoPrimaryDrag.moveBy(const Offset(40, 0));
          await logoPrimaryDrag.up();
          await tester.pump();
          expect(startDraggingCalls, 2);

          // Secondary-button drag on empty area does NOT trigger startDragging.
          final emptySecondaryDrag = await tester.startGesture(
            emptyAreaPoint,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryButton,
          );
          await emptySecondaryDrag.moveBy(const Offset(40, 0));
          await emptySecondaryDrag.up();
          await tester.pump();
          expect(startDraggingCalls, 2);

          // Secondary-button drag on leading/logo area does NOT trigger startDragging.
          final logoSecondaryDrag = await tester.startGesture(
            logoPoint,
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryButton,
          );
          await logoSecondaryDrag.moveBy(const Offset(40, 0));
          await logoSecondaryDrag.up();
          await tester.pump(kDoubleTapTimeout);
          expect(startDraggingCalls, 2);
        });
      },
    );

    testWidgets('double-tap on title bar toggles maximize and unmaximize', (
      tester,
    ) async {
      await withPlatform(TargetPlatform.windows, () async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var maximized = false;
        final calls = <String>[];
        messenger.setMockMethodCallHandler(
          qfliTitleBarChannel,
          (_) async => null,
        );
        messenger.setMockMethodCallHandler(_windowManagerChannel, (call) async {
          switch (call.method) {
            case 'isMaximized':
              return maximized;
            case 'maximize':
              calls.add('maximize');
              maximized = true;
              return null;
            case 'unmaximize':
              calls.add('unmaximize');
              maximized = false;
              return null;
            default:
              return null;
          }
        });

        await tester.pumpWidget(wrapTitleBar(child: const WindowTitleBar()));
        await tester.pump();

        final barRect = tester.getRect(find.byType(WindowTitleBar));
        final minRect = tester.getRect(find.byTooltip('最小化'));
        final emptyAreaPoint = Offset(minRect.left - 24, barRect.center.dy);

        // First double-tap maximizes the window.
        await tester.tapAt(emptyAreaPoint);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(emptyAreaPoint);
        await tester.pumpAndSettle();
        expect(calls, <String>['maximize']);

        // Second double-tap unmaximizes the window.
        await tester.tapAt(emptyAreaPoint);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(emptyAreaPoint);
        await tester.pumpAndSettle();
        expect(calls, <String>['maximize', 'unmaximize']);
      });
    });
  });
}
