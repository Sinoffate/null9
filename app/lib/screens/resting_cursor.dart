import 'dart:async';

import 'package:flutter/widgets.dart';

import '../keep_light/stillness.dart';

/// Lets the cursor of the text field in [child] stop blinking, and stay visible, when nobody
/// has used the field for a while. Each blink draws the whole window again, and the box for
/// messages has the keyboard most of the time.
class RestingCursor extends StatefulWidget {
  const RestingCursor({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.child,
  });

  /// Those of the field in [child].
  final TextEditingController controller;
  final FocusNode focusNode;
  final Widget child;

  /// As long as in GTK's own text fields.
  static const after = Duration(seconds: 10);

  @override
  State<RestingCursor> createState() => _RestingCursorState();
}

class _RestingCursorState extends State<RestingCursor> {
  late final _use = Listenable.merge([widget.controller, widget.focusNode]);
  Timer? _untilRest;

  /// Off for one frame, because the field starts its cursor anew when this comes back on.
  bool _isOn = true;
  bool _isResting = false;

  @override
  void initState() {
    super.initState();
    _use.addListener(_onUse);
  }

  @override
  void dispose() {
    _use.removeListener(_onUse);
    _untilRest?.cancel();
    super.dispose();
  }

  void _onUse() {
    _untilRest?.cancel();
    // Where everything stays light, it never blinks.
    _untilRest = widget.focusNode.hasFocus && !LightAnimations.isLight
        ? Timer(RestingCursor.after, () => _startAnew(isResting: true))
        : null;
    // The field sees the same change, and lets the cursor blink again.
    _isResting = false;
  }

  /// A press can leave the text and the place of the cursor as they were. Then the field
  /// does nothing by itself.
  void _onPress(PointerDownEvent _) {
    final wasResting = _isResting;
    _onUse();
    if (wasResting) _startAnew(isResting: false);
  }

  void _startAnew({required bool isResting}) {
    setState(() => _isOn = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _isResting = isResting;
      // Flutter has no other way to a visible cursor that does not blink. It reads this only
      // when a cursor starts, so it is on for no longer than that.
      EditableText.debugDeterministicCursor = isResting;
      setState(() => _isOn = true);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => EditableText.debugDeterministicCursor = LightAnimations.isLight,
      );
    });
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _onPress,
    child: TickerMode(enabled: _isOn, child: widget.child),
  );
}
