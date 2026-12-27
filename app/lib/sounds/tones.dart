import 'dart:math';
import 'dart:typed_data';

/// Samples a second.
const toneRate = 48000;

/// The sounds that say what just happened in the call.
///
/// They are worked out here, so there are no sound files with a licence of their own.
/// Closing falls in pitch and opening rises, and deafening has a note more. None is lower
/// than small laptop speakers can play well.
enum Tone {
  mute([660, 440]),
  unmute([440, 660]),
  deafen([587, 440, 330]),
  undeafen([330, 440, 587]),

  /// Someone records the call. Three equal notes, unlike all the others.
  recording([880, 880, 880]);

  const Tone(this._notes);

  /// In hertz.
  final List<double> _notes;

  static const _noteLength = 0.09;

  /// Of the loudest possible sound.
  static const _loudness = 0.2;

  /// One channel of 16-bit samples.
  Int16List get samples {
    const length = _noteLength * toneRate;
    final result = Int16List((length * _notes.length).round());
    var phase = 0.0;
    for (var i = 0; i < result.length; i++) {
      final note = min(i ~/ length, _notes.length - 1);
      phase += 2 * pi * _notes[note] / toneRate;
      // Each note swells and fades, so that nothing clicks.
      final swell = pow(sin(pi * (i / length - note).clamp(0, 1)), 0.6);
      result[i] = (sin(phase) * swell * _loudness * 32767).round();
    }
    return result;
  }
}
