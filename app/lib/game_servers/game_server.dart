import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Whether a game server answers, as the Null9 server says.
enum GameServerHealth {
  up,
  down,

  /// Nobody has asked it for a while, or a newer server says something else.
  unknown,
}

/// How the container of a game server does.
enum GameContainer {
  running,
  stopped,
  missing,
  restarting,

  /// The program that restarts is silent, or a newer server says something else.
  unknown,
}

T _read<T extends Enum>(List<T> values, Object? name, T otherwise) =>
    values.asNameMap()[name] ?? otherwise;

DateTime? _time(Object? time) =>
    time == null ? null : DateTime.parse(time as String);

/// The last restart that someone asked for in the app.
@immutable
class GameRestart {
  const GameRestart({required this.at, this.hasWorked, this.byId, this.byName});

  GameRestart.fromJson(Json json)
    : at = DateTime.parse(json['at'] as String),
      hasWorked = switch (json['ended']) {
        'worked' => true,
        'failed' => false,
        _ => null,
      },
      byId = (json['by'] as Json?)?['id'] as String?,
      byName = (json['by'] as Json?)?['name'] as String?;

  final DateTime at;

  /// Null while it goes on, and if nobody knows.
  final bool? hasWorked;

  /// Both are null if someone in another server asked for it.
  final String? byId;
  final String? byName;
}

/// One game server of the group, as the host listed it. What it says of itself is plain text
/// from a stranger: [map] and [playerNames].
@immutable
class GameServer {
  const GameServer({
    required this.id,
    required this.name,
    this.game,
    this.protocol,
    this.join,
    this.health = GameServerHealth.up,
    this.lastAnswerAt,
    this.players,
    this.mostPlayers,
    this.map,
    this.playerNames,
    this.container,
    this.restartAgainAt,
    this.lastRestart,
  });

  GameServer.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      game = json['game'] as String?,
      protocol = json['protocol'] as String?,
      join = json['join'] as String?,
      health = _read(
        GameServerHealth.values,
        json['state'],
        GameServerHealth.unknown,
      ),
      lastAnswerAt = _time(json['last_answer_at']),
      players = json['players'] as int?,
      mostPlayers = json['most_players'] as int?,
      map = json['map'] as String?,
      playerNames = (json['player_names'] as List?)?.cast<String>(),
      container = json['container'] == null
          ? null
          : _read(
              GameContainer.values,
              json['container'],
              GameContainer.unknown,
            ),
      restartAgainAt = _time(json['restart_again_at']),
      lastRestart = switch (json['last_restart']) {
        final Json restart => GameRestart.fromJson(restart),
        _ => null,
      };

  final String id;
  final String name;
  final String? game;

  /// How it is asked. Null if nothing asks it.
  final String? protocol;

  /// Where to join, not checked yet. See `GameAddress`.
  final String? join;
  final GameServerHealth health;
  final DateTime? lastAnswerAt;
  final int? players;
  final int? mostPlayers;
  final String? map;

  /// Null unless the host shows them. Can be fewer than [players].
  final List<String>? playerNames;

  /// Null if it can't be restarted from the app.
  final GameContainer? container;

  /// Null if that is now.
  final DateTime? restartAgainAt;
  final GameRestart? lastRestart;

  bool get isMinecraft => protocol == 'minecraft';

  /// Whether Steam can open its address.
  bool get opensInSteam => protocol == 'valve';
}

/// What a server shows to this person.
@immutable
class GameServerPanel {
  const GameServerPanel({
    required this.now,
    this.isOn = true,
    this.askedAt,
    this.gameServers = const [],
  });

  GameServerPanel.fromJson(Json json)
    : isOn = json['on'] as bool,
      askedAt = _time(json['asked_at']),
      now = DateTime.parse(json['now'] as String),
      gameServers = [
        for (final one in json['game_servers'] as List)
          GameServer.fromJson(one as Json),
      ];

  final bool isOn;

  /// When the game servers were asked last. This and every other time is by the clock of
  /// the server, which said [now] when it sent this.
  final DateTime? askedAt;
  final DateTime now;

  /// In the order of the host's list.
  final List<GameServer> gameServers;
}

/// One entry of the host's list, for whoever picks what a server shows.
@immutable
class GameServerChoice {
  const GameServerChoice({
    required this.id,
    required this.name,
    this.game,
    this.isChosen = false,
    this.isAsked = true,
    this.canRestart = false,
  });

  GameServerChoice.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      game = json['game'] as String?,
      isChosen = json['chosen'] as bool,
      isAsked = json['is_asked'] as bool,
      canRestart = json['can_restart'] as bool;

  final String id;
  final String name;
  final String? game;
  final bool isChosen;

  /// Whether something asks it how many people play.
  final bool isAsked;
  final bool canRestart;
}

/// The host's whole list. Null where the host has not turned this on.
List<GameServerChoice>? readGameServerChoices(Json json) => json['on'] as bool
    ? [
        for (final one in json['game_servers'] as List)
          GameServerChoice.fromJson(one as Json),
      ]
    : null;
