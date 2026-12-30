import 'dart:math';
import 'dart:typed_data';

import '../sounds/tones.dart';

/// What a voice channel can sound like in the background.
///
/// The sounds are worked out here, so there are no sound files with a licence of their own.
/// Each begins again without a seam, because everything in it wraps around: what rings on
/// past the end is heard at the start.
enum Mood {
  rain('Rain', 0.035, _rain),
  tavern('Tavern', 0.047, _tavern),
  spaceship('Spaceship', 0.06, _spaceship);

  const Mood(this.title, this._loudness, this._draw);

  final String title;

  /// As a root mean square, where 1 is the most there can be. Speech in a call is about 0.2
  /// at its loudest. Low sounds seem quieter, so this makes the moods sound alike.
  final double _loudness;

  final void Function(Float32List sound, Random random) _draw;

  /// Null for one that this version does not know.
  static Mood? named(String? name) => values.asNameMap()[name];

  /// One channel of 16-bit samples at [toneRate]. It takes a moment and nothing keeps it,
  /// so call it on another thread.
  Int16List make() {
    final sound = Float32List(_seconds * toneRate);
    // The same numbers each time, so that a sound never changes.
    _draw(sound, Random(9));
    // Takes out any offset, and what no speaker can play.
    _filter(sound, _Filter.highPass(35));
    var sum = 0.0;
    for (final value in sound) {
      sum += value * value;
    }
    final strength = _loudness / sqrt(sum / sound.length);
    final samples = Int16List(sound.length);
    for (var i = 0; i < sound.length; i++) {
      samples[i] = (_softened(sound[i] * strength) * 32767).round();
    }
    return samples;
  }
}

const _seconds = 40;

/// Rounds off what sticks out, such as a loud drop. Leaves the rest almost as it is.
double _softened(double value) {
  const most = 0.35;
  return value / sqrt(1 + (value / most) * (value / most));
}

double _between(Random random, double least, double most) =>
    least + random.nextDouble() * (most - least);

/// Noise with all pitches in it.
Float32List _noise(int length, Random random) {
  final noise = Float32List(length);
  for (var i = 0; i < length; i++) {
    noise[i] = random.nextDouble() * 2 - 1;
  }
  return noise;
}

/// Adds [layer], which rises and falls slowly by [swell] in [waves] whole waves. Only whole
/// ones end where they began.
void _add(
  Float32List sound,
  Float32List layer,
  double strength, {
  double swell = 0,
  int waves = 1,
}) {
  final turn = 2 * pi * waves / sound.length;
  for (var i = 0; i < sound.length; i++) {
    sound[i] += layer[i] * strength * (1 + swell * sin(turn * i));
  }
}

/// A usual filter of second order, after the "Audio EQ Cookbook" of Robert Bristow-Johnson.
class _Filter {
  _Filter._(double b0, double b1, double b2, double a0, double a1, double a2)
    : _b0 = b0 / a0,
      _b1 = b1 / a0,
      _b2 = b2 / a0,
      _a1 = a1 / a0,
      _a2 = a2 / a0;

