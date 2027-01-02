import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../call/call_service.dart';
import '../voice_input/voice_input.dart';
import 'comings_and_goings.dart';
import 'join_sounds.dart';
import 'tone_choice.dart';
import 'tone_player.dart';
import 'tones.dart';

/// Tells people by ear that they were muted, unmuted, deafened or undeafened, and that they
/// or someone else joined, or someone left, because they can't see the call behind a game.
class CallSounds {
  CallSounds({
    required this.voice,
    required this.player,
    this.headsetPlayer,
    this.joinSounds,
    this.playOnPhone,
  }) {
    voice.calls.state.addListener(_onCall);
    _heard = voice.calls.state.value;
  }

  final VoiceInput voice;

  /// Null on a phone, which has only the [joinSounds] and [playOnPhone].
  final TonePlayer? player;

  /// Plays what the button on a headset did, also on a phone.
  final TonePlayer? headsetPlayer;

  /// Whether that button does something now, and whether its sound came already.
  var _isHeadset = false;
  var _hasSign = false;

  /// Plays samples on a phone. Null on a computer.
  final Future<bool> Function(Int16List samples)? playOnPhone;

  /// The sounds that people chose for others to hear.
  final JoinSounds? joinSounds;

  /// Deafening also mutes, and unmuting can undeafen first. This is long enough for the
  /// call to get through all of it, so that one press makes one sound.
  static const settleTime = Duration(milliseconds: 40);

  /// What the person knows.
  late CallState _heard;
  Timer? _settling;
  late final _others = ComingsAndGoings(
    onCome: () => _announce(Tone.arrive),
    onGo: () => _announce(Tone.depart),
    playsOwn: _playJoinSound,
  );

  static bool _isInCall(CallState state) => switch (state.phase) {
    CallPhase.inCall || CallPhase.reconnecting => true,
    CallPhase.idle || CallPhase.joining => false,
  };

  void _onCall() {
    final state = voice.calls.state.value;
    joinSounds?.stop(state.isDeafened ? null : state.gone);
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
      joinSounds?.stop();
    } else if (!_isInCall(_heard)) {
      _others.start(state);
      final me = state.people.where((person) => person.isMe).firstOrNull;
      if (me == null || !_playJoinSound(me.id)) {
        unawaited(_play(const [Tone.join]));
      }
    } else if (state.phase == CallPhase.inCall) {
      _others.update(state);
    }
  }

  /// Answers whether that person has a sound of their own that plays now.
  bool _playJoinSound(String personId) {
    final state = voice.calls.state.value;
    if (state.isDeafened) return false;
    final person = state.people.firstWhere((person) => person.id == personId);
    return joinSounds?.play(
          personId,
          // Whoever they turned down or off in the call is so here too.
          volume: voice.settings.joinSounds * min(person.volume, 1),
          speakerId: voice.speakerForSounds,
          onFailed: () => _announce(person.isMe ? Tone.join : Tone.arrive),
        ) ??
        false;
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
    if (_isHeadset) {
      _hasSign = true;
      unawaited(_play(tones, player: headsetPlayer));
    } else if (voice.settings.sounds) {
      unawaited(_play(tones));
    }
  }

  /// Does [action] for the button on a headset. Then the sound for open or for muted always
  /// comes, because the button can be pressed in a pocket. It also comes if the person turned
  /// the sounds for muting off, and if nothing changed.
  Future<void> withHeadsetSign(Future<void> Function()? action) async {
    _isHeadset = true;
    _hasSign = false;
    try {
      await action?.call();
      // What changed is told a moment later.
      if (_settling != null) await Future<void>.delayed(settleTime * 1.5);
    } finally {
      _isHeadset = false;
      final state = voice.calls.state.value;
      if (!_hasSign && _isInCall(state)) {
        // Without an action, someone else muted them.
        final isMuted = action == null || state.isMuted || !state.maySpeak;
        unawaited(
          _play([isMuted ? Tone.mute : Tone.unmute], player: headsetPlayer),
        );
      }
    }
  }

  /// Plays the sound for an open microphone before one opens by itself. It comes in any
  /// case, because nobody pressed anything.
  Future<void> signOpen() => _play(const [Tone.unmute], player: headsetPlayer);

  Future<void> _play(List<Tone> tones, {TonePlayer? player}) async {
    player ??= this.player;
    if (player == null) return;
    for (final tone in tones) {
      final settings = voice.settings;
      await player.play(
        tone,
        settings.tones[tone] ?? const ToneChoice(),
        speakerId: voice.speakerForSounds,
      );
    }
  }

  /// Says that someone else raised a hand.
  void sayHandUp() => _announce(Tone.hand);

  /// Says that someone knocks on the call.
  void sayKnock() => _announce(Tone.knock);

  /// Asks whether the person is still there.
  void askStillThere() {
    if (voice.settings.sounds) unawaited(_play(const [Tone.stillThere]));
  }

  /// Says that a round or a break of a timer is over, or what a ready check came to. Only
  /// this person hears it, also on a phone, and it never goes into the call.
  void timer(Tone tone) {
    if (voice.calls.state.value.isDeafened) return;
    if (player != null) return unawaited(_play([tone]));
    if (playOnPhone case final play?) {
      const choice = ToneChoice();
      unawaited(play(louder(tone.samples(choice.style), choice.volume)));
    }
  }

  /// Tells whether a hotkey changed a counter. It answers what the person did just now, so
  /// they hear it also while deafened, and without a call.
  void counted({required bool worked}) =>
      unawaited(_play([if (worked) Tone.counted else Tone.notCounted]));

  void dispose() {
    _settling?.cancel();
    _others.stop();
    joinSounds?.stop();
    voice.calls.state.removeListener(_onCall);
  }
}
