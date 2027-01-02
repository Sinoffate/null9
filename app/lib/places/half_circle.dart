import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../profiles/person_picture.dart';
import '../theme/palette.dart';
import 'people_places.dart';

typedef PlacedPerson = ({String id, String name, double degrees});

/// The others on a half circle in front of this person. They can be dragged along it, or
/// moved with the arrow keys.
class HalfCircle extends StatefulWidget {
  const HalfCircle({
    super.key,
    required this.me,
    required this.people,
    required this.isOn,
    required this.chosen,
    required this.onChosen,
    required this.onMoved,
    required this.onLeft,
    required this.onNudged,
  });

  final Widget me;
  final List<PlacedPerson> people;

  /// Whether anyone can be moved.
  final bool isOn;

  /// Who is moved now, or was last. They lie on top.
  final String? chosen;
  final ValueChanged<String> onChosen;
  final void Function(String id, double degrees) onMoved;

  /// Someone was let go after a drag.
  final ValueChanged<String> onLeft;
  final void Function(String id, {required bool toTheLeft}) onNudged;

  @override
  State<HalfCircle> createState() => _HalfCircleState();
}

/// Where everything is in a picture of this size.
class _Circle {
  _Circle(this.size);

  final Size size;

  late final Offset middle = Offset(size.width / 2, size.height - 66);
  late final double radius = min(size.width / 2 - 46, middle.dy - 34);

  Offset at(double degrees) =>
      middle + Offset.fromDirection((degrees - 90) * pi / 180, radius);

  /// The side on which [point] is. Behind this person, it is the end of the half circle.
  double degreesOf(Offset point) {
    final way = point - middle;
    return atan2(way.dx, -way.dy) * 180 / pi;
  }
}

class _HalfCircleState extends State<HalfCircle> {
  final _picture = GlobalKey();

  void _drag(String id, Offset globalPosition) {
    final box = _picture.currentContext!.findRenderObject()! as RenderBox;
    widget.onMoved(
      id,
      _Circle(box.size).degreesOf(box.globalToLocal(globalPosition)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isCrowded = widget.people.length > 8;
    final onTop = [
      for (final person in widget.people)
        if (person.id != widget.chosen) person,
      for (final person in widget.people)
        if (person.id == widget.chosen) person,
    ];
    return Container(
      key: _picture,
      height: 330,
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: palette.corners,
      ),
      child: Opacity(
        opacity: widget.isOn ? 1 : 0.5,
        child: CustomPaint(
          painter: _Line(palette.line),
          child: CustomMultiChildLayout(
            delegate: _Places({
              for (final person in widget.people) person.id: person.degrees,
            }),
            children: [
              LayoutId(
                id: _Part.me,
                child: ExcludeSemantics(
                  child: _Named(name: 'You', picture: widget.me, isBold: false),
                ),
              ),
              LayoutId(
                id: _Part.left,
                child: const ExcludeSemantics(child: _Side('Left')),
              ),
              LayoutId(
                id: _Part.right,
                child: const ExcludeSemantics(child: _Side('Right')),
              ),
              for (final person in onTop)
                LayoutId(
                  key: ValueKey(person.id),
                  id: person.id,
                  child: _person(person, isCrowded: isCrowded),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _person(PlacedPerson person, {required bool isCrowded}) {
    final id = person.id;
    final isChosen = id == widget.chosen;
    final size = isCrowded ? 28.0 : 44.0;
    final picture = _Ring(
      isOn: isChosen,
      size: size,
      child: PersonPicture(id: id, name: person.name, size: size),
    );
    final shown = isCrowded
        ? Tooltip(
            message: person.name,
            excludeFromSemantics: true,
            child: picture,
          )
        : _Named(name: person.name, picture: picture, isBold: isChosen);
    if (!widget.isOn) return ExcludeSemantics(child: shown);
    void left() => widget.onNudged(id, toTheLeft: true);
    void right() => widget.onNudged(id, toTheLeft: false);
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.grab,
      onShowFocusHighlight: (isShown) {
        if (isShown) widget.onChosen(id);
      },
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.arrowLeft): DirectionalFocusIntent(
          TraversalDirection.left,
        ),
        SingleActivator(LogicalKeyboardKey.arrowRight): DirectionalFocusIntent(
          TraversalDirection.right,
        ),
      },
      actions: {
        DirectionalFocusIntent: CallbackAction<DirectionalFocusIntent>(
          onInvoke: (intent) =>
              intent.direction == TraversalDirection.left ? left() : right(),
        ),
      },
      child: Semantics(
        slider: true,
        label: person.name,
        value: PeoplePlaces.inWords(person.degrees),
        // Up is to the right, as on a slider.
        increasedValue: PeoplePlaces.inWords(
          person.degrees + PeoplePlaces.step,
        ),
        decreasedValue: PeoplePlaces.inWords(
          person.degrees - PeoplePlaces.step,
        ),
        onIncrease: right,
        onDecrease: left,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onChosen(id),
          onPanStart: (_) => widget.onChosen(id),
          onPanUpdate: (drag) => _drag(id, drag.globalPosition),
          onPanEnd: (_) => widget.onLeft(id),
          onPanCancel: () => widget.onLeft(id),
          child: shown,
        ),
      ),
    );
  }
}

/// A picture with a name below it.
class _Named extends StatelessWidget {
  const _Named({
    required this.name,
    required this.picture,
    required this.isBold,
  });

  final String name;
  final Widget picture;
  final bool isBold;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      picture,
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 88),
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          // The list has the same names, as large as the person needs them.
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.bold : null,
          ),
        ),
      ),
    ],
  );
}

