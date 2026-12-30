import 'share_support.dart';

/// Decides which sound and pictures may pass.
///
/// A track is closed until the app has seen its own encryption work on it. See
/// "Failing safely" in `docs/call-keys.md`.
class MediaGate {
  final _tracks = <Object, _Check>{};

  /// Starts watching a track. A track that is sent again starts closed again.
  void add(Object track) => _tracks[track] = _Check.waiting;

  void confirm(Object track) {
    if (_tracks[track] == _Check.waiting) _tracks[track] = _Check.confirmed;
  }

  /// Closes a track until it is confirmed again.
  void pause(Object track) {
    if (_tracks[track] == _Check.confirmed) _tracks[track] = _Check.waiting;
  }

  /// Closes a track for good.
  void fail(Object track) => _tracks[track] = _Check.failed;

  void remove(Object track) => _tracks.remove(track);

  void clear() => _tracks.clear();

  bool isWatching(Object track) => _tracks.containsKey(track);

  bool isWaiting(Object track) => _tracks[track] == _Check.waiting;

  bool isOpen(Object track) => _tracks[track] == _Check.confirmed;
}

enum _Check { waiting, confirmed, failed }

/// Whether a codec such as `video/VP8` is one that we know gets encrypted. [played] has the
/// newer formats of shares that this app plays, or nothing for those of this system.
bool isAllowedCodec(String codec, {Set<ShareFormat>? played}) => {
  'audio/opus',
  'video/vp8',
  'video/h264',
  for (final format in played ?? ShareFormat.playedHere) 'video/${format.name}',
}.contains(codec.toLowerCase());
