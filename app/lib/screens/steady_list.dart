import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A list that starts at the newest message, for someone who reads further up. If something
/// below what they see gets taller or shorter, such as a message that gets a preview, what
/// they see stays where it is.
class SteadyList extends SliverList {
  SteadyList.builder({
    super.key,
    required super.itemBuilder,
    super.findChildIndexCallback,
    super.itemCount,
    required this.from,
  }) : super.builder();

  /// How far up somebody has to be for this. Closer to the newest message, that one stays.
  final double from;

  @override
  RenderSliverList createRenderObject(BuildContext context) => RenderSteadyList(
    childManager: context as SliverMultiBoxAdaptorElement,
    from: from,
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderSteadyList renderObject,
  ) => renderObject.from = from;
}

class RenderSteadyList extends RenderSliverList {
  RenderSteadyList({required super.childManager, required this.from});

  /// Read during the next layout, and changes nothing before it.
  double from;

  /// Whether Flutter just moved the list by itself, and will do the layout again. Until then
  /// the places of the messages do not fit together.
  bool _isMoving = false;

  @override
  void performLayout() {
    final offset = constraints.scrollOffset;
    // The lowest one whose end is in sight.
    RenderBox? kept;
    if (offset > from && !_isMoving) {
      kept = firstChild;
      while (kept != null && (childScrollOffset(kept) ?? 0) < offset) {
        kept = childAfter(kept);
      }
    }
    final before = kept == null ? null : childScrollOffset(kept);
    super.performLayout();
    _isMoving = geometry!.scrollOffsetCorrection != null;
    if (before == null || kept!.parent != this || _isMoving) return;
    final after = childScrollOffset(kept);
    if (after != null && (after - before).abs() > precisionErrorTolerance) {
      geometry = SliverGeometry(scrollOffsetCorrection: after - before);
    }
  }
}
