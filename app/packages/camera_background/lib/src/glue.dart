import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'library.dart' as rust;

/// The guard of one camera.
final class Guard extends Opaque {}

typedef _Attach<Answer> = Answer Function(
  Pointer<Utf8> trackId,
  Pointer<NativeFunction<rust.PictureFunction>> picture,
  Pointer<rust.Behind> behind,
);

/// The functions of native/camera_background_plugin.cc, which describes them.
class Glue {
  Glue._(this._library);

  final DynamicLibrary _library;

  /// Null if it isn't there.
  static final Glue? here = _open();

  static Glue? _open() {
    try {
      return Glue._(
        DynamicLibrary.open(
          gluePath(Platform.operatingSystem, Platform.resolvedExecutable),
        ),
      );
    } on ArgumentError {
      return null;
    }
  }

  late final _attach = _library
      .lookupFunction<_Attach<Pointer<Guard>>, _Attach<Pointer<Guard>>>(
        'camera_background_attach',
      );
  late final _detach = _library
      .lookupFunction<
        Void Function(Pointer<Guard>, Pointer<Utf8>),
        void Function(Pointer<Guard>, Pointer<Utf8>)
      >('camera_background_detach');
  late final _look = _library
      .lookupFunction<
        Bool Function(Pointer<Guard>, Pointer<rust.Behind>, Pointer<Utf8>),
        bool Function(Pointer<Guard>, Pointer<rust.Behind>, Pointer<Utf8>)
      >('camera_background_look');
  late final endLook = _library
      .lookupFunction<
        Void Function(Pointer<Guard>),
        void Function(Pointer<Guard>)
      >('camera_background_end_look');
  late final useLook = _library
      .lookupFunction<
        Void Function(Pointer<Guard>),
        void Function(Pointer<Guard>)
      >('camera_background_use_look');

  Pointer<Guard> attach(String trackId, Pointer<rust.Behind> behind) => using(
    (arena) => _attach(
      trackId.toNativeUtf8(allocator: arena),
      Native.addressOf(rust.picture),
      behind,
    ),
  );

  void detach(Pointer<Guard> guard, String trackId) =>
      using((arena) => _detach(guard, trackId.toNativeUtf8(allocator: arena)));

  bool look(Pointer<Guard> guard, Pointer<rust.Behind> behind, String id) =>
      using((arena) => _look(guard, behind, id.toNativeUtf8(allocator: arena)));
}

/// Where native/camera_background_plugin.cc is, for an app whose program is at [program].
///
/// A whole path, so that nothing in another folder can take its place.
@visibleForTesting
String gluePath(String system, String program) {
  final isWindows = system == 'windows';
  final folder = program.substring(
    0,
    program.lastIndexOf(isWindows ? r'\' : '/'),
  );
  return isWindows
      ? '$folder\\camera_background_plugin.dll'
      : '$folder/lib/libcamera_background_plugin.so';
}
