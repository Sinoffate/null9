import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:voice_messages/voice_messages.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import 'voice_output.dart';

/// Plays voice messages, one at a time, and only when the person asks for it.
class VoicePlayer extends ChangeNotifier {
  VoicePlayer({
    required this._calls,
    required this._speakerId,
    required this._settings,
    VoiceOutput? output,
  }) : _output = output ?? VoiceOutput.forThisSystem() {
    final speed = _settings.choice<num>(_speedName);
    if (speeds.contains(speed)) _speed = speed!.toDouble();
    _phase = _calls.state.value.phase;
    _calls.state.addListener(_onCall);
  }

  final CallService _calls;

  /// The speaker that the person chose for calls.
  final String? Function() _speakerId;
  final Settings _settings;
  final VoiceOutput _output;

  static const speeds = [1.0, 1.5, 2.0];
  static const _speedName = 'voiceMessages.speed';

  /// How many times faster than they were said the messages play.
  double get speed => _speed;
  double _speed = 1;

  late CallPhase _phase;
  VoicePlayback? _playback;
  Timer? _looks;

  /// Counts presses, so that an older one still in progress gives way.
  int _press = 0;
  bool _isDisposed = false;

  /// What plays now, as it was given to [play].
  Object? get playing => _playing;
  Object? _playing;
  VoiceMessage? _message;
  int _from = 0;

  /// Where each message was left, in samples.
  final _places = <Object, int>{};

  /// How much of the message that was given as [key] was heard, in samples.
  int placeOf(Object key) => switch (_playback) {
    final playback? when key == _playing => _from + playback.heard,
    _ => _places[key] ?? 0,
  };

  /// Plays [message] from where it was left, or from [from]. Answers false if there was no
  /// sound, or if the rest of it is damaged.
  Future<bool> play(Object key, VoiceMessage message, {int? from}) async {
    pause();
    final press = ++_press;
    // Phones have one place to play these, so the last one has to be gone.
    await _last;
    if (_isDisposed || press != _press) return true;
    final start = from ?? _places[key] ?? 0;
    final VoicePlayback playback;
    try {
      playback = _output.start(
        message,
        start,
        speed: _speed,
        speakerId: _speakerId(),
      );
    } on VoiceException {
      return false;
    }
    _playback = playback;
    _playing = key;
    _message = message;
    _from = start;
    _last = playback.done;
    _looks = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => notifyListeners(),
    );
    notifyListeners();
    final isWhole = await playback.done;
    if (_isDisposed || _playback != playback) return true;
    _places[key] = isWhole ? 0 : placeOf(key);
    _forget();
    return isWhole;
  }

  Future<void> _last = Future.value();

  /// Goes on from [place] when it plays, now or later.
  Future<bool> jump(Object key, VoiceMessage message, int place) async {
    if (key == _playing) return play(key, message, from: place);
    _places[key] = place;
    notifyListeners();
    return true;
  }

  /// Goes on to the next of [speeds], and remembers it. Answers as [play] does.
  Future<bool> changeSpeed() async {
    _speed = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
    _settings.setChoice(_speedName, _speed);
    final (key, message) = (_playing, _message);
    if (key != null && message != null) return play(key, message);
    notifyListeners();
    return true;
  }

  /// Forgets what is gone for good.
  void forget(Object key) {
    if (key == _playing) pause();
    _places.remove(key);
  }

  void pause() {
    if (_isDisposed) return;
    _press++;
    final playback = _playback;
    if (playback == null) return;
    _places[_playing!] = _from + playback.heard;
    playback.stop();
    _forget();
  }

  void _forget() {
    _looks?.cancel();
    _playback = null;
    _playing = null;
    _message = null;
    notifyListeners();
  }

  /// A message that goes on would talk over the call, and a loudspeaker could carry it into
  /// the microphone. During a call the person can still play one.
  void _onCall() {
    final before = _phase;
    _phase = _calls.state.value.phase;
    if (before == CallPhase.idle && _phase != CallPhase.idle) pause();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _calls.state.removeListener(_onCall);
    _looks?.cancel();
    _playback?.stop();
    super.dispose();
  }
}
