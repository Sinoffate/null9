import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import '../sounds/join_sounds.dart';
import '../sounds/own_sounds.dart';
import '../sounds/tones.dart';
import '../sounds/wav_reader.dart';
import '../theme/theme_file.dart';

/// The largest file of a sound pack that is read. Many web proxies refuse more.
const largestSoundPack = 1000 * 1000;

/// What the name of such a file ends with.
const soundPackEnding = 'null9sounds';

const _maxSamples = maxSoundSeconds * toneRate;

/// Why a sound pack was refused, in words for the person.
class SoundPackException implements Exception {
  const SoundPackException(this.message, {this.title});

  final String message;

  /// The most important part, in front of [message], if that is long.
  final String? title;

  @override
  String toString() => message;
}

const _notAPack = SoundPackException('This is not a Null9 sound pack.');
const _tooLarge = SoundPackException(
  'This file is too large for a sound pack.',
);

/// The names of the sounds in a file. The sounds of a recording and of whispers are no
/// [Tone]s, so no pack can hold them. Servers and apps refuse a pack with any other name.
const _names = {
  Tone.mute: 'mute',
  Tone.unmute: 'unmute',
  Tone.deafen: 'deafen',
  Tone.undeafen: 'undeafen',
  Tone.join: 'join',
  Tone.arrive: 'arrive',
  Tone.depart: 'depart',
  Tone.stillThere: 'still_there',
};

/// The sounds that a pack can hold. Those that came later stay as the person has them.
final List<Tone> packTones = List.unmodifiable(_names.keys);

/// A set of the app's own sounds, which can come from a stranger. Every sound in it is safe
/// to play: none is too loud, and none that has to be heard is silent.
class SoundPack {
  const SoundPack._(this.name, this.sounds, this.ids, this.quieted);

  /// The only way to make one. Makes sounds quieter that are too loud, and throws a
  /// [SoundPackException] if something else is wrong.
  factory SoundPack(String name, Map<Tone, Int16List> sounds) {
    if (themeNameProblem(name, of: 'sound pack') case final problem?) {
      throw SoundPackException(problem);
    }
    if (sounds.isEmpty) {
      throw const SoundPackException('A sound pack needs at least one sound.');
    }
    final checked = {
      for (final MapEntry(key: tone, value: samples) in sounds.entries)
        tone: _checked(tone, samples),
    };
    return SoundPack._(
      name,
      checked,
      {
        for (final MapEntry(key: tone, value: samples) in checked.entries)
          tone: OwnSounds.idOf(samples),
      },
      {
        for (final tone in sounds.keys)
          if (OwnSounds.idOf(sounds[tone]!) != OwnSounds.idOf(checked[tone]!))
            tone,
      },
    );
  }

  final String name;

  /// Null9 plays its own for those that are not here.
  final Map<Tone, Int16List> sounds;

  /// Under what [OwnSounds] keeps each of [sounds]. Equal sounds have the same one.
  final Map<Tone, String> ids;

  /// The sounds that were too loud.
  final Set<Tone> quieted;

  static Int16List _checked(Tone tone, Int16List samples) {
    if (samples.isEmpty || samples.length > _maxSamples) {
      throw SoundPackException(
        'The sound for "${tone.title}" is longer than $maxSoundSeconds seconds, or '
        'empty.',
      );
    }
    final quieter = tamed(samples);
    // Afterwards, because something too loud that nobody can hear would hide the rest.
    if (tone.minVolume > 0 && !_canBeHeard(quieter)) {
      throw SoundPackException(
        'People could miss it, or hear it too late. It has to be loud enough from the '
        'start.',
        title: '"${tone.title}" is too quiet',
      );
    }
    return quieter.asUnmodifiableView();
  }
}

/// How strong the loudest moment has to be, as a part of the most possible. The built-in
/// sounds are about five times as strong.
const _faintest = 0.03;

