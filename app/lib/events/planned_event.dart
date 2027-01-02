import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../players/player_ask.dart';

/// Where an event stands among the messages of a text channel. It is not a message, so that
/// nobody who may not see the event comes across it.
@immutable
class EventPlacing {
  const EventPlacing({
    required this.channelId,
    required this.seq,
    this.mayRemove = false,
  });

  EventPlacing.fromJson(Json json)
    : channelId = json['channel_id'] as String,
      seq = json['seq'] as int,
      mayRemove = json['may_remove'] as bool;

  final String channelId;

  /// As that of a message.
  final int seq;

  /// Whether this person may take it away there.
  final bool mayRemove;
}

/// Something that people plan to do together. What live updates carry is called an event too,
/// and is something else.
@immutable
class PlannedEvent {
  const PlannedEvent({
    required this.id,
    required this.channelId,
    required this.title,
    required this.startsAt,
    this.madeBy,
    this.words = '',
    this.endsAt,
    this.oldStartsAt,
    this.isCalledOff = false,
    this.calledOffBy,
    this.people = const [],
    this.reminder,
    this.mayChange = false,
    this.isStream = false,
    this.post,
    this.spots,
    this.standingByAny = const [],
  });

  PlannedEvent.fromJson(Json json)
    : id = json['id'] as String,
      channelId = json['channel_id'] as String,
      madeBy = json['made_by'] as String?,
      title = json['title'] as String,
      words = json['words'] as String,
      startsAt = _time(json['starts_at'])!,
      endsAt = _time(json['ends_at']),
      oldStartsAt = _time(json['old_starts_at']),
      isCalledOff = json['called_off'] as bool,
      calledOffBy = json['called_off_by'] as String?,
      people = [for (final id in json['people'] as List) id as String],
      reminder = json['reminder'] as bool?,
      mayChange = json['may_change'] as bool,
      isStream = json['is_stream'] as bool? ?? false,
      post = switch (json['post']) {
        final Json post => EventPlacing.fromJson(post),
        _ => null,
      },
      spots = switch (json['spots']) {
        final List<Object?> spots => listOf(spots, Spot.fromJson),
        _ => null,
      },
      standingByAny = playersFrom(json['standing_by_any']);

  /// How long one without an end stays, as on the server.
  static const _usualLength = Duration(hours: 4);

  /// How long before and after its time a stream is the planned one, as on the server.
  static const _streamsWithin = Duration(hours: 1);

  final String id;

  /// The voice channel where people meet.
  final String channelId;
  final String? madeBy;
  final String title;
  final String words;

  /// Times are this device's own.
  final DateTime startsAt;
  final DateTime? endsAt;

  /// The start before the last change of it.
  final DateTime? oldStartsAt;
  final bool isCalledOff;
  final String? calledOffBy;

  /// Who comes, in the order in which they said so.
  final List<String> people;

  /// Whether this person wants a reminder. Null if they don't come.
  final bool? reminder;

  /// Whether this person may change it and call it off.
  final bool mayChange;

  /// Whether it is a stream that [madeBy] plans. It is gone once that starts.
  final bool isStream;

  /// Null for an event that is in no text channel that this person can see.
  final EventPlacing? post;

  /// Who plays what. Null for one without them.
  final List<Spot>? spots;

  /// Who takes any spot that opens.
  final List<Player> standingByAny;

  bool get isComing => reminder != null;
  DateTime get _end =>
      endsAt ?? startsAt.add(isStream ? _streamsWithin : _usualLength);

  /// A planned stream never does: it is with the others that are live then.
  bool isRunning(DateTime now) =>
      !isStream &&
      !isCalledOff &&
      !now.isBefore(startsAt) &&
      now.isBefore(_end);

  /// Whether a stream that starts now would be this one.
  bool mayStart(DateTime now) =>
      isStream &&
      !isCalledOff &&
      !now.isBefore(startsAt.subtract(_streamsWithin)) &&
      now.isBefore(_end);

