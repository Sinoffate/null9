import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the window stands. Without [takesKeys], a press on it leaves the keyboard with the
/// game. Of a [width] that is more than the bar, only [panelHeight] beside the bar belongs to
/// the window. Below that, whatever is behind it can be seen and pressed.
typedef EdgePlace = ({
  bool isLeft,
  double width,
  bool takesKeys,
  double barWidth,
  double? panelHeight,
});

/// Makes the app's window a bar at the edge of its monitor, above other windows. The other
/// half is `edge_window` in `linux/runner` and `windows/runner`, which also keeps the place
/// that the window had before.
abstract final class EdgeWindow {
  static const _channel = MethodChannel('null9/window');

  /// Whether the window is such a bar now.
  static ValueListenable<bool> get isOn => _isOn;
  static final _isOn = ValueNotifier(false);

  /// Answers false, and changes nothing, where the desktop does not let apps place their
  /// windows.
  static Future<bool> place(EdgePlace place) async {
    final isPlaced =
        await _ask('setEdge', {
          'isLeft': place.isLeft,
          'width': place.width.round(),
          'takesKeys': place.takesKeys,
          'barWidth': place.barWidth.round(),
          'panelHeight': place.panelHeight?.ceil() ?? 0,
        }) ==
        true;
    if (isPlaced) _isOn.value = true;
    return isPlaced;
  }

  /// Puts the window back where it was.
  static Future<void> end() async {
    await _ask('endEdge');
    _isOn.value = false;
  }

  static Future<Object?> _ask(String method, [Object? about]) async {
    try {
      return await _channel.invokeMethod(method, about);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
