import 'package:flutter/material.dart';

/// Motion tokens for the QFLI workbench UI (design.md 动效).
///
/// Every duration and curve in the UI comes from this table. Do not write
/// millisecond values or ad-hoc curves anywhere else in `lib/`.
///
/// The direction is quiet and fast: no bounce, no scale-pop, no gradient or
/// sweep effects, and the corner radius never changes mid-animation.
///
/// Reduced-motion: when the system (or the in-app setting, which `app.dart`
/// folds into the same flag) enables reduce-motion, [duration] collapses to a
/// short [tap] fade, [curve] collapses to linear, and [pulses] is false so
/// the running ring segment stays solid instead of blinking. Query the flag
/// once per build with [reduceMotionOf] and reuse the helpers below.
abstract final class QfliMotion {
  // -------------------------------------------------------------------------
  // Durations
  // -------------------------------------------------------------------------

  /// 100 ms: press feedback, and the fade used everywhere under reduce-motion.
  static const Duration tap = Duration(milliseconds: 100);

  /// 120 ms: swapping content in one place (same-region replacement, list
  /// changes over 12 rows, top-bar and avatar swaps in multi-select).
  static const Duration swap = Duration(milliseconds: 120);

  /// 200 ms: leaving or collapsing (page return, search collapse, snackbar
  /// and sheet exit, card height collapse when moving between groups).
  static const Duration exit = Duration(milliseconds: 200);

  /// 280 ms: entering, expanding, moving (search expand, selected-background
  /// slide, card expand into a new group, snackbar and sheet entry, action
  /// bar rising in multi-select).
  static const Duration enter = Duration(milliseconds: 280);

  /// 320 ms: a card expanding into a full page.
  static const Duration page = Duration(milliseconds: 320);

  /// 180 ms: drawing the check mark on a completed step (once).
  static const Duration check = Duration(milliseconds: 180);

  /// 400 ms: the ring closing one full turn after a successful merge.
  static const Duration closeRing = Duration(milliseconds: 400);

  /// 1600 ms: one blink cycle of the running ring segment (opacity 1 ↔ 0.25).
  static const Duration pulse = Duration(milliseconds: 1600);

  // -------------------------------------------------------------------------
  // Curves
  // -------------------------------------------------------------------------

  /// Moving position, swapping content: standard `easeOutCubic`.
  static const Curve move = Curves.easeOutCubic;

  /// Entering: the emphasis curve `Cubic(0.22, 1, 0.36, 1)`.
  static const Curve enterCurve = Cubic(0.22, 1, 0.36, 1);

  /// Leaving: standard `easeOutCubic` (quiet, no acceleration drama).
  static const Curve exitCurve = Curves.easeOutCubic;

  // -------------------------------------------------------------------------
  // Press feedback
  // -------------------------------------------------------------------------

  /// 0.98: the slight scale a button or card drops to while pressed.
  ///
  /// Always pair with [tap] and [move]; under reduce-motion the scale
  /// collapses to 1 (no movement), leaving only the background tint change.
  static const double pressScale = 0.98;

  /// The scale to run, honouring reduce-motion.
  static double scaleOf(BuildContext context, {double normal = pressScale}) =>
      reduceMotionOf(context) ? 1 : normal;

  // -------------------------------------------------------------------------
  // Reduced motion
  // -------------------------------------------------------------------------

  /// Whether reduce-motion is on for this context.
  ///
  /// `MediaQuery.disableAnimations` is true when the system requests reduced
  /// motion, and `app.dart` also folds the in-app 减弱动态效果 setting into the
  /// same flag, so this is the single check for both.
  static bool reduceMotionOf(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  /// The duration to run, honouring reduce-motion.
  ///
  /// Under reduce-motion everything collapses to a short [tap] fade: the
  /// design table's 减弱 column is "没写就是 tap 淡入淡出，不移动", and the few
  /// actions that say 直接换 / 直接出现 still read as an instant change at
  /// 100 ms rather than a frame-teleport.
  static Duration duration(BuildContext context, Duration normal) =>
      reduceMotionOf(context) ? tap : normal;

  /// The curve to run, honouring reduce-motion.
  ///
  /// Under reduce-motion nothing should move, only fade, so every curve
  /// collapses to linear (a fade has no spatial easing to communicate).
  static Curve curve(BuildContext context, Curve normal) =>
      reduceMotionOf(context) ? Curves.linear : normal;

  /// Whether the running ring segment should blink.
  ///
  /// Under reduce-motion it stays solid (design: 正在做的那段用 running 实色),
  /// and it must also stop blinking when off-screen — callers gate the
  /// animation on visibility separately.
  static bool pulses(BuildContext context) => !reduceMotionOf(context);
}
