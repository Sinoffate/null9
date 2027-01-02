/// Steady tones, to tell apart where a sound comes from.
// ignore_for_file: implementation_imports
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show MediaStreamTrack;
import 'package:livekit_client/livekit_client.dart' show RemoteTrack;
import 'package:livekit_client/src/audio/audio_frame_capture.dart';

import 'watch_person.dart';

/// Plays one tone on the left and one on the right until the test ends, from another
/// program or from one that belongs to Null9.
Future<void> play(
  String speaker, {
  required int left,
  required int right,
  required bool isOwn,
}) async {
  const rate = 48000;
  // Every tone here fits 0.1 seconds.
  final sound = Int16List(rate ~/ 10 * 2);
  for (var i = 0; i < rate ~/ 10; i++) {
    sound[2 * i] = (6000 * sin(2 * pi * left * i / rate)).round();
    sound[2 * i + 1] = (6000 * sin(2 * pi * right * i / rate)).round();
  }
  final player = await Process.start(
    'pacat',
    [
      '--device=$speaker',
      '--rate=$rate',
      '--channels=2',
      '--format=s16le',
      '--latency-msec=50',
    ],
    mode: isOwn ? ProcessStartMode.normal : ProcessStartMode.detachedWithStdio,
  );
  player.stdin.done.ignore();
  var isPlaying = true;
  unawaited(() async {
    try {
      while (isPlaying) {
        player.stdin.add(sound.buffer.asUint8List());
        await player.stdin.flush();
      }
    } on Exception {
      // It was stopped.
    }
  }());
  addTearDown(() {
    isPlaying = false;
    player.kill();
  });
}

/// How loud some tones are on each side of what arrives on a track in one second.
Future<Map<int, (double, double)>> tonesOf(RemoteTrack track) =>
    tonesIn(track.mediaStreamTrack);

Future<Map<int, (double, double)>> tonesIn(MediaStreamTrack track) async {
  final capture = createAudioFrameCapture();
  final sound = <int>[];
  var channels = 0;
  final listening = capture.frameStream.listen((piece) {
    channels = piece.channels;
    final data = Uint8List.fromList(piece.data);
    sound.addAll(data.buffer.asInt16List(0, data.length ~/ 2));
  });
  final isStarted = await capture.start(
    track: track,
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
    for (final hertz in [440, 1000, 1500])
      hertz: (loudness(hertz, 0), loudness(hertz, 1)),
  };
}

/// The longest stretch without the tone of [hertz] in what arrives on a track, while
/// [during] happens.
Future<Duration> longestGap(
  RemoteTrack track,
  int hertz,
  Future<void> Function() during,
) async {
  const rate = 48000;
  const window = rate ~/ 100;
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
    rendererId: 'gap${DateTime.now().microsecondsSinceEpoch}',
    sampleRate: rate,
    channels: 2,
    format: AudioFormat.Int16,
  );
  expect(isStarted, isTrue);
  final time = Stopwatch()..start();
  await during();
  time.stop();
  await capture.stop();
  await listening.cancel();
  final heard = sound.length ~/ channels;
  // Otherwise the capture itself stopped, and a gap would not show.
  expect(heard / rate, greaterThan(time.elapsedMilliseconds / 1000 - 0.5));
  final loud = [
    for (var at = 0; at + window <= heard; at += window)
      () {
        var (real, other) = (0.0, 0.0);
        for (var i = at; i < at + window; i++) {
          final turn = 2 * pi * hertz * i / rate;
          real += sound[channels * i] * cos(turn);
          other += sound[channels * i] * sin(turn);
        }
        return sqrt(real * real + other * other) / window * 2;
      }(),
  ];
  final usual = ([...loud]..sort())[loud.length ~/ 2];
  expect(usual, greaterThan(1000));
  var (gap, longest) = (0, 0);
  for (final one in loud) {
    gap = one < usual / 2 ? gap + 1 : 0;
    longest = max(longest, gap);
  }
  return Duration(milliseconds: longest * 10);
}
