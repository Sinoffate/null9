// Only a room tells of tracks, and the kit makes them itself.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:collection';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';
import 'package:livekit_client/src/proto/livekit_models.pb.dart' as models;
import 'package:null9/call/call_encryption.dart';
import 'package:null9/call/media_keys.dart';
import 'package:null9/call/received_shares.dart';
import 'package:null9/call/watch_agreement.dart';

class _MediaTrack extends Fake implements rtc.MediaStreamTrack {}

class _Picture extends Fake implements RemoteVideoTrack {
  @override
  final rtc.MediaStreamTrack mediaStreamTrack = _MediaTrack();
}

/// The kit's own, so that two of them are equal whenever the kit says so.
class _Publication extends RemoteTrackPublication<RemoteVideoTrack> {
  _Publication(RemoteParticipant participant)
    : super(
        participant: participant,
        info: models.TrackInfo(
          sid: 'TR_1',
          name: 'watch:g',
          type: models.TrackType.VIDEO,
          source: models.TrackSource.SCREEN_SHARE,
          encryption: models.Encryption_Type.GCM,
        ),
      );

  int asked = 0;
  @override
  RemoteVideoTrack? track;
  @override
  bool get subscribed => track != null;
  @override
  Future<void> subscribe() async => asked++;
  @override
  Future<void> unsubscribe() async => track = null;
}

class _Sharer extends Fake implements RemoteParticipant {
  late final publication = _Publication(this);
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

  @override
  void Function(TrackPublication publication, String? codec)? onUnreadable;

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
  bool get mayReceive => true;
  @override
  bool get isHeardInCall => false;
  @override
  double get volume => 1;
}

void main() {
  late _Room room;
  late _Encryption encryption;
  late ReceivedShares shares;
  late _Watch watch;

  setUp(() {
    room = _Room();
    encryption = _Encryption();
    shares = ReceivedShares(room, encryption);
    watch = _Watch();
  });

  /// The person who shares, as a new connection finds them.
  _Publication arrive() {
    final sharer = _Sharer();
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
}
