/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:voice_cleaner/src/library.dart')
library;

import 'dart:ffi';

@Native<Void Function()>(symbol: 'voice_cleaner_start')
external void start();

@Native<Void Function()>(symbol: 'voice_cleaner_stop')
external void stop();

@Native<Void Function(Bool)>(symbol: 'voice_cleaner_rest')
external void rest(bool rests);

@Native<Int32 Function()>(symbol: 'voice_cleaner_status')
external int status();

@Native<Int32 Function()>(symbol: 'voice_cleaner_slowest')
external int slowest();

@Native<Void Function(Bool)>(symbol: 'voice_cleaner_listen')
external void listen(bool listens);

@Native<Uint32 Function()>(symbol: 'voice_cleaner_loud')
external int loud();

@Native<Uint32 Function()>(symbol: 'voice_cleaner_flat')
external int flat();

@Native<Uint32 Function()>(symbol: 'voice_cleaner_voiced')
external int voiced();

@Native<Void Function(Bool)>(symbol: 'voice_cleaner_night')
external void night(bool isOn);

@Native<Void Function(Bool)>(symbol: 'voice_cleaner_night_open')
external void nightOpen(bool isOpen);

@Native<Int32 Function()>(symbol: 'voice_cleaner_night_status')
external int nightStatus();

@Native<Bool Function()>(symbol: 'voice_cleaner_night_room')
external bool nightRoom();

@Native<Float Function()>(symbol: 'voice_cleaner_night_lift')
external double nightLift();

typedef ProcessFunction = Void Function(Pointer<Float> sound, Size length);

@Native<ProcessFunction>(symbol: 'voice_cleaner_process')
external void process(Pointer<Float> sound, int length);
