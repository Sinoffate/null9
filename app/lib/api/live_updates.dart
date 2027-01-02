import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../ai/models.dart';
import '../activity/game_activity.dart';
import '../call/call_details.dart';
import '../guests/models.dart';
import '../debug_log/debug_log.dart';
import '../debug_log/network_entries.dart';
import '../events/planned_event.dart';
import '../game_votes/vote_notice.dart';
import '../health/machine_health.dart';
import '../predictions/prediction.dart';
import '../state/connection_news.dart';
import '../rounds/round.dart';
import '../tabletop/dice.dart';
import '../tabletop/turns.dart';
import '../teams/team_models.dart';
import '../timer/call_timer.dart';
import '../watch_together/shared_video.dart';
import 'models.dart';
import 'null9_api.dart';
import 'server_address.dart';

/// One connection for live updates.
abstract interface class LiveSocket {
  Stream<String> get messages;

  /// Why the server closed it, once [messages] has ended.
  int? get closeCode;
  void send(String message);
  void close();
}

/// Opens a [LiveSocket] over the network.
Future<LiveSocket> connectLive(ServerAddress address, String token) =>
    // Notices a connection that died without a word.
    _connect(address.live, token, pingEvery: const Duration(seconds: 25));

/// The same for a guest, whose connection carries only what is about their call.
Future<LiveSocket> connectGuest(ServerAddress address, String token) =>
    _connect(address.liveGuest, token, pingEvery: const Duration(seconds: 25));

/// The same for the connection that only carries notifications. It sends nothing by
/// itself, because that would keep a phone awake. [withStreams] asks for those of people
/// whom the person follows, too.
Future<LiveSocket> connectQuiet(
  ServerAddress address,
  String token, {
  required bool withStreams,
}) => _connect(address.liveNotifications(withStreams: withStreams), token);

/// The same for one whiteboard. Fails with [ApiProblem.notFound] when it is closed, or this
/// person can't see it.
Future<LiveSocket> connectBoard(
  ServerAddress address,
  String token,
  String boardId,
) => _connect(
  address.board(boardId),
  token,
  pingEvery: const Duration(seconds: 25),
  gone: const {HttpStatus.notFound, HttpStatus.conflict},
);

/// Answers in [gone] mean that trying again is of no use.
Future<LiveSocket> _connect(
  Uri at,
  String token, {
  Duration? pingEvery,
  Set<int> gone = const {},
}) async {
  try {
    final socket = await WebSocket.connect(
      '$at',
      headers: {HttpHeaders.authorizationHeader: 'Bearer $token'},
    ).timeout(const Duration(seconds: 15));
    socket.pingInterval = pingEvery;
    return _NetworkSocket(socket);
  } on WebSocketException catch (error) {
    debugLog.add(
      LiveRefused(RequestProblem.notNull9, status: error.httpStatusCode),
    );
    if (error.httpStatusCode == HttpStatus.unauthorized) {
      throw const ApiException(
        ApiProblem.signedOut,
        'You have been signed out. Sign in again.',
      );
    }
    if (gone.contains(error.httpStatusCode)) {
      throw const ApiException(ApiProblem.notFound, 'That is not there.');
    }
    throw ApiException.offline;
  } on HandshakeException catch (error) {
    debugLog.add(
      LiveRefused(RequestProblem.notSecure, systemError: systemErrorOf(error)),
    );
    throw ApiException.offline;
  } on IOException catch (error) {
    debugLog.add(
      LiveRefused(
        RequestProblem.noConnection,
        systemError: systemErrorOf(error),
      ),
    );
    throw ApiException.offline;
  } on TimeoutException {
    debugLog.add(const LiveRefused(RequestProblem.tookTooLong));
    throw ApiException.offline;
  }
}

class _NetworkSocket implements LiveSocket {
  _NetworkSocket(this._socket);

  final WebSocket _socket;

  @override
  Stream<String> get messages =>
      _socket.where((message) => message is String).cast<String>();

  @override
  int? get closeCode => _socket.closeCode;

