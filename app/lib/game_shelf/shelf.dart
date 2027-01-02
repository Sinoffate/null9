import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../shared_saves/world.dart';

/// The same limits as on the server.
const longestShelfTitle = 80;
const longestShelfField = 200;
const longestShelfText = 10000;
const mostShelfFields = 10;
const mostShelfFiles = 20;

enum ShelfFieldKind {
  address('Address', 'an address'),
  password('Password', 'a password');

  const ShelfFieldKind(this.title, this.words);

  final String title;
  final String words;
}

/// An address or a password. It stays covered until the person asks for it.
@immutable
class ShelfField {
  const ShelfField(this.kind, this.value);

  ShelfField.fromJson(Json json)
    : kind = ShelfFieldKind.values.byName(json['kind'] as String),
      value = json['value'] as String;

  final ShelfFieldKind kind;
  final String value;

  Json toJson() => {'kind': kind.name, 'value': value};

  @override
  bool operator ==(Object other) =>
      other is ShelfField && other.kind == kind && other.value == value;

  @override
  int get hashCode => Object.hash(kind, value);

  // Without the value, so that it can't end up in a log.
  @override
  String toString() => 'ShelfField(${kind.name})';
}

/// Who changed something that this person can see, and when.
@immutable
class ShelfChange {
  const ShelfChange({required this.at, required this.by, required this.byName});

  ShelfChange.fromJson(Json json)
    : at = DateTime.parse(json['changed_at'] as String).toLocal(),
      by = json['changed_by'] as String,
      byName = json['changed_by_name'] as String;

  final DateTime at;
  final String by;
  final String byName;
}

/// The roles that someone needs to see something. Null is for everyone, and with none only
/// people who may edit the shelf see it.
List<String>? _roles(Json json) => (json['role_ids'] as List?)?.cast<String>();

/// Older servers have none.
List<World> _worlds(Json json) =>
    listOf(json['worlds'] ?? const <Object>[], World.fromJson);

/// A game as it stands on the shelf.
@immutable
class ListedGame {
  const ListedGame({
    required this.id,
    required this.name,
    required this.revision,
    this.picture,
    this.roleIds,
    this.sections = const [],
    this.worlds = const [],
    this.lastChange,
  });

  ListedGame.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      picture = json['picture'] as String?,
      roleIds = _roles(json),
      revision = json['revision'] as String,
      sections = [
        for (final section in (json['sections'] as List).cast<Json>())
          (id: section['id'] as String, title: section['title'] as String),
      ],
      worlds = _worlds(json),
      lastChange = switch (json['last_change']) {
        final Json change => ShelfChange.fromJson(change),
        _ => null,
      };

  final String id;

  /// This and the titles are untrusted, like a message.
  final String name;
  final String? picture;
  final List<String>? roleIds;
  final String revision;

  /// Those that this person can see, in the order of the group.
  final List<({String id, String title})> sections;

  /// The same for shared worlds, by name.
  final List<World> worlds;
  final ShelfChange? lastChange;
}

/// What a person can see of the shelf of a server. Nothing in it tells of anything else.
@immutable
class Shelf {
  const Shelf({this.canEdit = false, this.games = const []});

  Shelf.fromJson(Json json)
    : canEdit = json['can_edit'] as bool,
      games = listOf(json['games'], ListedGame.fromJson);

  final bool canEdit;

  /// By name.
  final List<ListedGame> games;
}

/// A part of what a group wrote about a game.
@immutable
class ShelfSection {
  const ShelfSection({
    required this.id,
    required this.title,
    required this.revision,
    required this.change,
    this.text = '',
    this.fields = const [],
    this.files = const [],
    this.roleIds,
  });

  ShelfSection.fromJson(Json json)
    : id = json['id'] as String,
      title = json['title'] as String,
      text = json['text'] as String,
      fields = listOf(json['fields'], ShelfField.fromJson),
      files = listOf(json['files'], SharedFile.fromJson),
      roleIds = _roles(json),
      revision = json['revision'] as String,
      change = ShelfChange.fromJson(json);

  final String id;
  final String title;
  final String text;
  final List<ShelfField> fields;
  final List<SharedFile> files;
  final List<String>? roleIds;

  /// Changes each time that someone saves it.
  final String revision;
  final ShelfChange change;
}