class _Side extends StatelessWidget {
  const _Side(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    textScaler: TextScaler.noScaling,
    style: TextStyle(fontSize: 14, color: context.palette.muted),
  );
}

/// Shows who is chosen, and takes the same room without that.
class _Ring extends StatelessWidget {
  const _Ring({required this.isOn, required this.size, required this.child});

  final bool isOn;
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(5),
    decoration: BoxDecoration(
      border: Border.all(
        width: 3,
        color: isOn ? context.palette.warning : Colors.transparent,
      ),
      borderRadius: BorderRadius.circular(size * 0.28 + 6),
    ),
    child: child,
  );
}

enum _Part { me, left, right }

/// Puts the middle of each picture on the half circle.
class _Places extends MultiChildLayoutDelegate {
  _Places(this.people);

  final Map<String, double> people;

  @override
  void performLayout(Size size) {
    final circle = _Circle(size);
    final loose = BoxConstraints.loose(size);
    // The picture is as wide as its part, or stands in the middle above its name.
    void put(Object id, Offset middle, {required double top}) {
      final own = layoutChild(id, loose);
      positionChild(id, middle - Offset(own.width / 2, top));
    }

    put(_Part.me, circle.middle, top: 22);
    final bottom = size.height - 26;
    layoutChild(_Part.left, loose);
    positionChild(_Part.left, Offset(14, bottom));
    final right = layoutChild(_Part.right, loose);
    positionChild(_Part.right, Offset(size.width - 14 - right.width, bottom));
    final half = people.length > 8 ? 22.0 : 30.0;
    for (final MapEntry(key: id, value: degrees) in people.entries) {
      put(id, circle.at(degrees), top: half);
    }
  }

  @override
  bool shouldRelayout(_Places old) => true;
}

class _Line extends CustomPainter {
  const _Line(this.colour);

  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final circle = _Circle(size);
    final paint = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final whole = Rect.fromCircle(center: circle.middle, radius: circle.radius);
    const end = PeoplePlaces.farthest;
    for (var degrees = -end; degrees < end; degrees += 2.5) {
      canvas.drawArc(
        whole,
        (degrees - 90) * pi / 180,
        1.2 * pi / 180,
        false,
        paint,
      );
    }
    final up = circle.middle.translate(0, -30);
    for (var y = 0.0; y < circle.radius - 74; y += 9) {
      canvas.drawLine(up.translate(0, -y), up.translate(0, -y - 4), paint);
    }
  }

  @override
  bool shouldRepaint(_Line old) => old.colour != colour;
}
