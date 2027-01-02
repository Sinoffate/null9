import 'dart:async';

import 'package:voice_cleaner/voice_cleaner.dart';

import 'gated_tracks.dart';
import 'microphone_use.dart';

/// Works out how loud the microphone is, only while something listens.
///
/// The noise remover stays awake for it, because everything is silent while that rests. But
/// not for [forVoice] while the person is muted, so it rests for as long as they are.
class MicrophoneLevel {
  MicrophoneLevel({
    required this.microphone,
    required this.isMuted,
    this.isReopening = _never,
    this._lift = _liftNow,
    MicrophoneUse? use,
  }) : _use = use ?? MicrophoneUse.shared;

  /// The one to listen to now, if any.
  final GatedMicrophone? Function() microphone;
  final bool Function() isMuted;

  /// Whether the microphone goes away for a moment. Nothing listens to it meanwhile.
  final bool Function() isReopening;
  static bool _never() => false;

  /// How much louder night voice makes the microphone. It does not count here, or the room
  /// alone could keep the microphone open.
  final double Function() _lift;
  static double _liftNow() => VoiceLift.now;
  final MicrophoneUse _use;

  Stream<double> get shown => _shown.stream;
  Stream<double> get forVoice => _forVoice.stream;

  late final _shown = _newStream();
  late final _forVoice = _newStream();

  StreamController<double> _newStream() => StreamController.broadcast(
    onListen: follow,
    onCancel: () {
      if (_isWanted) return follow();
      unawaited(stop());
    },
  );

  bool get _isWanted => _shown.hasListener || _forVoice.hasListener;

  Future<void> Function()? _stop;
  GatedMicrophone? _measured;

  /// Call this when there is another [microphone], or when [isMuted] changed.
  void follow() {
    if (isReopening()) return;
    if (_isWanted) {
      final now = microphone();
      if (_stop == null || now != _measured) {
        unawaited(_stop?.call());
        _measured = now;
        _stop = now?.listenToLevel((heard) {
          final level = heard / _lift();
          _shown.add(level);
          _forVoice.add(level);
        });
      }
    }
    if (_stop != null &&
        (_shown.hasListener || _forVoice.hasListener && !isMuted())) {
      _use.add(this);
    } else {
      _use.remove(this);
    }
  }

  /// Call this when the microphone went away, because listening ends with it.
  void lose() {
    _stop = null;
    _use.remove(this);
  }

  /// Stops listening until [follow] is called.
  Future<void> stop() async {
    final stop = _stop;
    lose();
    await stop?.call();
  }
}
