import 'dart:typed_data';

import '../sounds/own_sounds.dart';
import '../sounds/tone_choice.dart';
import '../sounds/tones.dart';
import 'sound_pack.dart';

/// The sounds that someone chose, as a pack to share. Leaves out the original ones, because
/// everyone has those. How loud they are stays with the person.
///
/// Throws a [SoundPackException] if a sound can't be shared, or if there is none.
Future<SoundPack> packOf(
  String name,
  Map<Tone, ToneChoice> choices,
  OwnSounds own,
) async {
  final sounds = <Tone, Int16List>{};
  for (final MapEntry(key: tone, value: choice) in choices.entries) {
    if (choice.file case final file?) {
      sounds[tone] =
          await own.read(file) ??
          (throw SoundPackException(
            'Your file for "${tone.title}" can\'t be played. Choose it again.',
          ));
    } else if (choice.style != ToneStyle.original) {
      sounds[tone] = tone.samples(choice.style);
    }
  }
  if (sounds.isEmpty) {
    throw const SoundPackException(
      'You use only the original sounds, which everyone has.',
    );
  }
  return SoundPack(name, sounds);
}

/// What to choose for every sound so that [pack] plays. Keeps how loud each one is, and
/// whether it is off.
///
/// To undo it, choose [before] again. Its files stay until the app starts the next time.
Future<Map<Tone, ToneChoice>> choicesFor(
  SoundPack pack,
  Map<Tone, ToneChoice> before,
  OwnSounds own,
) async => {
  for (final tone in Tone.values)
    tone: switch ((pack.sounds[tone], before[tone] ?? const ToneChoice())) {
      (null, final choice) => choice.withStyle(ToneStyle.original),
      (final samples?, final choice) => choice.withFile(
        await own.keep(samples, pack.name),
      ),
    },
};