  @override
  void send(String message) {
    try {
      _socket.add(message);
    } on StateError {
      // It is closing, and nobody would hear it. The reader learns that soon.
    }
  }

  @override
  void close() => unawaited(_socket.close());
}

sealed class LiveUpdate {
  const LiveUpdate();

  /// Null for a kind that this version of the app does not know.
  static LiveUpdate? read(Json json) => switch (json['type']) {
    'ready' => LiveReady((json['cursors'] as Json).cast<String, int>()),
    'event' => LiveEvent(
      serverId: json['server_id'] as String,
      seq: json['seq'] as int,
      kind: json['kind'] as String,
      message: switch (json['message']) {
        final Json message => Message.fromJson(message),
        _ => null,
      },
      userId: json['user_id'] as String?,
      tournamentId: json['tournament_id'] as String?,
      channelId: json['channel_id'] as String?,
      taskId: json['task_id'] as String?,
      incidentId: json['incident_id'] as String?,
    ),
    'resync' => LiveResync(json['server_id'] as String, json['seq'] as int),
    'joined' => LiveJoined(json['server_id'] as String, json['seq'] as int),
    'removed' => LiveRemoved(json['server_id'] as String),
    'channel_read' => LiveChannelRead(
      json['channel_id'] as String,
      json['seq'] as int,
    ),
    'thread_read' => LiveThreadRead(
      json['root_id'] as String,
      json['seq'] as int,
    ),
    'thread_followed' => LiveThreadFollowed(
      json['root_id'] as String,
      isFollowing: json['following'] as bool,
    ),
    'presence' => LivePresence(
      json['server_id'] as String,
      online: {for (final id in json['online'] as List) id as String},
      calls: {
        for (final MapEntry(key: channelId, value: people)
            in (json['calls'] as Json).entries)
          channelId: {
            for (final MapEntry(key: userId, value: person)
                in (people as Json).entries)
              userId: Caller.fromJson(person as Json),
          },
      },
      streams: {
        for (final MapEntry(key: channelId, value: streams)
            in (json['streams'] as Json? ?? const {}).entries)
          channelId: {
            for (final MapEntry(key: id, value: stream)
                in (streams as Json).entries)
              id: (
                userId: (stream as Json)['user_id'] as String,
                watchGroup: stream['watch_group'] as String,
              ),
          },
      },
      boards: {
        for (final MapEntry(key: channelId, value: board)
            in (json['boards'] as Json? ?? const {}).entries)
          channelId: (
            id: (board as Json)['id'] as String,
            name: board['name'] as String,
          ),
      },
      activities: {
        for (final MapEntry(key: userId, value: activity)
            in (json['activities'] as Json? ?? const {}).entries)
          userId: GameActivity.fromJson(activity as Json),
      },
      idle: {for (final id in json['idle'] as List? ?? const []) id as String},
      splits: {
        for (final MapEntry(key: channelId, value: split)
            in (json['splits'] as Json? ?? const {}).entries)
          channelId: SplitNow.fromJson(split as Json),
      },
      shownTeams: {
        for (final MapEntry(key: channelId, value: shown)
            in (json['shown_teams'] as Json? ?? const {}).entries)
          channelId: ShownTeams.fromJson(shown as Json),
      },
      guests: {
        for (final MapEntry(key: channelId, value: guests)
            in (json['guests'] as Json? ?? const {}).entries)
          channelId: {
            for (final MapEntry(key: id, value: guest)
                in (guests as Json).entries)
              id: Guest.fromJson(guest as Json),
          },
      },
      lines: {
        for (final MapEntry(key: channelId, value: line)
            in (json['lines'] as Json? ?? const {}).entries)
          channelId: (
            text: (line as Json)['text'] as String,
            userId: line['user_id'] as String,
          ),
      },
      timers: {
        for (final MapEntry(key: channelId, value: timer)
            in (json['timers'] as Json? ?? const {}).entries)
          channelId: CallTimer.fromJson(timer as Json),
      },
    ),
    'talking' => LiveTalking(json['server_id'] as String, {
      for (final MapEntry(key: channelId, value: people)
          in (json['channels'] as Json).entries)
        channelId: {for (final id in people as List) id as String},
    }),
    'connections' => LiveConnections(json['server_id'] as String, {
      for (final MapEntry(key: channelId, value: people)
          in (json['channels'] as Json).entries)
        channelId: {
          for (final MapEntry(key: userId, value: numbers)
              in (people as Json).entries)
            userId: ConnectionNews.read(numbers as Json),
        },
    }),
    'counters' => LiveCounters(
      serverId: json['server_id'] as String,
      channelId: json['channel_id'] as String,
      counters: listOf(json['counters'], Counter.fromJson),
    ),
    'typing' => LiveTyping(
      channelId: json['channel_id'] as String,
      rootId: json['root_id'] as String?,
      userId: json['user_id'] as String,
      isTyping: json['typing'] as bool,
    ),
    'stream_reactions' => LiveStreamReactions(json['stream_id'] as String, [
      for (final one in (json['reactions'] as List).cast<Json>())
        (
          emoji: one['emoji'] as String,
          customId: one['custom_id'] as String?,
          count: one['count'] as int,
        ),
    ]),
    'prediction_changed' => LivePrediction(
      serverId: json['server_id'] as String,
      channelId: json['channel_id'] as String,
      prediction: Prediction.fromJson(
        json['prediction'] as Json,
        heardAt: DateTime.now(),
      ),
    ),
    'video' => switch (SharedVideo.read(json)) {
      final video? => LiveVideo(video),
      null => null,
    },
    'video_closed' => LiveVideoClosed(
      json['video_id'] as String,
      VideoEnd.named(json['reason']),
    ),
    'video_clock' => LiveVideoClock(
      json['sent'] as int,
      now: DateTime.fromMillisecondsSinceEpoch(json['now'] as int, isUtc: true),
    ),
    'call_muted' => _moderated(json, CallModeration.muted),
    'call_unmuted' => _moderated(json, CallModeration.unmuted),
    'call_camera_stopped' => _moderated(json, CallModeration.cameraStopped),
    'call_camera_allowed' => _moderated(json, CallModeration.cameraAllowed),
    'call_removed' => _moderated(json, CallModeration.takenOut),
    'call_let_in' => _moderated(json, CallModeration.letIn),
    'call_moved' => _moderated(json, CallModeration.moved),
    'poke' => LivePoke(
      serverId: json['server_id'] as String,
      userId: json['user_id'] as String,
      name: json['user_name'] as String,
      username: json['username'] as String?,
      message: json['message'] as String,
    ),
    'shelf_changed' => LiveShelfChanged(json['server_id'] as String),
    'badges_changed' => LiveBadgesChanged(json['server_id'] as String),
    'dice_rolled' => LiveDiceRolled(
      json['channel_id'] as String,
      DiceRoll.fromJson(json['roll'] as Json),
    ),
    'table_changed' => LiveTableChanged(
      json['channel_id'] as String,
      gameMaster: json['game_master'] as String?,
      turns: TurnList.fromJson(json),
    ),
    'reports_changed' => LiveReportsChanged(
      json['server_id'] as String,
      isNew: json['is_new'] as bool,
    ),
    'report_handled' => LiveReportHandled(json['server_id'] as String),
    'stream_started' => LiveStreamStarted(
      serverId: json['server_id'] as String,
      channelId: json['channel_id'] as String,
      messageId: json['message_id'] as String,
    ),
    'match_ready' => LiveMatchReady(
      channelId: json['channel_id'] as String,
      tournamentId: json['tournament_id'] as String,
      number: json['number'] as int,
    ),
    'event_notice' => switch (EventNotice.read(json)) {
      final notice? => LiveEventNotice(notice),
      null => null,
    },
    'game_vote_notice' => switch (VoteNotice.read(json)) {
      final notice? => LiveVoteNotice(notice),
      null => null,
    },
    'event_reminder_changed' => LiveEventReminderChanged(
      json['event_id'] as String,
    ),
    'sign_in_rests' => LiveSignInRests(DateTime.parse(json['at'] as String)),
    'health' => LiveHealth(HealthWarning.readAll(json['warnings'])),
    'hand_lowered' => LiveHandLowered(
      json['channel_id'] as String,
      by: json['by'] as String,
    ),
    'round_changed' => LiveRoundChanged(
      json['channel_id'] as String,
      Round.fromJson(json['round'] as Json),
    ),
    'knock' => LiveKnock(json['channel_id'] as String, Knock.fromJson(json)),
    'knock_ended' => LiveKnockEnded(
      json['channel_id'] as String,
      userId: json['user_id'] as String,
      by: json['by'] as String?,
    ),
    'knock_let_in' => LiveLetIn(
      json['channel_id'] as String,
      by: json['by'] as String,
      secondsLeft: json['seconds_left'] as int,
    ),
    'ai_questions' => LiveAiQuestions(json['channel_id'] as String, [
      for (final question in json['questions'] as List)
        AiWaiting.fromJson(question as Json),
    ]),
    'notifications_changed' => const LiveNotificationsChanged(),
    'settings_changed' => const LiveSettingsChanged(),
    'whispers_changed' => const LiveWhispersChanged(),
    'friends_changed' => const LiveFriendsChanged(),
    'task_given' => LiveTaskGiven(
      serverId: json['server_id'] as String,
      channelId: json['channel_id'] as String,
      taskId: json['task_id'] as String,
    ),
    'task_seen' => LiveTaskSeen(json['task_id'] as String),
    'incident_opened' => LiveIncidentOpened(
      serverId: json['server_id'] as String,
      channelId: json['channel_id'] as String,
      incidentId: json['incident_id'] as String,
    ),
    'incident_seen' => LiveIncidentSeen(json['incident_id'] as String),
    'welcome_seen' => LiveWelcomeSeen(json['server_id'] as String),
    // The rest of these are about its keys.
    final String type
        when type.startsWith('call_') || type.startsWith('whisper_') =>
      LiveCall(json),
    final String type when type.startsWith('watch_') => LiveWatch(json),
    final String type when type.startsWith('direct') => LiveDirect(json),
    _ => null,
  };

