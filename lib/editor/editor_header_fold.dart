import 'package:flutter/material.dart';

import '../theme/qfli_motion.dart';

/// Sent up from the phone editor to the project page around it: the code wants
/// the height of the page's header, or gives it back.
class EditorHeaderFoldNotification extends Notification {
  const EditorHeaderFoldNotification({required this.folded});

  final bool folded;
}

/// Watches a finger scroll the code. Down asks the project page to fold its
/// header, up or reaching the first line brings it back.
///
/// It keeps no folded state of its own: the page can unfold by itself (another
/// tab, another file), and the next scroll simply asks again.
class EditorHeaderFoldOnScroll extends StatefulWidget {
  const EditorHeaderFoldOnScroll({super.key, required this.child});

  final Widget child;

  @override
  State<EditorHeaderFoldOnScroll> createState() =>
      _EditorHeaderFoldOnScrollState();
}

class _EditorHeaderFoldOnScrollState extends State<EditorHeaderFoldOnScroll> {
  /// Travel in one direction that counts as meant.
  static const double _travel = 24;

  /// A file this short keeps the header. Folding makes the view taller, and a
  /// file that fits it could no longer be scrolled back to unfold.
  static const double _leastExtent = 200;

  double _moved = 0;

  void _ask({required bool folded}) =>
      EditorHeaderFoldNotification(folded: folded).dispatch(context);

  bool _onScroll(ScrollNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis != Axis.vertical) return false;
    if (notification is ScrollStartNotification) _moved = 0;
    // Only a finger counts. Jumps, searches and the correction after the
    // header itself folded must not fold or unfold it again.
    if (notification is! ScrollUpdateNotification ||
        notification.dragDetails == null) {
      return false;
    }
    if (metrics.pixels <= metrics.minScrollExtent) {
      _moved = 0;
      _ask(folded: false);
      return false;
    }
    final delta = notification.scrollDelta ?? 0;
    _moved = delta.sign == _moved.sign ? _moved + delta : delta;
    if (_moved <= -_travel) {
      _ask(folded: false);
    } else if (_moved >= _travel &&
        metrics.maxScrollExtent - metrics.minScrollExtent >= _leastExtent) {
      _ask(folded: true);
    }
    return false;
  }

  /// Deleting text can leave nothing to scroll, so nothing to unfold with.
  bool _onMetrics(ScrollMetricsNotification notification) {
    final metrics = notification.metrics;
    if (metrics.axis == Axis.vertical &&
        metrics.maxScrollExtent <= metrics.minScrollExtent) {
      _ask(folded: false);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: widget.child,
        ),
      );
}

/// Slides [child] up out of the page while [folded], and leaves it out of the
/// tree once it is gone.
class FoldingHeader extends StatefulWidget {
  const FoldingHeader({super.key, required this.folded, required this.child});

  final bool folded;
  final Widget child;

  @override
  State<FoldingHeader> createState() => _FoldingHeaderState();
}

class _FoldingHeaderState extends State<FoldingHeader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shown = AnimationController(
    vsync: this,
    duration: QfliMotion.exit,
    value: widget.folded ? 0 : 1,
  );
  late final Animation<double> _height = CurvedAnimation(
    parent: _shown,
    curve: QfliMotion.move,
  );

  @override
  void didUpdateWidget(FoldingHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folded == widget.folded) return;
    if (QfliMotion.reduceMotionOf(context)) {
      _shown.value = widget.folded ? 0 : 1;
    } else if (widget.folded) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _height,
    child: IgnorePointer(ignoring: widget.folded, child: widget.child),
    builder: (context, child) => _shown.isDismissed
        ? const SizedBox.shrink()
        : ClipRect(
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: _height.value,
              child: child,
            ),
          ),
  );
}
