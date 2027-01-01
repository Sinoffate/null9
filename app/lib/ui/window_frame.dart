import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../state/settings.dart';

/// What the mouse does with the button to maximize.
enum ButtonState { idle, hovered, pressed }

/// Where a window can be resized, in the order of GdkWindowEdge.
enum WindowEdge {
  topLeft(Alignment.topLeft, SystemMouseCursors.resizeUpLeft),
  top(Alignment.topCenter, SystemMouseCursors.resizeUp),
  topRight(Alignment.topRight, SystemMouseCursors.resizeUpRight),
  left(Alignment.centerLeft, SystemMouseCursors.resizeLeft),
  right(Alignment.centerRight, SystemMouseCursors.resizeRight),
  bottomLeft(Alignment.bottomLeft, SystemMouseCursors.resizeDownLeft),
  bottom(Alignment.bottomCenter, SystemMouseCursors.resizeDown),
  bottomRight(Alignment.bottomRight, SystemMouseCursors.resizeDownRight);

  const WindowEdge(this.side, this.cursor);

  final Alignment side;
  final MouseCursor cursor;

  bool get isCorner => side.x != 0 && side.y != 0;
}

/// The app's window without the title bar and the border of the system, because the app draws
/// them itself. The other half is `window_frame` in `linux/runner` and `windows/runner`.
///
/// On Windows, the system still handles the title bar as its own, apart from the buttons to
/// minimize and to close. On Linux, the app tells the desktop when someone grabs it.
class WindowFrame extends ChangeNotifier {
  WindowFrame() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'state':
          final state = call.arguments as Map;
          _isMaximized = state['isMaximized'] == true;
          _isActive = state['isActive'] == true;
        case 'maximizeButton':
          _maximizeButton = ButtonState.values[call.arguments as int];
      }
      notifyListeners();
    });
  }

  /// Null where the app has no window that a person can move.
  static WindowFrame? forThisSystem() => switch (defaultTargetPlatform) {
    TargetPlatform.windows || TargetPlatform.linux => WindowFrame(),
    _ => null,
  };

  static const _channel = MethodChannel('null9/frame');
  static const _systemFrame = 'window.system_frame';

  /// The height of the title bar and the width of each of its three buttons.
  static const height = 32.0, buttonWidth = 46.0;

  /// Whether the person wants the title bar of the system.
  static bool usesSystemFrame(Settings settings) =>
      settings.choice<bool>(_systemFrame) ?? false;
  static void setUsesSystemFrame(Settings settings, bool value) =>
      settings.setChoice(_systemFrame, value ? true : null);

  /// Whether the app has to draw the title bar. Never true if the system refused.
  bool get isDrawn => _isDrawn;
  bool _isDrawn = false;

  bool get isMaximized => _isMaximized;
  bool _isMaximized = false;

  /// Whether the window has the keyboard.
  bool get isActive => _isActive;
  bool _isActive = true;

  /// Only told on Windows, where the system has the mouse over this button.
  ButtonState get maximizeButton => _maximizeButton;
  ButtonState _maximizeButton = ButtonState.idle;

  /// Whether the app has to say when someone grabs the title bar or an edge.
  bool get needsGrabs => defaultTargetPlatform == TargetPlatform.linux;

  /// Does what [settings] say, now and after every change. The window is right once this is
  /// done, so that it never shows in another frame.
  Future<void> follow(
    Settings settings, {
    required Color Function() borderOf,
  }) async {
    (bool, int)? told;
    Future<void> tell() async {
      final wanted = (!usesSystemFrame(settings), borderOf().toARGB32());
      if (wanted == told) return;
      told = wanted;
      final (isOn, border) = wanted;
      final isDone = await _ask('set', {
        'isOn': isOn,
        'height': height.round(),
        'buttonWidth': buttonWidth.round(),
        'border': border & 0xFFFFFF,
      });
      if (told != wanted || _isDrawn == (isOn && isDone)) return;
      _isDrawn = isOn && isDone;
      notifyListeners();
    }

    settings.addListener(() => unawaited(tell()));
    await tell();
  }

  void minimize() => unawaited(_ask('minimize'));

  /// Or puts it back to the size that it had before.
  void maximize() => unawaited(_ask('maximize'));

  /// As the system does it, so the window can go to the tray.
  void close() => unawaited(_ask('close'));

  /// The rest is up to the desktop, until the person lets go. Only for [needsGrabs].
  void move() => unawaited(_ask('move'));

  void resize(WindowEdge edge) => unawaited(_ask('resize', edge.index));

  /// The menu of the desktop about the window.
  void openMenu() => unawaited(_ask('menu'));

  static Future<bool> _ask(String method, [Object? about]) async {
    try {
      await _channel.invokeMethod<void>(method, about);
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      // So it is in a runner without the other half.
      return false;
    }
  }
}
