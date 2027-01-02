import 'dart:async';
import 'dart:typed_data';

import 'package:speech/speech.dart';

/// Makes a second of sound for each text.
class FakeSpeech implements SpeechMaker {
  final spoken = <String>[];
  String? voiceId;
  Object? error;
  Completer<void>? hold;
  int length = speechRate;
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
    spoken.add(text);
    this.voiceId = voiceId;
    await hold?.future;
    if (error case final error?) throw error;
    return Int16List(length)..fillRange(0, length, 1000);
  }
}
