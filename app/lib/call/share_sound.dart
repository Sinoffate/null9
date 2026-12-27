import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

/// How starting to record went. `native/share_sound/share_sound.h` has the same list.
enum ShareSoundAnswer {
  started,

  /// This system can't do it, or something is wrong with its sound.
  failed,

  /// The window belongs to Null9, or to a program that started it.
  isOurs,

  /// The window has gone, or does not say whose it is.
  unknownWindow,
}

/// Records what this computer plays, without Null9 and so without the call.
///
/// It hands the sound to WebRTC, which sends it on the track that comes from asking for a
/// microphone called [deviceId]. The app has one place for it, so starting one of these ends
/// the one before.
class ShareSound {
  ShareSound({
    @visibleForTesting this._record = _recordHere,
    @visibleForTesting this._end = _endHere,
  });

  final Future<ShareSoundAnswer> Function(int window) _record;
  final Future<void> Function() _end;

  /// The one that records now.
  static ShareSound? _recording;

  /// Starting and stopping take turns, whichever of these it is for.
  static Future<void> _turn = Future.value();

  /// See `native/fix_flutter_webrtc.cmake`.
  static const deviceId = 'null9-share-sound';

  /// Records everything, or only the program that shows [window]. The window is named as
  /// in the media library's list.
  Future<ShareSoundAnswer> start({String? window}) async {
    final number = window == null ? 0 : int.tryParse(window) ?? 0;
    // Never everything in place of a window.
    if (window != null && number == 0) return ShareSoundAnswer.unknownWindow;
    return _inTurn(() async {
      _recording = null;
      final answer = await _record(number);
      if (answer == ShareSoundAnswer.started) _recording = this;
      return answer;
    });
  }

  /// Leaves the recording of any other one alone.
  Future<void> stop() => _inTurn(() async {
    if (_recording != this) return;
    _recording = null;
    await _end();
  });

  static Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then<void>((_) {}, onError: (_, _) {});
    return done;
  }

  static Future<ShareSoundAnswer> _recordHere(int window) async {
    try {
      final path = _library;
      // It waits for the system, and that must not stop the app.
      final answer = await Isolate.run(() => _start(path, window));
      return ShareSoundAnswer.values[answer];
    } on ArgumentError {
      // The library is not there, or has no such function.
      return ShareSoundAnswer.failed;
    }
  }

  static Future<void> _endHere() {
    final path = _library;
    return Isolate.run(() => _stop(path));
  }

  static String get _library =>
      webRtcPath(Platform.operatingSystem, Platform.resolvedExecutable);

  static int _start(String path, int window) => DynamicLibrary.open(path)
      .lookupFunction<Int32 Function(Uint64), int Function(int)>(
        'null9_share_sound_start',
      )(window);

  static void _stop(String path) => DynamicLibrary.open(path)
      .lookupFunction<Void Function(), void Function()>(
        'null9_share_sound_stop',
      )();
}

/// Where flutter_webrtc's own library is, for an app whose program is at [program].
///
/// A whole path, so that nothing in another folder can take its place.
String webRtcPath(String system, String program) {
  final isWindows = system == 'windows';
  final folder = program.substring(
    0,
    program.lastIndexOf(isWindows ? r'\' : '/'),
  );
  return isWindows
      ? '$folder\\flutter_webrtc_plugin.dll'
      : '$folder/lib/libflutter_webrtc_plugin.so';
}
