import 'dart:async';
import 'dart:typed_data';

import 'package:speech/speech.dart';

/// Keeps what it was asked to say, and makes a second of sound for each text.
class FakeSpeech implements SpeechMaker {
  final spoken = <String>[];
  String? voiceId;
  double? speed;
  SpeechProblem? problem;

  /// Holds back the sound until it completes.
  Completer<void>? hold;
  List<SpeechVoice> known = const [
    SpeechVoice(id: 'v1', name: 'Zira', language: 'en-US'),
    SpeechVoice(id: 'v2', name: 'Hedda', language: 'de-DE'),
  ];

  @override
  Future<List<SpeechVoice>> voices() async => known;

  @override
  Future<Int16List> speak(
    String text, {
    String? voiceId,
    double speed = 1,
  }) async {
    if (problem case final problem?) throw problem;
    spoken.add(text);
    this.voiceId = voiceId;
    this.speed = speed;
    await hold?.future;
    return Int16List(speechRate)..fillRange(0, speechRate, 1000);
  }
}
