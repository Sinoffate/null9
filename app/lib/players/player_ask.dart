import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Someone who is in, or stands by.
typedef Player = ({String id, String name});

List<Player> playersFrom(Object? json) => listOf(
  json ?? const [],
  (person) => (id: person['user_id'] as String, name: person['name'] as String),
);

/// A part that one or more people play, such as two healers.
@immutable
class Spot {
  const Spot({
    required this.id,
    required this.name,
    required this.places,
    this.people = const [],
    this.standingBy = const [],
  });

  Spot.fromJson(Json json)
    : id = json['id'] as String,
      name = json['name'] as String,
      places = json['places'] as int,
      people = playersFrom(json['people']),
      standingBy = playersFrom(json['standing_by']);

  final String id;

  /// As typed by whoever asked, so never trusted.
  final String name;
  final int places;

  /// Who has it, in the order in which they took it.
  final List<Player> people;

  /// Who is told when it opens.
  final List<Player> standingBy;

  bool get isFull => people.length >= places;
  bool has(String userId) => people.any((one) => one.id == userId);
  bool isAwaitedBy(String userId) => standingBy.any((one) => one.id == userId);
}

enum AskState {
  open('open'),
  started('started'),
  ended('ended'),
  takenBack('taken_back');

  const AskState(this.code);

  /// What the server calls it.
  final String code;
}

/// Who is up for a game. It belongs to a message.
@immutable
class PlayerAsk {
  const PlayerAsk({
    required this.game,
    required this.places,
    required this.endsAt,
    this.startsAt,
    this.state = AskState.open,
    this.startedAt,
    this.isNewChannel = true,
    this.needsChannel = false,
    this.people = const [],
    this.spots,
    this.standingByAny = const [],
    this.isMine = false,
    this.mayJoin = true,
    this.channelId,
  });

  PlayerAsk.fromJson(Json json)
    : game = json['game'] as String,
      places = json['places'] as int,
      startsAt = _time(json['starts_at']),
      endsAt = _time(json['ends_at'])!,
      // One that this app does not know can't be changed here, so it is over.
      state =
          AskState.values
              .where((one) => one.code == json['state'])
              .firstOrNull ??
          AskState.ended,
      startedAt = _time(json['started_at']),
      isNewChannel = json['new_channel'] as bool,
      needsChannel = json['needs_channel'] as bool,
      people = playersFrom(json['people']),
      spots = switch (json['spots']) {
        final List<Object?> spots => listOf(spots, Spot.fromJson),
        _ => null,
      },
      standingByAny = playersFrom(json['standing_by_any']),
      isMine = json['mine'] as bool,
      mayJoin = json['may_join'] as bool,
      channelId = json['channel_id'] as String?;

  /// As typed by whoever asked, so never trusted.
  final String game;

  /// How many play, with whoever asked.
  final int places;

  /// Null for one that is for now.
  final DateTime? startsAt;

  /// When it is over, if nobody started it by then.
  final DateTime endsAt;
  final AskState state;
  final DateTime? startedAt;

  /// Whether the server opens a voice channel for it.
  final bool isNewChannel;

  /// Whether whoever asked has to choose another voice channel.
  final bool needsChannel;

  /// Who is in. Whoever asked is the first.
  final List<Player> people;

  /// Null for one without them.
  final List<Spot>? spots;

  /// Who takes any spot that opens.
  final List<Player> standingByAny;

  /// Whether this person is in.
  final bool isMine;

  /// Whether this person could join the voice channel.
  final bool mayJoin;

  /// Where they play. Null if this person can't see it, and for a new one before it is there.
  final String? channelId;

  bool get isFull => people.length >= places;

  /// The server may not have said yet that it is over.
  AskState stateAt(DateTime now) =>
      state == AskState.open && !now.isBefore(endsAt) ? AskState.ended : state;

  /// Whether the game could begin.
  bool isTime(DateTime now) => switch (startsAt) {
    final at? => !now.isBefore(at),
    null => true,
  };

  /// The same without people who left the server, of which the message does not tell.
  PlayerAsk withOnly(bool Function(String userId) isThere) {
    List<Player> there(List<Player> all) => [
      for (final one in all)
        if (isThere(one.id)) one,
    ];
    final everyone = [
      ...people,
      ...standingByAny,
      for (final spot in spots ?? const <Spot>[]) ...spot.standingBy,
    ];
    if (everyone.every((one) => isThere(one.id))) return this;
    return PlayerAsk(
      game: game,
      places: places,
      startsAt: startsAt,
      endsAt: endsAt,
      state: state,
      startedAt: startedAt,
      isNewChannel: isNewChannel,
      needsChannel: needsChannel,
      people: there(people),
      spots: spots == null
          ? null
          : [
              for (final spot in spots!)
                Spot(
                  id: spot.id,
                  name: spot.name,
                  places: spot.places,
                  people: there(spot.people),
                  standingBy: there(spot.standingBy),
                ),
            ],
      standingByAny: there(standingByAny),
      isMine: isMine,
      mayJoin: mayJoin,
      channelId: channelId,
    );
  }