  static LiveCallModeration _moderated(Json json, CallModeration what) =>
      LiveCallModeration(
        what,
        channelId: json['channel_id'] as String,
        by: json['by'] as String,
        toChannelId: json['to_channel_id'] as String?,
      );
}

/// The login service can't confirm the sign-in of this session, which the server pauses [at]
/// some time if that stays so.
class LiveSignInRests extends LiveUpdate {
  const LiveSignInRests(this.at);

  final DateTime at;
}

/// A stream that others can ask to watch, in the call or not.
typedef LiveStream = ({String userId, String watchGroup});

typedef OpenBoard = ({String id, String name});

/// What is going on in a call, in the words of someone who was in it then.
typedef CallLine = ({String text, String userId});

/// Who is online in a server, and who is in each of its calls, by channel.
class LivePresence extends LiveUpdate {
  const LivePresence(
    this.serverId, {
    required this.online,
    required this.calls,
    this.streams = const {},
    this.boards = const {},
    this.activities = const {},
    this.idle = const {},
    this.splits = const {},
    this.shownTeams = const {},
    this.guests = const {},
    this.lines = const {},
    this.timers = const {},
  });

  final String serverId;
  final Set<String> online;
  final Map<String, Map<String, Caller>> calls;

  /// By channel, and then by the id of the stream.
  final Map<String, Map<String, LiveStream>> streams;

