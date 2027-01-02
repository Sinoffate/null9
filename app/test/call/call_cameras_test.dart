// Only a room tells of tracks, and the kit makes them itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';
import 'dart:collection';

import 'package:camera_background/camera_background.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' hide ConnectionState;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as models;
import 'package:null9/call/call_cameras.dart';
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/cameras.dart';
import 'package:null9/call/gated_tracks.dart';
import 'package:null9/call/received_cameras.dart';

class _Encryption extends Fake implements CallEncryption {
  @override
  bool hasKeys = true;
  final working = <TrackPublication>{};
  final cameras = <LocalTrack>{};
  void Function()? fail;

  @override
  bool isWorkingOn(TrackPublication publication) =>
      working.contains(publication);
  @override
  void useForCamera(LocalTrack track, {required void Function() onFailed}) {
    cameras.add(track);
    fail = onFailed;
  }

  @override
  void forgetTrack(LocalTrack track) => cameras.remove(track);
}

class _MediaTrack extends Fake implements rtc.MediaStreamTrack {
  _MediaTrack(this.id);
  @override
  final String id;
  @override
  bool enabled = true;
  bool isStopped = false;
  @override
  Function()? onEnded;
  @override
  String get kind => 'video';
  @override
  Future<void> stop() async => isStopped = true;
}

class _Sender extends Fake implements rtc.RTCRtpSender {
  num frames = 0;
  @override
  Future<List<rtc.StatsReport>> getStats() async => [
    rtc.StatsReport('1', 'media-source', 0, {'frames': frames}),
  ];
}

class _Background extends Fake implements CameraBackground {
  _Background(this.behind, this._track);
  final _MediaTrack _track;
  @override
  Behind behind;
  @override
  final ValueNotifier<BackgroundState> state = ValueNotifier(.runs);
  @override
  int seen = 1;
  bool? wasStoppedBefore;
  _CameraLook? last;

  @override
  void again() => state.value = BackgroundState.starting;
  @override
  CameraLook look(Behind behind) => last = _CameraLook(this, behind);
  @override
  void close() => wasStoppedBefore ??= _track.isStopped;
}

class _CameraLook extends Fake implements CameraLook {
  _CameraLook(this._camera, this.behind);
  final _Background _camera;
  @override
  Behind behind;
  @override
  final ValueNotifier<BackgroundState> state = ValueNotifier(.runs);
  @override
  String get streamId => 'look';
  bool isEnded = false;
  @override
  void use() => _camera.behind = behind;
  @override
  void end() => isEnded = true;
}

class _Transceiver extends Fake implements rtc.RTCRtpTransceiver {
  @override
  final _Sender sender = _Sender();
}

class _Stream extends Fake implements rtc.MediaStream {
  @override
  String get id => 'stream';
  @override
  String get ownerTag => 'local';
  @override
  Future<void> dispose() async {}
}

class _CameraStream extends _Stream {
  _CameraStream(this._track);
  final _MediaTrack _track;
  @override
  List<rtc.MediaStreamTrack> getVideoTracks() => [_track];
}

class _Picture extends Fake implements RemoteVideoTrack {
  @override
  final rtc.MediaStreamTrack mediaStreamTrack = _MediaTrack('remote');
}

class _Theirs extends Fake implements RemoteTrackPublication<RemoteVideoTrack> {
  _Theirs({
    this.name = 'camera',
    this.source = TrackSource.camera,
    this.encryptionType = EncryptionType.kGcm,
    this.sid = '',
  });

  /// Two with the same one are equal, as in the kit. Without one, none are.
  @override
  final String sid;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      sid.isNotEmpty && other is _Theirs && sid == other.sid;
  @override
  int get hashCode => sid.hashCode;

  @override
  final String name;
  @override
  final TrackSource source;
  @override
  final EncryptionType encryptionType;
  @override
  bool muted = false;
  @override
  RemoteVideoTrack? track;
  @override
  bool get subscribed => track != null;

  VideoDimensions? size;
  bool isResting = false;

