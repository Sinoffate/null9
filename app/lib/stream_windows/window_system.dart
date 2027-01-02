import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens further windows of the app. Every window is a view of the same Flutter engine, so
/// it shows what the app already has, and nothing is sent to it.
abstract interface class WindowSystem {
  /// Opens a window and returns the id of its view. Throws if the system can't.
  /// [isOverAll] has it lie over everything on all screens, without a frame.
  /// [isOutOfCaptures] keeps it out of shared screens and recordings, where the system can.
  Future<int> open({
    required String title,
    required bool isFullScreen,
    bool isOverAll = false,
    bool isOutOfCaptures = false,
  });
  Future<void> setFullScreen(int view, bool isFullScreen);

  /// Only once nothing is drawn in the view any more.
  Future<void> close(int view);

  /// The view, or null as long as the engine does not have it.
  FlutterView? viewOf(int view);

  /// The person closes a window. It stays until [close].
  set onClosing(void Function(int view) report);

  /// A window gets the keyboard, or loses it.
  set onFocus(void Function(int view, bool hasFocus) report);

  /// Another program keeps the mouse or the keyboard from a window over everything, so the
  /// person can't close it.
  set onNoInput(void Function(int view) report);
}

/// The other half is `stream_windows` in `linux/runner` and `windows/runner`.
class DesktopWindows implements WindowSystem {
  DesktopWindows() {
    _channel.setMethodCallHandler((call) async {
      final about = call.arguments as Map<Object?, Object?>;
      final view = about['view']! as int;
      switch (call.method) {
        case 'closing':
          _onClosing?.call(view);
        case 'noInput':
          _onNoInput?.call(view);
        case 'focus':
          final hasFocus = about['hasFocus']! as bool;
          if (defaultTargetPlatform == TargetPlatform.linux) {
            _moveKeyboard(view, hasFocus);
          }
          if (view != _appView) _onFocus?.call(view, hasFocus);
      }
    });
  }

  /// Null where an app has only one window.
  static WindowSystem? forThisSystem() => switch (defaultTargetPlatform) {
    TargetPlatform.windows || TargetPlatform.linux => DesktopWindows(),
    _ => null,
  };

  /// Flutter tells its widgets this on Windows, but not on Linux. There, keys would go on
  /// to whatever had them, in any window.
  void _moveKeyboard(int view, bool hasFocus) {
    if (view != _appView) {
      _wasAway = true;
    } else if (!_wasAway) {
      return;
    } else {
      _wasAway = false;
    }
    PlatformDispatcher.instance.onViewFocusChange?.call(
      ViewFocusEvent(
        viewId: view,
        state: hasFocus ? ViewFocusState.focused : ViewFocusState.unfocused,
        direction: ViewFocusDirection.undefined,
      ),
    );
  }

  /// Whether the keyboard was in another window than the app's own.
  var _wasAway = false;

  /// The view of the app's own window.
  static final _appView = PlatformDispatcher.instance.implicitView?.viewId;

  static const _channel = MethodChannel('null9/stream_windows');

  void Function(int view)? _onClosing;
  void Function(int view)? _onNoInput;
  void Function(int view, bool hasFocus)? _onFocus;

  @override
  set onClosing(void Function(int view) report) => _onClosing = report;

  @override
  set onFocus(void Function(int view, bool hasFocus) report) =>
      _onFocus = report;

  @override
  set onNoInput(void Function(int view) report) => _onNoInput = report;

  @override
  Future<int> open({
    required String title,
    required bool isFullScreen,
    bool isOverAll = false,
    bool isOutOfCaptures = false,
  }) async {
    final view = await _channel.invokeMethod<int>('open', {
      'title': title,
      'isFullScreen': isFullScreen,
      'isOverAll': isOverAll,
      'isOutOfCaptures': isOutOfCaptures,
      'engine': PlatformDispatcher.instance.engineId,
    });
    return view!;
  }

  @override
  Future<void> setFullScreen(int view, bool isFullScreen) =>
      _channel.invokeMethod('setFullScreen', {
        'view': view,
        'isFullScreen': isFullScreen,
      });

  @override
  Future<void> close(int view) =>
      _channel.invokeMethod('close', {'view': view});

  @override
  FlutterView? viewOf(int view) => PlatformDispatcher.instance.view(id: view);
}
