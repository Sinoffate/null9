import 'dart:async';

import 'package:livekit_client/livekit_client.dart';

import 'call_encryption.dart';
import 'call_service.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';
import 'own_share.dart';
import 'share_sound.dart';

/// What to tell someone whose sound can't be recorded.
String withoutSound(ShareSoundAnswer why) {
  final problem = switch (why) {
    ShareSoundAnswer.started || ShareSoundAnswer.failed =>
      'Null9 could not record what this computer plays.',
    ShareSoundAnswer.isOurs =>
      'The sound of this window can\'t be told apart from the call.',
    ShareSoundAnswer.unknownWindow =>
      'Null9 could not find out which program this window belongs to.',
  };
  return 'You share without sound. $problem';
}

/// Records the sound of what we share and sends it, on a track of its own beside the
/// picture.
class ShareSoundSender implements ShareOutput {
  ShareSoundSender({
    required this._room,
    required this._connections,
    required this._encryption,
    required this._maySend,
    required this._hasBuiltInNoiseRemoval,
    required this._onChanged,
    required this._onFailed,
    ShareSound? sound,
  }) : _sound = sound ?? ShareSound();

  final Room _room;
  final CallConnections _connections;
  final CallEncryption _encryption;

  /// Whether the keys of the share allow sound now, and the media server takes it.
  final bool Function() _maySend;

  /// Whether the microphone uses the noise removal that is part of WebRTC.
  final bool Function() _hasBuiltInNoiseRemoval;

  /// Runs when the track may start or must stop.
  final void Function() _onChanged;

  /// Runs once if it ends by itself.
  final void Function() _onFailed;
  final ShareSound _sound;

  SentKeys? _keys;
  GatedShareSound? _track;
  bool _isClosed = false;

  /// Publishing and taking back take turns.
  Future<void> _turn = Future.value();

  /// Starts recording. Throws a [CallException] if this sound can't be shared. [window] is
  /// the shared window, or null for everything that this computer plays.
  Future<void> start({String? window}) async {
    final answer = await _sound.start(window: window);
    if (answer != ShareSoundAnswer.started) {
      throw CallException(withoutSound(answer));
    }
  }

  bool isOpen(LocalTrack track) =>
      !_isClosed &&
      track == _track &&
      _maySend() &&
      (_room.localParticipant?.trackPublications.values.any(
            (publication) =>
                publication.track == track &&
                _encryption.isWorkingOn(publication),
          ) ??
          false);

  /// Call this when anything about encryption or the connection has changed.
  void check() {
    final track = _track;
    if (track == null) return;
    final mayOpen = isOpen(track);
    if (track.mediaStreamTrack.enabled != mayOpen) {
      track.mediaStreamTrack.enabled = mayOpen;
    }
  }

  @override
  void use(SentKeys? keys) {
    // Nothing goes out under the old name any more.
    _track?.mediaStreamTrack.enabled = false;
    _keys = keys;
    unawaited(_renew());
  }

  /// Ends the track, because the microphone is about to be opened again with other
  /// options, which this track would undo. See [GatedShareSound.open]. Call
  /// [followNoiseRemoval] after that.
  Future<void> pause() => _inTurn(_takeBack).onError((_, _) {});

  /// Starts a track again after [pause], or if this one has other options than the
  /// microphone.
  Future<void> followNoiseRemoval() async {
    final track = _track;
    if (_isClosed || _keys == null) return;
    if (track?.hasBuiltInNoiseRemoval == _hasBuiltInNoiseRemoval()) return;
    await _renew();
  }

  /// Starts a new track with the newest keys. Only the last call counts.
  Future<void> _renew() {
    final keys = _keys;
    return _inTurn(() async {
      await _takeBack();
      bool isOver() => _isClosed || _keys != keys;
      if (keys == null || isOver()) return;
      GatedShareSound? opened;
      final track = opened = await GatedShareSound.open(
        () => opened != null && isOpen(opened),
        builtInNoiseRemoval: _hasBuiltInNoiseRemoval(),
      );
      if (isOver()) {
        await track.stop();
        return;
      }
      _track = track;
      final id = track.mediaStreamTrack.id;
      if (id != null) _connections.ownStereoTracks.add(id);
      _encryption.useFor(track, keys);
      await _room.localParticipant!.publishAudioTrack(
        track,
        publishOptions: AudioPublishOptions(
          name: keys.name,
          // Pauses would tell the media server what is being played.
          dtx: false,
          encoding: const AudioEncoding(maxBitrate: 160000),
        ),
      );
      _onChanged();
    }).onError((_, _) => _fail());
  }

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.onError((_, _) {});
    return done;
  }

  void _fail() {
    if (!_isClosed) _onFailed();
  }

  /// Call this when the media server lets go of a track, or mutes it.
  void lost(Track? track) {
    if (track == null || track != _track) return;
    track.mediaStreamTrack.enabled = false;
    _fail();
  }

  Future<void> _takeBack() async {
    final track = _track;
    if (track == null) return;
    _track = null;
    track.mediaStreamTrack.enabled = false;
    _onChanged();
    final person = _room.localParticipant;
    final sid = person?.trackPublications.values
        .where((publication) => publication.track == track)
        .firstOrNull
        ?.sid;
    try {
      await track.stop();
      if (sid != null) await person?.removePublishedTrack(sid);
    } catch (_) {
      // The connection has gone, and the track with it.
    }
    _encryption.forgetTrack(track);
    _connections.ownStereoTracks.remove(track.mediaStreamTrack.id);
  }

  /// Nothing goes out any more when this returns, and all of it is gone when the future
  /// completes.
  Future<void> close() {
    if (_isClosed) return _turn;
    _isClosed = true;
    _track?.mediaStreamTrack.enabled = false;
    // Not after what is still being published, which can take long.
    final stopped = _sound.stop();
    return _inTurn(() async {
      await stopped;
      await _takeBack();
    });
  }
}