  /// The open whiteboard of each channel that has one.
  final Map<String, OpenBoard> boards;

  /// Which game people play, of those who want others to know.
  final Map<String, GameActivity> activities;

  /// Those who use none of their devices, and want others to know.
  final Set<String> idle;

  /// The channels that are split into teams.
  final Map<String, SplitNow> splits;

  /// Teams that someone shows, by channel. Only for the people in that call.
  final Map<String, ShownTeams> shownTeams;

  /// Those in [calls] who have no account, by channel. Nobody else has a name for them.
  final Map<String, Map<String, Guest>> guests;

  /// By channel.
  final Map<String, CallLine> lines;

  /// The timer of the call that this person is in, by its channel.
  final Map<String, CallTimer> timers;
}

/// Who is talking in each call of a server, by channel.
class LiveTalking extends LiveUpdate {
  const LiveTalking(this.serverId, this.channels);

  final String serverId;
  final Map<String, Set<String>> channels;
}

/// How the connections of the people in each call of a server do, by channel and user. Only
/// the owner and administrators hear of it.
class LiveConnections extends LiveUpdate {
  const LiveConnections(this.serverId, this.channels);

  final String serverId;
  final Map<String, Map<String, CallDetails>> channels;
}

/// About the table of the call that this device is in.
sealed class LiveTable extends LiveUpdate {
  const LiveTable(this.channelId);
  final String channelId;
}

