// Plays a soundboard on another speaker than the voices, in a real call, and records what
// both speakers get. It needs what soundboard_test needs, PulseAudio's `pactl` and `parec`,
// and nothing else may play meanwhile.
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/livekit_call_service.dart';
import 'package:null9/call/stream_speaker.dart';
import 'package:soundboard/soundboard.dart';

import 'test_server.dart';

const _tone = 1000;

Int16List _sound(int seconds) => Int16List.fromList([
  for (var i = 0; i < soundRate * seconds; i++)
    (sin(2 * pi * _tone * i / soundRate) * 0.2 * 32767).round(),
]);

Future<String> _pactl(List<String> arguments) async {
  final done = await Process.run('pactl', arguments);
  if (done.exitCode != 0) fail('pactl: ${done.stderr}');
  return (done.stdout as String).trim();
}

/// What [speaker] plays for a good second.
Future<Int16List> _record(String speaker) async {
  final recorder = await Process.start('parec', [
    '-d',
    '$speaker.monitor',
    '--raw',
    '--rate=48000',
    '--channels=1',
    '--format=s16le',
    '--latency-msec=20',
  ]);
  final bytes = BytesBuilder();
  final recorded = recorder.stdout.forEach(bytes.add);
  await Future<void>.delayed(const Duration(milliseconds: 1300));
  recorder.kill();
  await recorded;
  final all = Int16List.sublistView(bytes.toBytes(), 0, bytes.length ~/ 2 * 2);
  // The beginning can be silent while the recorder opens.
  return Int16List.sublistView(all, max(0, all.length - 38400));
}

/// How high the tone goes in what [speaker] plays, where 1 is the highest.
Future<double> _heardOn(String speaker) async {
  final sound = await _record(speaker);
  // PulseAudio puts a speaker to sleep that nothing plays on.
  if (sound.isEmpty) return 0;
  var (sine, cosine) = (0.0, 0.0);
  for (final (i, sample) in sound.indexed) {
    final angle = 2 * pi * _tone * i / 48000;
    sine += sample * sin(angle);
    cosine += sample * cos(angle);
  }
  return 2 * sqrt(sine * sine + cosine * cosine) / sound.length / 32767;
}

Future<void> _until(String what, FutureOr<bool> Function() isTrue) async {
  final deadline = DateTime.now().add(const Duration(seconds: 20));
  while (!await isTrue()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting until $what');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

/// Adds two speakers, until the test ends.
Future<void> _addSpeakers() async {
  for (final name in ['voices', 'streams']) {
    await _load([
      'module-null-sink',
      'sink_name=test_$name',
      'sink_properties=device.description=Test_$name',
    ]);
  }
}

Future<void> _load(List<String> module) async {
  final number = await _pactl(['load-module', ...module]);
  addTearDown(() => _pactl(['unload-module', number]));
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a soundboard plays on its own speaker, and comes back', (
    _,
  ) async {
    await _addSpeakers();
    final call = await TestCall.create();
    final listener = LiveKitCallService();
    final player = LiveKitCallService();
    for (final app in [listener, player]) {
      final person = await call.person();
      addTearDown(person.disconnect);
      addTearDown(app.leave);
      await app.join(await person.access());
    }
    await _until(
      'both are in the call',
      () => [listener, player].every(
        (app) =>
            app.state.value.people.length == 2 &&
            app.state.value.people.every((person) => person.isEncrypted),
      ),
    );
    for (final app in [listener, player]) {
      await app.setMuted(true);
    }
    final speakers = await listener.speakers();
    AudioDevice named(String name) =>
        speakers.firstWhere((device) => device.id == name);
    await listener.useSpeaker(named('Test_voices'));

    Future<(double voices, double streams)> heard() async {
      final [voices, streams] = await Future.wait([
        _heardOn('test_voices'),
        _heardOn('test_streams'),
      ]);
      debugPrint('Voices $voices, streams $streams');
      return (voices, streams);
    }

    await player.playSound(_sound(15));
    await _until('it plays', () async => await _heardOn('test_voices') > 0.1);
    expect((await heard()).$2, lessThan(0.001));

    await listener.useStreamSpeaker(named('Test_streams'));
    await _until(
      'the other speaker plays',
      () async =>
          (await listener.lookAtStreamSpeaker()).status ==
          StreamSpeakerStatus.playing,
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    var (voices, streams) = await heard();
    expect(voices, lessThan(0.001));
    expect(streams, closeTo(0.2, 0.02));
    debugPrint('Late by ${(await listener.lookAtStreamSpeaker()).late}');

    await listener.setSoundboardVolume(0.5);
    (voices, streams) = await heard();
    expect(voices, lessThan(0.001));
    expect(streams, closeTo(0.1, 0.02));

    await player.playSound(_sound(15));
    await listener.setDeafened(true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    (voices, streams) = await heard();
    expect(voices, lessThan(0.001));
    expect(streams, lessThan(0.001));
    await listener.setDeafened(false);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect((await heard()).$2, closeTo(0.1, 0.02));

    await listener.useStreamSpeaker(null);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    (voices, streams) = await heard();
    expect(voices, closeTo(0.1, 0.02));
    expect(streams, lessThan(0.001));
  });
}
