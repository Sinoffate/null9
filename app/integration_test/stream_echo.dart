/// Measures how much of a sound comes back to the one who plays it, when the speaker for
/// streams is next to the microphone. The README says how to run it. It runs twice at the same
/// time: as the one who plays, and as the one who listens. In one program, both would share
/// one echo removal.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';

final _folder = Platform.environment['NULL9_ECHO_FOLDER']!;
final _seconds = int.parse(Platform.environment['NULL9_ECHO_SECONDS'] ?? '40');

File _file(String name) => File('$_folder/$name');

Future<void> _wait(String name) async {
  while (!_file(name).existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Noise that is as loud and as quiet as talking, a few times a second. Or the sound in
/// `sound.raw`, with one channel at 48 kHz.
Int16List _sound() {
  if (_file('sound.raw').existsSync()) {
    return Int16List.sublistView(_file('sound.raw').readAsBytesSync());
  }
  final random = Random(1);
  final sound = Int16List(soundRate * _seconds);
  var loud = 0.0;
  for (var i = 0; i < sound.length; i++) {
    if (i % (soundRate ~/ 5) == 0) loud = random.nextDouble() * 0.3;
    sound[i] = ((random.nextDouble() * 2 - 1) * loud * 32767).round();
  }
  return sound;
}

Future<void> _play() async {
  final call = await TestCall.create();
  final app = LiveKitCallService();
  await app.join(await (await call.person()).access());
  await app.setMuted(true);
  _file('call.part').writeAsStringSync(jsonEncode(call));
  _file('call.part').renameSync('$_folder/call');
  await _wait('listens');
  await app.playSound(_sound());
  await Future<void>.delayed(Duration(seconds: _seconds));
  _file('done').createSync();
}

Future<void> _listen() async {
  await _wait('call');
  final call = TestCall.from(
    jsonDecode(_file('call').readAsStringSync()) as Map<String, Object?>,
  );
  final app = LiveKitCallService();
  await app.setNoiseSuppression(NoiseSuppression.off);
  await app.join(await (await call.person()).access());
  final other = Platform.environment['NULL9_ECHO_STREAMS'];
  if (other != null) {
    final speakers = await app.speakers();
    await app.useStreamSpeaker(speakers.firstWhere((one) => one.name == other));
  }
  await Future<void>.delayed(const Duration(seconds: 2));
  _file('listens').createSync();
  while (!_file('done').existsSync()) {
    await Future<void>.delayed(const Duration(seconds: 1));
    final now = await app.lookAtStreamSpeaker();
    stdout.writeln('${now.status.name}, late by ${now.late.inMilliseconds} ms');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await (Platform.environment['NULL9_ECHO_PLAYS'] == '1' ? _play() : _listen());
  exit(0);
}
