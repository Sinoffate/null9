import 'package:material_ui/material_ui.dart';

/// Can be pressed while a window of [InReachRoute] is open beside it.
class InReach extends StatefulWidget {
  const InReach({super.key, required this.child});

  final Widget child;

  @override
  State<InReach> createState() => _InReachState();
}

class _InReachState extends State<InReach> {
  static final _shown = <_InReachState>{};

  @override
  void initState() {
    super.initState();
    _shown.add(this);
  }

  @override
  void dispose() {
    _shown.remove(this);
    super.dispose();
  }

  Rect? get _place {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A window that darkens and blocks everything but itself and what is [InReach]. A press
/// beside it doesn't close it.
class InReachRoute<T> extends DialogRoute<T> {
  InReachRoute({required super.context, required super.builder})
    : super(barrierDismissible: false);

  @override
  Widget buildModalBarrier() => _Holes(child: super.buildModalBarrier());
}

/// Opens [window] beside what is [InReach]. Answers with what it closes with.
Future<T?> showBesideCall<T>(BuildContext context, Widget window) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    InReachRoute<T>(context: navigator.context, builder: (_) => window),
  );
}

/// Leaves out the places of what is [InReach], for the eye and for the mouse.
class _Holes extends StatefulWidget {
  const _Holes({required this.child});

  final Widget child;

  @override
  State<_Holes> createState() => _HolesState();
}

class _HolesState extends State<_Holes> with _Places {
  @override
  Widget build(BuildContext context) =>
      ClipPath(clipper: _AllBut(_places), child: widget.child);
}

/// Keeps a large window off what is [InReach]: it gets the largest part of the room above,
/// below or beside that.
class OffInReach extends StatefulWidget {
  const OffInReach({super.key, required this.child});

  final Widget child;

  @override
  State<OffInReach> createState() => _OffInReachState();
}

class _OffInReachState extends State<OffInReach> with _Places {
  @override
  Widget build(BuildContext context) => Padding(
    padding: _spared(MediaQuery.sizeOf(context)),
    child: widget.child,
  );

  EdgeInsets _spared(Size size) {
    if (_places.isEmpty) return EdgeInsets.zero;
    final taken = _places
        .reduce((one, other) => one.expandToInclude(other))
        .intersect(Offset.zero & size);
    if (taken.isEmpty) return EdgeInsets.zero;
    double room(EdgeInsets spared) {
      final left = spared.deflateSize(size);
      return left.width * left.height;
    }

    return [
      EdgeInsets.only(bottom: size.height - taken.top),
      EdgeInsets.only(top: taken.bottom),
      EdgeInsets.only(left: taken.right),
      EdgeInsets.only(right: size.width - taken.left),
    ].reduce((best, other) => room(other) > room(best) ? other : best);
  }
}

/// Where everything that is [InReach] is now.
mixin _Places<T extends StatefulWidget> on State<T> {
  List<Rect> _places = const [];

  @override
  void initState() {
    super.initState();
    _look();
  }

  /// The call below can change its size at any time, which nothing tells. It costs next to
  /// nothing, and only with frames that are drawn anyway.
  void _look() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final places = [for (final state in _InReachState._shown) ?state._place];
    if (!_isSame(places)) setState(() => _places = places);
    _look();
  });

  bool _isSame(List<Rect> places) =>
      places.length == _places.length &&
      Iterable.generate(places.length).every((at) => places[at] == _places[at]);
}

class _AllBut extends CustomClipper<Path> {
  const _AllBut(this.places);

  final List<Rect> places;

  @override
  Path getClip(Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size);
    for (final place in places) {
      path.addRRect(RRect.fromRectAndRadius(place, const Radius.circular(10)));
    }
    return path;
  }

  @override
  bool shouldReclip(_AllBut old) => old.places != places;
}
