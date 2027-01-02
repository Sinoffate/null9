import 'package:flutter/widgets.dart';

/// Knows where the panel of the call is on screen, so that the quick switcher leaves it free.
class CallSpots {
  final _spots = <_CallSpotState>{};

  /// Without those that show nothing.
  List<Rect> get rects => [
    for (final spot in _spots)
      if (spot.context.findRenderObject() case final RenderBox box
          when box.attached && box.hasSize && !box.size.isEmpty)
        box.localToGlobal(Offset.zero) & box.size,
  ];
}

class CallSpotScope extends InheritedWidget {
  const CallSpotScope({super.key, required this.spots, required super.child});

  final CallSpots spots;

  @override
  bool updateShouldNotify(CallSpotScope oldWidget) => oldWidget.spots != spots;
}

/// Says that [child] is about the call.
class CallSpot extends StatefulWidget {
  const CallSpot({super.key, required this.child});

  final Widget child;

  @override
  State<CallSpot> createState() => _CallSpotState();
}

class _CallSpotState extends State<CallSpot> {
  CallSpots? _spots;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final spots = context
        .dependOnInheritedWidgetOfExactType<CallSpotScope>()
        ?.spots;
    if (spots == _spots) return;
    _spots?._spots.remove(this);
    _spots = spots?.._spots.add(this);
  }

  @override
  void deactivate() {
    _spots?._spots.remove(this);
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _spots?._spots.add(this);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The largest part of [room] that has nothing of [spots] in it.
Rect roomBeside(Rect room, Iterable<Rect> spots) {
  for (final spot in spots) {
    if (!room.overlaps(spot)) continue;
    final parts = [
      Rect.fromLTRB(room.left, room.top, room.right, spot.top),
      Rect.fromLTRB(room.left, spot.bottom, room.right, room.bottom),
      Rect.fromLTRB(room.left, room.top, spot.left, room.bottom),
      Rect.fromLTRB(spot.right, room.top, room.right, room.bottom),
    ];
    double size(Rect part) =>
        part.width <= 0 || part.height <= 0 ? 0 : part.width * part.height;
    room = parts.reduce((a, b) => size(b) > size(a) ? b : a);
  }
  return room;
}
