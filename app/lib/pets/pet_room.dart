import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Where a pet stands beside the rest of a page.
enum PetPlace {
  /// At the bottom right, below what the page holds or to the right of it.
  corner,

  /// Above what the page holds, in the middle.
  above,
}

/// Gives a [pet] the room that the rest of a page leaves free. The rest stands as it would
/// without one, unless the pet is [PetPlace.above] it, and nothing ever lies over it.
///
/// Its height must be at least that of the page, inside something that scrolls. The [pet]
/// gets no room at all where there is too little, or while the page scrolls.
class PetRoom extends MultiChildRenderObjectWidget {
  PetRoom({
    super.key,
    required this.place,
    this.alignment = Alignment.center,
    required Widget pet,
    required Widget child,
  }) : super(children: [child, pet]);

  final PetPlace place;

  /// Where the rest of the page stands.
  final Alignment alignment;

  @override
  RenderPetRoom createRenderObject(BuildContext context) =>
      RenderPetRoom(place, alignment);

  @override
  void updateRenderObject(BuildContext context, RenderPetRoom renderObject) =>
      renderObject
        ..place = place
        ..alignment = alignment;
}

class _Place extends ContainerBoxParentData<RenderBox> {}

class RenderPetRoom extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Place>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Place> {
  RenderPetRoom(this._place, this._alignment);

  /// The least that a pet needs.
  static const least = Size(180, 200);
  static const _gap = 12.0;

  PetPlace _place;
  set place(PetPlace place) {
    if (place == _place) return;
    _place = place;
    markNeedsLayout();
  }

  Alignment _alignment;
  set alignment(Alignment alignment) {
    if (alignment == _alignment) return;
    _alignment = alignment;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Place) child.parentData = _Place();
  }

  @override
  void performLayout() {
    final page = firstChild!, pet = lastChild!;
    page.layout(
      BoxConstraints(maxWidth: constraints.maxWidth),
      parentUsesSize: true,
    );
    size = constraints.constrain(Size(constraints.maxWidth, page.size.height));
    final free = size - page.size as Offset;
    var at = _alignment.alongOffset(free);
    // Beside or below it, whichever has the room.
    final beside = free.dx - at.dx - _gap;
    final below = (_place == PetPlace.above ? free.dy : free.dy - at.dy) - _gap;
    bool fits(double width, double height) =>
        width >= least.width && height >= least.height;
    final room = fits(size.width, below)
        ? Size(size.width, below)
        : _place == PetPlace.corner &&
              page.size.height <= constraints.minHeight &&
              fits(beside, size.height)
        ? Size(beside, size.height)
        : Size.zero;
    pet.layout(BoxConstraints.loose(room), parentUsesSize: true);
    var stands =
        size.bottomRight(Offset.zero) - pet.size.bottomRight(Offset.zero);
    if (_place == PetPlace.above) {
      final height = pet.size.isEmpty ? 0.0 : pet.size.height + _gap;
      final top = max(0.0, (size.height - page.size.height - height) / 2);
      stands = Offset((size.width - pet.size.width) / 2, top);
      at = Offset(at.dx, top + height);
    }
    (page.parentData! as _Place).offset = at;
    (pet.parentData! as _Place).offset = stands;
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