  /// The server drops one that was called off after a day by itself.
  bool isOver(DateTime now) => !isCalledOff && !now.isBefore(_end);

  /// When [isRunning] or [isOver] changes next. Null if neither does.
  DateTime? changeAfter(DateTime now) => isCalledOff
      ? null
      : now.isBefore(startsAt)
      ? startsAt
      : now.isBefore(_end)
      ? _end
      : null;
}

/// What someone fills in to plan an event.
@immutable
class EventPlan {
  const EventPlan({
    required this.title,
    required this.startsAt,
    required this.channelId,
    this.words = '',
    this.endsAt,
    this.isStream = false,
    this.fromMessage,
    this.postIn,
    this.setsPost = false,
    this.spots,
  });

  final String title;
  final String words;

  /// It can't change later.
  final bool isStream;
  final DateTime startsAt;
  final DateTime? endsAt;
  final String channelId;

  /// The message that asked when people are free. Whoever is free then comes to it.
  final String? fromMessage;

  /// The text channel to post it in, or null for none. It counts only if [setsPost].
  final String? postIn;
  final bool setsPost;

  /// Empty for none. Null leaves them as they are.
  final List<NewSpot>? spots;

  Json toJson() => {
    'title': title,
    'words': words,
    'starts_at': startsAt.toUtc().toIso8601String(),
    'ends_at': endsAt?.toUtc().toIso8601String(),
    'channel_id': channelId,
    if (isStream) 'is_stream': true,
    'from_message': ?fromMessage,
    if (setsPost) 'post_in': postIn,
    if (spots case final spots?)
      'spots': [for (final spot in spots) spotToJson(spot)],
  };
}

enum EventNews {
  reminder('reminder'),
  moved('moved'),
  calledOff('called_off'),

  /// A planned stream is live.
  started('started');

  const EventNews(this.name);

  /// What the server calls it.
  final String name;
}

/// Something that the server tells whoever comes to an event.
@immutable
class EventNotice {
  const EventNotice({
    required this.id,
    required this.serverId,
    required this.serverName,
    required this.eventId,
    required this.channelId,
    required this.channelName,
    required this.title,
    required this.news,
    required this.startsAt,
    this.oldStartsAt,
    this.streamerName,
    this.streamId,
    this.spotName,
  });

  /// Null for a kind of news that this version of the app does not know.
  static EventNotice? read(Json json) {
    final news = EventNews.values
        .where((one) => one.name == json['kind'])
        .firstOrNull;
    if (news == null) return null;
    return EventNotice(
      id: json['id'] as String,
      serverId: json['server_id'] as String,
      serverName: json['server_name'] as String,
      eventId: json['event_id'] as String,
      channelId: json['channel_id'] as String,
      channelName: json['channel_name'] as String,
      title: json['title'] as String,
      news: news,
      startsAt: _time(json['starts_at'])!,
      oldStartsAt: _time(json['old_starts_at']),
      streamerName: json['streamer_name'] as String?,
      streamId: json['stream_id'] as String?,
      spotName: json['spot_name'] as String?,
    );
  }

  /// The same one can arrive more than once.
  final String id;
  final String serverId;
  final String serverName;
  final String eventId;
  final String channelId;
  final String channelName;
  final String title;
  final EventNews news;
  final DateTime startsAt;

  /// The start that the person knows, if it moved.
  final DateTime? oldStartsAt;

  /// Who streams. Null for an event that is no stream.
  final String? streamerName;

  /// The stream that [EventNews.started] is about.
  final String? streamId;

  /// What the person plays. Null without a spot.
  final String? spotName;

  /// Whether it says that someone streams now or soon.
  bool get isOfStreaming =>
      news == EventNews.started ||
      news == EventNews.reminder && streamerName != null;
}

DateTime? _time(Object? json) =>
    json == null ? null : DateTime.parse(json as String).toLocal();
