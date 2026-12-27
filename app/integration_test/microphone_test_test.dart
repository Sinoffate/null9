// Plays the machine's real microphone back. See ../README.md.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/microphone_test.dart';
import 'package:null9/call/steady_recording.dart';

import 'two_microphones.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // Other programs may be recording on this machine too.
  late Set<String> before;
  setUp(() async => before = await _recorders());

  Future<void> expectMicrophoneFree() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((await _recorders()).difference(before), isEmpty);
  }

  testWidgets('hears the microphone, and nothing after it stops', (_) async {
    final test = LoopbackMicrophoneTest();
    addTearDown(test.stop);
    expect(await test.level(), 0);
    await test.start();
    var loudest = 0.0;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final level = await test.level();
      if (level > loudest) loudest = level;
    }
    expect(loudest, greaterThan(0.01));
    expect((await _recorders()).difference(before), isNotEmpty);
    await test.stop();
    expect(await test.level(), 0);
    await expectMicrophoneFree();
  });

  // On Windows and Linux a new connection starts with the settings of the last one.
  testWidgets('hears the microphone after a call has ended', (_) async {
    final recording = await SteadyRecording.start(
      await rtc.navigator.mediaDevices.getUserMedia({'audio': true}),
    );
    await recording.stop();
    final test = LoopbackMicrophoneTest();
    addTearDown(test.stop);
    await test.start();
    var loudest = 0.0;
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      loudest = max(loudest, await test.level());
    }
    expect(loudest, greaterThan(0.01));
  });

  testWidgets('records from the chosen microphone', (_) async {
    final microphones = await addTwoMicrophones();
    final test = LoopbackMicrophoneTest();
    addTearDown(test.stop);
    for (final microphone in microphones) {
      await test.start(microphone: microphone);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(await microphonesInUse(), {microphone.name});
    }
  });

  testWidgets('stopping while it starts lets go of the microphone', (_) async {
    final test = LoopbackMicrophoneTest();
    final starting = test.start();
    await test.stop();
    await starting;
    await expectMicrophoneFree();
  });

  testWidgets('starting twice and stopping lets go of it too', (_) async {
    final test = LoopbackMicrophoneTest();
    final starting = [test.start(), test.start()];
    await test.stop();
    await Future.wait(starting);
    await expectMicrophoneFree();
  });
}

/// Who is recording, from the sound server. The test's own level is no proof,
/// because it reads 0 once it lost track of a microphone it left open.
Future<Set<String>> _recorders() async {
  final result = await Process.run('pactl', [
    'list',
    'short',
    'source-outputs',
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return (result.stdout as String)
      .split('\n')
      .where((line) => line.isNotEmpty)
      .toSet();
}
