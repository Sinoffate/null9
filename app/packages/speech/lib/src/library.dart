/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:speech/src/library.dart')
library;

import 'dart:ffi';

final class Spoken extends Struct {
  @Int32()
  external int status;
  @Uint32()
  external int rate;
  external Pointer<Int16> sound;
  @Size()
  external int length;
}

final class Words extends Struct {
  external Pointer<Uint8> text;
  @Size()
  external int length;
}

@Native<Spoken Function(Pointer<Uint8>, Size, Pointer<Uint8>, Size, Double)>(
  symbol: 'speech_speak',
)
external Spoken speak(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint8> voice,
  int voiceLength,
  double speed,
);

@Native<Words Function()>(symbol: 'speech_voices')
external Words voices();

@Native<Void Function(Pointer<Int16>, Size)>(symbol: 'speech_free_sound')
external void freeSound(Pointer<Int16> sound, int length);

@Native<Void Function(Pointer<Uint8>, Size)>(symbol: 'speech_free_words')
external void freeWords(Pointer<Uint8> text, int length);