/// Someone rolled dice. A hidden roll reaches only whoever made it.
class LiveDiceRolled extends LiveTable {
  const LiveDiceRolled(super.channelId, this.roll);
  final DiceRoll roll;
}

/// The game master or the list of turns changed.
class LiveTableChanged extends LiveTable {
  const LiveTableChanged(
    super.channelId, {
    required this.gameMaster,
    required this.turns,
  });

  final String? gameMaster;
  final TurnList turns;
}

enum CallModeration {
  muted,
  unmuted,
  cameraStopped,
  cameraAllowed,
  takenOut,
  letIn,
  moved,
}

/// A moderator did something to this person in a call.
class LiveCallModeration extends LiveUpdate {
  const LiveCallModeration(
    this.what, {
    required this.channelId,
    required this.by,
    this.toChannelId,
  });

  final CallModeration what;
  final String channelId;
  final String by;

  /// Only for [CallModeration.moved].
  final String? toChannelId;
}

/// Something about the keys of a call or a whisper, as `docs/call-key-messages.md` describes.
class LiveCall extends LiveUpdate {
  const LiveCall(this.message);
  final Json message;
}

/// Something about watching a share, as `docs/call-key-messages.md` describes.
class LiveWatch extends LiveUpdate {
  const LiveWatch(this.message);
  final Json message;
}

/// Something about private messages, as `docs/direct-message-interface.md` describes.
class LiveDirect extends LiveUpdate {
  const LiveDirect(this.message);
  final Json message;
}

/// Everything that the server warns the people about who run it.
class LiveHealth extends LiveUpdate {
  const LiveHealth(this.warnings);
  final List<HealthWarning> warnings;
}

class LiveReady extends LiveUpdate {
  const LiveReady(this.cursors);
  final Map<String, int> cursors;
}

class LiveEvent extends LiveUpdate {
  const LiveEvent({
    required this.serverId,
    required this.seq,
    required this.kind,
    this.message,
    this.userId,
    this.tournamentId,
    this.channelId,
    this.taskId,
    this.incidentId,
  });

  final String serverId;
  final int seq;
  final String kind;
  final Message? message;

  /// Whom it is about, if it is about someone.
  final String? userId;

  /// The tournament that it is about, if it is about one.
  final String? tournamentId;

  /// The channel that it is about, if it is about one.
  final String? channelId;

  /// The task that it is about, if it is about one.
  final String? taskId;

  /// What broke, if it is about that.
  final String? incidentId;
}

/// Too much was missed: load the server again.
class LiveResync extends LiveUpdate {
  const LiveResync(this.serverId, this.seq);
  final String serverId;
  final int seq;
}

class LiveJoined extends LiveUpdate {
  const LiveJoined(this.serverId, this.seq);
  final String serverId;
  final int seq;
}

class LiveRemoved extends LiveUpdate {
  const LiveRemoved(this.serverId);
  final String serverId;
}

class LiveThreadRead extends LiveUpdate {
  const LiveThreadRead(this.rootId, this.seq);
  final String rootId;
  final int seq;
}

class LiveThreadFollowed extends LiveUpdate {
  const LiveThreadFollowed(this.rootId, {required this.isFollowing});
  final String rootId;
  final bool isFollowing;
}

class LiveChannelRead extends LiveUpdate {
  const LiveChannelRead(this.channelId, this.seq);
  final String channelId;
  final int seq;
}

