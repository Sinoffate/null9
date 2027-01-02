// The library only takes receivers of its own kind, and only a room tells of tracks.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart'
    show MediaStreamTrack, StatsReport;
import 'package:flutter_webrtc/src/native/rtc_rtp_receiver_impl.dart';
import 'package:flutter_webrtc/src/native/rtc_rtp_sender_impl.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/debug_log/debug_log.dart';

import 'fake_library.dart';

class _Room extends Fake implements Room {
  @override
  final events = EventsEmitter<RoomEvent>();
  @override
  EventsListener<RoomEvent> createListener({bool synchronized = false}) =>
      EventsListener(events, synchronized: synchronized);
}

class _Receiver extends Fake implements RTCRtpReceiverNative {
  num decoded = 0;
  num arrived = 0;
  @override
  String get peerConnectionId => 'connection';
  @override
  String get receiverId => 'receiver';
  @override
  Future<List<StatsReport>> getStats() async => [
    StatsReport('1', 'inbound-rtp', 0, {
      'jitterBufferEmittedCount': decoded,
      'packetsReceived': arrived,
    }),
  ];
}

class _Sound extends Fake implements MediaStreamTrack {
  @override
  bool enabled = false;
}

class _OwnSound extends _Sound {
  _OwnSound(this.id);
  @override
  final String id;
  @override
  String get kind => 'audio';
}

class _Sender extends Fake implements RTCRtpSenderNative {
  _Sender(this.track, [this.peerConnectionId = 'connection']);
  @override
  final MediaStreamTrack track;
  @override
  final String peerConnectionId;
  @override
  String get senderId => 'sender of ${track.id}';
}

class _OwnTrack extends Fake implements LocalAudioTrack {
  _OwnTrack(this.mediaStreamTrack) : sender = _Sender(mediaStreamTrack);
  @override
  final MediaStreamTrack mediaStreamTrack;
  @override
  final RTCRtpSenderNative sender;
  @override
  TrackSource get source => TrackSource.microphone;
}

class _OwnPicture extends _OwnSound {
  _OwnPicture(super.id);
  @override
  String get kind => 'video';
}

class _OwnCamera extends Fake implements LocalVideoTrack {
  _OwnCamera(this.mediaStreamTrack, {this.source = TrackSource.camera})
    : sender = _Sender(mediaStreamTrack);
  @override
  final MediaStreamTrack mediaStreamTrack;
  @override
  final RTCRtpSenderNative sender;
  @override
  final TrackSource source;
}

class _CameraPublication extends Fake
    implements LocalTrackPublication<LocalVideoTrack> {
  _CameraPublication(this.track);
  @override
  final LocalVideoTrack track;
}

class _OwnPublication extends Fake
    implements LocalTrackPublication<LocalAudioTrack> {
  _OwnPublication(this.track);
  @override
  final LocalAudioTrack track;
}

class _Track extends Fake implements RemoteAudioTrack {
  _Track(this.receiver);
  @override
  final RTCRtpReceiverNative receiver;
  @override
  final MediaStreamTrack mediaStreamTrack = _Sound();
}

class _Person extends Fake implements RemoteParticipant {
  _Person(this.identity);
  @override
  String identity;
}

class _Me extends Fake implements LocalParticipant {}

class _Picture extends Fake implements RemoteVideoTrack {
  _Picture(this.receiver);
  @override
  TrackType get kind => TrackType.VIDEO;
  @override
  final RTCRtpReceiverNative receiver;
  @override
  final MediaStreamTrack mediaStreamTrack = _Sound();
}

class _Publication extends Fake implements RemoteTrackPublication<RemoteTrack> {
  _Publication(this.track, {this.name = 'microphone', TrackSource? source})
    : source =
          source ??
          (track is RemoteVideoTrack
              ? TrackSource.screenShareVideo
              : TrackSource.microphone);
  @override
  final RemoteTrack track;
  @override
  final String name;
  @override
  final TrackSource source;
  bool isWanted = true;
  @override
  bool get muted => false;
  @override
  Future<void> unsubscribe() async => isWanted = false;
}

Uint8List _key(int byte) => Uint8List(32)..fillRange(0, 32, byte);

