// What a publication says about its stream is something that the kit keeps for itself.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:typed_data';

import 'package:livekit_client/livekit_client.dart';
import 'package:soundboard/soundboard.dart';

import 'call_encryption.dart';
import 'call_service.dart';
import 'gated_tracks.dart';
import 'incoming_tracks.dart';

/// Sends the sounds that a person plays into their call, on a track of their own.
///
/// The track starts with the first sound and stays until the call ends. Between sounds it
/// sends nothing.
class SoundSender {
  SoundSender({
    required this._room,
    required this._encryption,
    required this._connections,
    required this._mayPublish,
    required this._isSending,
    required this._hasBuiltInNoiseRemoval,
    required this._onChanged,
    this._output = const SoundboardOutput(),
  });

  /// Tells a soundboard from a microphone. Both have the source "microphone", so that a
  /// moderator's mute stops both.
  static const trackName = CallEncryption.soundTrack;

  /// The stream that a typed line goes out on, which tells others what they hear. It is only
  /// a word for the media server to pass on. An app that doesn't know it shows a sound.
  static const _lineStream = 'reads-out';

  /// Whether a track with sounds says that it carries a typed line.
  static bool isLine(TrackPublication publication) =>
      publication.latestInfo?.stream.startsWith(_lineStream) ?? false;

  /// How long the first sound may wait for the server and for encryption.
  static const _patience = Duration(seconds: 5);

  final Room _room;
  final CallEncryption _encryption;
  final CallConnections _connections;

  /// Whether the media server takes sound from this person.
  final bool Function() _mayPublish;

  /// Whether encryption works on a track.
  final bool Function(LocalTrack track) _isSending;

  /// Whether the microphone uses the noise removal that is part of WebRTC.
  final bool Function() _hasBuiltInNoiseRemoval;

  /// Runs when the track may start or must stop.
  final void Function() _onChanged;
  final SoundboardOutput _output;

  GatedSound? _track;

  /// What [_track] was started for.
  SentSound? _trackUse;

  /// What was asked for last, and whether it has begun to play.
  SentSound? _use;
  bool _hasBegun = false;
  bool _isClosed = false;

  /// Counts what the person asked for, because only the last thing counts.
  int _press = 0;

  /// Publishing and taking back take turns.
  Future<void> _turn = Future.value();

  /// Completes when a track may have opened.
  Completer<void> _news = Completer();

  bool isOpen(LocalTrack track) =>
      !_isClosed && track == _track && _mayPublish() && _isSending(track);

  Duration? get position => _track == null ? null : _output.position;

  /// What plays now, or is about to.
  SentSound? get use => _hasBegun && _output.position == null ? null : _use;

  /// Call this when anything about encryption or the connection has changed.
  void check() {
    if (_track case final track?) {
      if (!_mayPublish()) {
        unawaited(drop());
      } else if (track.mediaStreamTrack.enabled != isOpen(track)) {
        track.mediaStreamTrack.enabled = isOpen(track);
      }
    }
    if (!_news.isCompleted) _news.complete();
    _news = Completer();
  }

  Future<void> play(
    Int16List sound, {
    required double volume,
    required SentSound use,
  }) async {
    stop();
    final press = _press;
    if (!_mayPublish()) {
      throw const CallException('You may not play sounds in this call.');
    }
    _use = use;
    bool isOver() => press != _press || _isClosed;
    try {
      await _publish(use);
      final limit = Stopwatch()..start();
      while (!isOver() && !(_track != null && isOpen(_track!))) {
        final left = _patience - limit.elapsed;
        if (left <= Duration.zero) throw TimeoutException('encryption');
        // Encryption can only be seen working on something.
        _output.prepare();
        await _news.future.timeout(left);
      }
    } catch (_) {
      if (isOver()) return;
      unawaited(drop());
      throw const CallException('Could not play the sound. Try again.');
    }
    if (isOver()) return;
    _output.play(sound, volume: volume);
    _hasBegun = true;
    _onChanged();
  }

  void stop() {
    _press++;
    _use = null;
    _hasBegun = false;
    _output.stop();
  }

  /// Starts the track, unless there is one that fits.
  Future<void> _publish(SentSound use) => _inTurn(() async {
    final builtIn = _hasBuiltInNoiseRemoval();
    if (_track?.hasBuiltInNoiseRemoval != builtIn || _trackUse != use) {
      await _takeBack();
    }
    if (_track != null || _isClosed || !_mayPublish()) return;
    GatedSound? opened;
    final track = opened = await GatedSound.open(
      () => opened != null && isOpen(opened),
      builtInNoiseRemoval: builtIn,
    );
    if (_isClosed) {
      await track.stop();
      return;
    }
    _track = track;
    _trackUse = use;
    final id = track.mediaStreamTrack.id;
    if (id != null) _connections.ownSteadyTracks.add(id);
    _encryption.useForSounds(track);
    await _room.localParticipant!.publishAudioTrack(
      track,
      publishOptions: AudioPublishOptions(
        name: trackName,
        stream: use == SentSound.line ? _lineStream : null,
        // Pauses would give away which sound it is.
        dtx: false,
        encoding: const AudioEncoding(maxBitrate: 96000),
      ),
    );
    if (_track != track) await _unpublish(track);
  });

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.catchError((_) {});
    return done;
  }

  /// Call this when the media server lets go of a track, or mutes it.
  void lost(Track? track) {
    if (track != null && track == _track) unawaited(drop());
  }

  /// The microphone is about to be opened again with other options, which this track would
  /// undo. See [GatedSound.open]. The next sound gets a new track.
  Future<void> followNoiseRemoval() async {
    final track = _track;
    if (track != null &&
        track.hasBuiltInNoiseRemoval != _hasBuiltInNoiseRemoval()) {
      await drop();
    }
  }

  /// Ends the track. It is silent when this returns.
  Future<void> drop() {
    stop();
    return _takeBack();
  }

  Future<void> _takeBack() async {
    final track = _track;
    if (track == null) return;
    _track = null;
    track.mediaStreamTrack.enabled = false;
    _onChanged();
    await _unpublish(track);
  }

  Future<void> _unpublish(GatedSound track) async {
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
    _connections.ownSteadyTracks.remove(track.mediaStreamTrack.id);
  }

  /// Everything is silent when this returns, and gone when the future completes.
  Future<void> close() {
    _isClosed = true;
    final done = drop();
    check();
    return done;
  }
}
