import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'src/library.dart' as rust;

/// What a voice can sound like. It hides nobody: a changed voice can be changed back.
sealed class VoiceEffect {
  const VoiceEffect._(this._kind, [this._halfSteps = 0]);

  /// Higher (above 0) or lower (below 0), by up to 12 half steps.
  const factory VoiceEffect.pitch(int halfSteps) = PitchEffect;

  /// The narrow voice of a two-way radio.
  static const VoiceEffect radio = _Fixed(2);

  /// A robot that follows the voice up and down.
  static const VoiceEffect robotWithMelody = _Fixed(3);

  /// A robot that always talks at the same height.
  static const VoiceEffect robotWithOneTone = _Fixed(4);

  /// See `effect_from` in rust/src/engine.rs.
  final int _kind;
  final int _halfSteps;
}

final class PitchEffect extends VoiceEffect {
  const PitchEffect(this.halfSteps)
    : assert(halfSteps >= -12 && halfSteps <= 12),
      super._(1, halfSteps);

  final int halfSteps;

  @override
  bool operator ==(Object other) =>
      other is PitchEffect && other.halfSteps == halfSteps;

  @override
  int get hashCode => halfSteps.hashCode;
}

final class _Fixed extends VoiceEffect {
  const _Fixed(super.kind) : super._();
}

/// The same order as `Status` in rust/src/engine.rs.
enum EffectStatus {
  off,

  /// Chosen, but nobody hears it yet. That takes 50 ms of sound from the microphone.
  starting,
  on,

  /// Something went wrong. Only silence comes out of the microphone until the next
  /// [VoiceEffects.use], never the person's own voice.
  failed,
}

/// What the person said during a test, as others would have heard it.
typedef TestSound = ({Int16List samples, int rate});

/// Changes how the microphone sounds, on this device, before anything is encrypted or sent.
///
/// The app has one microphone, so there is only one of these. It has no effect until WebRTC
/// hands its sound to [process].
abstract final class VoiceEffects {
  /// What WebRTC has to call with every 10 ms of sound, after noise is removed.
  static Pointer<NativeFunction<rust.ProcessFunction>> get process =>
      Native.addressOf(rust.process);

  /// Changes over without a click. Null is the person's own voice. This is also the way to
  /// try again after a failure.
  static void use(VoiceEffect? effect) =>
      rust.use(effect?._kind ?? 0, effect?._halfSteps ?? 0);

  static EffectStatus get status => EffectStatus.values[rust.status()];

  /// How long a test can be. After that it keeps nothing more.
  static const testLength = Duration(seconds: 5);

  /// Keeps what the microphone hears in memory, with the effect in use. Until [endTest],
  /// only silence comes out of the microphone. Starting again forgets the last test.
  static void startTest() => rust.startTest();

  /// How much the test has kept so far.
  static Duration get tested {
    final (length, rate) = _tested();
    return Duration(microseconds: length * 1000000 ~/ rate);
  }

  /// Ends the test and forgets it. Null if there was no sound.
  static TestSound? endTest() {
    final (length, rate) = _tested();
    // A little may be added until the end, which is left out.
    if (length == 0) {
      rust.endTest(nullptr, 0);
      return null;
    }
    final sound = calloc<Int16>(length);
    try {
      final copied = rust.endTest(sound, length);
      return (
        samples: Int16List.fromList(sound.asTypedList(copied)),
        rate: rate,
      );
    } finally {
      sound.asTypedList(length).fillRange(0, length, 0);
      calloc.free(sound);
    }
  }

  static (int length, int rate) _tested() {
    final rate = calloc<Int32>();
    try {
      final length = rust.tested(rate);
      return (length, rate.value);
    } finally {
      calloc.free(rate);
    }
  }
}