/// Whether small speakers and most ears would get something of [samples]. Counts only what
/// lies between very low and very high, so that a hum or a whistle that nobody hears does
/// not pass for a sound. It also has to begin soon, or it could come after the next sound.
bool _canBeHeard(Int16List samples) {
  final kept = Float64List.fromList([
    for (final value in samples.take(toneRate ~/ 2)) value / 32768,
  ]);
  // Each round takes away more of what is outside.
  for (var round = 0; round < 3; round++) {
    _keepBetween(kept, 150, 8000);
  }
  const moment = toneRate ~/ 10;
  var sum = 0.0;
  var most = 0.0;
  for (var i = 0; i < kept.length; i++) {
    sum += kept[i] * kept[i];
    if (i >= moment) sum -= kept[i - moment] * kept[i - moment];
    most = max(most, sum);
  }
  return sqrt(most / moment) >= _faintest;
}

/// Takes away what lies below [low] or above [high], both in hertz.
void _keepBetween(Float64List sound, double low, double high) {
  double share(double pitch) => 1 - exp(-2 * pi * pitch / toneRate);
  final slowly = share(low);
  final quickly = share(high);
  var slow = 0.0;
  var quick = 0.0;
  for (var i = 0; i < sound.length; i++) {
    quick += (sound[i] - quick) * quickly;
    slow += (quick - slow) * slowly;
    sound[i] = quick - slow;
  }
}

/// [pack] as a file that people can share. Throws a [SoundPackException] if it gets too
/// large.
Uint8List writeSoundPack(SoundPack pack) {
  final bytes = utf8.encode(
    jsonEncode({
      'null9_sounds': 1,
      'name': pack.name,
      'sounds': {
        for (final MapEntry(key: tone, value: samples) in pack.sounds.entries)
          _names[tone]!: base64Encode(joinSoundToBytes(samples)),
      },
    }),
  );
  if (bytes.length > largestSoundPack) {
    throw _tooLong(pack.sounds);
  }
  return bytes;
}

SoundPackException _tooLong(Map<Tone, Int16List> sounds) {
  String seconds(int samples) =>
      (samples / toneRate).toStringAsFixed(1).replaceFirst('.0', '');
  final all = sounds.values.fold(0, (sum, samples) => sum + samples.length);
  final [first, second, ...] = sounds.entries.toList()
    ..sort((a, b) => b.value.length - a.value.length);
  return SoundPackException(
    'Yours last ${seconds(all)}. The longest are "${first.key.title}" with '
    '${seconds(first.value.length)} and "${second.key.title}" with '
    '${seconds(second.value.length)}.',
    title: 'All sounds together can last about 7 seconds',
  );
}

/// Reads a sound pack that may come from a stranger, on a thread of its own. Throws a
/// [SoundPackException] at anything that [writeSoundPack] would not have written.
Future<SoundPack> readSoundPack(List<int> bytes) async {
  if (bytes.length > largestSoundPack) throw _tooLarge;
  return Isolate.run(() => readSoundPackHere(bytes));
}

/// The same, on this thread.
SoundPack readSoundPackHere(List<int> bytes) {
  if (bytes.length > largestSoundPack) throw _tooLarge;
  final Object? json;
  try {
    json = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    throw _notAPack;
  }
  if (json case {'null9_sounds': final int version} when version > 1) {
    throw const SoundPackException(
      'This sound pack needs a newer version of Null9.',
    );
  }
  if (json is! Map || json.length != 3) throw _notAPack;
  if (json
      case {
        'null9_sounds': 1,
        'name': final String name,
        'sounds': final Map<String, Object?> sounds,
      }
      when themeNameProblem(name) == null) {
    final tones = {
      for (final MapEntry(:key, :value) in _names.entries) value: key,
    };
    return SoundPack(name, {
      for (final MapEntry(:key, :value) in sounds.entries)
        tones[key] ?? (throw _notAPack): _samples(value),
    });
  }
  throw _notAPack;
}

Int16List _samples(Object? text) {
  if (text is! String) throw _notAPack;
  final Uint8List bytes;
  try {
    bytes = base64Decode(text);
  } on FormatException {
    throw _notAPack;
  }
  if (bytes.length > _maxSamples * 2) throw _notAPack;
  return joinSoundFromBytes(bytes) ?? (throw _notAPack);
}

/// Whether a file calls itself a sound pack and is small enough to load. Only its content
/// proves that it is one.
bool mayBeSoundPack({required String name, required int size}) =>
    size <= largestSoundPack &&
    name.toLowerCase().endsWith('.$soundPackEnding');
