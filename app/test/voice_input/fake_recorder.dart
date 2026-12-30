import 'dart:async';
import 'dart:typed_data';

import 'package:null9/call/call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/noise_removal.dart';

/// Records what a test hands it.
class FakeRecorder implements MessageRecorder {
  void Function(Uint8List sound)? _onSound;
  void Function()? _onEnded;

  /// Why it can't record.
  CallException? problem;

  /// What was asked for last.
  AudioDevice? microphone;
  NoiseSuppression? noise;
  int starts = 0;

  bool get isRecording => _onSound != null;

  @override
  Future<void> start({
    required void Function(Uint8List sound) onSound,
    required void Function() onEnded,
    AudioDevice? microphone,
    NoiseSuppression noise = NoiseSuppression.strong,
  }) async {
    unawaited(stop());
    if (problem case final problem?) throw problem;
    starts++;
    this.microphone = microphone;
    this.noise = noise;
    _onSound = onSound;
    _onEnded = onEnded;
  }

  /// The microphone picks up a steady sound.
  void hear(Duration length, {int height = 8000}) {
    final samples = length.inMilliseconds * 48;
    const piece = 48000;
    for (var at = 0; at < samples && isRecording; at += piece) {
      final count = at + piece > samples ? samples - at : piece;
      _onSound!(
        Uint8List.sublistView(
          Int16List.fromList([
            for (var i = 0; i < count; i++) i % 200 < 100 ? height : -height,
          ]),
        ),
      );
    }
  }

  @override
  Future<void> stop() async {
    final onEnded = _onEnded;
    _onSound = _onEnded = null;
    onEnded?.call();
  }
}