  factory _Filter.lowPass(double hertz) {
    final (c, a) = _turn(hertz, sqrt1_2);
    return _Filter._((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + a, -2 * c, 1 - a);
  }

  factory _Filter.highPass(double hertz) {
    final (c, a) = _turn(hertz, sqrt1_2);
    return _Filter._((1 + c) / 2, -1 - c, (1 + c) / 2, 1 + a, -2 * c, 1 - a);
  }

  /// Leaves what is around [hertz]. A higher [sharpness] leaves less beside it.
  factory _Filter.band(double hertz, double sharpness) {
    final (c, a) = _turn(hertz, sharpness);
    return _Filter._(a, 0, -a, 1 + a, -2 * c, 1 - a);
  }

  static (double, double) _turn(double hertz, double sharpness) {
    final turn = 2 * pi * hertz / toneRate;
    return (cos(turn), sin(turn) / (2 * sharpness));
  }

  final double _b0, _b1, _b2, _a1, _a2;
  double _x1 = 0, _x2 = 0, _y1 = 0, _y2 = 0;

  double pass(double x) {
    final y = _b0 * x + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}

/// Filters the whole of [sound]. It first runs over the last second, so that the start
/// follows from the end.
void _filter(Float32List sound, _Filter filter) {
  for (var i = sound.length - toneRate; i < sound.length; i++) {
    filter.pass(sound[i]);
  }
  for (var i = 0; i < sound.length; i++) {
    sound[i] = filter.pass(sound[i]);
  }
}

/// Adds a note that fades, and goes on at the start when it reaches the end. [fade] is in
/// seconds, until about a third is left. The pitch rises by [rise] times over that time.
void _ring(
  Float32List sound,
  int start,
  double hertz,
  double strength,
  double fade, {
  double rise = 0,
}) {
  final length = (fade * 7 * toneRate).round();
  final left = exp(-1 / (fade * toneRate));
  final attack = min(length, toneRate ~/ 2000);
  var level = strength;
  var turn = 0.0;
  for (var i = 0; i < length; i++) {
    final swell = i < attack ? i / attack : 1;
    sound[(start + i) % sound.length] += sin(turn) * level * swell;
    turn += 2 * pi * hertz * (1 + rise * i / (fade * toneRate)) / toneRate;
    level *= left;
  }
}

/// Adds what the walls of a room send back.
void _addRoom(Float32List sound, double amount) {
  final dry = Float32List.fromList(sound);
  // In samples. They share no factor, so that the echoes don't pile up into a pitch.
  for (final delay in const [1433, 1867, 2371, 3049]) {
    final line = Float32List(delay);
    var dull = 0.0;
    var at = 0;
    double pass(double x) {
      final echo = line[at];
      // Walls swallow the high parts first.
      dull += (echo - dull) * 0.35;
      line[at] = x + dull * 0.74;
      if (++at == delay) at = 0;
      return echo;
    }

    // Two seconds are long enough for the echoes of the end to die away.
    for (var i = sound.length - 2 * toneRate; i < sound.length; i++) {
      pass(dry[i]);
    }
    for (var i = 0; i < sound.length; i++) {
      sound[i] += pass(dry[i]) * amount / 2;
    }
  }
}

/// Steady rain outside, with single drops close by.
void _rain(Float32List sound, Random random) {
  final far = _noise(sound.length, random);
  _filter(far, _Filter.highPass(500));
  _filter(far, _Filter.lowPass(5200));
  _add(sound, far, 0.3, swell: 0.12, waves: 3);

  // On the roof.
  final low = _noise(sound.length, random);
  _filter(low, _Filter.lowPass(420));
  _add(sound, low, 0.75, swell: 0.18, waves: 5);

  // Many small drops, and few large ones. A large one makes a bubble, whose note rises.
  for (var n = 0; n < _seconds * 90; n++) {
    final near = pow(random.nextDouble(), 5) * 0.45 + 0.02;
    _ring(
      sound,
      random.nextInt(sound.length),
      _between(random, 1800, 6500),
      near.toDouble(),
      _between(random, 0.0012, 0.005),
    );
  }
  for (var n = 0; n < _seconds * 5; n++) {
    _ring(
      sound,
      random.nextInt(sound.length),
      _between(random, 480, 1300),
      _between(random, 0.04, 0.22),
      _between(random, 0.007, 0.018),
      rise: _between(random, 0.05, 0.25),
    );
  }
}

/// People at other tables, a fire and glasses. Nobody says a word: the voices are made of
/// vowels by chance.
void _tavern(Float32List sound, Random random) {
  for (var person = 0; person < 11; person++) {
    final isLow = person.isEven;
    final pitch = isLow
        ? _between(random, 92, 135)
        : _between(random, 165, 225);
    final near = _between(random, 0.35, 1);
    var at = random.nextInt(4 * toneRate);
    final end = at + sound.length;
    while (true) {
      final length = (_between(random, 1.1, 3.6) * toneRate).round();
      if (at + length > end) break;
      _murmur(sound, random, at, length, pitch, isLow ? 1 : 1.15, near);
      at += length + (_between(random, 0.5, 3.2) * toneRate).round();
    }
  }
  // Voices from across a room have lost their high parts.
  _filter(sound, _Filter.lowPass(1500));

  // Glasses and plates.
  for (var n = 0; n < _seconds ~/ 3; n++) {
    final start = random.nextInt(sound.length);
    final note = _between(random, 1900, 3100);
    final strength = _between(random, 0.03, 0.11);
    for (final (times, share, fade) in const [
      (1.0, 1.0, 0.09),
      (2.32, 0.6, 0.05),
      (4.25, 0.25, 0.02),
    ]) {
      _ring(sound, start, note * times, strength * share, fade);
    }
  }
  // Mugs and boots on wood.
  for (var n = 0; n < _seconds ~/ 2; n++) {
    _ring(
      sound,
      random.nextInt(sound.length),
      _between(random, 95, 170),
      _between(random, 0.1, 0.3),
      _between(random, 0.018, 0.035),
    );
  }
  _addRoom(sound, 0.45);

  // The fire is closer than the people, so it has less of the room.
  final fire = Float32List(sound.length);
  for (var n = 0; n < _seconds * 7; n++) {
    final start = random.nextInt(sound.length);
    final strength = 0.05 + 0.5 * pow(random.nextDouble(), 4);
    final fade = _between(random, 20, 130);
    for (var i = 0; i < fade * 7; i++) {
      fire[(start + i) % sound.length] +=
          (random.nextDouble() * 2 - 1) * strength * exp(-i / fade);
    }
  }
  _filter(fire, _Filter.highPass(900));
  _filter(fire, _Filter.lowPass(6500));
  _add(sound, fire, 0.8);
  final flames = _noise(sound.length, random);
  _filter(flames, _Filter.lowPass(260));
  _add(sound, flames, 0.35, swell: 0.3, waves: 11);
}

/// Adds the sound of someone who talks for [length] samples, without words.
void _murmur(
  Float32List sound,
  Random random,
  int start,
  int length,
  double pitch,
  double size,
  double strength,
) {
  var turn = 0.0;
  var said = 0;
  while (said < length) {
    // A syllable, between two vowels.
    final syllable = (_between(random, 0.13, 0.27) * toneRate).round();
    final throat = _Filter.band(_between(random, 290, 720) * size, 4);
    final mouth = _Filter.band(_between(random, 850, 2000) * size, 6);
    final stress = _between(random, 0.35, 1) * strength;
    // The voice falls towards the end of a sentence.
    final note =
        pitch * (1.12 - 0.25 * said / length) * _between(random, 0.94, 1.08);
    for (var i = 0; i < syllable; i++) {
      final phase = i / syllable;
      turn += note * (1 + 0.05 * sin(pi * phase)) / toneRate;
      turn -= turn.floorToDouble();
      // The vocal cords open slowly and close at once.
      final cords = turn < 0.6 ? turn * turn * (0.6 - turn) * 12 : 0.0;
      final opening = sin(pi * phase);
      sound[(start + said + i) % sound.length] +=
          (throat.pass(cords) + mouth.pass(cords) * 0.5) *
          opening *
          opening *
          stress;
    }
    said += syllable;
  }
}

/// The hum of engines somewhere below, and air from a vent.
void _spaceship(Float32List sound, Random random) {
  // Two of each, a little apart, so that they slowly swell against each other. Small
  // speakers play only the upper ones.
  for (final (hertz, strength, waves) in const [
    (55.0, 0.3, 4),
    (55.1, 0.22, 7),
    (82.5, 0.12, 5),
    (110.0, 0.16, 3),
    (110.15, 0.13, 9),
    (165.0, 0.07, 6),
    (220.0, 0.05, 4),
    (220.2, 0.04, 11),
    (330.0, 0.022, 7),
    (440.1, 0.01, 5),
  ]) {
    // Whole waves only, so that it ends where it began.
    final turn = 2 * pi * (hertz * _seconds).round() / sound.length;
    final slow = 2 * pi * waves / sound.length;
    final offset = _between(random, 0, 2 * pi);
    for (var i = 0; i < sound.length; i++) {
      sound[i] +=
          sin(turn * i) * strength * (1 + 0.25 * sin(slow * i + offset));
    }
  }
  final air = _noise(sound.length, random);
  _filter(air, _Filter.band(520, 0.6));
  _filter(air, _Filter.lowPass(1600));
  _add(sound, air, 0.3, swell: 0.15, waves: 3);

  final deep = _noise(sound.length, random);
  _filter(deep, _Filter.lowPass(130));
  // About once in 3 seconds.
  _add(sound, deep, 1.4, swell: 0.35, waves: 13);
}
