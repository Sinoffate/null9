import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

/// Why a phone no longer captures its screen.
enum ScreenEnd {
  /// The person pressed "Stop sharing" in the notification.
  person,

  /// The screen turned off, which also locks the phone.
  screenOff,

  /// Android stopped it, or the person did that with Android's own sign.
  system,
}

/// What to tell someone whose [what] ended, such as a share. Null if they ended it.
String? whyScreenEnded(ScreenEnd end, String what) => switch (end) {
  ScreenEnd.person => null,
  ScreenEnd.screenOff => 'Your $what ended, because the screen turned off.',
  ScreenEnd.system => 'Your $what ended, because Android stopped it.',
};

/// The screen of a phone, or one app on it, while it is captured. The other half is
/// `ScreenShare.kt`.
///
/// The media library can capture it too, but doesn't say when Android stops that, and can't
/// wait for the service that Android wants to see running first.
class PhoneScreen {
  PhoneScreen._(this.stream, this._id);

  static const _channel = MethodChannel('null9/share');

  /// The newest. A phone captures only one at a time.
  static PhoneScreen? _newest;

  final rtc.MediaStream stream;
  rtc.MediaStreamTrack get track => stream.getVideoTracks().first;
  final String _id;
  final _ended = Completer<ScreenEnd>();

  /// Completes if it ends in another way than by [stop].
  Future<ScreenEnd> get ended => _ended.future;

  /// Lets Android ask the person what to show. Null if they don't want to.
  static Future<PhoneScreen?> open() async {
    _channel.setMethodCallHandler(_onCall);
    final stream = await rtc.createLocalMediaStream('screen');
    PhoneScreen? screen;
    try {
      final id = await _channel.invokeMethod<String>('start', stream.id);
      if (id == null) {
        await stream.dispose();
        return null;
      }
      // Before anything else, because it can end at any time.
      screen = _newest = PhoneScreen._(stream, id);
      // Only this makes the media library know a track that it did not make.
      // ignore: deprecated_member_use
      await stream.getMediaTracks();
      return screen;
    } catch (_) {
      await screen?.stop();
      await stream.dispose();
      rethrow;
    }
  }

  /// Whether Android can also show a single app, without its notifications.
  static Future<bool> canBeOneApp() async =>
      await _channel.invokeMethod<bool>('canBeOneApp') ?? false;

  static bool _usesMicrophone = false;

  /// Says whether the person is in a call, or lets those who watch hear them. During a share,
  /// the phone keeps the microphone for that while other apps are in front, and only then.
  static void useMicrophone(bool isUsed) {
    if (_usesMicrophone == isUsed) return;
    _usesMicrophone = isUsed;
    _channel.invokeMethod<void>('useMicrophone', isUsed).ignore();
  }

  static Future<void> _onCall(MethodCall call) async {
    if (call.method != 'ended') return;
    final {'track': String id, 'why': String why} = call.arguments as Map;
    final screen = _newest;
    if (screen?._id != id || screen!._ended.isCompleted) return;
    screen._ended.complete(ScreenEnd.values.byName(why));
  }

  Future<void> stop() => _channel.invokeMethod('stop', _id);
}
