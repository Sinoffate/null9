/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:soundboard/src/library.dart')
library;

import 'dart:ffi';

final class Reading extends Struct {
  @Int32()
  external int status;
  @Double()
  external double seconds;
  external Pointer<Int16> sound;
  @Size()
  external int length;
}

/// Takes 10 ms of sound, on any thread.
typedef CaptureFunction = Void Function(Pointer<Int16> sound, Size length);
typedef Capture = Pointer<NativeFunction<CaptureFunction>>;

@Native<Reading Function(Pointer<Uint8>, Size)>(symbol: 'soundboard_read')
external Reading read(Pointer<Uint8> file, int length);

@Native<Void Function(Pointer<Int16>, Size)>(symbol: 'soundboard_free')
external void free(Pointer<Int16> sound, int length);

@Native<Void Function(Capture)>(symbol: 'soundboard_prepare')
external void prepare(Capture capture);

@Native<Void Function(Pointer<Int16>, Size, Capture)>(symbol: 'soundboard_play')
external void play(Pointer<Int16> sound, int length, Capture capture);

@Native<Void Function()>(symbol: 'soundboard_stop')
external void stop();

@Native<Int64 Function()>(symbol: 'soundboard_position')
external int position();
