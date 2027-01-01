import 'package:flutter/foundation.dart';

import '../sounds/tone_choice.dart';
import '../sounds/tones.dart';
import 'sound_pack.dart';

/// What the app remembers about the sound pack that someone chose. The sounds themselves are
/// ordinary choices, so people can change each one.
@immutable
class PackInUse {
  const PackInUse({
    required this.name,
    required this.ids,
    this.from,
    this.source,
  });

  /// Null if that can't be read.
  static PackInUse? fromJson(Object? json) {
    if (json case {
      'name': final String name,
      'ids': final Map<String, Object?> ids,
    }) {
      final tones = Tone.values.asNameMap();
      return PackInUse(
        name: name,
        from: _text(json['from']),
        source: _text(json['source']),
        ids: {
          for (final MapEntry(:key, :value) in ids.entries)
            if ((tones[key], value) case (final tone?, final String id))
              tone: id,
        },
      );
    }
    return null;
  }

  static String? _text(Object? value) => value is String ? value : null;

  final String name;

  /// The ids of its sounds, as in [OwnSound.id].
  final Map<Tone, String> ids;

  /// Who shared it. Null if it came from a file.
  final String? from;

  /// The id of the file or of the entry in a server's list.
  final String? source;

  /// Whether any of its sounds is still among [choices].
  bool isIn(Map<Tone, ToneChoice> choices) => countIn(choices) > 0;

  /// Whether [choices] are exactly this pack.
  bool isAll(Map<Tone, ToneChoice> choices) => isPack(ids, choices);

  /// How many of its sounds are still among [choices].
  int countIn(Map<Tone, ToneChoice> choices) => ids.entries
      .where((sound) => choices[sound.key]?.file?.id == sound.value)
      .length;

  Map<String, Object?> toJson() => {
    'name': name,
    'from': ?from,
    'source': ?source,
    'ids': {for (final MapEntry(:key, :value) in ids.entries) key.name: value},
  };
}

/// Whether [choices] are the sounds with these [ids], and the original ones for the rest.
bool isPack(Map<Tone, String> ids, Map<Tone, ToneChoice> choices) =>
    packTones.every((tone) {
      final choice = choices[tone] ?? const ToneChoice();
      return choice.file?.id == ids[tone] &&
          (choice.file != null || choice.style == ToneStyle.original);
    });
