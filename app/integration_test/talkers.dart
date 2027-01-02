/// Microphones of people who talk, with voices that are made up.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'two_microphones.dart';

const _rate = 48000;

/// Four words like those of a voice, and a pause.
Int16List _words(double height, double pitch) {
  final sound = Int16List(_rate * 5 ~/ 2);
  var turn = 0.0;
  for (var i = 0; i < _rate * 2; i++) {
    final seconds = i / _rate;
    turn += 2 * pi * (pitch + 30 * sin(2 * pi * seconds * 1.5)) / _rate;
    var now = 0.0;
    for (var tone = 1; tone <= 25; tone++) {
      // The strongest tones are near 700 Hz, as in "ah".
      final away = (tone * pitch - 700) / 250;
      now += sin(tone * turn) * (0.15 + 1 / (1 + away * away));
    }
    now *= pow(sin(pi * seconds * 2), 2) / 5.1;
    // As a microphone that is set too loud does.
    sound[i] = (now * height).clamp(-1, 1) * 32767 ~/ 1;
  }
  return sound;
}

/// Adds the microphone [name] of someone who talks this loud, where 1 is all there is. Their
/// [room] makes a steady noise. The answer makes them stop talking.
Future<void Function()> addTalker(
  String name,
  double height, [
  double pitch = 200,
  double room = 0,
]) async {
  await addMicrophoneInRoom(name);
  final player = await Process.start('pacat', [
    '--device=${name}Room',
    '--rate=$_rate',
    '--channels=1',
    '--format=s16le',
    '--latency-msec=30',
  ]);
  player.stdin.done.ignore();
  final random = Random(1);
  final noise = Int16List.fromList([
    for (var i = 0; i < _rate * 5 ~/ 2; i++)
      ((random.nextDouble() * 2 - 1) * room * 32767).round(),
  ]);
  final words = _words(height, pitch);
  for (final (i, sound) in noise.indexed) {
    words[i] = (words[i] + sound).clamp(-32768, 32767);
  }
  var isTalking = true;
  var isOver = false;
  addTearDown(() {
    isOver = true;
    player.kill();
  });
  unawaited(() async {
    try {
      while (!isOver) {
        player.stdin.add((isTalking ? words : noise).buffer.asUint8List());
        await player.stdin.flush();
      }
    } on Object {
      // The test is over.
    }
  }());
  return () => isTalking = false;
}
