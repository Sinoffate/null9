import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../files/outgoing_file.dart';
import '../sounds/own_sounds.dart';
import '../sounds/tone_choice.dart';
import '../sounds/tones.dart';
import '../theme/theme_file.dart';
import 'sound_pack.dart';

/// The sounds that a pack from [choices] would have. The original ones are not among them,
/// because everyone has those.
List<Tone> tonesToShare(Map<Tone, ToneChoice> choices) => [
  for (final tone in packTones)
    if (choices[tone] case final choice?
        when choice.file != null || choice.style != ToneStyle.original)
      tone,
];

/// The sounds that someone chose, as the file of a pack to share. How loud they are stays
/// with the person, and so do the names of their files.
///
/// Throws a [SoundPackException] if a sound can't be shared, or if there is none.
Future<Uint8List> packOf(
  String name,
  Map<Tone, ToneChoice> choices,
  OwnSounds own,
) async {
  final sounds = <Tone, Int16List>{};
  for (final tone in tonesToShare(choices)) {
    final choice = choices[tone]!;
    sounds[tone] = switch (choice.file) {
      null => tone.samples(choice.style),
      final file =>
        await own.read(file) ??
            (throw SoundPackException(
              'Your file for "${tone.title}" can\'t be played. Choose it again.',
            )),
    };
  }
  if (sounds.isEmpty) {
    throw const SoundPackException(
      'You use only the original sounds. Choose files of your own for some of them '
      'first.',
    );
  }
  // Checking several seconds of sound would hold up the screen.
  return Isolate.run(() => writeSoundPack(SoundPack(name, sounds)));
}

/// The [file] of a pack called [name], to send with a message.
OutgoingFile soundPackAttachment(String name, Uint8List file) => OutgoingFile(
  name: soundPackFileName(name),
  size: file.length,
  open: () => Stream.value(file),
);

String soundPackFileName(String name) =>
    '${plainFileName(name, ifEmpty: 'sounds')}.$soundPackEnding';

/// What to choose for every sound so that [pack] plays. Keeps how loud each one is, and
/// whether it is off. Throws a [SoundPackException] if there is no room for its sounds.
///
/// To undo it, choose [before] again. Its files stay until the app starts the next time.
Future<Map<Tone, ToneChoice>> choicesFor(
  SoundPack pack,
  Map<Tone, ToneChoice> before,
  OwnSounds own,
) async {
  try {
    return {
      ...before,
      for (final tone in packTones)
        tone: switch ((pack.sounds[tone], before[tone] ?? const ToneChoice())) {
          (null, final choice) => choice.withStyle(ToneStyle.original),
          (final samples?, final choice) => choice.withFile(
            await own.keep(samples, pack.name),
          ),
        },
    };
  } on FileSystemException {
    throw const SoundPackException(
      'Null9 could not keep these sounds on this device. Its disk may be full.',
    );
  }
}
