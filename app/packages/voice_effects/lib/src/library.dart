/// The functions of rust/src/lib.rs, which describes them.
@DefaultAsset('package:voice_effects/src/library.dart')
library;

import 'dart:ffi';

@Native<Void Function(Int32, Int32)>(symbol: 'voice_effects_use')
external void use(int kind, int halfSteps);

@Native<Int32 Function()>(symbol: 'voice_effects_status')
external int status();

@Native<Void Function()>(symbol: 'voice_effects_start_test')
external void startTest();

@Native<Size Function(Pointer<Int32>)>(symbol: 'voice_effects_tested')
external int tested(Pointer<Int32> rate);

@Native<Size Function(Pointer<Int16>, Size)>(symbol: 'voice_effects_end_test')
external int endTest(Pointer<Int16> sound, int length);

typedef ProcessFunction = Void Function(Pointer<Float> sound, Size length);

@Native<ProcessFunction>(symbol: 'voice_effects_process')
external void process(Pointer<Float> sound, int length);
