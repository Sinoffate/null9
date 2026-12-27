// ignore_for_file: implementation_imports, avoid_print
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:livekit_client/src/audio/audio_frame_capture.dart';
import 'package:null9/call/noise_removal.dart';
import 'package:null9/call/watch_connection.dart';

import 'test_server.dart';
import 'watch_person.dart';

/// How loud some tones are on each side of what arrives on a track in one second.
Future<Map<int, (double, double)>> _tonesOf(RemoteTrack track) async {
  final capture = createAudioFrameCapture();
  final sound = <int>[];
  var channels = 0;
  final listening = capture.frameStream.listen((piece) {
    channels = piece.channels;
    final data = Uint8List.fromList(piece.data);
    sound.addAll(data.buffer.asInt16List(0, data.length ~/ 2));
  });
  final isStarted = await capture.start(
    track: track.mediaStreamTrack,
    rendererId: 'test${DateTime.now().microsecondsSinceEpoch}',
    sampleRate: 48000,
    channels: 2,
    format: AudioFormat.Int16,
  );
  expect(isStarted, isTrue);
  await until('there is a second', () => sound.length >= 96000);
  // A voice has one, whatever was asked for.
  expect(channels, inInclusiveRange(1, 2));
  await capture.stop();
  await listening.cancel();
  double loudness(int hertz, int side) {
    var (real, other) = (0.0, 0.0);
    for (var i = 0; i < 48000; i++) {
      final turn = 2 * pi * hertz * i / 48000;
      real += sound[channels * i + side % channels] * cos(turn);
      other += sound[channels * i + side % channels] * sin(turn);
    }
    return sqrt(real * real + other * other) / 24000;
  }

  return {
    for (final hertz in [440, 1000, 1500, 3000])
      hertz: (loudness(hertz, 0), loudness(hertz, 1)),
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a share with sound on Windows', (tester) async {
    final call = await TestCall.create();
    final own = await Process.start('powershell', [
      '-c',
      r'$p = New-Object System.Media.SoundPlayer $env:OWN; $p.PlayLooping(); Start-Sleep 5000',
    ]);
    addTearDown(own.kill);
    Future<WatchPerson> person() async => WatchPerson.start(await call.person());
    final sharer = await person();
    final inside = await person();
    final outside = await person();
    for (final one in [sharer, inside]) {
      await one.service.setNoiseSuppression(NoiseSuppression.off);
      await one.join(call.channel);
      await until('in the call', () => one.service.state.value.isPrivate);
    }
    print('LOOK ${DateTime.now().toUtc().toIso8601String().substring(11, 19)} sound can be shared: ${sharer.service.shareSupport.sound}');
    await sharer.share(withSound: true);
    await inside.watch(sharer, call.channel);
    await outside.watch(sharer, call.channel);
    for (final one in [inside, outside]) {
      await until(
        'there is sound',
        () => one.watched.hasSound,
        () => '${sharer.service.state.value.shareNotice}',
      );
    }
    await Future<void>.delayed(const Duration(seconds: 4));
    final voice = await _tonesOf(
      inside.soundOf(inside.service.room, isShare: false)!,
    );
    print('LOOK ${DateTime.now().toUtc().toIso8601String().substring(11, 19)} voice, which Null9 plays: $voice');
    final alone =
        (outside.watching.connectionTo(call.channel)! as WatchConnection).room;
    for (final (one, room) in [(inside, inside.service.room), (outside, alone)]) {
      final tones = await _tonesOf(one.soundOf(room, isShare: true)!);
      print('LOOK ${DateTime.now().toUtc().toIso8601String().substring(11, 19)} share: $tones');
      expect(tones[1000]!.$1, greaterThan(300));
      expect(tones[1500]!.$2, greaterThan(300));
      // The microphone hears the game too, in mono. So this also finds the call.
      expect(tones[1000]!.$2, lessThan(100));
      expect(tones[1500]!.$1, lessThan(100));
      expect(tones[440]!.$1, lessThan(5));
      expect(tones[440]!.$2, lessThan(5));
    }
    await sharer.service.stopShare();
    await until('the sound is over', () => !inside.watched.hasSound);
    print('LOOK ${DateTime.now().toUtc().toIso8601String().substring(11, 19)} over');
    for (final one in [sharer, inside, outside]) {
      await one.session.leaveCall();
    }
  });
}