  @override
  Future<void> subscribe() async => track = _Picture();
  @override
  Future<void> unsubscribe() async => track = null;
  @override
  Future<void> setVideoDimensions(VideoDimensions newValue) async =>
      size = newValue;
  @override
  Future<void> disable() async => isResting = true;
  @override
  Future<void> enable() async => isResting = false;
}

class _Person extends Fake implements RemoteParticipant {
  _Person(this.identity, this.videoTrackPublications);
  @override
  final String identity;
  @override
  List<RemoteTrackPublication<RemoteVideoTrack>> videoTrackPublications;
}

class _Mine extends Fake implements LocalTrackPublication<LocalVideoTrack> {
  _Mine(this.track);
  @override
  final LocalVideoTrack track;
  @override
  String get sid => 'sid of ${track.mediaStreamTrack.id}';
  @override
  String get name => 'camera';
  @override
  TrackSource get source => TrackSource.camera;
}

class _Me extends Fake implements LocalParticipant {
  List<models.TrackSource> allowed = [models.TrackSource.CAMERA];
  @override
  ParticipantPermissions get permissions =>
      ParticipantPermissions(canPublish: true, canPublishSources: allowed);
  final published = <String, _Mine>{};
  final log = <String>[];
  String codec = 'vp8';
  Completer<void>? wait;

  @override
  Map<String, LocalTrackPublication> get trackPublications => published;
  @override
  List<LocalTrackPublication<LocalVideoTrack>> get videoTrackPublications => [
    ...published.values,
  ];

  @override
  Future<LocalTrackPublication<LocalVideoTrack>> publishVideoTrack(
    LocalVideoTrack track, {
    VideoPublishOptions? publishOptions,
  }) async {
    log.add(
      'publish ${track.mediaStreamTrack.id} '
      '${track.mediaStreamTrack.enabled ? 'open' : 'closed'}',
    );
    await wait?.future;
    track.lastPublishOptions = publishOptions!.copyWith(videoCodec: codec);
    final made = _Mine(track);
    return published[made.sid] = made;
  }

  @override
  Future<void> removePublishedTrack(String sid, {bool notify = true}) async {
    log.add('remove ${published.remove(sid)!.track.mediaStreamTrack.id}');
  }
}

class _Room extends Fake implements Room {
  final me = _Me();
  @override
  LocalParticipant get localParticipant => me;
  @override
  RoomOptions roomOptions = const RoomOptions();
  final _people = <String, RemoteParticipant>{};
  @override
  UnmodifiableMapView<String, RemoteParticipant> get remoteParticipants =>
      UnmodifiableMapView(_people);
  void add(String id, _Theirs camera) => _people[id] = _Person(id, [camera]);
}

