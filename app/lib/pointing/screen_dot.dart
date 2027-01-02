import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../call/pointing.dart';

/// A screen or window of this computer, by the number that the screen capture gives it.
typedef SharedPlace = ({int id, bool isWindow});

/// The dot of a viewer on the real screen of whoever shares. It is not in the picture that
/// goes out. The other half is `screen_dot.cpp`.
class ScreenDot {
  static const _channel = MethodChannel('null9/screen_dot');

  /// Only Windows can keep it out of the picture.
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// False if it isn't there, such as where it would be in the picture too.
  Future<bool> show(SharedPlace place, PointedDot dot, String name) async {
    try {
      final isShown = await _channel.invokeMethod<bool>('show', {
        'id': place.id,
        'isWindow': place.isWindow,
        'x': dot.x,
        'y': dot.y,
        'isPressed': dot.isPressed,
        'name': name,
      });
      return isShown ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> hide() async {
    try {
      await _channel.invokeMethod<void>('hide');
    } on PlatformException {
      // It goes away by itself.
    } on MissingPluginException {
      // There is none.
    }
  }
}
