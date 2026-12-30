// Records from the machine's real microphone and plays that. See ../README.md, under the tests
// that use real sound.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/message_recorder.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/voice_messages/voice_output.dart';
import 'package:voice_messages/voice_messages.dart';

import 'two_microphones.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late LiveKitCallService calls;
  late MicrophoneRecorder recorder;
  // Other programs may be recording on this machine too.
  late Set<String> before;
  setUp(() async {
    before = await _recorders();
    calls = LiveKitCallService();
    recorder = MicrophoneRecorder(calls);
  });
  tearDown(() async {
    await recorder.stop();
  });

  Future<void> expectMicrophoneFree() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((await _recorders()).difference(before), isEmpty);
  }

  for (final noise in NoiseSuppression.values) {
    testWidgets('records what the microphone hears, noise: ${noise.name}', (
      _,
    ) async {
      final recording = VoiceRecording();
      var ends = 0;
      final speaker = await _listenToSpeaker();
      await recorder.start(
        onSound: recording.add,
        onEnded: () => ends++,
        noise: noise,
      );
      final took = Stopwatch()..start();
      await Future<void>.delayed(const Duration(seconds: 5));
      await recorder.stop();
      expect(await speaker(), 0, reason: 'nobody hears themselves');
      final heard = voiceLength(recording.samples);
      expect(ends, 1);
      expect(
        heard.inMilliseconds,
        closeTo(took.elapsedMilliseconds, 700),
        reason: 'nothing is missing or twice',
      );
      final message = (await VoiceMessage.read(recording.finish()!))!;
      expect(message.length, heard);
      final reader = VoiceReader(message.startReading(0));
      var loudest = 0;
      while (true) {
        final piece = reader.next();
        if (piece == null) break;
        loudest = piece.fold(loudest, (loudest, x) => max(loudest, x.abs()));
      }
      reader.close();
      expect(loudest, greaterThan(500));
      await expectMicrophoneFree();
    });
  }

  testWidgets('records from the chosen microphone', (_) async {
    for (final microphone in await addTwoMicrophones()) {
      await recorder.start(
        onSound: (_) {},
        onEnded: () {},
        microphone: microphone,
      );
      expect(await microphonesInUse(), {microphone.name});
    }
  });

  testWidgets('stopping while it starts lets go of the microphone', (_) async {
    var sounds = 0;
    final starting = recorder.start(onSound: (_) => sounds++, onEnded: () {});
    await recorder.stop();
    await starting;
    await expectMicrophoneFree();
    expect(sounds, 0);
  });

  testWidgets('plays to the speaker, also faster, and stops at once', (
    _,
  ) async {
    final recording = VoiceRecording()
      ..add(
        Uint8List.sublistView(
          Int16List.fromList([
            for (var i = 0; i < 4 * voiceRate; i++)
              (8000 * sin(i * 2 * pi * 300 / voiceRate)).round(),
          ]),
        ),
      );
    final message = (await VoiceMessage.read(recording.finish()!))!;
    // This also keeps the speaker awake. One without hardware takes 2 s to wake up.
    final speaker = await _listenToSpeaker();
    for (final (speed, seconds) in [(1.0, 4.0), (2.0, 2.0)]) {
      final took = Stopwatch()..start();
      final playback = VoiceOutput.forThisSystem().start(
        message,
        0,
        speed: speed,
      );
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      expect(
        playback.heard / voiceRate,
        closeTo(speed, 0.35 * speed),
        reason: 'the place shown is the place heard',
      );
      expect(await playback.done, isTrue);
      expect(took.elapsedMilliseconds / 1000, closeTo(seconds, 0.6));
    }
    final took = Stopwatch()..start();
    final playback = VoiceOutput.forThisSystem().start(message, 0, speed: 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    playback.stop();
    expect(await playback.done, isFalse);
    expect(took.elapsedMilliseconds, lessThan(1000));
    expect(await speaker(), greaterThan(4000));
  });
}

/// Listens to what this machine plays from now. The answer ends that and has the loudest
/// sample.
Future<Future<int> Function()> _listenToSpeaker() async {
  final silence = await Process.start('pacat', [
    '--raw',
    '--latency-msec=30',
    '/dev/zero',
  ]);
  final listening = await Process.start('parec', [
    '--device=@DEFAULT_MONITOR@',
    '--raw',
    '--format=s16le',
    '--latency-msec=30',
  ]);
  final sound = BytesBuilder();
  final all = listening.stdout.forEach(sound.add);
  addTearDown(() {
    silence.kill();
    listening.kill();
  });
  await Future<void>.delayed(const Duration(seconds: 3));
  return () async {
    silence.kill();
    listening.kill();
    await all;
    final bytes = sound.takeBytes();
    expect(bytes, isNotEmpty);
    return Int16List.sublistView(
      bytes,
      0,
      bytes.length ~/ 2 * 2,
    ).fold<int>(0, (loudest, x) => max(loudest, x.abs()));
  };
}

/// Who is recording, from the sound server.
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
