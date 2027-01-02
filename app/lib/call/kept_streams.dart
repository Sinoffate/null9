import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as rtc;

import 'share_sound.dart';
import 'watch_agreement.dart';

/// A track of a share that may be kept now.
@immutable
class KeptTrack {
  /// Throws for anything but the picture or the sound of a share. [keyName] is the name of
  /// the keys that [track] is decrypted with. What the media server says about it has no
  /// part in this. So neither a voice of the call nor the sharer's voice ever gets in.
  KeptTrack(
    WatchTrack kind, {
    required this.keyName,
    required this.id,
    required this.track,
  }) {
    if (kind == WatchTrack.voice || !keyName.startsWith(kind.prefix)) {
      throw ArgumentError('Only the picture and sound of a share may be kept.');
    }
  }

  final String keyName;

  /// The media library's name for it.
  final String id;

  /// What the kit made for it. A new one gets a new buffer, also under the same name.
  final Object track;

  @override
  bool operator ==(Object other) =>
      other is KeptTrack &&
      other.keyName == keyName &&
      other.id == id &&
      identical(other.track, track);

  @override
  int get hashCode => Object.hash(keyName, id, identityHashCode(track));
}

/// What is kept of a share now.
typedef KeptNow = ({int bytes, int pictures, Duration length, int samples});

/// The buffers in the media library. `native/stream_buffer/README.md` has more.
abstract interface class KeepLibrary {
  /// Makes an empty buffer. Null if that did not work.
  int? begin(Duration length, int bytes);

  /// Empties it for good before this returns.
  void stop(int id);

  KeptNow? read(int id);

  Future<void> take(int id, String trackId);
  Future<void> lookAfter(int id);

  /// Call [stop] first.
  Future<void> forget(int id);
}

/// Keeps the last seconds of some shares in memory, for instant clips.
class KeptStreams {
  /// Keeps nothing without a [_library]. [_look] has to call [keep] again. It runs about
  /// every second while something is kept.
  KeptStreams(this._library, this._look);

  /// How much of each share is kept. The native code has limits of its own.
  static const length = Duration(seconds: 30);
  static const bytes = 128 << 20;

  final KeepLibrary? _library;
  final void Function() _look;
  final _kept = <Watch, _Kept>{};
  Timer? _looks;

  /// Keeps these, and lets go of everything else before this returns. A share starts anew
  /// when one of its tracks is not the same any more. Only its sound can come later.
  void keep(Map<Watch, ({KeptTrack picture, KeptTrack? sound})> now) {
    for (final MapEntry(key: watch, value: kept) in _kept.entries.toList()) {
      final tracks = now[watch];
      if (tracks == null ||
          tracks.picture != kept.picture ||
          kept.sound != null && tracks.sound != kept.sound) {
        _letGo(watch);
      }
    }
    for (final MapEntry(key: watch, value: tracks) in now.entries) {
      final kept = _kept[watch] ?? _begin(watch, tracks.picture);
      if (kept == null || kept.sound != null) continue;
      if (tracks.sound case final sound?) {
        kept.sound = sound;
        _take(watch, kept, sound);
      }
    }
    if (_kept.isEmpty) {
      _looks?.cancel();
      _looks = null;
    } else {
      _looks ??= Timer.periodic(const Duration(seconds: 1), (_) {
        _look();
        for (final kept in _kept.values) {
          _library!.lookAfter(kept.id).ignore();
        }
      });
    }
  }

  /// Lets go of whatever [track] is a part of, before this returns.
  void trackClosed(Object track) {
    for (final MapEntry(key: watch, value: kept) in _kept.entries.toList()) {
      if (identical(kept.picture.track, track) ||
          identical(kept.sound?.track, track)) {
        _letGo(watch);
      }
    }
  }

  KeptNow? read(Watch watch) => switch (_kept[watch]) {
    final kept? => _library!.read(kept.id),
    null => null,
  };

  _Kept? _begin(Watch watch, KeptTrack picture) {
    final id = _library?.begin(length, bytes);
    if (id == null) return null;
    final kept = _kept[watch] = _Kept(id, picture);
    _take(watch, kept, picture);
    return kept;
  }

  void _take(Watch watch, _Kept kept, KeptTrack track) {
    unawaited(
      _library!.take(kept.id, track.id).catchError((_) {
        // The track is too new, or gone. The next look tries again.
        if (_kept[watch] == kept) _letGo(watch, looksAgain: true);
      }),
    );
  }

  void _letGo(Watch watch, {bool looksAgain = false}) {
    final kept = _kept.remove(watch);
    if (kept == null) return;
    _library!.stop(kept.id);
    _library.forget(kept.id).ignore();
    if (_kept.isEmpty && !looksAgain) {
      _looks?.cancel();
      _looks = null;
    }
  }
}

class _Kept {
  _Kept(this.id, this.picture);

  final int id;
  final KeptTrack picture;
  KeptTrack? sound;
}

/// The real ones, in flutter_webrtc's own library. `native/stream_buffer/connect.cc` and
/// `native/fix_flutter_webrtc.cmake` have the other side.
class WebRtcKeepLibrary implements KeepLibrary {
  WebRtcKeepLibrary._(DynamicLibrary library)
    : _begin = library
          .lookupFunction<Int64 Function(Int64, Int64), int Function(int, int)>(
            'null9_keep_begin',
          ),
      _stop = library.lookupFunction<Void Function(Int64), void Function(int)>(
        'null9_keep_stop',
      ),
      _read = library
          .lookupFunction<
            Int32 Function(Int64, Pointer<Int64>),
            int Function(int, Pointer<Int64>)
          >('null9_keep_read');

  final int Function(int milliseconds, int bytes) _begin;
  final void Function(int id) _stop;
  final int Function(int id, Pointer<Int64> numbers) _read;

  /// Null where this build of the app can't.
  static final KeepLibrary? here = _find();

  static KeepLibrary? _find() {
    if (!Platform.isWindows && !Platform.isLinux) return null;
    try {
      return WebRtcKeepLibrary._(
        DynamicLibrary.open(
          webRtcPath(Platform.operatingSystem, Platform.resolvedExecutable),
        ),
      );
    } on ArgumentError {
      // Not in this build.
      return null;
    }
  }

  @override
  int? begin(Duration length, int bytes) {
    final id = _begin(length.inMilliseconds, bytes);
    return id == 0 ? null : id;
  }

  @override
  void stop(int id) => _stop(id);

  @override
  KeptNow? read(int id) => using((arena) {
    final numbers = arena<Int64>(4);
    if (_read(id, numbers) == 0) return null;
    return (
      bytes: numbers[0],
      pictures: numbers[1],
      length: Duration(milliseconds: numbers[2]),
      samples: numbers[3],
    );
  });

  @override
  Future<void> take(int id, String trackId) =>
      _tell('null9KeepTrack', {'id': id, 'trackId': trackId});

  @override
  Future<void> lookAfter(int id) => _tell('null9LookAfterKept', {'id': id});

  @override
  Future<void> forget(int id) => _tell('null9ForgetKept', {'id': id});

  Future<void> _tell(String method, Map<String, Object> arguments) =>
      rtc.WebRTC.invokeMethod<void, void>(method, arguments);
}
