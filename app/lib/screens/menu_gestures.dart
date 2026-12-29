import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:material_ui/material_ui.dart';

/// Hears a right click or a long press on [child], and where on the screen it was.
class MenuGestures extends StatelessWidget {
  const MenuGestures({super.key, required this.onOpen, required this.child});

  final ValueChanged<Offset> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    // The things that can be pressed have their own ways in.
    excludeFromSemantics: true,
    onSecondaryTapUp: (details) => onOpen(details.globalPosition),
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      // A mouse that waits before it drags opens nothing. It has a right button.
      supportedDevices: {
        for (final kind in PointerDeviceKind.values)
          if (kind != PointerDeviceKind.mouse) kind,
      },
      onLongPressStart: (details) {
        unawaited(Feedback.forLongPress(context));
        onOpen(details.globalPosition);
      },
      child: child,
    ),
  );
}
