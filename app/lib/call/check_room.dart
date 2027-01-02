import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'call_details.dart';
import 'call_service.dart';

/// A private room on the media server, and the tokens for its two ends. One only sends, and
/// the other only receives, because the media server sends nobody their own sound.
@immutable
class CheckPlace {
  const CheckPlace({
    required this.server,
    required this.sendToken,
    required this.hearToken,
  });

  factory CheckPlace.fromJson(Map<String, Object?> json) => CheckPlace(
    server: json['url']! as String,
    sendToken: json['send_token']! as String,
    hearToken: json['hear_token']! as String,
  );

  final String server;
  final String sendToken;
  final String hearToken;

  // The tokens are left out so that they cannot end up in a log.
  @override
  String toString() => 'CheckPlace($server)';
}

/// What a person said, as it came back, and how loud each 20 ms of it were in the
/// microphone. It is only in memory. [isDistorted] says whether the microphone cut off the
/// tops of the voice, and is false where the app can't tell.
typedef Sentence = ({Int16List sound, List<double> levels, bool isDistorted});

enum CheckFailure {
  /// Someone else was in the room. Nothing goes out any more.
  notPrivate,

  /// The media server could not be reached, or was lost.
  lost,

  /// The microphone did not open.
  microphone,
}

class CheckRoomException implements Exception {
  const CheckRoomException(this.failure);

  final CheckFailure failure;

  @override
  String toString() => 'CheckRoomException: ${failure.name}';
}

/// Takes one sentence to the media server and back. Use each one once.
abstract interface class CheckRoom {
  /// Gets ready. Without a [place], nothing leaves this device. Throws a
  /// [CheckRoomException] if it can't, and so does [record] when it breaks off.
  Future<void> open(CheckPlace? place, {AudioDevice? microphone});

  /// Lets the microphone through for as long as [length], and only then. [onLevel] gets how
  /// loud it is, from 0 to 1.
  Future<Sentence> record(
    Duration length, {
    required void Function(double level) onLevel,
  });

  /// How the sentence did on its way. Null without a place.
  CallDetails? get way;

  /// Nothing goes out any more when this returns. All of it is gone when the future
  /// completes, also the key.
  Future<void> close();
}
