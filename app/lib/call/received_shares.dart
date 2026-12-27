import 'dart:async';

import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'incoming_tracks.dart';
import 'share_connection.dart';
import 'watch_agreement.dart';

/// Receives shares.
abstract interface class ShareReceiver {
  /// Receives these shares, and no others. Call this whenever their keys have changed.
  void update(Iterable<Watch> watches);

  /// The picture of a share, once it can be shown.
  VideoTrack? trackOf(Watch watch);
}

/// A connection that only receives shares.
abstract interface class ShareConnection implements ShareReceiver {
  Future<void> close();
}

/// The shares that come in over one connection to a media server. Nothing else is asked
/// for: not a share that nobody opened, and not the voices.
class ReceivedShares implements ShareReceiver {
  ReceivedShares(this._room, this._encryption);

  final Room _room;
  final CallEncryption _encryption;
  final _open = <Watch, _Received>{};

  /// Call this also when the media server has something else.
  @override
  void update(Iterable<Watch> watches) {
    final wanted = {
      for (final watch in watches)
        if (watch.mayReceive) watch,
    };
    for (final MapEntry(key: watch, value: received)
        in _open.entries.toList()) {
      if (wanted.contains(watch) && received.group == watch.group) continue;
      _open.remove(watch);
      _encryption.stopReceiving(received.group.keyName);
    }
    for (final watch in wanted) {
      final group = watch.group!;
      final found = _find(group.keyName, watch.sharer!.identity);
      if (found == null) continue;
      final (person, publication) = found;
      final before = _open[watch];
      final hasKeys =
          before != null &&
          before.sender == person &&
          _encryption.isReceiving(group.keyName);
      if (hasKeys && before.publication == publication) continue;
      if (!hasKeys && publication.subscribed) {
        // It is on its way out from before. This runs again once it has gone.
        publication.unsubscribe().ignore();
        continue;
      }
      if (!hasKeys) {
        // It gets its keys when it arrives, so they have to be there first.
        group.giveKeysTo(
          _encryption.receiveWith(
            group.keyName,
            sender: person,
            source: TrackSource.screenShareVideo,
          ),
        );
      }
      _open[watch] = _Received(group, person, publication);
      unawaited(publication.subscribe());
    }
    // It can arrive after we no longer want it.
    final kept = {...publications};
    for (final person in _room.remoteParticipants.values) {
      for (final publication in person.videoTrackPublications.toList()) {
        if (publication.subscribed && !kept.contains(publication)) {
          publication.unsubscribe().ignore();
        }
      }
    }
    show();
  }

  /// Asks for everything once more, because the connection was rebuilt.
  void askAgain() {
    for (final received in _open.values) {
      unawaited(received.publication.subscribe());
    }
  }

  /// Shows each picture for as long as its encryption works, and hides it otherwise.
  void show() {
    for (final MapEntry(key: watch, value: received) in _open.entries) {
      final track = received.publication.track?.mediaStreamTrack;
      if (track is IncomingTrack) track.isOpen = hasPicture(watch);
    }
  }

  bool hasPicture(Watch watch) => trackOf(watch) != null;

  @override
  VideoTrack? trackOf(Watch watch) {
    final publication = _open[watch]?.publication;
    if (publication == null || !watch.mayReceive) return null;
    final track = publication.track;
    return track is VideoTrack && _encryption.isWorkingOn(publication)
        ? track as VideoTrack
        : null;
  }

  Iterable<TrackPublication> get publications => [
    for (final received in _open.values) received.publication,
  ];

  /// The media server only helps to find it. With a false one there is nothing to see,
  /// because it does not have the key.
  (String, RemoteTrackPublication)? _find(String name, String sharer) {
    for (final person in [sharer, shareConnectionOf(sharer)]) {
      for (final publication
          in _room
                  .getParticipantByIdentity(person)
                  ?.trackPublications
                  .values
                  .toList() ??
              const <TrackPublication>[]) {
        if (publication is RemoteTrackPublication &&
            publication.name == name &&
            publication.source == TrackSource.screenShareVideo &&
            publication.encryptionType != EncryptionType.kNone) {
          return (person, publication);
        }
      }
    }
    return null;
  }
}

class _Received {
  _Received(this.group, this.sender, this.publication);

  final WatchGroup group;
  final String sender;
  final RemoteTrackPublication publication;
}
