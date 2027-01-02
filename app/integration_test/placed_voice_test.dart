// Places a voice that the app sends to itself, on Windows or Linux. It needs speakers with two
// channels, or virtual ones, but no server and no microphone.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/constant_bitrate.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/incoming_tracks.dart';
import 'package:null9/call/placed_tracks.dart';
import 'package:null9/call/steady_recording.dart';
import 'package:soundboard/soundboard.dart';

import 'tones.dart';

/// Sends [track] through this program, with two channels at the other end if [isStereo].
Future<rtc.MediaStreamTrack> _loop(
  GatedSound track, {
  required bool isStereo,
}) async {
  const nobodyElse = {'iceServers': <Object>[], ...anyAddress};
  final from = await rtc.createPeerConnection(nobodyElse);
  final to = await rtc.createPeerConnection(nobodyElse);
  addTearDown(from.dispose);
  addTearDown(to.dispose);
  final (forFrom, forTo) = (<rtc.RTCIceCandidate>[], <rtc.RTCIceCandidate>[]);
  from.onIceCandidate = forTo.add;
  to.onIceCandidate = forFrom.add;
  await from.addTrack(track.mediaStreamTrack, track.mediaStream);
  final offer = await from.createOffer(const {
    'mandatory': {'OfferToReceiveVideo': false},
    'optional': <Object>[],
  });
  await from.setLocalDescription(offer);
  // Or both ends would have a track with the same name.
  offer.sdp = withOwnNames(offer.sdp!, 'heard');
  await to.setRemoteDescription(offer);
  final answer = await to.createAnswer();
  if (isStereo) answer.sdp = withStereo(answer.sdp!, (_) => true);
  await to.setLocalDescription(answer);
  await from.setRemoteDescription(answer);
  for (var i = 0; i < 100; i++) {
    while (forTo.isNotEmpty) {
      await to.addCandidate(forTo.removeLast());
    }
    while (forFrom.isNotEmpty) {
      await from.addCandidate(forFrom.removeLast());
    }
    if (to.connectionState ==
        rtc.RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
      return (await to.getReceivers()).single.track!;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('No connection: ${to.connectionState}');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<rtc.MediaStreamTrack> voice({required bool isStereo}) async {
    final track = await GatedSound.open(() => true, builtInNoiseRemoval: false);
    addTearDown(track.stop);
    final heard = await _loop(track, isStereo: isStereo);
    track.mediaStreamTrack.enabled = true;
    const output = SoundboardOutput();
    addTearDown(output.stop);
    output.play(
      Int16List.fromList([
        for (var i = 0; i < soundRate * 60; i++)
          (8000 * sin(2 * pi * 1500 * i / soundRate)).round(),
      ]),
    );
    return heard;
  }

  testWidgets('a voice comes from where it was put', (_) async {
    final heard = await voice(isStereo: true);
    final places = PlacedTracks();
    Future<(double, double)> tone(double? degrees) async {
      places.place({heard.id!: degrees});
      await places.look();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final both = (await tonesIn(heard))[1500]!;
      // ignore: avoid_print
      print('${Platform.operatingSystem}, at $degrees: $both');
      return both;
    }

    final (left, right) = await tone(null);
    expect(left, greaterThan(2000));
    expect(right, closeTo(left, left * 0.02));
    // The far ear hears 0.39 of the near one, as in placed_voice_test.cpp.
    final (nearLeft, farRight) = await tone(-85);
    expect(farRight / nearLeft, closeTo(0.39, 0.05));
    expect(nearLeft, greaterThan(left * 1.4));
    final (farLeft, nearRight) = await tone(85);
    expect(farLeft / nearRight, closeTo(0.39, 0.05));
    final (back, alsoBack) = await tone(null);
    expect(alsoBack, closeTo(back, back * 0.02));
    expect(places.problem.value, isNull);
  });

  testWidgets('a voice in one channel is noticed', (_) async {
    final heard = await voice(isStereo: false);
    final places = PlacedTracks()..place({heard.id!: -85});
    for (var i = 0; places.problem.value == null; i++) {
      expect(i, lessThan(50));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await places.look();
    }
    expect(places.problem.value!.name, 'failed');
  });
}
