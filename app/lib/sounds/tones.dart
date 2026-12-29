import 'dart:math';
import 'dart:typed_data';

/// Samples a second.
const toneRate = 48000;

/// The sounds that say what just happened in the person's call.
///
/// They are worked out here, so there are no sound files with a licence of their own.
/// Closing falls in pitch and opening rises, and deafening has a note more. None is lower
/// than small laptop speakers can play well.
enum Tone {
  mute('Mute', [660, 440]),
  unmute('Unmute', [440, 660]),
  deafen('Deafen', [587, 440, 330]),
  undeafen('Undeafen', [330, 440, 587]),

  /// This person is in the call now. A note more than any other, so that nobody takes it
  /// for being heard again.
  join('You join', [392, 523, 659, 784], minVolume: 0),

  /// Someone else is. It falls and rises again, unlike the sounds about the microphone.
  arrive('Someone joins', [784, 587, 784], minVolume: 0),

  /// The same upside down.
  depart('Someone leaves', [587, 784, 587], minVolume: 0);

  const Tone(this.title, this._notes, {this.minVolume = 0.1});

  final String title;

  /// In hertz.
  final List<double> _notes;

  /// Muting and deafening are never silent by themselves. Someone who hears "mute" but not
  /// "unmute" would believe that they are muted. Those can only be turned off together.
  final double minVolume;

  /// Of the loudest possible sound, so that the usual volume of a half is a quiet one.
  static const _loudness = 0.4;

  /// One channel of 16-bit samples.
  Int16List samples(ToneStyle style) => _samples(_notes, style, _loudness);
}

/// Someone records the call. Three equal notes, unlike all the others. It is not a [Tone],
/// because nobody can choose another sound for it, turn it off or make it quieter.
Int16List recordingSound() =>
    _samples(const [880, 880, 880], ToneStyle.original, 0.2);

/// Someone starts to whisper to this person.
Int16List whisperSound() => _samples(const [988, 1319], ToneStyle.soft, 0.2);

/// The person holds the key of a whisper, and nobody hears them.
Int16List nobodyHearsSound() =>
    _samples(const [294, 294], ToneStyle.retro, 0.25);

Int16List _samples(List<double> notes, ToneStyle style, double loudness) {
  final length = style.noteLength * toneRate;
  final result = Int16List((length * notes.length).round());
  final strength = style.overtones.values.fold(1.0, (a, b) => a + b);
  var phase = 0.0;
  for (var i = 0; i < result.length; i++) {
    final note = min(i ~/ length, notes.length - 1);
    phase += 2 * pi * notes[note] * style.pitch / toneRate;
    final place = (i / length - note).clamp(0.0, 1.0);
    var wave = sin(phase);
    for (final MapEntry(key: times, value: part) in style.overtones.entries) {
      wave += sin(phase * times) * part;
    }
    result[i] = (wave / strength * style._swell(place) * loudness * 32767)
        .round();
  }
  return result;
}

/// How the built-in sounds are played. Each keeps the notes of the [Tone], so closing always
/// falls and opening always rises.
enum ToneStyle {
  original('Original', noteLength: 0.09),
  soft('Soft', noteLength: 0.13, pitch: 0.8),
  bells(
    'Bells',
    noteLength: 0.14,
    pitch: 2,
    overtones: {2: 0.4, 3: 0.2},
    rings: true,
  ),
  retro('Retro', noteLength: 0.06, overtones: {3: 0.33, 5: 0.2, 7: 0.14});

  const ToneStyle(
    this.title, {
    required this.noteLength,
    this.pitch = 1,
    this.overtones = const {},
    this.rings = false,
  });

  final String title;

  /// In seconds.
  final double noteLength;

  /// How many times higher than the original.
  final double pitch;

  /// How strong each multiple of the note is, next to the note itself.
  final Map<int, double> overtones;

  /// Whether each note is struck and fades, like a bell.
  final bool rings;

  /// Each note swells and fades, so that nothing clicks.
  double _swell(double place) => rings
      ? min(place * 20, 1) * exp(-4 * place) * min((1 - place) * 10, 1)
      : pow(sin(pi * place).clamp(0, 1), this == soft ? 1.5 : 0.6).toDouble();
}
