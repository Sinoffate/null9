// Cameras in whole calls: a real Null9 server, a real media server and real pictures. The
// README says how to run it. A screen stands in for the camera, so it needs no device.
// The kit keeps to itself how to capture something.
// ignore_for_file: invalid_use_of_internal_member
// The server limits how fast people can sign up, so a test may have to wait.
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';

import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:integration_test/integration_test.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_cameras.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/media_keys.dart';

import 'plain_connection.dart';
import 'test_server.dart';
import 'watch_person.dart';

/// Captures the screen, and says that it is a camera.
Future<GatedCamera> _screenAsCamera(CameraCaptureOptions options) async {
  final sources = await rtc.desktopCapturer.getSources(
    types: [rtc.SourceType.Screen],
  );
  final stream = await LocalTrack.createStream(
    ScreenShareCaptureOptions(sourceId: sources.first.id, maxFrameRate: 30),
  );
  return GatedCamera(stream, stream.getVideoTracks().first, options);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late TestCall call;
  late List<WatchPerson> people;

  setUp(() async {
    call = await TestCall.create();
    people = [];
  });
  tearDown(() async {
    for (final person in people) {
      await person.service.leave();
      person.session.dispose();
    }
  });

  Future<WatchPerson> inCall() async {
    final one = await WatchPerson.start(
      await call.person(),
      cameras: CallCameras(openCamera: _screenAsCamera),
    );
    people.add(one);
    await one.join(call.channel);
    await until(
      'they are in the call',
      () => one.service.state.value.isPrivate,
      () => '${one.service.state.value.notice} ${one.session.callNotice}',
    );
    return one;
  }

  Future<CameraPreview> preview(WatchPerson who) async {
    final preview = await who.service.cameras.open();
    await until('they see themselves', () => preview.hasPicture.value);
    return preview;
  }

  Future<void> turnOn(WatchPerson who) async =>
      who.service.cameras.turnOn(await preview(who));

  /// Shows what [who] sees, each picture this wide.
  Future<void> show(
    WidgetTester tester,
    WatchPerson who, {
    double width = 320,
  }) async {
    final cameras = who.service.cameras;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ListenableBuilder(
            listenable: cameras,
            builder: (context, _) => Wrap(
              children: [
                for (final camera in cameras.all)
                  SizedBox(
                    key: ValueKey(camera.personId),
                    width: width,
                    height: width * 9 / 16,
                    child: cameras.pictureOf(camera.personId),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Waits, and keeps the screen of the test up to date.
  Future<void> untilShown(
    WidgetTester tester,
    String what,
    FutureOr<bool> Function() isTrue,
    WatchPerson who,
  ) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (await isTrue()) return;
    }
    fail(
      'Timed out waiting until $what. '
      '${who.service.cameras.all.map((one) => one.sign.name)}',
    );
  }

  RemoteTrackPublication? cameraFor(Room? room) => room
      ?.remoteParticipants
      .values
      .expand((person) => person.videoTrackPublications)
      .where((one) => one.source == TrackSource.camera)
      .firstOrNull;

  Future<num> count(WatchPerson who, String name) =>
      countOf(cameraFor(who.service.room)?.track, name);

  bool sees(WatchPerson who) => who.service.cameras.all.any(
    (one) => !one.isMine && one.sign == CameraSign.shown,
  );

  testWidgets('people see each other, no larger than they need', (
    tester,
  ) async {
    final (ann, ben) = (await inCall(), await inCall());
    await show(tester, ben, width: 300);
    final own = await preview(ann);
    // Nothing is sent before they say so.
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(cameraFor(ben.service.room), isNull);
    await ann.service.cameras.turnOn(own);
    await untilShown(tester, 'ben sees ann', () => sees(ben), ben);
    await untilShown(
      tester,
      'the picture is small',
      () async =>
          await count(ben, 'framesDecoded') > 10 &&
          await count(ben, 'frameWidth') == 320,
      ben,
    );
    await show(tester, ben, width: 1200);
    await untilShown(
      tester,
      'the picture is large',
      () async => await count(ben, 'frameWidth') > 900,
      ben,
    );
    // One stream for each size, never two with the same number.
    final sent = [
      for (final report
          in await ann
              .service
              .room!
              .localParticipant!
              .videoTrackPublications
              .single
              .track!
              .sender!
              .getStats())
        if (report.type == 'outbound-rtp') report.values,
    ];
    expect(sent, hasLength(3));
    expect({for (final one in sent) one['ssrc']}, hasLength(3));
    // A camera is nobody's voice, and no shared screen.
    final state = ben.service.state.value;
    expect(state.shares, isEmpty);
    expect(state.people, hasLength(2));
    expect(ben.watching.state.value.watched, isEmpty);

    // Out of sight, it costs next to nothing.
    await tester.pumpWidget(const SizedBox());
    await untilShown(tester, 'nothing arrives', () async {
      final before = await count(ben, 'framesDecoded');
      await Future<void>.delayed(const Duration(milliseconds: 700));
      return await count(ben, 'framesDecoded') == before;
    }, ben);

    await show(tester, ben);
    await untilShown(tester, 'ben sees ann again', () async {
      final before = await count(ben, 'framesDecoded');
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return sees(ben) && await count(ben, 'framesDecoded') > before;
    }, ben);
    await ann.service.cameras.turnOff();
    await untilShown(
      tester,
      'it is off for ben',
      () => ben.service.cameras.all.isEmpty,
      ben,
    );
    // On and off again in the same call.
    await turnOn(ann);
    await untilShown(tester, 'ben sees ann once more', () => sees(ben), ben);
  });

  testWidgets('no other key opens a camera', (tester) async {
    final (ann, ben) = (await inCall(), await inCall());
    await show(tester, ben);
    await turnOn(ann);
    await untilShown(tester, 'ben sees ann', () => sees(ben), ben);
    final track = cameraFor(ben.service.room)!.track!;
    final keys = ben.service.encryption!.keys!;
    final id = ben.service.cameras.all.single.personId;
    Future<bool> opens() async {
      // What is on its way may still be decoded.
      await Future<void>.delayed(const Duration(seconds: 1));
      final before = await countOf(track, 'framesDecoded');
      await untilMoreThan(
        track,
        'packetsReceived',
        await countOf(track, 'packetsReceived') + 100,
      );
      return await countOf(track, 'framesDecoded') > before;
    }

    expect(await opens(), isTrue);
    for (final other in [id, soundKeyOf(id), cameraKeyOf(keys.me), null]) {
      await keys.place(track.receiver!.receiverId, other);
      expect(await opens(), isFalse, reason: 'with $other');
    }
    await untilShown(tester, 'it is closed', () => !sees(ben), ben);
    await keys.place(track.receiver!.receiverId, cameraKeyOf(id));
    await untilShown(tester, 'it opens again', () => sees(ben), ben);
  });

  testWidgets('someone without the keys sees nothing', (tester) async {
    final ann = await inCall();
    await turnOn(ann);
    final stranger = await call.person();
    final access = await stranger.access();
    final room = Room();
    addTearDown(room.dispose);
    await room.connect(
      access.server,
      access.token,
      connectOptions: plainConnection,
    );
    await until('it is there', () => cameraFor(room)?.track != null);
    final track = cameraFor(room)!.track!;
    await untilMoreThan(track, 'packetsReceived', 200);
    expect(await countOf(track, 'framesDecoded'), 0);
    await stranger.disconnect();
  });

  testWidgets('a moderator stops a camera, and only its owner starts it', (
    tester,
  ) async {
    final (ann, ben) = (await inCall(), await inCall());
    await show(tester, ben);
    await turnOn(ann);
    await untilShown(tester, 'ben sees ann', () => sees(ben), ben);
    await call.moderate('PUT', ann.id, 'camera-stop');
    final cameras = ann.service.cameras;
    await untilShown(tester, 'it is off', () => !cameras.isOn, ann);
    // The app stops it as soon as it hears of it from either server, and says so.
    await untilShown(
      tester,
      'ann reads why',
      () => ann.session.callNotice?.contains('stopped your camera') ?? false,
      ann,
    );
    await untilShown(
      tester,
      'it is off for ben',
      () => ben.service.cameras.all.isEmpty,
      ben,
    );
    await untilShown(tester, 'ann may not', () => !cameras.mayUse, ann);
    final refused = await preview(ann);
    await expectLater(cameras.turnOn(refused), throwsA(isA<CallException>()));
    await call.moderate('DELETE', ann.id, 'camera-stop');
    await untilShown(tester, 'ann may again', () => cameras.mayUse, ann);
    expect(cameras.isOn, isFalse);
    expect(ann.service.state.value.phase, CallPhase.inCall);
    await turnOn(ann);
    await untilShown(tester, 'ben sees ann again', () => sees(ben), ben);
  });

  testWidgets('someone who was removed sees and sends no more', (tester) async {
    final (ann, ben, eve) = (await inCall(), await inCall(), await inCall());
    await show(tester, eve);
    await turnOn(ann);
    await untilShown(tester, 'eve sees ann', () => sees(eve), eve);
    // What the removed person still has.
    final keys = eve.service.encryption!.keys!;
    final before = ann.service.state.value.code;
    await call.moderate('PUT', eve.id, 'removal');
    await untilShown(
      tester,
      'the others have new keys',
      () =>
          ann.service.state.value.people.length == 2 &&
          ann.service.state.value.code != before,
      ben,
    );
    expect(eve.service.cameras.all, isEmpty);
    expect(keys.slot, isNull);
    await show(tester, ben);
    await untilShown(tester, 'ben still sees ann', () => sees(ben), ben);
  });

  testWidgets('a camera comes back after the connection was rebuilt', (
    tester,
  ) async {
    final (ann, ben) = (await inCall(), await inCall());
    await show(tester, ben);
    await turnOn(ann);
    await untilShown(tester, 'ben sees ann', () => sees(ben), ben);
    for (final (who, room) in [
      ('ann', ann.service.room!),
      ('ben', ben.service.room!),
    ]) {
      await room.sendSimulateScenario(fullReconnect: true);
      await untilShown(
        tester,
        '$who is away',
        () => ![
          ann,
          ben,
        ].every((one) => one.service.state.value.phase == CallPhase.inCall),
        ben,
      );
      await untilShown(tester, 'ben sees ann after $who came back', () async {
        final before = await count(ben, 'framesDecoded');
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return sees(ben) && await count(ben, 'framesDecoded') > before;
      }, ben);
    }
    expect(ann.service.cameras.isOn, isTrue);
  });
}
