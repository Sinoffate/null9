import 'dart:async';

import 'package:voice_cleaner/voice_cleaner.dart';

/// Lets the strong noise remover rest while nothing uses the microphone.
///
/// Resting saves most of its work, and everything that comes out of the microphone is
/// silence meanwhile. So whatever opens the microphone has to [add] itself before, and
/// [remove] itself only after closing it.
class MicrophoneUse {
  MicrophoneUse([this._rest = VoiceCleaner.rest]);

  /// The app has one microphone, so everything in the app shares this one.
  static final shared = MicrophoneUse();

  /// The media library closes a track a moment after it is told to. This is far longer.
  static const delay = Duration(seconds: 1);

  final void Function(bool rests) _rest;

  final _users = Set<Object>.identity();
  Timer? _timer;
  bool _rests = true;

  void add(Object user) {
    if (!_users.add(user)) return;
    _timer?.cancel();
    _rests = false;
    tell();
  }

  void remove(Object user) {
    if (!_users.remove(user) || _users.isNotEmpty) return;
    _timer = Timer(delay, () {
      _rests = true;
      tell();
    });
  }

  /// Call this after starting the noise remover, because it always starts awake.
  void tell() => _rest(_rests);
}
