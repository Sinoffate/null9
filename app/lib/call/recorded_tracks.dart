import 'dart:async';

import 'package:call_recorder/call_recorder.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'call_encryption.dart';
import 'media_keys.dart';

/// Lets the sound of some tracks into the recording of a call.
///
/// WebRTC hands over nothing of a track while it is switched off, so what a muted
/// microphone picks up never gets here. See app/native/fix_flutter_webrtc.cmake.
class RecordedTracks {
  RecordedTracks([this._recorder = const CallRecorder()]);

  final CallRecorder _recorder;

  /// Our own number for each track, by the media library's name for it.
  final _sources = <String, int>{};

  /// Never the same twice, so that sound that is late can't count for another track.
  static int _lastSource = 0;

  /// Takes these tracks at these volumes, by the media library's name for them, and leaves
  /// out all others at once.
  void take(Map<String, double> volumes) {
    for (final id in _sources.keys.toList()) {
      if (volumes.containsKey(id)) continue;
      _recorder.setVolume(_sources.remove(id)!, 0);
      _tell('null9StopRecordingTrack', {'trackId': id}).ignore();
    }
    for (final MapEntry(key: id, value: volume) in volumes.entries) {
      final source = _sources[id] ??= _add(id);
      _recorder.setVolume(source, volume);
    }
  }

  int _add(String id) {
    final source = ++_lastSource;
    unawaited(
      _tell('null9RecordTrack', {
        'trackId': id,
        'source': source,
        'take': CallRecorder.address,
      }).catchError((_) {
        // The track is too new, or gone. The next look tries again.
        if (_sources[id] == source) _sources.remove(id);
      }),
    );
    return source;
  }

  Future<void> _tell(String method, Map<String, Object> arguments) =>
      rtc.WebRTC.invokeMethod<void, void>(method, arguments);
}

/// Whether someone else's sound may be recorded. [owner] is the name of the keys that it is
/// decrypted with, and null while there are none. [seen] are those whose app shows the
/// sign, as the Null9 server says.
///
/// What the media server says about a track has no part in this. A whisper has keys of its
/// own, with a name that no person can have. So has a share that people watch from outside.
/// The sounds from a soundboard have a key of their own too, but belong to that person.
bool mayRecord(String? owner, {required Set<String> seen}) =>
    owner != null &&
    !CallEncryption.hasOwnKeys(owner) &&
    seen.contains(personOfKey(owner));
