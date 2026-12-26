/// Decides which sound and pictures may pass.
///
/// A track is closed until the app has seen its own encryption work on it. See
/// "Failing safely" in `docs/call-keys.md`.
class MediaGate {
  final _tracks = <String, _Check>{};

  /// Starts watching a track. A track that is sent again starts closed again.
  void add(String track) => _tracks[track] = _Check.waiting;

  void confirm(String track) {
    if (_tracks[track] == _Check.waiting) _tracks[track] = _Check.confirmed;
  }

  /// Closes a track until it is confirmed again.
  void pause(String track) {
    if (_tracks[track] == _Check.confirmed) _tracks[track] = _Check.waiting;
  }

  /// Closes a track for good.
  void fail(String track) => _tracks[track] = _Check.failed;

  void remove(String track) => _tracks.remove(track);

  void clear() => _tracks.clear();

  bool isWatching(String track) => _tracks.containsKey(track);

  bool isOpen(String track) => _tracks[track] == _Check.confirmed;
}

enum _Check { waiting, confirmed, failed }

/// Whether a codec such as `video/VP8` is one that we know gets encrypted.
bool isAllowedCodec(String codec) => const {
  'audio/opus',
  'video/vp8',
  'video/h264',
}.contains(codec.toLowerCase());
