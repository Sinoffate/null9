// Only a room tells of tracks, and the kit makes them itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:collection';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as models;
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/picture_sizes.dart';
import 'package:null9/call/received_shares.dart';
import 'package:null9/call/watch_agreement.dart';

import 'fake_keep_library.dart';

class _MediaTrack extends Fake implements rtc.MediaStreamTrack {
  @override
  String get id => 'picture';
}

/// Says how many pictures have arrived.
class _Counter extends Fake implements rtc.RTCRtpReceiver {
  int frames = 0;
  @override
  Future<List<rtc.StatsReport>> getStats() async => [
    rtc.StatsReport('i', 'inbound-rtp', 0, {'framesReceived': frames}),
  ];
}

class _Picture extends Fake implements RemoteVideoTrack {
  @override
  final rtc.MediaStreamTrack mediaStreamTrack = _MediaTrack();
  @override
  final _Counter receiver = _Counter();
}

/// The kit's own, so that two of them are equal whenever the kit says so.
class _Publication extends RemoteTrackPublication<RemoteVideoTrack> {
  _Publication(RemoteParticipant participant, {bool inTwoSizes = false})
    : super(
        participant: participant,
        info: models.TrackInfo(
          sid: 'TR_1',
          name: 'watch:g',
          type: models.TrackType.VIDEO,
          source: models.TrackSource.SCREEN_SHARE,
          encryption: models.Encryption_Type.GCM,
          // The kit still goes by this.
          // ignore: deprecated_member_use
          simulcast: inTwoSizes,
          width: 1920,
          height: 1080,
        ),
      );

  @override
  bool muted = false;

  int asked = 0;
  @override
  RemoteVideoTrack? track;
  @override
  bool get subscribed => track != null;
  @override
  Future<void> subscribe() async => asked++;
  @override
  Future<void> unsubscribe() async => track = null;

  /// The size that the media server was last asked for.
  VideoQuality? size;
  @override
  Future<void> setVideoQuality(VideoQuality newValue) async => size = newValue;

  /// Whether the media server was last told to send it.
  bool? isComing;
  @override
  Future<void> enable() async => isComing = true;
  @override
  Future<void> disable() async => isComing = false;
}

class _Sharer extends Fake implements RemoteParticipant {
  _Sharer({this.inTwoSizes = false});
  final bool inTwoSizes;
  late final publication = _Publication(this, inTwoSizes: inTwoSizes);
  @override
  Map<String, RemoteTrackPublication> get trackPublications => {
    publication.sid: publication,
  };
}

class _Room extends Fake implements Room {
  final people = <String, RemoteParticipant>{};
  @override
  UnmodifiableMapView<String, RemoteParticipant> get remoteParticipants =>
      UnmodifiableMapView(people);
  @override
  Participant? getParticipantByIdentity(String identity) => people[identity];
}

class _Keys extends Fake implements MediaKeys {}

/// Like the real one, it goes by the track and not by the publication.
class _Encryption extends Fake implements CallEncryption {
  final opened = <String>[];
  final working = <Track>{};

  /// The name of the keys that everything is opened with.
  String owner = 'watch:g';
  @override
  String? ownerOf(TrackPublication publication) => owner;
  @override
  void Function(Track track)? onClosed;
  @override
  void Function(
    TrackPublication publication,
    String? codec, {
    required bool hasPlayed,
  })?
  onUnreadable;

  @override
  MediaKeys receiveWith(
    String name, {
    required String sender,
    required TrackSource source,
  }) {
    opened.add(name);
    return _Keys();
  }

  @override
  bool isReceiving(String name, {String? sender}) => opened.contains(name);
  @override
  void stopReceiving(String name) => opened.remove(name);
  @override
  bool isWorkingOn(TrackPublication publication) =>
      working.contains(publication.track);
}

class _Group extends Fake implements WatchGroup {
  int given = 0;
  @override
  String nameOf(WatchTrack track) => '${track.prefix}g';
  @override
  void giveKeysTo(
    MediaKeys? keys,
    WatchTrack track, {
    bool withSound = false,
  }) => given++;
}

class _Device extends Fake implements WatchDevice {
  @override
  String get identity => 'ben:1';
}

class _Watch extends Fake implements Watch {
  @override
  final _Group group = _Group();
  @override
  final WatchDevice sharer = _Device();
  @override
  bool isPictureClosed = false;
  @override
  bool mayReceive = true;
  @override
  bool isKept = false;
  @override
  bool get isHeardInCall => false;
  @override
  double get volume => 1;
  @override
  bool isResting = false;
  @override
  bool mustSave = false;
  @override
  PictureChoice choice = PictureChoice.automatic;
  @override
  Size? shownSize;
}

