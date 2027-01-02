import 'dart:async';
import 'dart:typed_data';

import 'package:null9/soundboard/sound_files.dart';
import 'package:null9/sounds/sound_player.dart';
import 'package:soundboard/soundboard.dart';

/// Sound files in memory.
class FakeSoundFiles implements SoundFiles {
  /// What the person picks next.
  PickedSound? picked;

  /// What comes out of the picked file.
  Int16List sound = Int16List(3 * soundRate)..fillRange(0, 3 * soundRate, 100);
  Exception? failure;
  final saved = <String, Int16List>{};

  void pickNext(String name, {int size = 1000}) =>
      picked = (name: name, size: size, read: () async => Uint8List(size));

  @override
  Future<PickedSound?> pick() async => picked;

  @override
  Future<Int16List> decode(Uint8List file) async {
    if (failure case final failure?) throw failure;
    return sound;
  }

  @override
  Future<void> save(String id, Int16List sound) async => saved[id] = sound;

  @override
  Future<Int16List?> load(String id) async => saved[id];

  @override
  Future<void> delete(String id) async => saved.remove(id);
}

/// Keeps what the person would hear.
class FakeSoundPlayer implements SoundPlayer {
  final played = <FakePlayback>[];

  /// What goes wrong when the next sound starts.
  Error? failure;

  @override
  Future<void> play(Int16List samples, {String? speakerId}) async {}

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) {
    if (failure case final failure?) throw failure;
    final playback = FakePlayback(samples, speakerId);
    played.add(playback);
    return playback;
  }
}

class FakePlayback implements SoundPlayback {
  FakePlayback(this.samples, this.speakerId);

  final Int16List samples;
  final String? speakerId;
  final _done = Completer<bool>();

  bool get isOver => _done.isCompleted;

  @override
  Future<bool> get done => _done.future;

  @override
  void stop() {
    if (!isOver) _done.complete(true);
  }
}