  Spot? spotOf(String userId) =>
      spots?.where((spot) => spot.has(userId)).firstOrNull;
}

/// A spot that someone makes or changes.
typedef NewSpot = ({String? id, String name, int places});

Json spotToJson(NewSpot spot) => {
  'id': ?spot.id,
  'name': spot.name,
  'places': spot.places,
};

/// What goes with a new message that asks for players. Its text is the game.
@immutable
class NewAsk {
  const NewAsk({
    required this.places,
    this.startsAt,
    this.channelId,
    this.spots = const [],
    this.ownSpot = 0,
  });

  final int places;

  /// Null for now.
  final DateTime? startsAt;

  /// Null for a new voice channel.
  final String? channelId;
  final List<NewSpot> spots;

  /// Which of [spots] the person takes.
  final int ownSpot;

  Json toJson() => {
    if (spots.isEmpty) 'places': places,
    'starts_at': ?startsAt?.toUtc().toIso8601String(),
    'channel_id': ?channelId,
    if (spots.isNotEmpty) ...{
      'spots': [for (final spot in spots) spotToJson(spot)],
      'spot': ownSpot,
    },
  };
}

/// Spots that someone saved for a game on a server.
@immutable
class SpotSet {
  const SpotSet({
    required this.id,
    required this.game,
    required this.name,
    required this.spots,
  });

  SpotSet.fromJson(Json json)
    : id = json['id'] as String,
      game = json['game'] as String,
      name = json['name'] as String,
      spots = listOf(
        json['spots'],
        (spot) => (
          id: null,
          name: spot['name'] as String,
          places: spot['places'] as int,
        ),
      );

  final String id;
  final String game;
  final String name;
  final List<NewSpot> spots;
}

enum PlayersNews {
  started('started'),
  takenBack('taken_back'),

  /// Its time has come, and it is not full.
  time('time'),

  /// It is full, and there is no voice channel for it.
  needsChannel('needs_channel');

  const PlayersNews(this.code);

  /// What the server calls it.
  final String code;
}

/// What the server tells people about a game that they are in, or about a spot in one.
@immutable
sealed class GameNotice {
  const GameNotice({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.channelId,
    required this.channelName,
  });

  /// The same one can arrive more than once.
  final String id;
  final String serverId;
  final String serverName;
  final String channelId;
  final String channelName;

  /// What it is about. A newer notice about the same takes the place of this one.
  String get about;
}

class PlayersNotice extends GameNotice {
  const PlayersNotice({
    required super.id,
    required super.serverId,
    required super.serverName,
    required super.channelId,
    required super.channelName,
    required this.messageId,
    required this.news,
    required this.game,
    required this.places,
    this.people = const [],
    this.voiceChannelId,
    this.voiceChannelName,
  });

  /// Null for a kind of news that this version of the app does not know.
  static PlayersNotice? read(Json json) {
    final news = PlayersNews.values
        .where((one) => one.code == json['kind'])
        .firstOrNull;
    if (news == null) return null;
    return PlayersNotice(
      id: json['id'] as String,
      serverId: json['server_id'] as String,
      serverName: json['server_name'] as String,
      channelId: json['channel_id'] as String,
      channelName: json['channel_name'] as String,
      messageId: json['message_id'] as String,
      news: news,
      game: json['game'] as String,
      places: json['places'] as int,
      people: playersFrom(json['people']),
      voiceChannelId: json['voice_channel_id'] as String?,
      voiceChannelName: json['voice_channel_name'] as String?,
    );
  }

  final String messageId;
  final PlayersNews news;
  final String game;
  final int places;
  final List<Player> people;
  final String? voiceChannelId;
  final String? voiceChannelName;

  @override
  String get about => 'players $messageId';
}

/// A spot is open that the person stands by for.
class SpotNotice extends GameNotice {
  const SpotNotice({
    required super.id,
    required super.serverId,
    required super.serverName,
    required super.channelId,
    required super.channelName,
    required this.title,
    required this.spotId,
    required this.spotName,
    this.messageId,
    this.eventId,
    this.startsAt,
    this.freedBy,
  });

  SpotNotice.fromJson(Json json)
    : messageId = json['message_id'] as String?,
      eventId = json['event_id'] as String?,
      title = json['title'] as String,
      spotId = json['spot_id'] as String,
      spotName = json['spot_name'] as String,
      startsAt = _time(json['starts_at']),
      freedBy = (json['freed_by'] as Json?)?['name'] as String?,
      super(
        id: json['id'] as String,
        serverId: json['server_id'] as String,
        serverName: json['server_name'] as String,
        channelId: json['channel_id'] as String,
        channelName: json['channel_name'] as String,
      );

  /// One of these two is null.
  final String? messageId, eventId;
  final String title;
  final String spotId;
  final String spotName;

  /// Null for now.
  final DateTime? startsAt;

  /// The name of whoever gave it back. Null for a new spot.
  final String? freedBy;

  @override
  String get about => 'spot $spotId';
}

DateTime? _time(Object? json) =>
    json == null ? null : DateTime.parse(json as String).toLocal();
