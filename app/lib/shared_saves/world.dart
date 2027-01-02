import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The same limits as on the server.
const longestWorldName = 80;
const longestSaveWords = 100;
const mostSaves = 5;

/// What the server keeps of [saves], which are the newest first. If the last [mostSaves] are all
/// from one person, the newest of someone else stays too.
List<Save> savesThatStay(List<Save> saves) {
  final last = saves.take(mostSaves).toList();
  return [
    ...last,
    if (last.every((save) => save.madeBy == last.first.madeBy))
      ...saves.where((save) => save.madeBy != last.first.madeBy).take(1),
  ];
}

const mostWorlds = 20;

DateTime _time(Object? text) => DateTime.parse(text! as String).toLocal();

/// One state of a world, as a zip file on the server.
@immutable
class Save {
  const Save({
    required this.id,
    required this.fileId,
    required this.size,
    required this.sha256,
    required this.files,
    required this.unpackedSize,
    required this.madeBy,
    required this.madeByName,
    required this.madeAt,
    this.words = '',
    this.buildsOn,
  });

  Save.fromJson(Json json)
    : id = json['id'] as String,
      fileId = json['file_id'] as String,
      size = json['size'] as int,
      sha256 = json['sha256'] as String,
      files = json['files'] as int,
      unpackedSize = json['unpacked_size'] as int,
      words = json['words'] as String,
      madeBy = json['made_by'] as String,
      madeByName = json['made_by_name'] as String,
      madeAt = _time(json['made_at']),
      buildsOn = json['builds_on'] as String?;

  final String id;
  final String fileId;

  /// Of the zip file, in bytes.
  final int size;
  final String sha256;

  /// How many, without folders.
  final int files;
  final int unpackedSize;

  /// What happened, by whoever made it. Untrusted, like a message.
  final String words;
  final String madeBy;
  final String madeByName;
  final DateTime madeAt;

  /// The save before it. Null for the first one, and where that one is gone.
  final String? buildsOn;
}

/// Who has a world.
@immutable
class WorldTaken {
  const WorldTaken({
    required this.id,
    required this.by,
    required this.byName,
    required this.at,
    this.device,
  });

  WorldTaken.fromJson(Json json)
    : id = json['id'] as String,
      by = json['by'] as String,
      byName = json['by_name'] as String,
      at = _time(json['at']),
      device = json['device'] as String?;

  /// Another one each time that someone takes it.
  final String id;
  final String by;
  final String byName;
  final DateTime at;

  /// Where this person took it. Null for others, and empty once it was signed out.
  final String? device;
}

/// A shared save game.
@immutable
class World {
  const World({
    required this.id,
    required this.gameId,
    required this.name,
    required this.revision,
    this.roleIds,
    this.newest,
    this.taken,
    this.released,
  });

  World.fromJson(Json json)
    : id = json['id'] as String,
      gameId = json['game_id'] as String,
      name = json['name'] as String,
      roleIds = (json['role_ids'] as List?)?.cast<String>(),
      revision = json['revision'] as String,
      newest = switch (json['newest']) {
        final Json save => Save.fromJson(save),
        _ => null,
      },
      taken = switch (json['taken']) {
        final Json taken => WorldTaken.fromJson(taken),
        _ => null,
      },
      released = switch (json['released']) {
        final Json released => (
          byName: released['by_name'] as String?,
          at: _time(released['at']),
        ),
        _ => null,
      };

  final String id;
  final String gameId;

  /// Untrusted, like a message.
  final String name;

  /// As for a section of the shelf: null is for everyone who sees the game.
  final List<String>? roleIds;

  /// Of the name and the roles.
  final String revision;

  /// What the next person gets. Null until someone has started it.
  final Save? newest;
  final WorldTaken? taken;

  /// Someone took it away from this person. The name is missing if that account is gone.
  final ({String? byName, DateTime at})? released;
}

/// All about one world.
@immutable
class WorldPage extends World {
  const WorldPage({
    required super.id,
    required super.gameId,
    required super.name,
    required super.revision,
    required this.serverId,
    required this.people,
    super.roleIds,
    super.newest,
    super.taken,
    super.released,
    this.canEdit = false,
    this.saves = const [],
    this.copies = const [],
  });

  WorldPage.fromJson(super.json)
    : serverId = json['server_id'] as String,
      canEdit = json['can_edit'] as bool,
      people = json['people'] as int,
      saves = listOf(json['saves'], Save.fromJson),
      copies = listOf(json['copies'], Save.fromJson),
      super.fromJson();

  final String serverId;
  final bool canEdit;

  /// How many people can load every save here.
  final int people;

  /// The newest first.
  final List<Save> saves;
  final List<Save> copies;
}

enum WorldNews {
  /// The person has had it for a day.
  stillYours('still_yours'),

  /// Someone took it away from them.
  released('released');

  const WorldNews(this.key);

  final String key;
}

/// Something that the server tells a person about a world that they have or had.
@immutable
class WorldNotice {
  const WorldNotice({
    required this.worldId,
    required this.worldName,
    required this.gameId,
    required this.gameName,
    required this.serverId,
    required this.serverName,
    required this.kind,
    required this.at,
    this.byName,
  });

  final String worldId;
  final String worldName;
  final String gameId;
  final String gameName;
  final String serverId;
  final String serverName;
  final WorldNews kind;
  final DateTime at;
  final String? byName;

  /// The same for the same news about the same world.
  String get id => '$worldId:${kind.key}:${at.millisecondsSinceEpoch}';

  /// Null for a kind that a newer server has.
  static WorldNotice? read(Json json) {
    final kind = WorldNews.values
        .where((kind) => kind.key == json['kind'])
        .firstOrNull;
    return kind == null
        ? null
        : WorldNotice(
            worldId: json['world_id'] as String,
            worldName: json['world_name'] as String,
            gameId: json['game_id'] as String,
            gameName: json['game_name'] as String,
            serverId: json['server_id'] as String,
            serverName: json['server_name'] as String,
            kind: kind,
            at: _time(json['at']),
            byName: json['by_name'] as String?,
          );
  }
}
