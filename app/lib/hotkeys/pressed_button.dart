import 'package:flutter/gestures.dart';
import 'package:global_keys/global_keys.dart';

/// The mouse button that went down, if it can be a hotkey or a talk key.
HoldButton? holdButtonOf(PointerDownEvent event) => switch (event.buttons) {
  kMiddleMouseButton => HoldButton.middle,
  kBackMouseButton => HoldButton.back,
  kForwardMouseButton => HoldButton.forward,
  _ => null,
};