void main() {
  late _Room room;
  late _Encryption encryption;
  late ReceivedShares shares;
  late _Watch watch;
  late FakeKeepLibrary library;

  setUp(() {
    library = FakeKeepLibrary();
    room = _Room();
    encryption = _Encryption();
    shares = ReceivedShares(room, encryption, keepLibrary: library);
    watch = _Watch();
  });

  /// The person who shares, as a new connection finds them.
  _Publication arrive({bool inTwoSizes = false}) {
    final sharer = _Sharer(inTwoSizes: inTwoSizes);
    room.people['ben:1'] = sharer;
    return sharer.publication;
  }

  test('a share is asked for once', () {
    final share = arrive();
    shares.update([watch]);
    shares.update([watch]);
    expect(share.asked, 1);
  });

  test('a closed picture is not received, and opens with new keys', () {
    final share = arrive();
    shares.update([watch]);
    final first = share.track = _Picture();
    encryption.working.add(first);
    expect(shares.trackOf(watch), first);

    watch.isPictureClosed = true;
    shares.update([watch]);
    expect(share.subscribed, isFalse);
    expect(shares.trackOf(watch), isNull);
    expect(encryption.opened, isEmpty);
    // The media server may send it all the same.
    share.track = _Picture();
    shares.update([watch]);
    expect(share.subscribed, isFalse);
    expect(share.asked, 1);

    watch.isPictureClosed = false;
    shares.update([watch]);
    expect(share.asked, 2);
    expect(encryption.opened, ['watch:g']);
    expect(watch.group.given, 2);
  });

  test('a picture comes as large as it is shown', () {
    final share = arrive(inTwoSizes: true);
    shares.update([watch]);
    expect(shares.hasTwoSizes(watch), isFalse, reason: 'it is not there yet');
    share.track = _Picture();
    watch.shownSize = const Size(800, 2000);
    shares.update([watch]);
    expect(shares.hasTwoSizes(watch), isTrue);
    expect(share.size, VideoQuality.LOW, reason: 'it has only 450 lines there');
    expect(shares.canGoLight(watch), isFalse, reason: 'it is light already');
    watch.choice = PictureChoice.sharp;
    shares.applySizes();
    expect(share.size, VideoQuality.HIGH);
    expect(shares.canGoLight(watch), isFalse, reason: 'the viewer chose that');
    shares.stop();
  });

  test('a share in one size is asked for as it is', () {
    final share = arrive();
    shares.update([watch]);
    share.track = _Picture();
    watch.choice = PictureChoice.light;
    shares.update([watch]);
    expect(shares.hasTwoSizes(watch), isFalse);
    expect(share.size, isNull);
  });

  test('it asks for the other size when the pictures stop', () async {
    final share = arrive(inTwoSizes: true);
    shares.update([watch]);
    final picture = share.track = _Picture();
    shares.update([watch]);
    expect(share.size, VideoQuality.HIGH);
    expect(shares.canGoLight(watch), isTrue);
    Future<void> pass({required int frames}) async {
      picture.receiver.frames += frames;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }

    for (var i = 0; i < 3; i++) {
      await pass(frames: 30);
    }
    expect(share.size, VideoQuality.HIGH);
    for (var i = 0; i < 3; i++) {
      await pass(frames: 0);
    }
    expect(share.size, VideoQuality.LOW);
    shares.stop();
  });

  test('a share that nobody sees does not come in', () {
    final share = arrive();
    watch.isResting = true;
    shares.update([watch]);
    expect(share.isComing, isNull, reason: 'the kit knows no picture yet');
    final picture = share.track = _Picture();
    encryption.working.add(picture);
    shares.update([watch]);
    expect(share.isComing, isFalse);
    // It stays ours, so that it is there again at once.
    expect(shares.trackOf(watch), picture);
    watch.isResting = false;
    shares.update([watch]);
    expect(share.isComing, isTrue);
    expect((share.asked, watch.group.given), (1, 1));
  });

  test('a share comes back after the connection was rebuilt', () {
    final before = arrive();
    shares.update([watch]);
    before.track = _Picture();
    encryption.working.add(before.track!);
    expect(shares.trackOf(watch), before.track);

    // The kit lets go of everyone, and then finds them again under the same ids.
    room.people.clear();
    before.track = null;
    shares.update([watch]);
    expect(shares.trackOf(watch), isNull);
    final after = arrive();
    expect(after, before, reason: 'the kit compares only the ids');
    shares.update([watch]);
    expect(after.asked, 1);
    expect(shares.publications.single, same(after));

    // Only its own encryption opens it.
    final picture = after.track = _Picture();
    shares.update([watch]);
    expect(shares.trackOf(watch), isNull);
    encryption.working.add(picture);
    expect(shares.trackOf(watch), picture);
    // The keys are still those from before, and were given out once.
    expect(encryption.opened, ['watch:g']);
    expect(watch.group.given, 1);
  });

  group('the last seconds of a share', () {
    _Publication? paused;

    /// A share that is shown.
    _Picture show() {
      final share = paused = arrive();
      shares.update([watch]);
      final picture = share.track = _Picture();
      encryption.working.add(picture);
      shares.show();
      return picture;
    }

    test('are kept only when asked', () {
      show();
      expect(library.news, isEmpty);
      watch.isKept = true;
      shares.show();
      expect(library.news, ['take 1 picture']);
      expect(shares.keptOf(watch), isNotNull);
      shares.update(const []);
    });

    // Each of these has to empty the buffer before it returns.
    for (final (why, end) in <(String, void Function(_Picture))>[
      ('the person stops watching', (_) => shares.update(const [])),
      (
        'they may not see it any more',
        (_) {
          watch.mayReceive = false;
          shares.update([watch]);
        },
      ),
      (
        'its decryption fails',
        (picture) {
          encryption.working.remove(picture);
          shares.show();
        },
      ),
      ('its track is closed', (picture) => encryption.onClosed!(picture)),
      (
        'it has the keys of something else',
        (_) {
          encryption.owner = 'ben:1';
          shares.show();
        },
      ),
      (
        'the sharer pauses it',
        (_) {
          paused!.muted = true;
          shares.show();
        },
      ),
      (
        'nobody wants them',
        (_) {
          watch.isKept = false;
          shares.show();
        },
      ),
    ]) {
      test('are gone when $why', () {
        watch.isKept = true;
        final picture = show();
        expect(library.news, ['take 1 picture']);
        end(picture);
        expect(library.news, ['stop 1', 'forget 1']);
        expect(shares.keptOf(watch), isNull);
      });
    }

    test('are never kept of what has other keys', () {
      watch.isKept = true;
      encryption.owner = 'ben:1';
      show();
      expect(library.news, isEmpty);
    });
  });
}
