import 'package:flutter/foundation.dart';

import 'tones.dart';

/// A copy of a sound file that the person picked.
@immutable
class OwnSound {
  const OwnSound({required this.id, required this.name});

  static final _id = RegExp(r'^[0-9a-f]{64}$');

  /// Null if this can't be one. The ID names a file, so nothing else may get in.
  static OwnSound? tryParse(Object? id, Object? name) =>
      id is String && _id.hasMatch(id)
      ? OwnSound(id: id, name: name is String ? name : 'Your file')
      : null;

  /// Made from the sound itself, so equal sounds have the same one.
  final String id;

  /// What the person's file was called.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is OwnSound && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// Which sound the person wants for a [Tone], and how loud.
@immutable
class ToneChoice {
  const ToneChoice({
    this.style = ToneStyle.original,
    this.file,
    this.volume = 0.5,
  });

  /// Reads what was saved for [tone]. Anything unreadable gets its default.
  factory ToneChoice.fromJson(Tone tone, Object? json) {
    const defaults = ToneChoice();
    if (json is! Map) return defaults;
    final volume = json['volume'];
    return ToneChoice(
      style: ToneStyle.values.asNameMap()[json['style']] ?? defaults.style,
      file: OwnSound.tryParse(json['file'], json['name']),
      volume: volume is num && volume.isFinite
          ? volume.toDouble().clamp(tone.minVolume, 1)
          : defaults.volume,
    );
  }

  final ToneStyle style;

  /// Used instead of [style], unless it is null.
  final OwnSound? file;

  /// From [Tone.minVolume] to 1. At 0 it is off.
  final double volume;

  ToneChoice withStyle(ToneStyle style) =>
      ToneChoice(style: style, volume: volume);
  ToneChoice withFile(OwnSound file) => ToneChoice(file: file, volume: volume);
  ToneChoice withVolume(double volume) =>
      ToneChoice(style: style, file: file, volume: volume);

  Map<String, Object?> toJson() => {
    'style': style.name,
    'file': file?.id,
    'name': file?.name,
    'volume': volume,
  };

  @override
  bool operator ==(Object other) =>
      other is ToneChoice &&
      other.style == style &&
      other.file == file &&
      other.volume == volume;

  @override
  int get hashCode => Object.hash(style, file, volume);
}
