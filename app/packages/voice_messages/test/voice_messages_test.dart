// Opus and the checks of files are tested in rust/. This tests that Dart can use them.
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:voice_messages/voice_messages.dart';

Uint8List _tone(int samples) => Int16List.fromList([
  for (var at = 0; at < samples; at++)
    (sin(at * 440 * 2 * pi / voiceRate) * 8000).round(),
]).buffer.asUint8List();

Uint8List _record(int samples) {
  final recording = VoiceRecording();
  for (var i = 0; i < samples; i += 480) {
    recording.add(_tone(480));
  }
  return recording.finish()!;
}

void main() {
  test('records and plays, also on another isolate', () async {
    final recording = VoiceRecording();
    recording.add(_tone(voiceRate * 2));
    expect(recording.samples, voiceRate * 2);
    expect(recording.size, greaterThan(5000));
    final message = (await VoiceMessage.read(recording.finish()!))!;
    expect(message.length, const Duration(seconds: 2));

    final from = voiceRate + 100;
    final address = message.startReading(from);
    final (count, loudest) = await Isolate.run(() {
      final reader = VoiceReader(address);
      var (count, loudest) = (0, 0);
      while (true) {
        final piece = reader.next();
        if (piece == null) break;
        count += piece.length;
        loudest = piece.fold(loudest, max);
      }
      reader.close();
      return (count, loudest);
    });
    expect(count, voiceRate - 100);
    expect(loudest, closeTo(8000, 1000));
  });

  test('plays faster', () async {
    final message = (await VoiceMessage.read(_record(voiceRate * 2)))!;
    final reader = VoiceReader(message.startReading(0, speed: 2));
    expect(reader.left, voiceRate * 2);
    var count = 0;
    while (true) {
      final piece = reader.next();
      if (piece == null) break;
      count += piece.length;
    }
    expect(reader.left, 0);
    expect(count, closeTo(voiceRate, 1500));
    reader.close();
  });

  test('a recording can be thrown away, and then takes nothing more', () {
    final recording = VoiceRecording()
      ..add(_tone(480))
      ..cancel()
      ..cancel()
      ..add(_tone(480));
    expect(recording.samples, 480);
    expect(recording.finish(), isNull);
    expect(VoiceRecording().finish(), isNull);
  });

  test('refuses what is no voice message', () async {
    final file = _record(voiceRate);
    expect(await VoiceMessage.read(file), isNotNull);
    expect(await VoiceMessage.read(Uint8List(0)), isNull);
    expect(await VoiceMessage.read(Uint8List(1000)), isNull);
    expect(await VoiceMessage.read(Uint8List(7000000)), isNull);
    expect(await VoiceMessage.read(Uint8List.sublistView(file, 1)), isNull);
  });
}
