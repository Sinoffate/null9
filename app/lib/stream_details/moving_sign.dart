import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../screens/encryption_sign.dart';

/// "Changing networks" in the place of [child], while the call goes over to another network.
/// A quick move shows nothing. It makes no sound, and a screen reader says it once.
class MovingSign extends StatefulWidget {
  const MovingSign({
    super.key,
    required this.isMoving,
    required this.colour,
    required this.child,
  });

  final bool isMoving;
  final Color colour;
  final Widget child;

  static const showsAfter = Duration(milliseconds: 500);

  @override
  State<MovingSign> createState() => _MovingSignState();
}

class _MovingSignState extends State<MovingSign> {
  Timer? _wait;
  bool _isShown = false;

  @override
  void initState() {
    super.initState();
    _follow();
  }

  @override
  void didUpdateWidget(MovingSign old) {
    super.didUpdateWidget(old);
    if (old.isMoving != widget.isMoving) _follow();
  }

  void _follow() {
    _wait?.cancel();
    _isShown = false;
    if (!widget.isMoving) return;
    _wait = Timer(MovingSign.showsAfter, () => setState(() => _isShown = true));
  }

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => !_isShown
      ? widget.child
      : Semantics(
          container: true,
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                CheckingRing(colour: widget.colour, size: 14),
                Flexible(
                  child: Text(
                    'Changing networks',
                    style: TextStyle(fontSize: 14, color: widget.colour),
                  ),
                ),
              ],
            ),
          ),
        );
}
