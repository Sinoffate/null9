import 'dart:async';
import 'dart:typed_data';

import 'package:null9/call/call_details.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/check_room.dart';
import 'package:null9/sounds/sound_player.dart';

/// A room that needs no server and no microphone.
class FakeCheckRoom implements CheckRoom {
  CheckFailure? openFailure;
  Completer<void>? holdOpen;

  /// The place that it was opened with, after [open].
  CheckPlace? place;
  bool isOpen = false;
  bool isClosed = false;
  AudioDevice? microphone;

  /// Ends the recording with an error.
  late final failure = Completer<CheckFailure>();
  List<double> levels = List.filled(20, 0.3);
  bool isDistorted = false;

  @override
  CallDetails? way = const CallDetails(
    ping: Duration(milliseconds: 24),
    received: VoiceWay(kbps: 100, lost: 0, jitter: Duration(milliseconds: 2)),
    sent: VoiceWay(kbps: 100, lost: 0, jitter: Duration(milliseconds: 2)),
  );

  @override
  Future<void> open(CheckPlace? place, {AudioDevice? microphone}) async {
    this.place = place;
    this.microphone = microphone;
    await holdOpen?.future;
    if (openFailure case final failure?) throw CheckRoomException(failure);
    isOpen = true;
    if (place == null) way = null;
  }

  @override
  Future<Sentence> record(
    Duration length, {
    required void Function(double level) onLevel,
  }) async {
    levels.forEach(onLevel);
    final failed = await Future.any<CheckFailure?>([
      failure.future,
      Future.delayed(length, () => null),
    ]);
    if (failed != null) throw CheckRoomException(failed);
    return (sound: Int16List(48000), levels: levels, isDistorted: isDistorted);
  }

  @override
  Future<void> close() async => isClosed = true;
}

/// Plays until a test says that it is over.
class HeldPlayer implements SoundPlayer {
  final playing = <HeldPlayback>[];

  @override
  Future<void> play(Int16List samples, {String? speakerId}) async {}

  @override
  SoundPlayback start(
    Int16List samples, {
    required String name,
    String? speakerId,
  }) {
    final playback = HeldPlayback();
    playing.add(playback);
    return playback;
  }
}

class HeldPlayback implements SoundPlayback {
  final _done = Completer<bool>();
  bool isStopped = false;

  void finish() => _done.complete(true);

  @override
  Future<bool> get done => _done.future;
  @override
  void stop() {
    isStopped = true;
    if (!_done.isCompleted) _done.complete(false);
  }
}
