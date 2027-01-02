import 'dart:async';

import 'package:voice_cleaner/voice_cleaner.dart';

/// Lets the strong noise remover rest while nothing uses the microphone.
///
/// Resting saves most of its work, and everything that comes out of the microphone is
/// silence meanwhile. So whatever opens the microphone has to [add] itself before, and
/// [remove] itself only after closing it.
class MicrophoneUse {
  MicrophoneUse([
    this._rest = VoiceCleaner.rest,
    this._listen = _nothing,
    this._setOpen = _nothing,
  ]);

  /// The app has one microphone, so everything in the app shares this one.
  static final shared = MicrophoneUse(
    VoiceCleaner.rest,
    trouble.listen,
    VoiceLift.setOpen,
  );

  /// Gives numbers about the microphone for as long as [shared] lets it listen.
  static final trouble = TroubleListener();

  /// The media library closes a track a moment after it is told to. This is far longer.
  static const delay = Duration(seconds: 1);

  final void Function(bool rests) _rest;

  /// Listens for trouble with the microphone, or stops.
  final void Function(bool listens) _listen;
  static void _nothing(bool _) {}

  /// Lifts a soft voice only while the microphone is open.
  final void Function(bool isOpen) _setOpen;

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

  final _open = Set<Object>.identity();
  bool _listens = false;

  /// How often a track of the microphone was closed. While this stays the same, it was open
  /// all the time.
  int get closings => _closings;
  int _closings = 0;

  /// Whether to listen for trouble whenever the microphone is open.
  bool get wantsTrouble => _wantsTrouble;
  bool _wantsTrouble = false;
  set wantsTrouble(bool wants) {
    _wantsTrouble = wants;
    _tellListener();
  }

  /// Whether to do so for a check that the person started, whatever [wantsTrouble] says.
  bool _isChecking = false;
  set isChecking(bool isChecking) {
    _isChecking = isChecking;
    _tellListener();
  }

  /// Call this after opening a [track] of the microphone, and [closing] before it closes. So
  /// nothing ever listens for trouble, or lifts a soft voice, while the microphone is closed.
  void opened(Object track) {
    _open.add(track);
    _setOpen(true);
    _tellListener();
  }

  void closing(Object track) {
    _open.remove(track);
    _setOpen(_open.isNotEmpty);
    _closings++;
    _tellListener();
  }

  void _tellListener() {
    final listens = (_wantsTrouble || _isChecking) && _open.isNotEmpty;
    if (listens == _listens) return;
    _listen(_listens = listens);
  }
}