/// A game with all that this person can see of it.
@immutable
class ShelfGame {
  const ShelfGame({
    required this.id,
    required this.serverId,
    required this.name,
    required this.revision,
    this.canEdit = false,
    this.picture,
    this.roleIds,
    this.sections = const [],
    this.worlds = const [],
  });

  ShelfGame.fromJson(Json json)
    : id = json['id'] as String,
      serverId = json['server_id'] as String,
      name = json['name'] as String,
      canEdit = json['can_edit'] as bool,
      picture = json['picture'] as String?,
      roleIds = _roles(json),
      revision = json['revision'] as String,
      sections = listOf(json['sections'], ShelfSection.fromJson),
      worlds = _worlds(json);

  final String id;
  final String serverId;
  final String name;
  final bool canEdit;
  final String? picture;
  final List<String>? roleIds;
  final String revision;
  final List<ShelfSection> sections;

  /// Those that this person can see, by name.
  final List<World> worlds;

  /// This with only what [listed] still has, which is newer.
  ShelfGame withOnly(ListedGame listed) {
    final ids = {for (final section in listed.sections) section.id};
    return _with([
      for (final section in sections)
        if (ids.contains(section.id)) section,
    ], listed.worlds);
  }

  /// This with [world] in place of what it was.
  ShelfGame withWorld(World world) => _with(sections, [
    for (final one in worlds) one.id == world.id ? world : one,
  ]);

  ShelfGame _with(List<ShelfSection> sections, List<World> worlds) => ShelfGame(
    id: id,
    serverId: serverId,
    name: name,
    revision: revision,
    canEdit: canEdit,
    picture: picture,
    roleIds: roleIds,
    sections: sections,
    worlds: worlds,
  );

  ShelfSection? section(String? id) =>
      sections.where((section) => section.id == id).firstOrNull;

  /// The newest change of a section that this person can see.
  ShelfChange? get lastChange => sections.isEmpty
      ? null
      : sections
            .map((section) => section.change)
            .reduce((a, b) => b.at.isAfter(a.at) ? b : a);
}

/// What someone writes into a section.
@immutable
class SectionContents {
  const SectionContents({
    required this.title,
    this.text = '',
    this.fields = const [],
    this.fileIds = const [],
  });

  final String title;
  final String text;
  final List<ShelfField> fields;
  final List<String> fileIds;

  Json toJson() => {
    'title': title,
    'text': text,
    'fields': [for (final field in fields) field.toJson()],
    'file_ids': fileIds,
  };
}

/// What a section said at some time. The list of them has no contents.
@immutable
class SectionVersion {
  const SectionVersion({
    required this.id,
    required this.title,
    required this.change,
    this.replacedAt,
  });

  SectionVersion.fromJson(Json json)
    : id = json['id'] as String,
      title = json['title'] as String,
      change = ShelfChange.fromJson(json),
      replacedAt = switch (json['replaced_at']) {
        final String time => DateTime.parse(time).toLocal(),
        _ => null,
      };

  final String id;
  final String title;
  final ShelfChange change;

  /// Null for the one that counts now.
  final DateTime? replacedAt;
}

/// The same with all that it said.
@immutable
class OldSection extends SectionVersion {
  const OldSection({
    required super.id,
    required super.title,
    required super.change,
    super.replacedAt,
    this.text = '',
    this.fields = const [],
    this.files = const [],
  });

  OldSection.fromJson(super.json)
    : text = json['text'] as String,
      fields = listOf(json['fields'], ShelfField.fromJson),
      files = listOf(json['files'], SharedFile.fromJson),
      super.fromJson();

  final String text;
  final List<ShelfField> fields;
  final List<SharedFile> files;
}

/// A game or a section that was taken off and can still come back.
@immutable
class TakenOff {
  const TakenOff({
    required this.id,
    required this.name,
    required this.gameId,
    required this.gameName,
    required this.at,
    this.by,
  });

  TakenOff.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      gameId = json['game_id'] as String,
      gameName = json['game_name'] as String,
      at = DateTime.parse(json['deleted_at'] as String).toLocal(),
      by = json['deleted_by'] as String?;

  final String id;
  final String name;
  final String gameId;
  final String gameName;
  final DateTime at;

  /// Null for someone who deleted their account.
  final String? by;
}

typedef AllTakenOff = ({List<TakenOff> games, List<TakenOff> sections});

/// A section that a search found.
typedef FoundSection = ({
  String id,
  String title,
  String gameId,
  String gameName,
});