/// All counters that a channel has now. The newest one always comes last.
class LiveCounters extends LiveUpdate {
  const LiveCounters({
    required this.serverId,
    required this.channelId,
    required this.counters,
  });

  final String serverId;
  final String channelId;
  final List<Counter> counters;
}

/// Someone else is typing in a channel, or in the thread [rootId] there, or stopped.
class LiveTyping extends LiveUpdate {
  const LiveTyping({
    required this.channelId,
    required this.userId,
    required this.isTyping,
    this.rootId,
  });

  final String channelId;
  final String? rootId;
  final String userId;
  final bool isTyping;
}

/// How many people sent the same emoji to a stream at about the same time. For an emoji of the
/// server, [emoji] is its name between colons.
typedef StreamReaction = ({String emoji, String? customId, int count});

/// Emoji to show over a stream that this device watches, or that it sends.
class LiveStreamReactions extends LiveUpdate {
  const LiveStreamReactions(this.streamId, this.reactions);

  final String streamId;
  final List<StreamReaction> reactions;
}

/// A prediction that this device takes part in started, changed or ended.
class LivePrediction extends LiveUpdate {
  const LivePrediction({
    required this.serverId,
    required this.channelId,
    required this.prediction,
  });

  final String serverId;
  final String channelId;

  /// Null if this version of the app can't show it.
  final Prediction? prediction;
}

/// About a video that this device watches together with others.
sealed class LiveVideoNews extends LiveUpdate {
  const LiveVideoNews();
}

/// How it is now.
class LiveVideo extends LiveVideoNews {
  const LiveVideo(this.video);
  final SharedVideo video;
}

/// This device doesn't watch it, or not any more.
class LiveVideoClosed extends LiveVideoNews {
  const LiveVideoClosed(this.videoId, this.why);
  final String videoId;
  final VideoEnd why;
}

/// The server's time, for the question with this [number].
class LiveVideoClock extends LiveVideoNews {
  const LiveVideoClock(this.number, {required this.now});
  final int number;
  final DateTime now;
}

/// The reports on a server that this person can read are no longer as they were.
class LiveReportsChanged extends LiveUpdate {
  const LiveReportsChanged(this.serverId, {this.isNew = false});

  final String serverId;

  /// Whether someone just sent one.
  final bool isNew;
}

/// Someone looked at a report that this person sent.
class LiveReportHandled extends LiveUpdate {
  const LiveReportHandled(this.serverId);

  final String serverId;
}

/// Someone wants this person's attention.
class LivePoke extends LiveUpdate {
  const LivePoke({
    required this.serverId,
    required this.userId,
    required this.name,
    this.username,
    this.message = '',
  });

  /// Where both of them are.
  final String serverId;
  final String userId;
  final String name;

  /// Nobody else can take this one, unlike the name. Null from an older server.
  final String? username;

  /// What they added, or nothing.
  final String message;
}

/// This person was given a badge on a server, or another device answered one.
class LiveBadgesChanged extends LiveUpdate {
  const LiveBadgesChanged(this.serverId);
  final String serverId;
}

/// What this person can see on the game shelf of a server is no longer as it was.
class LiveShelfChanged extends LiveUpdate {
  const LiveShelfChanged(this.serverId);
  final String serverId;
}

/// A device changed something that all of the person's devices have in common.
class LiveSettingsChanged extends LiveUpdate {
  const LiveSettingsChanged();
}

/// Someone whom this person follows went live.
class LiveStreamStarted extends LiveUpdate {
  const LiveStreamStarted({
    required this.serverId,
    required this.channelId,
    required this.messageId,
  });

  final String serverId;
  final String channelId;

  /// The id of the stream.
  final String messageId;
}

/// This person can play a match of a tournament now.
class LiveMatchReady extends LiveUpdate {
  const LiveMatchReady({
    required this.channelId,
    required this.tournamentId,
    required this.number,
  });

  final String channelId;
  final String tournamentId;
  final int number;
}

/// News for whoever comes to an event that people planned.
class LiveEventNotice extends LiveUpdate {
  const LiveEventNotice(this.notice);
  final EventNotice notice;
}

