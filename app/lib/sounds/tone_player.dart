import 'dart:typed_data';

import 'own_sounds.dart';
import 'sound_player.dart';
import 'tone_choice.dart';
import 'tones.dart';

/// Plays the sound that the person chose for a [Tone].
class TonePlayer {
  const TonePlayer(this._player, this.own);

  /// Null where Null9 can't play one.
  static TonePlayer? forThisSystem() => switch (SoundPlayer.forThisSystem()) {
    null => null,
    final player => TonePlayer(player, const OwnSounds()),
  };

  final SoundPlayer _player;
  final OwnSounds own;

  /// Answers whether that was the chosen sound. If the person's own can't be played, the
  /// original one is, so that muting never goes silent.
  Future<bool> play(Tone tone, ToneChoice choice, {String? speakerId}) async {
    final file = choice.file;
    final mine = file == null ? null : await own.read(file);
    if (choice.volume > 0) {
      final samples = mine ?? tone.samples(choice.style);
      await _player.play(
        Int16List.fromList([
          for (final sample in samples) (sample * choice.volume).round(),
        ]),
        speakerId: speakerId,
      );
    }
    return file == null || mine != null;
  }
}
