/// Measures what the cameras of others cost one app. The README says how to run it. It runs
/// twice at the same time: once as the people with the cameras, once as the one who watches.
// The kit keeps to itself how to capture something.
// ignore_for_file: invalid_use_of_internal_member
library;

import 'dart:convert';
import 'dart:io';

import 'package:camera_background/camera_background.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_cameras.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/gated_tracks.dart';

import 'test_server.dart';
import 'watch_person.dart';

/// The two programs tell each other through this folder what they are ready for.
final _folder = Platform.environment['NULL9_LOAD_FOLDER']!;
const _measured = Duration(seconds: 15);

File _file(String name) => File('$_folder/$name');

Future<void> _wait(String name) async {
  while (!_file(name).existsSync()) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<GatedCamera> _screenAsCamera(
  CameraCaptureOptions options,
  Behind behind,
) async {
  final sources = await rtc.desktopCapturer.getSources(
    types: [rtc.SourceType.Screen],
  );
  final stream = await LocalTrack.createStream(
    ScreenShareCaptureOptions(sourceId: sources.first.id, maxFrameRate: 30),
  );
  return GatedCamera.guard(stream, options, behind: behind);
}

Future<WatchPerson> _join(TestCall call) async {
  final one = await WatchPerson.start(
    await call.person(),
    cameras: CallCameras(openCamera: _screenAsCamera),
  );
  await one.join(call.channel);
  await until('they are in the call', () => one.service.state.value.isPrivate);
  return one;
}

Future<void> _turnOn(WatchPerson who, CameraQuality quality) async {
  final preview = await who.service.cameras.open(quality: quality);
  await until('they see themselves', () => preview.hasPicture.value);
  await who.service.cameras.turnOn(preview);
}

/// How many cameras are on in each part of the measurement.
const _steps = [0, 5, 10];

Future<void> _send() async {
  final call = await TestCall.create();
  _file('call.part').writeAsStringSync(jsonEncode(call));
  _file('call.part').renameSync('$_folder/call');
  final people = <WatchPerson>[];
  for (var i = 0; i < _steps.last; i++) {
    people.add(await _join(call));
  }
  for (final one in people) {
    final cameras = one.service.cameras;
    cameras.addListener(() {
      if (cameras.ended case final end?) stderr.writeln('A camera ended: $end');
    });
  }
  // Someone talks the whole time, so that it shows whether their sound arrives well.
  await people.first.service.setMuted(false);
  for (final (index, step) in _steps.indexed) {
    for (final one in people.take(step)) {
      if (!one.service.cameras.isOn) await _turnOn(one, CameraQuality.low);
    }
    _file('on$step').createSync();
    await _wait('seen$step');
    if (index == _steps.length - 1) exit(0);
  }
}

/// The processor time that this program has used, in seconds.
double _used() {
  final fields = File('/proc/self/stat')
      .readAsStringSync()
      .split(') ')
      .last
      .split(' ');
  return (int.parse(fields[11]) + int.parse(fields[12])) / 100;
}

int _memory() => ProcessInfo.currentRss ~/ (1024 * 1024);

typedef _Counts = ({
  double used,
  num decoding,
  num pictures,
  num missing,
  num sound,
  num waited,
  num played,
  num bytes,
});

Future<_Counts> _count(WatchPerson who) async {
  num sum(List<Map<dynamic, dynamic>> all, String name) =>
      all.fold(0, (sum, one) => sum + (one[name] as num? ?? 0));
  final (sounds, pictures) = (
    <Map<dynamic, dynamic>>[],
    <Map<dynamic, dynamic>>[],
  );
  for (final person in who.service.room!.remoteParticipants.values) {
    for (final one in person.trackPublications.values) {
      final reports = await one.track?.receiver?.getStats() ?? const [];
      for (final report in reports) {
        if (report.type != 'inbound-rtp') continue;
        (one.kind == TrackType.VIDEO ? pictures : sounds).add(report.values);
      }
    }
  }
  return (
    used: _used(),
    decoding: sum(pictures, 'totalDecodeTime'),
    pictures: sum(pictures, 'framesDecoded'),
    missing:
        sum(sounds, 'concealedSamples') - sum(sounds, 'silentConcealedSamples'),
    sound: sum(sounds, 'totalSamplesReceived'),
    waited: sum(sounds, 'jitterBufferDelay'),
    played: sum(sounds, 'jitterBufferEmittedCount'),
    bytes: sum(pictures, 'bytesReceived'),
  );
}

Future<void> _measure(WatchPerson who, String what) async {
  await Future<void>.delayed(const Duration(seconds: 8));
  final (before, clock) = (await _count(who), Stopwatch()..start());
  await Future<void>.delayed(_measured);
  final after = await _count(who);
  final seconds = clock.elapsedMilliseconds / 1000;
  String share(num part) => '${(part / seconds * 100).toStringAsFixed(0)} %';
  stdout.writeln(
    [
      what,
      'one core ${share(after.used - before.used)}',
      'decoding ${share(after.decoding - before.decoding)}',
      '${((after.pictures - before.pictures) / seconds).round()} pictures a second',
      '${((after.bytes - before.bytes) * 8 / seconds / 1000).round()} kbps',
      '${_memory()} MB',
      'sound missing ${((after.missing - before.missing) / (after.sound - before.sound) * 100).toStringAsFixed(2)} %',
      'sound waits ${((after.waited - before.waited) / (after.played - before.played) * 1000).round()} ms',
    ].join(', '),
  );
}

Future<void> _watch() async {
  await _wait('call');
  final call = TestCall.from(
    jsonDecode(_file('call').readAsStringSync()) as Map<String, Object?>,
  );
  final who = await _join(call);
  final cameras = who.service.cameras;
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ListenableBuilder(
        listenable: cameras,
        builder: (context, _) => GridView.count(
          crossAxisCount: cameras.all.length > 6 ? 4 : 3,
          childAspectRatio: 16 / 9,
          children: [
            for (final camera in cameras.all)
              cameras.pictureOf(camera.personId),
          ],
        ),
      ),
    ),
  );
  for (final step in _steps) {
    await _wait('on$step');
    await until(
      'all are shown',
      () =>
          cameras.all.where((one) => one.sign == CameraSign.shown).length ==
          step,
      () => '${cameras.all.map((one) => one.sign.name)}',
    );
    await _measure(who, '$step cameras of others');
    if (step == _steps.last) {
      cameras.areHidden = true;
      await _measure(who, '$step cameras, all hidden');
    }
    _file('seen$step').createSync();
  }
  exit(0);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await (Platform.environment['NULL9_LOAD_SENDS'] != null
        ? _send()
        : _watch());
  } on Object catch (error, trace) {
    stderr.writeln('$error\n$trace');
    exit(1);
  }
}
