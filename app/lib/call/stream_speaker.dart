import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'call_service.dart';

/// What became of the speaker for streams. `native/second_device/second_device.h` has the
/// same list.
enum StreamSpeakerStatus { off, opening, playing, failed }

/// How long a sound takes until it is heard is [late].
typedef StreamSpeakerState = ({StreamSpeakerStatus status, Duration late});

/// Plays streams and the soundboard on another speaker than the voices.
///
/// WebRTC has one speaker. So the sound of a track is taken from it before it is mixed, and
/// WebRTC plays that track with a volume of 0. See `native/second_device/README.md`.
class StreamSpeaker<Track> {
  StreamSpeaker({
    required this._tell,
    required this._setVolume,
    required this._idOf,
  });

  /// The app's only one, because the media library has one place for it. All connections
  /// share it.
  static final shared = StreamSpeaker<rtc.MediaStreamTrack>(
    tell: rtc.WebRTC.invokeMethod<Map<Object?, Object?>, void>,
    setVolume: rtc.Helper.setVolume,
    idOf: (track) => track.id!,
  );

  final Future<Map<Object?, Object?>?> Function(
    String method,
    Map<String, Object> arguments,
  )
  _tell;
  final Future<void> Function(double volume, Track track) _setVolume;
  final String Function(Track track) _idOf;

  /// How loud each track of a stream or a soundboard has to be.
  final _tracks = <String, (Track, double)>{};
  bool _isOn = false;

  /// One thing after the other, or a track could end up on both speakers.
  Future<void> _turn = Future.value();

  /// Plays them on [speaker] from now on, or where the voices play if that is null.
  Future<void> use(AudioDevice? speaker) => _inTurn(() async {
    _isOn = speaker != null;
    if (speaker != null) await _tellSpeaker(speaker.id);
    for (final MapEntry(key: id, value: (track, volume))
        in _tracks.entries.toList()) {
      try {
        await _play(id, track, volume);
      } catch (_) {
        _tracks.remove(id); // It is gone.
      }
    }
    if (speaker == null) await _tellSpeaker('');
  });

  /// Plays [track] as loud as [volume] says. Use this for every track of a stream or a
  /// soundboard, in place of the media library's own volume. Fails if the track is gone, or
  /// too new.
  Future<void> play(Track track, double volume) => _inTurn(() async {
    final id = _idOf(track);
    _tracks[id] = (track, volume);
    try {
      await _play(id, track, volume);
    } catch (_) {
      _tracks.remove(id);
      rethrow;
    }
  });

  /// Forgets a track that has ended.
  Future<void> forget(String id) => _inTurn(() async {
    if (_tracks.remove(id) != null && _isOn) {
      await _tell('null9MoveTrackBack', {'trackId': id});
    }
  });

  Future<StreamSpeakerState> look() async {
    final state = await _tell('null9SecondDevice', const {});
    return (
      status: StreamSpeakerStatus.values[state!['status']! as int],
      late: Duration(milliseconds: (state['lateMs']! as num).toInt()),
    );
  }

  Future<void> _play(String id, Track track, double volume) async {
    if (_isOn) {
      await _tell('null9MoveTrack', {'trackId': id, 'volume': volume});
      await _setVolume(0, track);
    } else {
      await _setVolume(volume, track);
      if (_wasOn) await _tell('null9MoveTrackBack', {'trackId': id});
    }
  }

  /// Most people never choose a second speaker, so nothing needs to come back from one.
  bool _wasOn = false;

  Future<void> _tellSpeaker(String id) async {
    _wasOn = true;
    await _tell('null9UseSecondDevice', {'deviceId': id});
  }

  Future<void> _inTurn(Future<void> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.catchError((_) {});
    return done;
  }
}
