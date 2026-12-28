import 'dart:async';

import '../call/call_service.dart';
import '../voice_input/voice_input.dart';
import 'comings_and_goings.dart';
import 'tone_choice.dart';
import 'tone_player.dart';
import 'tones.dart';

/// Tells people by ear that they were muted, unmuted, deafened or undeafened, and that they
/// or someone else joined, or someone left, because they can't see the call behind a game.
class CallSounds {
  CallSounds({required this.voice, required this.player}) {
    voice.calls.state.addListener(_onCall);
    _heard = voice.calls.state.value;
  }

  final VoiceInput voice;
  final TonePlayer player;

  /// Deafening also mutes, and unmuting can undeafen first. This is long enough for the
  /// call to get through all of it, so that one press makes one sound.
  static const settleTime = Duration(milliseconds: 40);

  /// What the person knows.
  late CallState _heard;
  Timer? _settling;
  late final _others = ComingsAndGoings(
    onCome: () => _announce(Tone.arrive),
    onGo: () => _announce(Tone.depart),
  );

  static bool _isInCall(CallState state) => switch (state.phase) {
    CallPhase.inCall || CallPhase.reconnecting => true,
    CallPhase.idle || CallPhase.joining => false,
  };

  void _onCall() {
    final state = voice.calls.state.value;
    _listenForJoining(state);
    if (!_isInCall(state) || !_isInCall(_heard)) {
      _settling?.cancel();
      _settling = null;
      _heard = state;
      return;
    }
    if (state.isMuted == _heard.isMuted &&
        state.isDeafened == _heard.isDeafened) {
      return;
    }
    _settling ??= Timer(settleTime, _tell);
  }

  void _listenForJoining(CallState state) {
    if (!_isInCall(state)) {
      _others.stop();
    } else if (!_isInCall(_heard)) {
      _others.start(state);
      unawaited(_play(const [Tone.join]));
    } else if (state.phase == CallPhase.inCall) {
      _others.update(state);
    }
  }

  void _announce(Tone tone) {
    // They asked for silence.
    if (!voice.calls.state.value.isDeafened) unawaited(_play([tone]));
  }

  void _tell() {
    _settling = null;
    final before = _heard;
    final now = _heard = voice.calls.state.value;
    final tones = [
      if (now.isDeafened != before.isDeafened) ...[
        if (now.isDeafened) Tone.deafen else Tone.undeafen,
        // Being heard again is what most people expect here.
        if (!now.isDeafened && now.isMuted) Tone.mute,
      ] else if (now.isMuted != before.isMuted)
        if (now.isMuted) Tone.mute else Tone.unmute,
    ];
    if (voice.settings.sounds) unawaited(_play(tones));
  }

  Future<void> _play(List<Tone> tones) async {
    for (final tone in tones) {
      final settings = voice.settings;
      await player.play(
        tone,
        settings.tones[tone] ?? const ToneChoice(),
        speakerId: settings.speakerId,
      );
    }
  }

  void dispose() {
    _settling?.cancel();
    _others.stop();
    voice.calls.state.removeListener(_onCall);
  }
}
