import 'dart:async';

import 'package:null9/voice_messages/voice_output.dart';
import 'package:voice_messages/voice_messages.dart';

/// Plays as far as a test says.
class FakeOutput implements VoiceOutput {
  final started = <FakePlayback>[];
  bool isBroken = false;

  FakePlayback get last => started.last;

  @override
  VoicePlayback start(
    VoiceMessage message,
    int from, {
    required double speed,
    String? speakerId,
  }) {
    if (isBroken) throw const VoiceException();
    final playback = FakePlayback(from, speed, speakerId);
    started.add(playback);
    return playback;
  }
}

class FakePlayback implements VoicePlayback {
  FakePlayback(this.from, this.speed, this.speakerId);

  final int from;
  final double speed;
  final String? speakerId;
  final _done = Completer<bool>();

  bool get isOver => _done.isCompleted;

  @override
  int heard = 0;

  @override
  Future<bool> get done => _done.future;

  void end({bool isWhole = true}) => _done.complete(isWhole);

  @override
  void stop() {
    if (!isOver) _done.complete(false);
  }
}