void main() {
  final codecs = [
    StatsReport('c1', 'codec', 0, {'mimeType': 'audio/opus'}),
    StatsReport('c2', 'codec', 0, {'mimeType': 'video/AV1'}),
  ];

  test('reads the codec of this track, not another one', () {
    final reports = [
      ...codecs,
      StatsReport('s', 'outbound-rtp', 0, {'codecId': 'c2'}),
    ];
    expect(codecFromReports(reports), 'video/AV1');
  });

  test('reads the codec when the first size of a picture is not sent', () {
    final reports = [
      ...codecs,
      StatsReport('small', 'outbound-rtp', 0, {}),
      StatsReport('large', 'outbound-rtp', 0, {'codecId': 'c2'}),
    ];
    expect(codecFromReports(reports), 'video/AV1');
  });

  test('knows no codec before anything is sent or received', () {
    expect(codecFromReports(codecs), isNull);
    expect(
      codecFromReports([...codecs, StatsReport('s', 'inbound-rtp', 0, {})]),
      isNull,
    );
  });

  test('gives a share more data at higher frame rates, within limits', () {
    expect(shareBitrate(5), 4000000);
    expect(shareBitrate(30), 8000000);
    expect(shareBitrate(60), 16000000);
    expect(shareBitrate(500), 40000000);
  });

  testWidgets('overwrites every key before it lets go of the library', (
    tester,
  ) async {
    const library = MethodChannel('FlutterWebRTC.Method');
    final calls = <String>[];
    var isBroken = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(library, (
      call,
    ) async {
      if (call.method == 'keyProviderSetKey') {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      calls.add(call.method);
      return switch (call.method) {
        'frameCryptorFactoryCreateKeyProvider' => {'keyProviderId': 'one'},
        'keyProviderSetKey' => {'result': !isBroken},
        _ => null,
      };
    });
    final encryption = await CallEncryption.withKeyForEach('p0');
    var ended = 0;
    encryption
      ..onSendingFailed = (() => ended++)
      ..keys!.load(0, {for (var i = 0; i < 10; i++) 'p$i': Uint8List(32)});
    await tester.pump(const Duration(seconds: 2));
    calls.clear();
    // Failing now must not end the next call.
    isBroken = true;
    final closing = encryption.dispose();
    await tester.pump(const Duration(seconds: 2));
    await closing;
    expect(calls, contains('keyProviderSetKey'));
    expect(calls.last, 'keyProviderDispose');
    expect(calls.where((call) => call == 'keyProviderDispose'), hasLength(1));
    expect(ended, 0);
  });

  group('a receiver', () {
    late FakeLibrary library;
    late CallEncryption encryption;
    late _Room room;
    late _Receiver receiver;
    var ended = 0;

    /// Runs a test on a clock that only moves when told to.
    void testReceiver(
      String name,
      Future<void> Function(WidgetTester) body, {
      bool hasSounds = false,
    }) => testWidgets(name, (tester) async {
      library = FakeLibrary(tester);
      ended = 0;
      room = _Room();
      receiver = _Receiver();
      encryption = await CallEncryption.withKeyForEach('me');
      encryption
        ..readCodec = ((_) async => 'audio/opus')
        ..onSendingFailed = () => ended++;
      await encryption.setup(room);
      encryption.keys!.load(3, {
        'me': _key(1),
        'ann': _key(2),
        'ben': _key(3),
        if (hasSounds) ...{
          soundKeyOf('me'): _key(11),
          soundKeyOf('ann'): _key(12),
          cameraKeyOf('me'): _key(21),
          cameraKeyOf('ann'): _key(22),
        },
      });
      await encryption.decrypt(receiver);
      await body(tester);
      // Its last part waits for the real clock, which this test does not have.
      unawaited(encryption.dispose());
      await tester.pump(const Duration(seconds: 1));
    });

    Future<_Publication> start(
      WidgetTester tester,
      String person, {
      bool isPicture = false,
      String name = 'microphone',
      TrackSource? source,
    }) async {
      final publication = _Publication(
        isPicture ? _Picture(receiver) : _Track(receiver),
        name: name,
        source: source,
      );
      room.events.emit(
        TrackSubscribedEvent(
          participant: _Person(person),
          publication: publication,
          track: publication.track,
        ),
      );
      await tester.pump();
      return publication;
    }

    Future<void> stop(
      WidgetTester tester,
      _Publication publication,
      String person,
    ) async {
      room.events.emit(
        TrackUnsubscribedEvent(
          participant: _Person(person),
          publication: publication,
          track: publication.track,
        ),
      );
      await tester.pump();
    }

    testReceiver('has no keys before we know whose it is', (tester) async {
      await tester.pump();
      expect(library.keys, {('me', 3): _key(1)});
      await start(tester, 'ann');
      expect(library.keys, {('me', 3): _key(1), ('receiver', 3): _key(2)});
    });

    testReceiver('opens for the next person only with their keys', (
      tester,
    ) async {
      final first = await start(tester, 'ann');
      await library.report('ok');
      expect(encryption.isWorkingOn(first), isTrue);

      await stop(tester, first, 'ann');
      expect(encryption.isWorkingOn(first), isFalse);
      expect(library.keys[('receiver', 3)], isNot(_key(2)));

      // Without a sound from them, the library reports nothing new.
      final next = await start(tester, 'ben');
      expect(library.keys[('receiver', 3)], _key(3));
      await tester.pump(const Duration(seconds: 10));
      expect(encryption.isWorkingOn(next), isFalse);

      receiver.decoded += 480;
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(encryption.isWorkingOn(next), isTrue);
      expect(encryption.isWorkingOn(first), isFalse);
    });

    testReceiver('never opens a picture with a key of the call', (
      tester,
    ) async {
      for (final sender in ['ann', 'ann:share']) {
        final share = await start(tester, sender, isPicture: true);
        expect(library.keys, {('me', 3): _key(1)});
        await library.report('ok');
        expect(encryption.isWorkingOn(share), isFalse);
      }
    });

    testReceiver('leaves no key behind for a picture without its own', (
      tester,
    ) async {
      await start(tester, 'ann');
      final picture = await start(tester, 'ben', isPicture: true);
      final key = library.keys[('receiver', 3)];
      expect([_key(2), _key(3)], isNot(contains(key)));
      await tester.pump(const Duration(seconds: 1));
      receiver.decoded += 480;
      await library.report('ok');
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(picture), isFalse);
    });

    testReceiver('remembers whose keys a track uses', (tester) async {
      final track = await start(tester, 'ann');
      expect(encryption.ownerOf(track), 'ann');
      await stop(tester, track, 'ann');
      expect(encryption.ownerOf(track), isNull);
    });

    testReceiver('closes the earlier track when it gets another one', (
      tester,
    ) async {
      final first = await start(tester, 'ann');
      await library.report('ok');
      first.track.mediaStreamTrack.enabled = true;
      var changes = 0;
      encryption.onChanged = () => changes++;

      // Nobody says that the first one has ended.
      final next = await start(tester, 'ben');
      expect(encryption.isWorkingOn(first), isFalse);
      expect(first.track.mediaStreamTrack.enabled, isFalse);
      expect(changes, 1);

      await tester.pump(const Duration(seconds: 1));
      receiver.decoded += 480;
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(next), isTrue);
      expect(encryption.isWorkingOn(first), isFalse);

      // Hearing of it late does not disturb the one that is there now.
      await stop(tester, first, 'ann');
      expect(encryption.isWorkingOn(next), isTrue);
      expect(library.keys[('receiver', 3)], _key(3));
    });

    testReceiver('closes its track when the connection is rebuilt', (
      tester,
    ) async {
      final lost = await start(tester, 'ann');
      await library.report('ok');
      await encryption.decrypt(receiver);
      expect(encryption.isWorkingOn(lost), isFalse);
      // The old decryption may still say something.
      await library.report('decryptionFailed');
      await library.report('ok');
      expect(encryption.isWorkingOn(lost), isFalse);

      final back = await start(tester, 'ann');
      await library.report('ok', from: 2);
      expect(encryption.isWorkingOn(back), isTrue);
    });

    testReceiver('forgets a person who left while it was being checked', (
      tester,
    ) async {
      final first = await start(tester, 'ann');
      await library.report('ok');
      await stop(tester, first, 'ann');
      final next = await start(tester, 'ben');
      await tester.pump(const Duration(seconds: 1));
      await stop(tester, next, 'ben');
      receiver.decoded += 480;
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(next), isFalse);
    });

    /// Lets us see what Ann shares, whose voice in the call has another key.
    MediaKeys watchAnn({String sender = 'ann'}) => encryption.receiveWith(
      'watch:g',
      sender: sender,
      source: TrackSource.screenShareVideo,
    )..load(3, {'watch:g': _key(7)});

    testReceiver('gives a named track its own key, and nothing else', (
      tester,
    ) async {
      watchAnn();
      final share = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'watch:g',
      );
      expect(library.keys[('receiver', 3)], _key(7));
      expect(encryption.ownerOf(share), 'watch:g');
      await library.report('ok');
      expect(encryption.isWorkingOn(share), isTrue);
      encryption.stopReceiving('watch:g');
      expect(encryption.isWorkingOn(share), isFalse);
      // Its keys come with the track, so it has to arrive again for the next ones.
      expect(share.isWanted, isFalse);
      await tester.pump();
      expect(library.keys[('receiver', 3)], isNot(_key(7)));
    });

    testReceiver('tells at once of everything that it closes', (tester) async {
      final closed = <Track>[];
      encryption.onClosed = closed.add;
      Future<_Publication> share() async {
        encryption.stopReceiving('watch:g');
        watchAnn();
        final share = await start(
          tester,
          'ann',
          isPicture: true,
          name: 'watch:g',
        );
        closed.clear();
        return share;
      }

      // The app wants it no more, such as when its group is over.
      var last = await share();
      encryption.stopReceiving('watch:g');
      expect(closed, contains(last.track));
      // The media server takes it away.
      last = await share();
      await stop(tester, last, 'ann');
      expect(closed, contains(last.track));
      // Its receiver carries something else, before that gets its keys.
      last = await share();
      await start(tester, 'ben');
      expect(closed, [last.track]);
      // The connection ends.
      last = await share();
      encryption.stopAttaching();
      expect(closed, [last.track]);
      // Those that waited for their new keys give up.
      await tester.pump(const Duration(seconds: 1));
    });

    testReceiver('plays a share again after H.265 went off in it', (
      tester,
    ) async {
      addTearDown(() => ShareFormat.h265Played.value = false);
      ShareFormat.h265Played.value = true;
      encryption.readCodec = (track) async => 'video/H265';
      watchAnn();
      Future<_Publication> share() =>
          start(tester, 'ann', isPicture: true, name: 'watch:g');
      final first = await share();
      await library.report('ok');
      await encryption.checkCodecsAgain([first]);
      expect(encryption.isWorkingOn(first), isTrue);

      // The share asks again at once, which takes its keys away.
      ShareFormat.h265Played.value = false;
      encryption.stopReceiving('watch:g');
      // Another track arrives.
      await encryption.checkCodecsAgain([first]);
      expect(encryption.isWorkingOn(first), isFalse);
      expect(first.isWanted, isFalse);

      encryption.readCodec = (_) async => 'video/H264';
      watchAnn();
      final next = await share();
      // The receiver has to be seen working with the new keys first.
      receiver.decoded += 1;
      await library.report('ok');
      await tester.pump(const Duration(seconds: 1));
      receiver.decoded += 1;
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(next), isTrue);
    });

    testReceiver('takes AV1 for a share, and never for a camera', (
      tester,
    ) async {
      encryption.readCodec = (_) async => 'video/AV1';
      watchAnn();
      final share = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'watch:g',
      );
      await library.report('ok');
      expect(encryption.isWorkingOn(share), isTrue);

      await stop(tester, share, 'ann');
      final camera = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'camera',
        source: TrackSource.camera,
      );
      expect(library.keys[('receiver', 3)], _key(22));
      receiver.decoded += 1;
      await library.report('ok');
      await tester.pump(const Duration(seconds: 1));
      receiver.decoded += 1;
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(camera), isFalse);
      // It is the format that keeps it closed.
      encryption.readCodec = (_) async => 'video/VP8';
      final other = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'camera',
        source: TrackSource.camera,
      );
      await tester.pump(const Duration(seconds: 1));
      receiver.decoded += 1;
      await tester.pump(const Duration(seconds: 1));
      expect(encryption.isWorkingOn(other), isTrue);
    }, hasSounds: true);

    testReceiver('gives up a share only after a long stall', (tester) async {
      watchAnn();
      final share = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'watch:g',
      );
      await library.report('ok');
      final told = <bool>[];
      final noted = <String>[];
      debugLog.onAdd = (entry) => noted.add(entry.write(DateTime(2027)));
      addTearDown(() => debugLog.onAdd = null);
      encryption.onUnreadable = (_, _, {required hasPlayed}) =>
          told.add(hasPlayed);
      Future<void> check({required bool isDecoded}) async {
        receiver.arrived += 100;
        if (isDecoded) receiver.decoded += 60;
        await encryption.checkReadable([share]);
      }

      await check(isDecoded: true);
      for (var i = 0; i < 3; i++) {
        await check(isDecoded: false);
      }
      expect(encryption.isWorkingOn(share), isFalse);
      await check(isDecoded: true);
      expect(encryption.isWorkingOn(share), isTrue);
      expect(told, isEmpty);
      for (var i = 0; i < 6; i++) {
        await check(isDecoded: false);
      }
      expect(told, [true]);
      // The short one, and then the start and the end of the long one.
      expect(noted, [
        endsWith('given_up=no packetsReceived=200\n'),
        endsWith('given_up=no packetsReceived=600\n'),
        endsWith('given_up=yes packetsReceived=900\n'),
      ]);
    }, hasSounds: true);

    testReceiver(
      'a receiver that may get AV1 holds no key but that of a share',
      (tester) async {
        Future<_Publication> camera() => start(
          tester,
          'ann',
          isPicture: true,
          name: 'camera',
          source: TrackSource.camera,
        );
        watchAnn();
        final first = await camera();
        await library.report('ok');
        expect(library.keys[('receiver', 3)], _key(22));
        expect(encryption.isWorkingOn(first), isTrue);

        // The server now offers a share where the camera was.
        await encryption.setNewer(receiver, true);
        expect(library.keys[('receiver', 3)], isNot(_key(22)));
        expect(encryption.isWorkingOn(first), isFalse);

        // It lied, and sends a camera or a voice there.
        await camera();
        await start(tester, 'ann');
        expect(
          library.keys[('receiver', 3)],
          isNot(anyOf([equals(_key(22)), equals(_key(2))])),
        );

        await start(tester, 'ann', isPicture: true, name: 'watch:g');
        expect(library.keys[('receiver', 3)], _key(7));
        // The next offer still has the share.
        await encryption.setNewer(receiver, true);
        expect(library.keys[('receiver', 3)], _key(7));

        await encryption.setNewer(receiver, false);
        await camera();
        // The keys of the share go first.
        await tester.pump();
        expect(library.keys[('receiver', 3)], _key(22));
      },
      hasSounds: true,
    );

    testReceiver('gives a whisper its own key, but only as a voice', (
      tester,
    ) async {
      encryption
          .receiveWith(
            'whisper:g',
            sender: 'ann',
            source: TrackSource.microphone,
          )
          .load(3, {'whisper:g': _key(7)});
      expect(encryption.isReceiving('whisper:g', sender: 'ann'), isTrue);
      expect(encryption.isReceiving('whisper:g', sender: 'ben'), isFalse);
      await start(tester, 'ben', name: 'whisper:g');
      expect(library.keys[('receiver', 3)], isNull);
      final whisper = await start(tester, 'ann', name: 'whisper:g');
      expect(library.keys[('receiver', 3)], _key(7));
      expect(encryption.ownerOf(whisper), 'whisper:g');
    });

    testReceiver('opens sounds from a soundboard only with their own key', (
      tester,
    ) async {
      final sound = await start(tester, 'ann', name: 'sound');
      expect(library.keys[('receiver', 3)], _key(12));
      expect(encryption.ownerOf(sound), soundKeyOf('ann'));
      expect(personOfKey(encryption.ownerOf(sound)!), 'ann');
      await library.report('ok');
      expect(encryption.isWorkingOn(sound), isTrue);
      // Whatever the server calls it, the voice only opens with the key for the voice.
      await stop(tester, sound, 'ann');
      for (final name in ['microphone', 'sounds', soundKeyOf('ann')]) {
        await start(tester, 'ann', name: name);
        expect(library.keys[('receiver', 3)], _key(2));
      }
    }, hasSounds: true);

    testReceiver('sends sounds with another key than the voice', (
      tester,
    ) async {
      final voice = _OwnTrack(_OwnSound('voice'));
      final sound = _OwnTrack(_OwnSound('sound'));
      encryption.useForSounds(sound);
      for (final track in [voice, sound]) {
        await encryption.encrypt(track.sender, track.mediaStreamTrack);
      }
      expect(library.names, ['receiver', 'me', 'sound:me']);
      expect(library.keys[('me', 3)], _key(1));
      expect(library.keys[('sound:me', 3)], _key(11));

      final sent = [_OwnPublication(voice), _OwnPublication(sound)];
      for (final (index, publication) in sent.indexed) {
        room.events.emit(
          LocalTrackPublishedEvent(
            participant: _Me(),
            publication: publication,
          ),
        );
        await tester.pump();
        await library.report('ok', from: index + 2);
        expect(encryption.isWorkingOn(publication), isTrue);
      }
      // In another network, nothing leaves until we know which keys are in use.
      final heard = await start(tester, 'ann');
      await library.report('ok');
      expect(encryption.isWorkingOn(heard), isTrue);
      encryption.isHeld = true;
      for (final publication in sent) {
        expect(encryption.isWorkingOn(publication), isFalse);
      }
      expect(encryption.isWorkingOn(heard), isTrue);
      encryption.isHeld = false;
      for (final publication in sent) {
        expect(encryption.isWorkingOn(publication), isTrue);
      }
      // It has the wrong key for a voice.
      encryption.forgetTrack(sound);
      expect(encryption.isWorkingOn(sent.last), isFalse);
      expect(encryption.isWorkingOn(sent.first), isTrue);
    }, hasSounds: true);

    testReceiver('opens a camera only with the key for the camera', (
      tester,
    ) async {
      final camera = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'camera',
        source: TrackSource.camera,
      );
      expect(library.keys[('receiver', 3)], _key(22));
      expect(encryption.ownerOf(camera), cameraKeyOf('ann'));
      await library.report('ok');
      expect(encryption.isWorkingOn(camera), isTrue);
      await stop(tester, camera, 'ann');
      expect(library.keys[('receiver', 3)], isNot(_key(22)));
    }, hasSounds: true);

    testReceiver('gives no key to a camera under another name or source', (
      tester,
    ) async {
      for (final (name, source, isPicture) in [
        ('camera', TrackSource.screenShareVideo, true),
        ('camera', TrackSource.microphone, false),
        ('camera', TrackSource.camera, false),
        ('microphone', TrackSource.camera, false),
        ('microphone', TrackSource.camera, true),
        ('cameras', TrackSource.camera, true),
        ('sound', TrackSource.camera, true),
        ('sound', TrackSource.camera, false),
        (cameraKeyOf('ann'), TrackSource.camera, true),
      ]) {
        final track = await start(
          tester,
          'ann',
          isPicture: isPicture,
          name: name,
          source: source,
        );
        expect(library.keys[('receiver', 3)], isNull, reason: '$name $source');
        await library.report('ok');
        expect(encryption.isWorkingOn(track), isFalse);
      }
    }, hasSounds: true);

    testReceiver('sends a camera with its own key, after a slot without one', (
      tester,
    ) async {
      final camera = _OwnCamera(_OwnPicture('camera'));
      var failures = 0;
      encryption.useForCamera(camera, onFailed: () => failures++);
      await encryption.encrypt(camera.sender, camera.mediaStreamTrack);
      expect(library.names, ['receiver', 'camera:me']);
      expect(library.keys[('camera:me', 3)], _key(21));
      final publication = _CameraPublication(camera);
      room.events.emit(
        LocalTrackPublishedEvent(participant: _Me(), publication: publication),
      );
      await tester.pump();
      expect(encryption.isWorkingOn(publication), isFalse);
      await library.report('ok', from: 2);
      expect(encryption.isWorkingOn(publication), isTrue);
      // The call goes on without a camera that can't be encrypted.
      await library.report('internalError', from: 2);
      expect(encryption.isWorkingOn(publication), isFalse);
      expect((failures, ended), (1, 0));
    }, hasSounds: true);

    testReceiver('never has two encryptors with the key of one camera', (
      tester,
    ) async {
      final camera = _OwnCamera(_OwnPicture('camera'));
      encryption.useForCamera(camera, onFailed: () {});
      await encryption.encrypt(camera.sender, camera.mediaStreamTrack);
      // As the kit would do for a backup codec.
      await expectLater(
        encryption.encrypt(camera.sender, camera.mediaStreamTrack),
        throwsStateError,
      );
      // A connection that is built again gets a new one.
      await encryption.encrypt(
        _Sender(camera.mediaStreamTrack, 'next connection'),
        camera.mediaStreamTrack,
      );
      expect(library.names, ['receiver', 'camera:me', 'camera:me']);
    }, hasSounds: true);

    testReceiver('never sends another picture with a key of the call', (
      tester,
    ) async {
      final unknown = _OwnCamera(_OwnPicture('unknown'));
      await expectLater(
        encryption.encrypt(unknown.sender, unknown.mediaStreamTrack),
        throwsStateError,
      );
      final screen = _OwnCamera(
        _OwnPicture('screen'),
        source: TrackSource.screenShareVideo,
      );
      expect(
        () => encryption.useForCamera(screen, onFailed: () {}),
        throwsArgumentError,
      );
    }, hasSounds: true);

    testReceiver('gives a share part the key of its group', (tester) async {
      watchAnn(sender: 'ann:share');
      await start(tester, 'ann:share', isPicture: true, name: 'watch:g');
      expect(library.keys[('receiver', 3)], _key(7));
    });

    testReceiver('never opens a named track that is not what we asked for', (
      tester,
    ) async {
      watchAnn();
      for (final (person, name, isPicture) in [
        ('ben', 'watch:g', true),
        ('ann', 'watch:other', true),
        ('ann', 'whisper:g', false),
        // A voice in the place of a picture.
        ('ann', 'watch:g', false),
      ]) {
        final track = await start(
          tester,
          person,
          name: name,
          isPicture: isPicture,
        );
        expect(library.keys[('receiver', 3)], isNull);
        await library.report('ok');
        expect(encryption.isWorkingOn(track), isFalse);
      }
    });

    testReceiver('has only one kind of key when it changes over', (
      tester,
    ) async {
      final keys = watchAnn();
      final share = await start(
        tester,
        'ann',
        isPicture: true,
        name: 'watch:g',
      );
      await stop(tester, share, 'ann');
      await start(tester, 'ben');
      expect(library.keys[('receiver', 3)], _key(3));
      // The share goes on elsewhere, or ends. Neither touches this receiver.
      keys.load(4, {'watch:g': _key(8)});
      await tester.pump();
      expect(library.keys[('receiver', 4)], isNull);
      unawaited(keys.clear());
      await tester.pump();
      expect(library.keys[('receiver', 3)], _key(3));
      await start(tester, 'ann', isPicture: true, name: 'watch:gone');
      expect(library.keys[('receiver', 3)], isNot(_key(3)));
    });

    testReceiver('only pauses while a key is missing', (tester) async {
      final track = await start(tester, 'ann');
      await library.report('missingKey');
      expect(encryption.isWorkingOn(track), isFalse);
      await library.report('ok');
      expect(encryption.isWorkingOn(track), isTrue);
      await library.report('missingKey');
      expect(encryption.isWorkingOn(track), isFalse);
      await library.report('ok');
      expect(encryption.isWorkingOn(track), isTrue);
      expect(ended, 0);
    });
  });
}
