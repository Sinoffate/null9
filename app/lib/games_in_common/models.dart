import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// A game that someone lets others compare with theirs.
@immutable
class SharedGame {
  const SharedGame(this.name, {this.steamApp});

  factory SharedGame.fromJson(Json json) =>
      SharedGame(json['name'] as String, steamApp: json['steam_app'] as int?);

  final String name;

  /// Steam's number for it.
  final int? steamApp;

  /// What tells this game apart from others by its name.
  String get folded => foldedName(name);

  Json toJson() => {'name': name, 'steam_app': ?steamApp};

  @override
  bool operator ==(Object other) =>
      other is SharedGame && other.name == name && other.steamApp == steamApp;

  @override
  int get hashCode => Object.hash(name, steamApp);

  @override
  String toString() => 'SharedGame($name, $steamApp)';
}

/// The games that a group has in common, as the server says.
class GameComparison {
  const GameComparison({required this.games, required this.notSharing});

  factory GameComparison.fromJson(Json json) => GameComparison(
    games: [
      for (final game in json['games'] as List)
        (
          name: (game as Json)['name'] as String,
          userIds: {...(game['user_ids'] as List).cast<String>()},
        ),
    ],
    notSharing: {...(json['not_sharing'] as List).cast<String>()},
  );

  /// Each with the people who have it.
  final List<({String name, Set<String> userIds})> games;

  /// Those whose games can't be compared, for whatever reason.
  final Set<String> notSharing;
}

final _noLetters = RegExp(r'[^\p{Alphabetic}\p{N}]', unicode: true);

/// The name without what stores write differently: capitals, spaces, punctuation and signs.
/// The server does the same.
String foldedName(String name) {
  final letters = name.replaceAll(_noLetters, '').toLowerCase();
  // Some names are only signs.
  return letters.isEmpty ? name.trim().toLowerCase() : letters;
}
