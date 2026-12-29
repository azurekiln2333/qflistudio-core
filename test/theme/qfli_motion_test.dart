import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qfli_studio_core/theme/qfli_motion.dart';

/// QfliMotion is the single source of motion values (design.md 动效).
///
/// Two gates:
/// 1. Every duration and curve matches the design table exactly, so no screen
///    invents its own timing.
/// 2. The reduce-motion helpers read `MediaQuery.disableAnimations` (the flag
///    `app.dart` also folds the in-app setting into) and collapse to a short
///    linear fade with no blink.
void main() {
  /// Pumps a minimal app with the given `disableAnimations` flag and runs
  /// [run] against the captured context.
  Future<void> withMotionFlag(
    WidgetTester tester,
    bool disableAnimations,
    void Function(BuildContext context) run,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              run(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  }

  group('durations match the design table', () {
    test('tap is 100 ms', () {
      expect(QfliMotion.tap, const Duration(milliseconds: 100));
    });

    test('swap is 120 ms', () {
      expect(QfliMotion.swap, const Duration(milliseconds: 120));
    });

    test('exit is 200 ms', () {
      expect(QfliMotion.exit, const Duration(milliseconds: 200));
    });

    test('enter is 280 ms', () {
      expect(QfliMotion.enter, const Duration(milliseconds: 280));
    });

    test('page is 320 ms', () {
      expect(QfliMotion.page, const Duration(milliseconds: 320));
    });

    test('check is 180 ms', () {
      expect(QfliMotion.check, const Duration(milliseconds: 180));
    });

    test('closeRing is 400 ms', () {
      expect(QfliMotion.closeRing, const Duration(milliseconds: 400));
    });

    test('pulse is 1600 ms', () {
      expect(QfliMotion.pulse, const Duration(milliseconds: 1600));
    });
  });

  group('curves match the Step 2 motion table', () {
    test('move is Curves.easeOutCubic', () {
      expect(QfliMotion.move, Curves.easeOutCubic);
    });

    test('enterCurve is the emphasis Cubic(0.22, 1, 0.36, 1)', () {
      expect(QfliMotion.enterCurve, const Cubic(0.22, 1, 0.36, 1));
    });

    test('exitCurve is Curves.easeOutCubic', () {
      expect(QfliMotion.exitCurve, Curves.easeOutCubic);
    });
  });

  group('press feedback', () {
    test('pressScale is 0.98', () {
      expect(QfliMotion.pressScale, 0.98);
    });

    testWidgets('scaleOf collapses to 1 under reduce-motion', (tester) async {
      await withMotionFlag(tester, false, (context) {
        expect(QfliMotion.scaleOf(context), QfliMotion.pressScale);
      });
      await withMotionFlag(tester, true, (context) {
        expect(QfliMotion.scaleOf(context), 1);
      });
    });
  });

  group('reduce-motion helpers', () {
    testWidgets('reduceMotionOf follows the MediaQuery flag', (tester) async {
      await withMotionFlag(tester, false, (context) {
        expect(QfliMotion.reduceMotionOf(context), isFalse);
      });
      await withMotionFlag(tester, true, (context) {
        expect(QfliMotion.reduceMotionOf(context), isTrue);
      });
    });

    testWidgets('duration passes through when motion is allowed', (
      tester,
    ) async {
      await withMotionFlag(tester, false, (context) {
        expect(
          QfliMotion.duration(context, QfliMotion.enter),
          QfliMotion.enter,
        );
        expect(QfliMotion.duration(context, QfliMotion.page), QfliMotion.page);
      });
    });

    testWidgets('duration collapses to tap under reduce-motion', (
      tester,
    ) async {
      await withMotionFlag(tester, true, (context) {
        // Every duration, no matter how long, becomes the short tap fade.
        expect(QfliMotion.duration(context, QfliMotion.enter), QfliMotion.tap);
        expect(QfliMotion.duration(context, QfliMotion.page), QfliMotion.tap);
        expect(QfliMotion.duration(context, QfliMotion.exit), QfliMotion.tap);
        expect(
          QfliMotion.duration(context, QfliMotion.closeRing),
          QfliMotion.tap,
        );
      });
    });

    testWidgets('curve passes through when motion is allowed', (tester) async {
      await withMotionFlag(tester, false, (context) {
        expect(
          QfliMotion.curve(context, QfliMotion.enterCurve),
          QfliMotion.enterCurve,
        );
        expect(QfliMotion.curve(context, QfliMotion.move), QfliMotion.move);
      });
    });

    testWidgets('curve collapses to linear under reduce-motion', (
      tester,
    ) async {
      await withMotionFlag(tester, true, (context) {
        // Under reduce-motion nothing moves, only fades, so every curve is
        // linear.
        expect(QfliMotion.curve(context, QfliMotion.enterCurve), Curves.linear);
        expect(QfliMotion.curve(context, QfliMotion.exitCurve), Curves.linear);
        expect(QfliMotion.curve(context, QfliMotion.move), Curves.linear);
      });
    });

    testWidgets('pulses only when motion is allowed', (tester) async {
      await withMotionFlag(tester, false, (context) {
        expect(QfliMotion.pulses(context), isTrue);
      });
      await withMotionFlag(tester, true, (context) {
        // The running segment stays solid, it never blinks.
        expect(QfliMotion.pulses(context), isFalse);
      });
    });
  });
}
