import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../state/settings.dart';

/// A sound that the person added. What it sounds like is in a file of its own.
@immutable
class BoardSound {
  const BoardSound({
    required this.id,
    required this.name,
    required this.fileName,
    required this.length,
    this.volume = 1,
  });

  /// Null for anything that this app would not have saved, because the id is also the name
  /// of a file.
  static BoardSound? fromJson(Object? json) => switch (json) {
    {
      'id': final String id,
      'name': final String name,
      'file': final String fileName,
      'length': final int length,
      'volume': final num volume,
    }
        when _id.hasMatch(id) && length > 0 =>
      BoardSound(
        id: id,
        name: name,
        fileName: fileName,
        length: Duration(milliseconds: length),
        volume: volume.toDouble().clamp(0, 1),
      ),
    _ => null,
  };

  static final _id = RegExp(r'^[0-9a-f]{16}$');

  final String id;
  final String name;

  /// What the file was called that it came from.
  final String fileName;
  final Duration length;

  /// From 0 to 1, where 1 is no louder than a voice.
  final double volume;

  BoardSound having({String? name, double? volume}) => BoardSound(
    id: id,
    name: name ?? this.name,
    fileName: fileName,
    length: length,
    volume: volume ?? this.volume,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'file': fileName,
    'length': length.inMilliseconds,
    'volume': volume,
  };
}

const _name = 'soundboard.sounds';

/// The sounds on this device, in the order that they were added.
List<BoardSound> loadSounds(Settings settings) {
  try {
    final saved = jsonDecode(settings.choice<String>(_name) ?? '[]');
    return saved is List<Object?>
        ? [for (final one in saved) ?BoardSound.fromJson(one)]
        : const [];
  } on FormatException {
    // Someone changed the file by hand.
    return const [];
  }
}

void saveSounds(Settings settings, List<BoardSound> sounds) =>
    settings.setChoice(
      _name,
      sounds.isEmpty
          ? null
          : jsonEncode([for (final sound in sounds) sound.toJson()]),
    );
