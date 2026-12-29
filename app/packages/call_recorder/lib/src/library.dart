/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:call_recorder/src/library.dart')
library;

import 'dart:ffi';

final class Progress extends Struct {
  @Int32()
  external int status;
  @Uint64()
  external int samples;
}

@Native<Int32 Function(Pointer<Uint8>, Size)>(symbol: 'recorder_start')
external int start(Pointer<Uint8> path, int length);

@Native<Void Function()>(symbol: 'recorder_stop')
external void stop();

@Native<Void Function(Uint64, Double)>(symbol: 'recorder_set_volume')
external void setVolume(int source, double volume);

@Native<Progress Function()>(symbol: 'recorder_progress')
external Progress progress();

@Native<Int64 Function(Pointer<Uint8>, Size)>(symbol: 'recorder_free_space')
external int freeSpace(Pointer<Uint8> path, int length);

@Native<Void Function(Uint64, Pointer<Void>, Int32, Size, Size)>(
  symbol: 'recorder_take',
)
external void take(
  int source,
  Pointer<Void> sound,
  int rate,
  int channels,
  int frames,
);
