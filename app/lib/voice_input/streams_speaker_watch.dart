import 'dart:async';

import '../call/call_service.dart';
import '../call/stream_speaker.dart';
import 'voice_settings.dart';

/// Keeps streams on the speaker that the person chose for them, and on that of the voices
/// while it is gone.
class StreamsSpeakerWatch {
  StreamsSpeakerWatch({
    required this._calls,
    required this._settings,
    required this._tell,
  }) {
    _calls.state.addListener(_onUse);
    _calls.watching.state.addListener(_onUse);
  }

  /// In the trial, the echo removal still worked with a speaker that was 200 ms late, and no
  /// more with one that was 400 ms late.
  static const latest = Duration(milliseconds: 250);

  static const _every = Duration(seconds: 2);

  final CallService _calls;
  final VoiceSettings Function() _settings;
  final void Function(String notice) _tell;

  Timer? _looks;
  AudioDevice? _inUse;

  /// The one that was chosen and does not work. It is tried again once it was unplugged or
  /// another one was chosen.
  String? _broken;

  /// The one that was in use when it was unplugged.
  String? _unplugged;

  /// The one that [_tell] was told about, because it plays late.
  String? _late;

  bool _isLooking = false;
  bool _hasToLookAgain = false;
  bool _isDisposed = false;

  /// Whether the chosen one can't be used now.
  bool get isAway {
    final chosen = _settings().streamsSpeakerId;
    return chosen != null && (chosen == _broken || chosen == _unplugged);
  }

  /// Whether the streams have a speaker of their own, and there can be one to play.
  bool get _isNeeded =>
      !_isDisposed &&
      _hasOwn &&
      (switch (_calls.state.value.phase) {
            CallPhase.inCall || CallPhase.reconnecting => true,
            CallPhase.idle || CallPhase.joining => false,
          } ||
          _calls.watching.state.value.watched.isNotEmpty);

  bool get _hasOwn {
    final VoiceSettings(:speakerId, streamsSpeakerId: chosen) = _settings();
    return chosen != null && chosen != speakerId;
  }

  void _onUse() {
    if (_isNeeded == (_looks != null)) return;
    _looks?.cancel();
    _looks = _isNeeded ? Timer.periodic(_every, (_) => look()) : null;
    look();
  }

  /// Call this when the person chose something else.
  void onChanged() {
    _broken = null;
    _unplugged = null;
    _onUse();
    look();
  }

  /// Looks again after the look that is under way, because that can have begun too early.
  void look() {
    _hasToLookAgain = true;
    if (!_isLooking) unawaited(_lookInTurn());
  }

  Future<void> _lookInTurn() async {
    _isLooking = true;
    try {
      while (_hasToLookAgain) {
        _hasToLookAgain = false;
        await _look();
      }
    } on Object {
      // The next look tries again.
    } finally {
      _isLooking = false;
    }
  }

  Future<void> _look() async {
    if (!_isNeeded) return _use(null);
    final chosen = _settings().streamsSpeakerId!;
    final device = (await _calls.speakers())
        .where((device) => device.id == chosen)
        .firstOrNull;
    if (device == null) {
      _broken = null;
      final before = _inUse;
      await _use(null);
      if (before?.id != chosen) return;
      _unplugged = chosen;
      return _tell(
        '${before!.realName} was unplugged. Streams now play where the voices do.',
      );
    }
    if (chosen == _broken) return;
    if (_inUse != device) {
      await _use(device);
      final isBack = _unplugged == chosen;
      _unplugged = null;
      if (isBack) {
        _tell('${device.realName} is connected again. Streams play there.');
      }
      return;
    }
    final (:status, :late) = await _calls.lookAtStreamSpeaker();
    if (status == StreamSpeakerStatus.failed) {
      _broken = chosen;
      await _use(null);
      _tell(
        "Null9 can't play on ${device.realName}. Streams play where the voices do.",
      );
    } else if (late > latest && _late != chosen) {
      _late = chosen;
      _tell(
        '${device.realName} plays late, as some Bluetooth speakers do. Others in the '
        'call may hear an echo of streams. Another speaker helps.',
      );
    }
  }

  Future<void> _use(AudioDevice? device) async {
    if (_inUse == device) return;
    await _calls.useStreamSpeaker(device);
    _inUse = device;
  }

  void dispose() {
    _isDisposed = true;
    _calls.state.removeListener(_onUse);
    _calls.watching.state.removeListener(_onUse);
    _looks?.cancel();
    look();
  }
}