void main() {
  late _Room room;
  late _Encryption encryption;
  late CallCameras cameras;
  late List<_MediaTrack> opened;
  late _Background background;
  var hasBackgrounds = false;
  var stopsOffScreen = true;
  var isConnected = true;
  var people = ['me', 'ann', 'ben'];

  CameraCall call() => CameraCall(
    room: room,
    encryption: encryption,
    me: 'me',
    people: () => people,
    isConnected: () => isConnected,
  );

  void testCameras(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('FlutterWebRTC.Method'),
          (call) async => {'textureId': 1},
        );
        messenger.setMockStreamHandler(
          const EventChannel('FlutterWebRTC/Texture1'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        isConnected = true;
        addTearDown(() {
          hasBackgrounds = false;
          stopsOffScreen = true;
        });
        people = ['me', 'ann', 'ben'];
        room = _Room();
        encryption = _Encryption();
        opened = [];
        cameras = CallCameras(
          openCamera: (options, behind) async {
            final track = _MediaTrack('camera ${opened.length + 1}');
            opened.add(track);
            return GatedCamera(
              _Stream(),
              track,
              options,
              background: hasBackgrounds
                  ? background = _Background(behind, track)
                  : null,
            );
          },
          hasBackgrounds: hasBackgrounds,
          stopsOffScreen: stopsOffScreen,
        );
        unawaited(cameras.useCall(call()));
        await body(tester);
        unawaited(cameras.useCall(null));
        await tester.pump();
        cameras.dispose();
      });

  /// Turns it on, and lets its encryption pass the check.
  Future<void> turnOn(WidgetTester tester) async {
    await cameras.turnOn(await cameras.open());
    encryption.working.addAll(room.me.published.values);
    cameras.refresh();
  }

  CameraSign? signOf(String id) =>
      cameras.all.where((camera) => camera.personId == id).firstOrNull?.sign;

  bool mayOpenOwn() => cameras.mayOpen(room.me.published.values.single);

  group('what is behind us', () {
    setUp(() => hasBackgrounds = true);
    const desk = CameraDevice(id: 'one', name: 'Desk');

    Future<void> send(WidgetTester tester) async {
      await cameras.turnOn(
        await cameras.open(device: desk, behind: Behind.blurred),
      );
      encryption.working.addAll(room.me.published.values);
      cameras.refresh();
    }

    testCameras('goes only after the camera has stopped', (tester) async {
      await send(tester);
      expect(background.behind, Behind.blurred);
      await cameras.turnOff();
      expect(background.wasStoppedBefore, isTrue);
    });

    testCameras('holds the picture back, and tells the others', (tester) async {
      await send(tester);
      final track = room.me.published.values.single.track;
      expect(signOf('me'), CameraSign.shown);
      expect(track.muted, isFalse);
      background.state.value = BackgroundState.tooSlow;
      await tester.pump();
      expect(signOf('me'), CameraSign.heldBack);
      expect(cameras.background, BackgroundState.tooSlow);
      expect(track.muted, isTrue);
      // The kit says so, and the camera stays on.
      cameras.onMuted(track);
      expect(cameras.isOn, isTrue);

      background.state.value = BackgroundState.runs;
      await tester.pump();
      expect(signOf('me'), CameraSign.shown);
      expect(track.muted, isFalse);

      // This time it was the media server.
      await track.mute();
      cameras.onMuted(track);
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.stopped);
    });

    testCameras('is no reason to think that the camera stopped', (
      tester,
    ) async {
      await send(tester);
      room.me.published.values.single.track.transceiver = _Transceiver();
      Future<void> look() async {
        cameras.lookAtVoice(delay: null, received: 0, lost: 0);
        await tester.pump();
      }

      background.state.value = BackgroundState.stopped;
      for (var i = 0; i < 6; i++) {
        background.seen++;
        await look();
      }
      expect(cameras.isOn, isTrue);
      for (var i = 0; i < 4; i++) {
        await look();
      }
      expect(cameras.ended, CameraEnd.stopped);
    });

    testCameras('changes without opening the camera again', (tester) async {
      await send(tester);
      final look = await cameras.open(device: desk, behind: Behind.asItIs);
      expect(look.isInUse, isTrue);
      expect(opened, hasLength(1));
      expect(background.behind, Behind.blurred);
      look.behind = const Behind.color(0x123456);
      await cameras.turnOn(look);
      expect(background.behind, const Behind.color(0x123456));
      expect(background.last!.isEnded, isTrue);
      expect(room.me.log, ['publish camera 1 closed']);
      expect(cameras.isOn, isTrue);

      // Looking and not using it changes nothing.
      await (await cameras.open(device: desk)).close();
      expect(background.last!.isEnded, isTrue);
      expect(background.behind, const Behind.color(0x123456));
    });

    testCameras('does not turn the camera on again', (tester) async {
      await send(tester);
      final look = await cameras.open(device: desk);
      await cameras.turnOff();
      await expectLater(cameras.turnOn(look), throwsA(isA<CallException>()));
      expect(cameras.isOn, isFalse);
      expect(background.behind, Behind.blurred);
      expect(background.last!.isEnded, isTrue);
    });
  });

  testCameras('a camera that sends nothing now looks as if it was off', (
    tester,
  ) async {
    final camera = _Theirs();
    room.add('ann', camera);
    cameras.refresh();
    expect(signOf('ann'), isNotNull);
    camera.muted = true;
    cameras.refresh();
    expect(signOf('ann'), isNull);
    camera.muted = false;
    cameras.refresh();
    expect(signOf('ann'), isNotNull);
  });

  group('a guard that can not stand before the camera', () {
    Future<(_MediaTrack, Object?)> guard(Behind behind) async {
      final track = _MediaTrack('camera');
      Object? error;
      try {
        await GatedCamera.guard(
          _CameraStream(track),
          const CameraCaptureOptions(),
          behind: behind,
          attach: (_, _) => null,
        );
      } catch (caught) {
        error = caught;
      }
      return (track, error);
    }

    test('keeps the camera closed', () async {
      final (track, error) = await guard(Behind.blurred);
      expect(error, isStateError);
      expect(track.isStopped, isTrue);
    });

    test('does not matter for a room as it is', () async {
      final (track, error) = await guard(Behind.asItIs);
      expect(error, isNull);
      expect(track.isStopped, isFalse);
    });
  });

  group('our own camera', () {
    testCameras('sends nothing before the person says so', (tester) async {
      final preview = await cameras.open();
      expect(opened.single.enabled, isTrue);
      expect(cameras.isOn, isFalse);
      expect(cameras.all, isEmpty);
      expect(room.me.log, isEmpty);
      await preview.close();
      expect(opened.single.isStopped, isTrue);
      expect(room.me.log, isEmpty);
    });

    testCameras('goes out closed, until its encryption works', (tester) async {
      await cameras.turnOn(await cameras.open());
      expect(room.me.log, ['publish camera 1 closed']);
      expect(encryption.cameras, hasLength(1));
      expect(signOf('me'), CameraSign.checking);
      final track = room.me.published.values.single.track as GatedCamera;
      expect(track.isAllowed(), isFalse);
      encryption.working.addAll(room.me.published.values);
      cameras.refresh();
      expect(track.isAllowed(), isTrue);
      expect(mayOpenOwn(), isTrue);
      expect(signOf('me'), CameraSign.shown);
    });

    testCameras('goes out in several sizes with one encryptor', (tester) async {
      final options = CallCameras.optionsFor(CameraQuality.normal);
      expect(options.name, 'camera');
      expect(options.videoCodec, 'vp8');
      expect(options.simulcast, isTrue);
      // Both could make a second stream with the same key.
      expect(options.backupVideoCodec.enabled, isFalse);
      expect(const RoomOptions().dynacast, isFalse);
      // Voices come first. WebRTC refuses this on any size but the smallest.
      expect(options.videoEncoding!.networkPriority, isNull);
      expect(options.videoEncoding!.bitratePriority, isNull);
      final [smallest, ...others] = options.videoSimulcastLayers;
      expect(smallest.encoding!.networkPriority, Priority.veryLow);
      expect(smallest.encoding!.bitratePriority, Priority.veryLow);
      for (final other in others) {
        expect(other.encoding!.networkPriority, isNull);
        expect(other.encoding!.bitratePriority, isNull);
      }
    });

    testCameras('stays off if the server wants another codec', (tester) async {
      room.me.codec = 'vp9';
      final preview = await cameras.open();
      await expectLater(cameras.turnOn(preview), throwsA(isA<CallException>()));
      expect(cameras.isOn, isFalse);
      expect(room.me.published, isEmpty);
      expect(opened.single.isStopped, isTrue);
    });

    testCameras('is dark at once when it is turned off', (tester) async {
      await turnOn(tester);
      final off = cameras.turnOff();
      expect(opened.single.enabled, isFalse);
      expect(cameras.isOn, isFalse);
      await off;
      expect(opened.single.isStopped, isTrue);
      expect(room.me.published, isEmpty);
      expect(encryption.cameras, isEmpty);
      expect(cameras.ended, isNull);
    });

    testCameras('says why it went off, if it was on', (tester) async {
      await cameras.turnOff(CameraEnd.phoneRang);
      expect(cameras.ended, isNull);
      await turnOn(tester);
      final off = cameras.turnOff(CameraEnd.phoneRang);
      expect(opened.single.enabled, isFalse);
      await off;
      expect(room.me.published, isEmpty);
      expect(cameras.ended, CameraEnd.phoneRang);
      await turnOn(tester);
      expect(cameras.ended, isNull);
    });

    testCameras('goes off while it is still being turned on', (tester) async {
      room.me.wait = Completer();
      final on = cameras.turnOn(await cameras.open());
      await tester.pump();
      final off = cameras.turnOff();
      room.me.wait!.complete();
      await on;
      await off;
      expect(room.me.published, isEmpty);
      expect(opened.single.isStopped, isTrue);
      expect(opened.single.enabled, isFalse);
    });

    testCameras('is taken back before another one goes out', (tester) async {
      await turnOn(tester);
      final next = await cameras.open(
        device: const CameraDevice(id: 'two', name: 'Two'),
      );
      expect(cameras.isOn, isTrue);
      await cameras.turnOn(next);
      expect(room.me.log, [
        'publish camera 1 closed',
        'remove camera 1',
        'publish camera 2 closed',
      ]);
      expect(opened.first.isStopped, isTrue);
      expect(encryption.cameras, hasLength(1));
    });

    testCameras('goes off with the permission, and stays off', (tester) async {
      await turnOn(tester);
      room.me.allowed = [models.TrackSource.MICROPHONE];
      cameras.refresh();
      expect(opened.single.enabled, isFalse);
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.notAllowed);
      room.me.allowed = [models.TrackSource.CAMERA];
      cameras.refresh();
      expect(cameras.isOn, isFalse);
      await tester.pump();
      expect(room.me.published, isEmpty);
    });

    testCameras('is refused without the permission', (tester) async {
      room.me.allowed = [models.TrackSource.MICROPHONE];
      expect(cameras.mayUse, isFalse);
      final preview = await cameras.open();
      await expectLater(cameras.turnOn(preview), throwsA(isA<CallException>()));
      expect(opened.single.isStopped, isTrue);
      expect(room.me.log, isEmpty);
    });

    testCameras('goes off alone when it can not be encrypted', (tester) async {
      await turnOn(tester);
      encryption.fail!();
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.failed);
      await tester.pump();
    });

    testCameras('goes off when the server lets go of it or mutes it', (
      tester,
    ) async {
      await turnOn(tester);
      cameras.lost(room.me.published.values.single.track);
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.stopped);
      await tester.pump();
    });

    testCameras('goes off when the device gives no more pictures', (
      tester,
    ) async {
      await turnOn(tester);
      final transceiver = _Transceiver();
      room.me.published.values.single.track.transceiver = transceiver;
      Future<void> look() async {
        cameras.lookAtVoice(delay: null, received: 0, lost: 0);
        await tester.pump();
      }

      for (var i = 0; i < 5; i++) {
        transceiver.sender.frames += 60;
        await look();
      }
      expect(cameras.isOn, isTrue);
      for (var i = 0; i < 3; i++) {
        await look();
      }
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.stopped);
    });

    testCameras('goes off when the app leaves the screen', (tester) async {
      await turnOn(tester);
      final preview = await cameras.open();
      cameras.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(cameras.isOn, isTrue);
      cameras.didChangeAppLifecycleState(AppLifecycleState.hidden);
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, CameraEnd.leftScreen);
      await tester.pump();
      expect(opened.every((track) => track.isStopped), isTrue);
      await preview.close();
    });

    group('on a computer', () {
      setUp(() => stopsOffScreen = false);

      testCameras('stays on while the window is minimized', (tester) async {
        await turnOn(tester);
        final ann = _Theirs();
        room.add('ann', ann);
        cameras.didChangeAppLifecycleState(AppLifecycleState.hidden);
        expect((cameras.isOn, cameras.mayOpen(ann)), (true, false));
      });
    });

    testCameras('is off in the next call', (tester) async {
      await turnOn(tester);
      final old = opened.single;
      await cameras.useCall(null);
      expect(old.isStopped, isTrue);
      unawaited(cameras.useCall(call()));
      expect(cameras.isOn, isFalse);
      expect(cameras.ended, isNull);
    });

    testCameras('has a problem after 5 seconds without encryption', (
      tester,
    ) async {
      isConnected = false;
      await cameras.turnOn(await cameras.open());
      expect(signOf('me'), CameraSign.reconnecting);
      isConnected = true;
      cameras.refresh();
      expect(signOf('me'), CameraSign.checking);
    });
  });

  group('the cameras of others', () {
    /// Shows these cameras in tiles of this size.
    Future<void> show(
      WidgetTester tester,
      List<String> ids, {
      Size size = const Size(320, 180),
    }) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(),
          child: Column(
            children: [
              for (final id in ids)
                SizedBox.fromSize(
                  key: ValueKey(id),
                  size: size,
                  child: cameras.pictureOf(id),
                ),
            ],
          ),
        ),
      ),
    );

    testCameras('come in only while they are on screen', (tester) async {
      final camera = _Theirs();
      room.add('ann', camera);
      cameras.refresh();
      expect(signOf('ann'), CameraSign.checking);
      expect(camera.subscribed, isFalse);
      await show(tester, ['ann']);
      expect(camera.subscribed, isTrue);
      cameras.refresh();
      expect(camera.size, const VideoDimensions(320, 180));
      expect(cameras.mayOpen(camera), isTrue);
      await show(tester, []);
      await tester.pump();
      expect(camera.isResting, isTrue);
      expect(cameras.mayOpen(camera), isFalse);
      await show(tester, ['ann'], size: const Size(700, 400));
      expect(camera.isResting, isFalse);
      expect(camera.size, const VideoDimensions(640, 360));
    });

    testCameras('rest while the app is off the screen', (tester) async {
      final (ann, ben) = (_Theirs(), _Theirs());
      room
        ..add('ann', ann)
        ..add('ben', ben);
      await show(tester, ['ann']);
      cameras.refresh();
      expect((ann.isResting, ben.subscribed), (false, false));
      cameras.didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect(ann.isResting, isFalse);
      cameras
        ..didChangeAppLifecycleState(AppLifecycleState.hidden)
        ..didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(ann.isResting, isTrue);
      expect(cameras.mayOpen(ann), isFalse);
      // Coming back wakes only what is in sight.
      cameras
        ..didChangeAppLifecycleState(AppLifecycleState.hidden)
        ..didChangeAppLifecycleState(AppLifecycleState.inactive);
      expect((ann.isResting, ben.subscribed), (false, false));
      expect(cameras.mayOpen(ann), isTrue);
    });

    testCameras('show nothing before their encryption works', (tester) async {
      final camera = _Theirs();
      room.add('ann', camera);
      await show(tester, ['ann']);
      cameras.refresh();
      expect(signOf('ann'), CameraSign.checking);
      expect(find.byType(VideoTrackRenderer), findsNothing);
    });

    testCameras('need a person with the keys, and their own name', (
      tester,
    ) async {
      final stranger = _Theirs();
      final screen = _Theirs(
        name: 'camera',
        source: TrackSource.screenShareVideo,
      );
      final open = _Theirs(encryptionType: EncryptionType.kNone);
      room
        ..add('eve', stranger)
        ..add('ann', screen)
        ..add('ben', open);
      await show(tester, ['eve', 'ann', 'ben']);
      expect(cameras.all, isEmpty);
      for (final one in [stranger, screen, open]) {
        expect(one.subscribed, isFalse);
        expect(cameras.mayOpen(one), isFalse);
      }
    });

    testCameras('go when their person loses the keys', (tester) async {
      final camera = _Theirs();
      room.add('ann', camera);
      await show(tester, ['ann']);
      expect(cameras.mayOpen(camera), isTrue);
      people = ['me', 'ben'];
      cameras.refresh();
      expect(cameras.all, isEmpty);
      expect(cameras.mayOpen(camera), isFalse);
    });

    testCameras('can be hidden one by one, or all', (tester) async {
      final (ann, ben) = (_Theirs(), _Theirs());
      room
        ..add('ann', ann)
        ..add('ben', ben);
      await show(tester, ['ann', 'ben']);
      cameras.hide('ann');
      expect(signOf('ann'), CameraSign.hidden);
      expect((ann.subscribed, ben.subscribed), (false, true));
      cameras.show('ann');
      expect(ann.subscribed, isTrue);
      cameras.areHidden = true;
      expect((ann.subscribed, ben.subscribed), (false, false));
      cameras
        ..areHidden = false
        ..mayLoad = false;
      expect(signOf('ben'), CameraSign.notLoaded);
      expect((ann.subscribed, ben.subscribed), (false, false));
    });

    testCameras('wait while the voices suffer', (tester) async {
      final (ann, ben) = (_Theirs(), _Theirs());
      room
        ..add('ann', ann)
        ..add('ben', ben);
      await show(tester, ['ann', 'ben']);
      var received = 0;
      bool look(int delay) => cameras.lookAtVoice(
        delay: Duration(milliseconds: delay),
        received: received += 100,
        lost: 0,
      );
      expect(look(20), isFalse);
      expect(look(300), isTrue);
      expect(look(300), isTrue);
      expect(signOf('ann'), CameraSign.paused);
      expect((ann.isResting, ben.isResting), (true, false));
      look(300);
      // Now only a shared screen could still make room.
      expect(look(300), isFalse);
      expect((ann.isResting, ben.isResting), (true, true));
      expect(cameras.mayOpen(ann), isFalse);
    });

    testCameras('say so when the media server holds one back', (tester) async {
      final camera = _Theirs();
      room.add('ann', camera);
      await show(tester, ['ann']);
      cameras.onHeld(camera, isHeld: true);
      expect(signOf('ann'), CameraSign.paused);
      cameras.onHeld(camera, isHeld: false);
      expect(signOf('ann'), CameraSign.checking);
    });

    testCameras('are asked for again on a new connection', (tester) async {
      final camera = _Theirs();
      room.add('ann', camera);
      await show(tester, ['ann']);
      camera.track = null;
      cameras.refresh();
      expect(camera.subscribed, isFalse);
      cameras.askAgain();
      expect(camera.subscribed, isTrue);
    });

    testCameras('are asked for again when the kit has them anew', (
      tester,
    ) async {
      final before = _Theirs(sid: 'TR_1');
      room.add('ann', before);
      await show(tester, ['ann']);
      encryption.working.add(before);
      cameras.refresh();
      expect(signOf('ann'), CameraSign.shown);

      // Nobody looked in between.
      encryption.working.clear();
      final after = _Theirs(sid: 'TR_1');
      room.add('ann', after);
      cameras.refresh();
      expect(after.subscribed, isTrue);
      expect(signOf('ann'), CameraSign.checking);
      encryption.working.add(after);
      cameras.refresh();
      expect(signOf('ann'), CameraSign.shown);
    });
  });

  test('asks for a size that a camera is sent in', () {
    VideoDimensions ask(double width, double height) =>
        sizeToAskFor([Size(width, height)]);
    expect(ask(300, 170), const VideoDimensions(320, 180));
    // Barely larger is still sharp enough.
    expect(ask(390, 220), const VideoDimensions(320, 180));
    expect(ask(480, 270), const VideoDimensions(640, 360));
    expect(ask(1600, 900), const VideoDimensions(1280, 720));
    expect(ask(4000, 2000), const VideoDimensions(3840, 2160));
    // Only as much as fits.
    expect(ask(320, 2000), const VideoDimensions(320, 180));
  });

  test('keeps to the limit of the server', () {
    expect(CameraQuality.high.within(null), CameraQuality.high);
    expect(CameraQuality.high.within(720), CameraQuality.normal);
    expect(CameraQuality.low.within(1080), CameraQuality.low);
    expect(CameraQuality.high.within(180), CameraQuality.low);
  });
}
