/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:camera_background/src/library.dart')
library;

import 'dart:ffi';

/// What the Rust half keeps about one camera.
final class Behind extends Opaque {}

@Native<Pointer<Behind> Function(Uint32)>(symbol: 'camera_background_new')
external Pointer<Behind> create(int choice);

@Native<Void Function(Pointer<Behind>, Uint32)>(
  symbol: 'camera_background_choose',
)
external void choose(Pointer<Behind> behind, int choice);

@Native<Void Function(Pointer<Behind>)>(symbol: 'camera_background_again')
external void again(Pointer<Behind> behind);

@Native<Int32 Function(Pointer<Behind>)>(symbol: 'camera_background_state')
external int state(Pointer<Behind> behind);

@Native<Uint32 Function(Pointer<Behind>)>(symbol: 'camera_background_seen')
external int seen(Pointer<Behind> behind);

@Native<Void Function(Pointer<Behind>)>(symbol: 'camera_background_free')
external void free(Pointer<Behind> behind);

typedef PictureFunction = Int32 Function(
  Pointer<Behind> behind,
  Pointer<Void> parts,
  Int32 width,
  Int32 height,
  Pointer<Uint8> out,
  Size length,
);

@Native<PictureFunction>(symbol: 'camera_background_picture')
external int picture(
  Pointer<Behind> behind,
  Pointer<Void> parts,
  int width,
  int height,
  Pointer<Uint8> out,
  int length,
);
