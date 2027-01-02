import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'src/glue.dart';
import 'src/library.dart' as rust;

/// What others see behind a person.
@immutable
class Behind {
  const Behind._(this.number);

  /// A color as 0xRRGGBB.
  const Behind.color(int rgb) : this._(0x02000000 | rgb);

  static const asItIs = Behind._(0);
  static const blurred = Behind._(1);

  /// See `camera_background_new` in rust/src/lib.rs.
  final int number;

  @override
  bool operator ==(Object other) => other is Behind && other.number == number;

  @override
  int get hashCode => number;
}

/// The same order as `State` in rust/effect/src/guard.rs.
enum BackgroundState {
  /// The pictures come out as the person chose them.
  runs,

  /// Nothing comes out until the effect is there.
  starting,

  /// Nothing comes out, because this computer can't keep up. It tries again by itself.
  tooSlow,

  /// Nothing comes out until [CameraBackground.again].
  stopped,
}

/// One camera with something behind the person. Everything that shows or sends this camera
/// gets its picture from here, or none.
class CameraBackground {
  CameraBackground._(this._trackId, this._guard, this._half) {
    _watch = Timer.periodic(_often, (_) => _look());
  }

  /// Stands before the camera with the track [trackId]. Call this before anything shows or
  /// sends it. Null if that doesn't work, and then the picture is not guarded.
  static CameraBackground? attach(String trackId, Behind behind) {
    final glue = isSupported ? Glue.here : null;
    if (glue == null) return null;
    final half = _Half(behind);
    final guard = glue.attach(trackId, half.pointer);
    if (guard != nullptr) return CameraBackground._(trackId, guard, half);
    half.free();
    return null;
  }

  static bool get isSupported => runsOn(Platform.operatingSystem);

  @visibleForTesting
  static bool runsOn(String system) => system == 'linux' || system == 'windows';

  static const _often = Duration(milliseconds: 250);

  final String _trackId;
  final Pointer<Guard> _guard;
  _Half _half;
  CameraLook? _own;
  late final Timer _watch;
  bool _isClosed = false;

  final _state = ValueNotifier(BackgroundState.starting);

  /// Follows with a delay of up to a quarter of a second. The guard itself has none.
  ValueListenable<BackgroundState> get state => _state;

  void _look() => _state.value = _half.state;

  /// How many pictures the camera has given, whatever became of them.
  int get seen => _isClosed ? 0 : rust.seen(_half.pointer);

  Behind get behind => _half.behind;

  /// Others see it from the next picture on.
  set behind(Behind behind) {
    if (_isClosed) return;
    _half.behind = behind;
    _look();
  }

  /// Tries again after it stopped.
  void again() {
    if (_isClosed) return;
    rust.again(_half.pointer);
    _look();
  }

  /// Shows the same camera to the person alone, with something else [behind] them. There is
  /// one look at a time. Null if it doesn't work.
  CameraLook? look(Behind behind) {
    if (_isClosed) return null;
    _own?.end();
    final half = _Half(behind);
    final id = 'camera-look-${++_looks}';
    if (Glue.here!.look(_guard, half.pointer, id)) {
      return _own = CameraLook._(this, half, id);
    }
    half.free();
    return null;
  }

  static int _looks = 0;

  /// Call this once the camera has stopped, and never before.
  void close() {
    if (_isClosed) return;
    _own?.end();
    _isClosed = true;
    _watch.cancel();
    Glue.here!.detach(_guard, _trackId);
    _half.free();
  }
}

/// A camera that is in use, as the person alone sees it. See [CameraBackground.look].
class CameraLook {
  CameraLook._(this._camera, this._half, this.streamId) {
    _watch = Timer.periodic(CameraBackground._often, (_) => _look());
  }

  final CameraBackground _camera;
  final _Half _half;
  late final Timer _watch;
  bool _isOver = false;

  /// The stream that shows it. Whoever shows it lets go of it too.
  final String streamId;

  final _state = ValueNotifier(BackgroundState.starting);
  ValueListenable<BackgroundState> get state => _state;

  void _look() => _state.value = _half.state;

  /// Whether the camera has closed, or another look took its place.
  bool get isOver => _isOver;

  Behind get behind => _half.behind;
  set behind(Behind behind) {
    if (_isOver) return;
    _half.behind = behind;
    _look();
  }

  void again() {
    if (_isOver) return;
    rust.again(_half.pointer);
    _look();
  }

  /// Gives everyone what this shows, from the next picture on, and ends the look.
  void use() {
    if (_isOver) return;
    _stop();
    Glue.here!.useLook(_camera._guard);
    _camera._half.free();
    _camera
      .._half = _half
      .._look();
  }

  void end() {
    if (_isOver) return;
    _stop();
    Glue.here!.endLook(_camera._guard);
    _half.free();
  }

  void _stop() {
    _isOver = true;
    _watch.cancel();
    _camera._own = null;
  }
}

/// The Rust half of one picture.
class _Half {
  _Half(this._behind) : pointer = rust.create(_behind.number);

  final Pointer<rust.Behind> pointer;

  Behind _behind;
  Behind get behind => _behind;
  set behind(Behind behind) {
    _behind = behind;
    rust.choose(pointer, behind.number);
  }

  BackgroundState get state => BackgroundState.values[rust.state(pointer)];

  void free() => rust.free(pointer);
}
