/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:voice_messages/src/library.dart')
library;

import 'dart:ffi';

final class Bytes extends Struct {
  external Pointer<Uint8> bytes;
  @Size()
  external int length;
}

@Native<Pointer<Void> Function()>(symbol: 'voice_messages_record')
external Pointer<Void> record();

@Native<Int64 Function(Pointer<Void>, Pointer<Int16>, Size)>(
  symbol: 'voice_messages_take',
)
external int take(Pointer<Void> recorder, Pointer<Int16> sound, int length);

@Native<Bytes Function(Pointer<Void>)>(symbol: 'voice_messages_finish')
external Bytes finish(Pointer<Void> recorder);

@Native<Void Function(Pointer<Void>)>(symbol: 'voice_messages_drop_recording')
external void dropRecording(Pointer<Void> recorder);

@Native<Void Function(Pointer<Uint8>, Size)>(symbol: 'voice_messages_free_file')
external void freeFile(Pointer<Uint8> bytes, int length);

@Native<Pointer<Void> Function(Pointer<Uint8>, Size)>(
  symbol: 'voice_messages_open',
)
external Pointer<Void> open(Pointer<Uint8> file, int length);

@Native<Int64 Function(Pointer<Void>)>(symbol: 'voice_messages_length')
external int lengthOf(Pointer<Void> message);

@Native<Void Function(Pointer<Void>)>(symbol: 'voice_messages_close')
external void close(Pointer<Void> message);

@Native<Pointer<Void> Function(Pointer<Void>, Uint64, Uint32)>(
  symbol: 'voice_messages_play',
)
external Pointer<Void> play(Pointer<Void> message, int from, int percent);

@Native<Int64 Function(Pointer<Void>)>(symbol: 'voice_messages_left')
external int left(Pointer<Void> player);

@Native<Int64 Function(Pointer<Void>, Pointer<Int16>, Size)>(
  symbol: 'voice_messages_next',
)
external int next(Pointer<Void> player, Pointer<Int16> sound, int length);

@Native<Void Function(Pointer<Void>)>(symbol: 'voice_messages_end')
external void end(Pointer<Void> player);
