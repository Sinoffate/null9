import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;
import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'incoming_tracks.dart';
import 'kept_streams.dart';
import 'received_cameras.dart';
import 'share_connection.dart';
import 'share_support.dart';
import 'stream_speaker.dart';
import 'watch_agreement.dart';

/// Receives shares.
abstract interface class ShareReceiver {
  /// Receives these shares, and no others. Call this whenever their keys have changed.
  void update(Iterable<Watch> watches);

  /// The picture of a share, once it can be shown.
  VideoTrack? trackOf(Watch watch);

  /// Whether the sharer stopped the picture for now, as the media server says.
  bool isPaused(Watch watch);

  /// Whether a share comes with sound that can be heard, or with the sharer's voice.
  bool hasSound(Watch watch);

  /// Plays the sound of each share, and the voice, as loud as its [Watch.volume] says now.
  void applyVolumes();

  /// What is kept of a share with [Watch.isKept]. Null while there is nothing.
  KeptNow? keptOf(Watch watch);
}

/// A connection that only receives shares.
abstract interface class ShareConnection implements ShareReceiver {
  Future<void> close();
}

/// The shares that come in over one connection to a media server. Nothing else is asked
/// for: not a share that nobody opened, and not the voices.
class ReceivedShares implements ShareReceiver {
  /// Sound stays off while [_isDeafened].
  ReceivedShares(
    this._room,
    this._encryption, {
    this._isDeafened = _never,
    @visibleForTesting KeepLibrary? keepLibrary,
  }) : _keepLibrary = keepLibrary ?? WebRtcKeepLibrary.here {
    _encryption
      ..onClosed = _kept.trackClosed
      ..onUnreadable = _unreadable;
  }

  static bool _never() => false;

  final Room _room;
  final CallEncryption _encryption;
  final bool Function() _isDeafened;
  final _open = <(Watch, WatchTrack), _Received>{};
  final KeepLibrary? _keepLibrary;
  late final _kept = KeptStreams(_keepLibrary, show);

  /// Call this also when the media server has something else.
  @override
  void update(Iterable<Watch> watches) {
    final wanted = {
      for (final watch in watches)
        if (watch.mayReceive)
          for (final track in WatchTrack.values)
            // Nobody hears the same person twice.
            if (track != WatchTrack.voice || !watch.isHeardInCall)
              (watch, track),
    };
    for (final MapEntry(:key, value: received) in _open.entries.toList()) {
      if (wanted.contains(key) && received.group == key.$1.group) continue;
      _open.remove(key);
      _encryption.stopReceiving(received.name);
      received.forgetPlayed();
    }
    for (final (watch, track) in wanted) {
      _ask(watch, track);
    }
    for (final MapEntry(key: (watch, track), value: received)
        in _open.entries) {
      final publication = received.publication;
      // The kit takes this only once the picture is there.
      if (track != WatchTrack.picture || publication.track == null) continue;
      (watch.isResting ? publication.disable() : publication.enable()).ignore();
    }
    // It can arrive after we no longer want it.
    final kept = {...publications};
    for (final person in _room.remoteParticipants.values) {
      for (final publication in person.trackPublications.values.toList()) {
        if (publication.subscribed &&
            !kept.contains(publication) &&
            _isOfShare(publication)) {
          publication.unsubscribe().ignore();
        }
      }
    }
    show();
  }

  /// Any picture but a camera is of a share, whatever the media server calls it. For sound
  /// this can go by the name, because anything with another one is never opened with a
  /// share's key.
  static bool _isOfShare(RemoteTrackPublication publication) =>
      publication.kind == TrackType.VIDEO && !isCamera(publication) ||
      isSoundOfShare(publication.name);

  void _ask(Watch watch, WatchTrack track) {
    final group = watch.group!;
    final name = group.nameOf(track);
    final found = _find(name, watch.sharer!.identity, track);
    if (found == null) return;
    final (person, publication) = found;
    final before = _open[(watch, track)];
    final hasKeys =
        before != null &&
        before.sender == person &&
        _encryption.isReceiving(name);
    // On a rebuilt connection the same share is a new object, which nobody has asked for.
    // The kit calls the two equal.
    if (hasKeys && identical(before.publication, publication)) return;
    if (!hasKeys && publication.subscribed) {
      // It is on its way out from before. This runs again once it has gone.
      publication.unsubscribe().ignore();
      return;
    }
    if (!hasKeys) {
      // It gets its keys when it arrives, so they have to be there first.
      group.giveKeysTo(
        _encryption.receiveWith(name, sender: person, source: _sources[track]!),
        track,
      );
    }
    before?.forgetPlayed();
    _open[(watch, track)] = _Received(group, name, person, publication);
    unawaited(publication.subscribe());
  }

  static const _sources = {
    WatchTrack.picture: TrackSource.screenShareVideo,
    WatchTrack.sound: TrackSource.screenShareAudio,
    // Older apps would take a microphone for a voice in the call.
    WatchTrack.voice: TrackSource.screenShareAudio,
  };

  /// Asks for everything once more, because the connection was rebuilt.
  void askAgain() {
    for (final received in _open.values) {
      unawaited(received.publication.subscribe());
    }
  }

  /// Someone who can't play a newer format gets H.264 instead, with everyone else who
  /// watches.
  void _unreadable(
    TrackPublication publication,
    String? codec, {
    required bool hasPlayed,
  }) {
    final format = ShareFormat.ofCodec(codec);
    if (format == null) return;
    for (final MapEntry(key: (watch, _), value: received)
        in _open.entries.toList()) {
      if (received.publication == publication) {
        watch.cannotPlay(format, hasPlayed: hasPlayed);
      }
    }
  }