/// What came out of a vote on a game night, or a tie that the person decides.
class LiveVoteNotice extends LiveUpdate {
  const LiveVoteNotice(this.notice);
  final VoteNotice notice;
}

/// Another device of this person changed whether it reminds them of an event.
class LiveEventReminderChanged extends LiveUpdate {
  const LiveEventReminderChanged(this.eventId);
  final String eventId;
}

/// Someone else lowered the hand that this person had raised in a call.
class LiveHandLowered extends LiveUpdate {
  const LiveHandLowered(this.channelId, {required this.by});

  final String channelId;
  final String by;
}

/// Something that the people in this device's call do together started, changed or ended.
class LiveRoundChanged extends LiveUpdate {
  const LiveRoundChanged(this.channelId, this.round);

  final String channelId;
  final Round round;
}

/// Someone knocks on the call that this device is in.
class LiveKnock extends LiveUpdate {
  const LiveKnock(this.channelId, this.knock);

  final String channelId;
  final Knock knock;
}

/// A knock is over before its time. It can be one that this app never heard of.
class LiveKnockEnded extends LiveUpdate {
  const LiveKnockEnded(this.channelId, {required this.userId, this.by});

  final String channelId;
  final String userId;

  /// Who let them in. Null if they took it back, or got in without help.
  final String? by;
}

/// Someone let this person in after they had knocked.
class LiveLetIn extends LiveUpdate {
  const LiveLetIn(
    this.channelId, {
    required this.by,
    required this.secondsLeft,
  });

  final String channelId;
  final String by;

  /// How long they have to join.
  final int secondsLeft;
}

/// All questions that wait for the AI in a channel, as they are now.
class LiveAiQuestions extends LiveUpdate {
  const LiveAiQuestions(this.channelId, this.questions);

  final String channelId;
  final List<AiWaiting> questions;
}

/// Another device changed a notification setting.
class LiveNotificationsChanged extends LiveUpdate {
  const LiveNotificationsChanged();
}

/// Someone gave this person a task.
class LiveTaskGiven extends LiveUpdate {
  const LiveTaskGiven({
    required this.serverId,
    required this.channelId,
    required this.taskId,
  });

  final String serverId;
  final String channelId;
  final String taskId;
}

/// This person saw a task that was new for them, or it is no longer theirs.
class LiveTaskSeen extends LiveUpdate {
  const LiveTaskSeen(this.taskId);
  final String taskId;
}

/// Something broke, and this person should know.
class LiveIncidentOpened extends LiveUpdate {
  const LiveIncidentOpened({
    required this.serverId,
    required this.channelId,
    required this.incidentId,
  });

  final String serverId;
  final String channelId;
  final String incidentId;
}

/// This person looked at what broke on one of their devices, or it is over.
class LiveIncidentSeen extends LiveUpdate {
  const LiveIncidentSeen(this.incidentId);
  final String incidentId;
}

/// Another device of this person changed whose whispers they accept.
class LiveWhispersChanged extends LiveUpdate {
  const LiveWhispersChanged();
}

/// A friend or a request came or went.
class LiveFriendsChanged extends LiveUpdate {
  const LiveFriendsChanged();
}

/// Another device of this person put away what a server tells people who open it.
class LiveWelcomeSeen extends LiveUpdate {
  const LiveWelcomeSeen(this.serverId);
  final String serverId;
}

@immutable
class LiveStatus {
  const LiveStatus({this.isConnected = false, this.retryAt});

  final bool isConnected;

  /// When it tries again, while there is no connection.
  final DateTime? retryAt;
}

/// Keeps a connection for live updates open, and opens it again when it is lost.
class LiveUpdates {
  LiveUpdates({
    required this.connect,
    required this.cursors,
    required this.onUpdate,
    required this.onSignedOut,
    required this.onAccountDeleted,
  });

  final Future<LiveSocket> Function() connect;

  /// The last event seen in each server.
  final Map<String, int> Function() cursors;
  final void Function(LiveUpdate update) onUpdate;

  /// The server takes the session no more, and doesn't say here why.
  final void Function() onSignedOut;

