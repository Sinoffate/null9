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

import 'load_numbers.dart';
import 'test_server.dart';
import 'watch_person.dart';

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
  file('call.part').writeAsStringSync(jsonEncode(call));
  file('call.part').renameSync(file('call').path);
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
    file('on$step').createSync();
    await wait('seen$step');
    if (index == _steps.length - 1) exit(0);
  }
}

Future<void> _watch() async {
  await wait('call');
  final call = TestCall.from(
    jsonDecode(file('call').readAsStringSync()) as Map<String, Object?>,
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
    await wait('on$step');
    await until(
      'all are shown',
      () =>
          cameras.all.where((one) => one.sign == CameraSign.shown).length ==
          step,
      () => '${cameras.all.map((one) => one.sign.name)}',
    );
    await measure(who, '$step cameras of others');
    if (step == _steps.last) {
      cameras.areHidden = true;
      await measure(who, '$step cameras, all hidden');
    }
    file('seen$step').createSync();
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
