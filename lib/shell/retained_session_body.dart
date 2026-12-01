import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Keeps a visited session mounted without laying out hidden transcripts.
/// Offstage and IndexedStack still lay out every retained history on resize.
class RetainedSessionBody extends SingleChildRenderObjectWidget {
  RetainedSessionBody({
    super.key,
    required this.active,
    required Widget child,
  }) : super(
         child: TickerMode(
           enabled: active,
           child: ExcludeFocus(
             excluding: !active,
             child: ExcludeSemantics(
               excluding: !active,
               child: IgnorePointer(ignoring: !active, child: child),
             ),
           ),
         ),
       );

  final bool active;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderRetainedSessionBody(active);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderRetainedSessionBody renderObject,
  ) => renderObject.active = active;
}

class _RenderRetainedSessionBody extends RenderProxyBox {
  _RenderRetainedSessionBody(this._active);

  bool _active;
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    markNeedsLayout();
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void performLayout() {
    if (_active) {
      super.performLayout();
    } else {
      size = constraints.smallest;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_active) super.paint(context, offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      _active && super.hitTest(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_active) super.visitChildrenForSemantics(visitor);
  }
}
