import 'dart:async';

import '../call/call_service.dart';
import '../voice_input/voice_input.dart';
import 'mood_output.dart';
import 'moods.dart';

/// Plays the mood of the voice channel that the person is in. Every app does so for itself,
/// so nothing goes through the call.
class MoodPlayer {
  MoodPlayer({required this.voice, required this.output}) {
    voice.addListener(_update);
    voice.calls.state.addListener(_update);
  }

  final VoiceInput voice;
  final MoodOutput output;

  /// How much of the volume is left while someone speaks.
  static const whileSpeaking = 0.35;

  /// How long nobody speaks before it gets louder again, so that it does not go up and down
  /// between sentences.
  static const pause = Duration(milliseconds: 1500);

  /// How long to wait for a speaker that is gone, at first and at most.
  static const _firstWait = Duration(seconds: 5);
  static const _longestWait = Duration(minutes: 1);

  Mood? _mood;
  MoodPlayback? _playback;

  /// What [_playback] plays, and where.
  (Mood, String?)? _playing;

  /// Runs from the last word until it gets louder.
  Timer? _pausing;
  bool _isQuiet = false;
  Timer? _retry;
  Duration _wait = _firstWait;

  /// The mood of the channel, or null if it has none. It is only heard in a call.
  Mood? get mood => _mood;
  set mood(Mood? mood) {
    if (mood == _mood) return;
    _mood = mood;
    _update();
  }

  void _update() {
    final state = voice.calls.state.value;
    final settings = voice.settings;
    _listenForSpeech(state);
    final mood = _mood;
    final isInCall = switch (state.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    // Whoever is deafened asked for silence.
    if (mood == null || !isInCall || state.isDeafened || settings.moods <= 0) {
      _play(null);
      return;
    }
    _play((mood, settings.speakerId));
    final volume = settings.moods * (_isQuiet ? whileSpeaking : 1);
    if (_playback case final playback? when playback.volume != volume) {
      playback.volume = volume;
    }
  }

  void _play((Mood, String?)? wanted) {
    if (wanted == _playing) return;
    _playback?.stop();
    _playback = null;
    _playing = wanted;
    _retry?.cancel();
    _wait = _firstWait;
    if (wanted != null) _start(wanted);
  }

  void _start((Mood, String?) wanted) {
    final (mood, speakerId) = wanted;
    final playback = _playback = output.start(
      mood,
      volume: voice.settings.moods * (_isQuiet ? whileSpeaking : 1),
      speakerId: speakerId,
    );
    unawaited(playback.done.then((_) => _onGone(playback)));
  }

  /// The speaker was unplugged, or there is no sound system. That can change.
  void _onGone(MoodPlayback playback) {
    if (!identical(playback, _playback)) return;
    _playback = null;
    _retry = Timer(_wait, () => _start(_playing!));
    final next = _wait * 2;
    _wait = next < _longestWait ? next : _longestWait;
  }

  void _listenForSpeech(CallState state) {
    final isSpoken = state.people.any(
      (person) => person.isTalking && (person.isMe || person.volume > 0),
    );
    if (isSpoken) {
      _isQuiet = true;
      _pausing?.cancel();
      _pausing = null;
    } else if (_isQuiet) {
      _pausing ??= Timer(pause, () {
        _pausing = null;
        _isQuiet = false;
        _update();
      });
    }
  }

  void dispose() {
    voice.removeListener(_update);
    voice.calls.state.removeListener(_update);
    _pausing?.cancel();
    _play(null);
  }
}
