import 'dart:async';
import 'dart:typed_data';

import 'package:null9/sounds/sound_player.dart';

/// Keeps what would be heard. A sound goes on until a test ends it.
class FakeSoundPlayer implements SoundPlayer {
  final started = <FakePlayback>[];

  @override
  Future<void> play(Int16List samples, {String? speakerId}) =>
      start(samples, name: '', speakerId: speakerId).done;

  @override
  FakePlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) {
    final playback = FakePlayback(samples, speakerId);
    started.add(playback);
    return playback;
  }
}

class FakePlayback implements SoundPlayback {
  FakePlayback(this.samples, this.speakerId);

  final Int16List samples;
  final String? speakerId;
  final _done = Completer<bool>();
  bool isStopped = false;

  @override
  Future<bool> get done => _done.future;

  void end() {
    if (!_done.isCompleted) _done.complete(true);
  }

  @override
  void stop() {
    isStopped = true;
    end();
  }
}