  /// Shows and plays each share for as long as its encryption works, and hides it
  /// otherwise.
  void show() {
    _keep();
    applyVolumes();
    for (final MapEntry(key: (watch, track), value: received)
        in _open.entries) {
      final media = received.publication.track?.mediaStreamTrack;
      if (media is! IncomingTrack) continue;
      media.isOpen = switch (track) {
        WatchTrack.picture => hasPicture(watch),
        WatchTrack.sound ||
        WatchTrack.voice => _hasWorkingSound(watch, track) && !_isDeafened(),
      };
    }
  }

  /// Keeps only what is shown now. Its sound is kept as it came, however loud it is here.
  /// Whoever pauses their share can mean to take back what they just showed.
  void _keep() => _kept.keep({
    for (final (watch, track) in _open.keys)
      if (track == WatchTrack.picture && watch.isKept && !isPaused(watch))
        if (_trackToKeep(watch, track) case final picture?)
          watch: (
            picture: picture,
            sound: _trackToKeep(watch, WatchTrack.sound),
          ),
  });

  KeptTrack? _trackToKeep(Watch watch, WatchTrack kind) {
    final track = _workingTrack(watch, kind);
    final received = _open[(watch, kind)];
    if (track == null || received == null) return null;
    final keyName = _encryption.ownerOf(received.publication);
    final id = track.mediaStreamTrack.id;
    return keyName == received.name && id != null
        ? KeptTrack(kind, keyName: keyName!, id: id, track: track)
        : null;
  }

  @override
  KeptNow? keptOf(Watch watch) => _kept.read(watch);

  bool hasPicture(Watch watch) => trackOf(watch) != null;

  @override
  bool isPaused(Watch watch) =>
      _open[(watch, WatchTrack.picture)]?.publication.muted ?? false;

  @override
  VideoTrack? trackOf(Watch watch) {
    final track = _workingTrack(watch, WatchTrack.picture);
    return track is VideoTrack ? track : null;
  }

  @override
  bool hasSound(Watch watch) =>
      _hasWorkingSound(watch, WatchTrack.sound) ||
      _hasWorkingSound(watch, WatchTrack.voice);

  bool _hasWorkingSound(Watch watch, WatchTrack track) =>
      _workingTrack(watch, track) is RemoteAudioTrack;

  Track? _workingTrack(Watch watch, WatchTrack track) {
    final publication = _open[(watch, track)]?.publication;
    return publication != null &&
            watch.mayReceive &&
            _encryption.isWorkingOn(publication)
        ? publication.track
        : null;
  }

  @override
  void applyVolumes() {
    for (final MapEntry(key: (watch, track), value: received)
        in _open.entries) {
      final media = received.publication.track?.mediaStreamTrack;
      if (track == WatchTrack.picture || media == null) continue;
      final played = (media.id, watch.volume);
      if (played == received.played) continue;
      if (media.id != received.played?.$1) received.forgetPlayed();
      received.played = played;
      // The sharer's voice stays with the other voices.
      (track == WatchTrack.sound
              ? StreamSpeaker.shared.play(media, watch.volume)
              : rtc.Helper.setVolume(watch.volume, media))
          .onError((_, _) {
            // It is too new, or gone. The next look tries again.
            if (received.played == played) received.played = null;
          });
    }
  }

  /// Call this when the connection closes. The speaker for streams would keep the tracks.
  void forgetPlayed() {
    for (final received in _open.values) {
      received.forgetPlayed();
    }
  }

  Iterable<TrackPublication> get publications => [
    for (final received in _open.values) received.publication,
  ];

  /// The media server only helps to find it. With a false one there is nothing to see,
  /// because it does not have the key.
  (String, RemoteTrackPublication)? _find(
    String name,
    String sharer,
    WatchTrack track,
  ) {
    // The voice and the sound of a share have the same source, so this never goes by that
    // alone.
    final people = track == WatchTrack.voice
        ? [voiceConnectionOf(sharer)]
        : [sharer, shareConnectionOf(sharer)];
    for (final person in people) {
      for (final publication
          in _room
                  .getParticipantByIdentity(person)
                  ?.trackPublications
                  .values
                  .toList() ??
              const <TrackPublication>[]) {
        if (publication is RemoteTrackPublication &&
            publication.name == name &&
            publication.source == _sources[track] &&
            publication.encryptionType != EncryptionType.kNone) {
          return (person, publication);
        }
      }
    }
    return null;
  }
}

/// Whether [name] is that of the sound of a share, or of the sharer's voice for viewers.
bool isSoundOfShare(String name) =>
    name.startsWith(WatchTrack.sound.prefix) ||
    name.startsWith(WatchTrack.voice.prefix);

/// Whether [track], as the media server names it, is announced as the sound of a share.
/// Unlike a voice, that is in stereo.
bool isShareSoundIn(Room room, String track) =>
    room.remoteParticipants.values.any(
      (person) =>
          person.trackPublications[track]?.name.startsWith(
            WatchTrack.sound.prefix,
          ) ??
          false,
    );

class _Received {
  _Received(this.group, this.name, this.sender, this.publication);

  final WatchGroup group;
  final String name;
  final String sender;
  final RemoteTrackPublication publication;

  /// The track that has its volume, and which.
  (String?, double)? played;

  /// It has ended, or another track takes its place.
  void forgetPlayed() {
    if (played?.$1 case final id?) StreamSpeaker.shared.forget(id).ignore();
  }
}
