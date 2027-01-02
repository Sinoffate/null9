import 'package:flutter/foundation.dart';
import 'package:global_keys/global_keys.dart';

import '../activity/installed_games.dart';
import '../state/call_volumes.dart';
import '../voice_input/game_voice.dart';
import '../voice_input/voice_settings.dart';

/// What a person set for one game, in place of some of their normal settings. What they did
/// not set stays normal.
@immutable
class GameChoices {
  const GameChoices(
    this.game, {
    this.voice = const GameVoice(),
    this.everyone,
    this.soundboards,
    this.people = const {},
  });

  final Game game;
  final GameVoice voice;

  /// How loud people are, from 0 to 1, as a part of what each one has.
  final double? everyone;

  /// How loud the sounds are that others play, from 0 to 1.
  final double? soundboards;

  /// How loud single people are, by user id. At most [CallVolumes.loudest].
  final Map<String, double> people;

  /// Null if it can't tell which game this is for. Anything else that it can't read is as if
  /// it was not set.
  static GameChoices? fromJson(Object? json) {
    if (json is! Map) return null;
    final game = switch (json) {
      {'name': final String name, 'program': final String program} =>
        Game.program(name, program),
      {'name': final String name, 'folder': final String folder} =>
        Game.inFolder(name, folder),
      _ => null,
    };
    if (game == null) return null;
    final key = json['talkKey'];
    final people = json['people'];
    return GameChoices(
      game,
      voice: GameVoice(
        mode: VoiceMode.values.asNameMap()[json['mode']],
        talkKey: key is String ? HoldTrigger.fromId(key) : null,
        joinSounds: _volume(json['joinSounds'], 1),
      ),
      everyone: _volume(json['everyone'], 1),
      soundboards: _volume(json['soundboards'], 1),
      people: {
        if (people is Map)
          for (final MapEntry(:key, :value) in people.entries)
            if ((key, _volume(value, CallVolumes.loudest)) case (
              final String userId,
              final double volume,
            ))
              userId: volume,
      },
    );
  }

  static double? _volume(Object? json, double loudest) =>
      json is num ? json.toDouble().clamp(0, loudest) : null;

  Map<String, Object?> toJson() => {
    'name': game.name,
    'program': ?game.program,
    'folder': ?game.folder,
    'mode': ?voice.mode?.name,
    'talkKey': ?voice.talkKey?.id,
    'joinSounds': ?voice.joinSounds,
    'everyone': ?everyone,
    'soundboards': ?soundboards,
    if (people.isNotEmpty) 'people': people,
  };

  GameChoices withoutPeople() => GameChoices(
    game,
    voice: voice,
    everyone: everyone,
    soundboards: soundboards,
  );

  @override
  bool operator ==(Object other) =>
      other is GameChoices &&
      other.game == game &&
      other.voice == voice &&
      other.everyone == everyone &&
      other.soundboards == soundboards &&
      mapEquals(other.people, people);

  @override
  int get hashCode =>
      Object.hash(game, voice, everyone, soundboards, people.length);
}