  /// The account was deleted, here or on another device.
  final void Function() onAccountDeleted;

  final ValueNotifier<LiveStatus> status = ValueNotifier(const LiveStatus());

  static const sessionEnded = 4001;

  /// The login service can't confirm the sign-in. See [ApiProblem.resting].
  static const sessionRests = 4003;
  static const accountDeleted = 4002;
  static const _longestWait = 30;

  /// The most that the server may send at once. See `docs/call-key-messages.md`.
  static const _mostText = 256 * 1024;

  final _random = Random();
  LiveSocket? _socket;
  Timer? _retry;
  int _failures = 0;

  /// Changes with every attempt, so that an old one can tell it was replaced.
  int _attempt = 0;

  bool _isRunning = false;

  void start() {
    _isRunning = true;
    unawaited(_run(++_attempt));
  }

  void tryNow() {
    if (_retry?.isActive ?? false) {
      _retry!.cancel();
      start();
    }
  }

  /// Gives up the connection and makes another one, because this device went to another
  /// network. Nobody would say that the old one is dead.
  void networkChanged() {
    if (!_isRunning) return;
    _retry?.cancel();
    _attempt++;
    _socket?.close();
    _socket = null;
    _failures = 0;
    status.value = const LiveStatus();
    start();
  }

  void stop() {
    _isRunning = false;
    _attempt++;
    _retry?.cancel();
    _socket?.close();
    _socket = null;
  }

  /// Sends something about a call, typing or a game. Without a connection it is lost, and a
  /// call catches up after the next [LiveReady].
  void send(Json message) {
    if (status.value.isConnected) _socket?.send(jsonEncode(message));
  }

  Future<void> _run(int attempt) async {
    final since = Stopwatch()..start();
    var isOpen = false;
    var isBroken = false;
    int? code;
    void lost([Duration? retryIn]) => debugLog.add(
      LiveLost(
        wasOpen: isOpen,
        code: code,
        isUnreadable: isBroken,
        retryIn: retryIn,
      ),
    );
    try {
      final socket = await connect();
      if (attempt != _attempt) return socket.close();
      _socket = socket;
      socket.send(
        jsonEncode({
          'type': 'resume',
          'cursors': cursors(),
          // This app shows whose guest someone is. Whoever makes a pass is told of those that
          // don't.
          'knows_guests': true,
        }),
      );
      await for (final text in socket.messages) {
        if (attempt != _attempt) return;
        if (isBroken) continue;
        final LiveUpdate? update;
        try {
          if (text.length > _mostText) throw const FormatException('Too long');
          update = LiveUpdate.read(jsonDecode(text) as Json);
        } on Object {
          // Later updates must not hide that this one was missed.
          isBroken = true;
          socket.close();
          continue;
        }
        if (update == null) continue;
        if (update is LiveReady) {
          _failures = 0;
          isOpen = true;
          debugLog.add(LiveOpened(since.elapsed));
          status.value = const LiveStatus(isConnected: true);
        }
        onUpdate(update);
      }
      if (attempt != _attempt) return;
      code = socket.closeCode;
      if (code case sessionEnded || sessionRests) {
        lost();
        return _end();
      }
      if (code == accountDeleted) {
        lost();
        stop();
        return onAccountDeleted();
      }
    } on ApiException catch (error) {
      if (attempt != _attempt) return;
      if (error.problem == ApiProblem.signedOut) return _end();
    } on IOException {
      if (attempt != _attempt) return;
    }
    _socket = null;
    lost(tryLater());
  }

  void _end() {
    stop();
    onSignedOut();
  }

  /// Connects again after a while, which grows with each failure. Answers how long it waits.
  Duration tryLater() {
    final seconds = min(_longestWait, 1 << min(_failures++, 5));
    // Spread out, so that a restarted server is not asked by everyone at once.
    final wait = Duration(
      milliseconds: seconds * 1000 - _random.nextInt(seconds * 250),
    );
    status.value = LiveStatus(retryAt: DateTime.now().add(wait));
    _retry?.cancel();
    _retry = Timer(wait, start);
    return wait;
  }
}
