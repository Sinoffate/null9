import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../ai/models.dart';
import '../api/live_updates.dart';
import '../api/models.dart';
import '../api/null9_api.dart';
import '../events/planned_event.dart';
import '../game_votes/vote_notice.dart';
import '../health/machine_health.dart';
import '../screens/mentions.dart';
import '../game_news/game_news.dart';
import '../state/session.dart';
import '../tasks/task_news.dart';
import 'direct_notice.dart';
import 'phone.dart';

/// Everything to show as notifications, in place of what was there before.
typedef Notices = ({
  List<ArrivedMessage> messages,
  List<DirectNotice> direct,
  List<GivenTask> tasks,
});

/// The connection that a phone keeps while the app is in the background. The server
/// only sends what to show.
class QuietConnection {
  QuietConnection({
    required this._connect,
    required this._phone,
    required this._onNotices,
    required this._onEvents,
    required this._onVotes,
    required this._onNewcomers,
    required this._onWarnings,
    required this._onSignedOut,
    required this._onAccountDeleted,
    this._onConnected,
    this._onCalls,
  });

  /// The server lets itself be heard every 4 minutes. After this long without a word,
  /// the connection is dead.
  static const _silence = Duration(minutes: 10);

  /// How long the phone stays awake for new attempts after losing the connection. After
  /// that, the next one is whenever it wakes up, at the latest after [_silence].
  static const _patience = Duration(minutes: 1);
  static const _longestWait = 300;

  final Future<LiveSocket> Function() _connect;
  final Phone _phone;
  final void Function(Notices notices) _onNotices;

  /// Gets all news about events that still matters.
  final void Function(List<EventNotice> notices) _onEvents;

  /// The same for votes on a game night.
  final void Function(List<VoteNotice> notices) _onVotes;

  /// Gets all there is to know about the checks for new members.
  final void Function(NewcomerNotices notices) _onNewcomers;

  /// What to know about the machine, for the people who run the server.
  final void Function(List<HealthWarning> warnings) _onWarnings;

  /// Answers whether the session is over. Else it only rests, and may go on later.
  final Future<bool> Function() _onSignedOut;
  final void Function() _onAccountDeleted;
  final void Function()? _onConnected;

  /// Hears who is in the channels that an [ask] named.
  final void Function(Json calls)? _onCalls;

  final _random = Random();
  LiveSocket? _socket;
  Timer? _retry;
  int _failures = 0;

  /// Changes with every attempt, so that an old one can tell it was replaced.
  int _attempt = 0;

  bool get isConnected => _socket != null;

  /// Asks who is in the calls of these channels. The server answers at most once a minute,
  /// and one from before this never does. Answers whether it was sent.
  bool ask(List<String> channelIds, {required bool withNames}) {
    final socket = _socket;
    socket?.send(
      jsonEncode({
        'calls': {'channels': channelIds, 'names': withNames},
      }),
    );
    return socket != null;
  }

  /// Connects, also when it is connected already: the phone may have moved to another
  /// network. Completes once that worked or failed.
  Future<void> connect({bool isNewNetwork = false}) {
    _drop();
    if (isNewNetwork) _failures = 0;
    final looked = Completer<void>();
    void done() => looked.isCompleted ? null : looked.complete();
    unawaited(
      _run(
        _attempt,
        isPromising: isNewNetwork,
        onHeard: done,
      ).whenComplete(done),
    );
    return looked.future;
  }

  void stop() {
    _drop();
    unawaited(_phone.wakeIn(null));
  }

  void _drop() {
    _attempt++;
    _retry?.cancel();
    _socket?.close();
    _socket = null;
  }

  /// [isPromising] is for when another attempt will likely work soon.
  Future<void> _run(
    int attempt, {
    required bool isPromising,
    required void Function() onHeard,
  }) async {
    unawaited(_phone.wakeIn(_silence));
    try {
      final socket = await _connect();
      if (attempt != _attempt) return socket.close();
      _socket = socket;
      _onConnected?.call();
      await for (final text in socket.messages) {
        if (attempt != _attempt) return;
        unawaited(_phone.wakeIn(_silence));
        isPromising = true;
        _failures = 0;
        try {
          final json = jsonDecode(text) as Json;
          if (readNotices(json) case final notices?) {
            _onNotices(notices);
            _onEvents(readEventNotices(json));
            _onVotes(readVoteNotices(json));
            _onNewcomers(readNewcomerNotices(json));
            _onWarnings(HealthWarning.readAll(json['warnings']));
          }
          if (json['calls'] case final Json calls) _onCalls?.call(calls);
        } on Object {
          // From a server that this app does not understand. The text goes nowhere.
        }
        onHeard();
      }
      if (attempt != _attempt) return;
      if (socket.closeCode
          case LiveUpdates.sessionEnded || LiveUpdates.sessionRests) {
        if (await _isOver(attempt)) return;
      }
      if (socket.closeCode == LiveUpdates.accountDeleted) {
        stop();
        return _onAccountDeleted();
      }
    } on ApiException catch (error) {
      if (attempt != _attempt) return;
      if (error.isSignedOut && await _isOver(attempt)) return;
    } on IOException {
      if (attempt != _attempt) return;
    }
    _socket = null;
    _waitThenRetry();
    // Not for every attempt: a server that is down for hours must not keep it awake.
    if (isPromising) await _phone.stayAwake(_patience);
  }

  /// Whether there is nothing left to do for this [attempt].
  Future<bool> _isOver(int attempt) async {
    _socket = null;
    final isOver = await _onSignedOut();
    if (attempt != _attempt) return true;
    if (isOver) stop();
    return isOver;
  }

  void _waitThenRetry() {
    final seconds = min(_longestWait, 1 << min(_failures++, 9));
    // Spread out, so that a restarted server is not asked by everyone at once.
    _retry = Timer(
      Duration(milliseconds: seconds * 1000 - _random.nextInt(seconds * 250)),
      () => unawaited(connect()),
    );
  }
}

/// Null for a message that only says that the server is still there.
Notices? readNotices(Json json) => switch (json['notices']) {
  final List<Object?> notices => (
    messages: [for (final notice in notices.cast<Json>()) _notice(notice)],
    // The server leaves it out when there is none, and an older one always does.
    direct: [
      for (final notice in (json['direct'] as List<Object?>? ?? const []))
        _directNotice(notice! as Json),
    ],
    tasks: [
      for (final task in (json['tasks'] as List<Object?>? ?? []).cast<Json>())
        GivenTask.fromJson(task),
    ],
  ),
  _ => null,
};

/// The server leaves them out if there are none.
List<EventNotice> readEventNotices(Json json) => [
  for (final notice in (json['events'] as List? ?? const []).cast<Json>())
    ?EventNotice.read(notice),
];

/// The same for votes on a game night.
List<VoteNotice> readVoteNotices(Json json) => [
  for (final notice in (json['game_votes'] as List? ?? const []).cast<Json>())
    ?VoteNotice.read(notice),
];

/// Where people wait for this person to let them in, since when, and the servers that let this
/// person in lately.
typedef NewcomerNotices = ({
  List<({String serverId, String serverName, DateTime toldAt})> asks,
  List<({String serverId, String serverName})> letIn,
});

/// The server leaves them out if there are none, and an older one always does.
NewcomerNotices readNewcomerNotices(Json json) => (
  asks: [
    for (final ask in (json['newcomers'] as List? ?? const []).cast<Json>())
      (
        serverId: ask['server_id'] as String,
        serverName: ask['server_name'] as String,
        toldAt: DateTime.parse(ask['told_at'] as String),
      ),
  ],
  letIn: [
    for (final server in (json['let_in'] as List? ?? const []).cast<Json>())
      (
        serverId: server['server_id'] as String,
        serverName: server['server_name'] as String,
      ),
  ],
);

DirectNotice _directNotice(Json json) => DirectNotice(
  chatId: json['conversation_id'] as String,
  number: json['number'] as int,
  author: json['author_name'] as String,
  isGroup: json['kind'] != 'pair',
  isRequest: json['request'] as bool,
);

ArrivedMessage _notice(Json json) {
  final rootId = json['thread_root_id'] as String?;
  final names = json['names'] as Json;
  final isStream = json['is_stream'] as bool? ?? false;
  final body = json['body'] as String;
  return ArrivedMessage(
    serverId: json['server_id'] as String,
    serverName: json['server_name'] as String,
    channel: Channel(
      id: json['channel_id'] as String,
      name: json['channel_name'] as String,
      kind: isStream ? ChannelKind.voice : ChannelKind.text,
    ),
    message: Message(
      id: json['message_id'] as String,
      channelId: json['channel_id'] as String,
      threadRootId: rootId,
      seq: json['seq'] as int,
      authorId: '',
      authorName: json['author_name'] as String,
      body: isStream ? body : readMentions(body, (id) => names[id] as String?),
      nonce: '',
      createdAt: DateTime.now(),
      isStream: isStream,
      kind: json['is_ai_answer'] == true
          ? MessageKind.aiAnswer
          : json['game_news'] != null
          ? MessageKind.gameNews
          : MessageKind.person,
      news: GamePost.read(json['game_news']),
    ),
    isMention: rootId == null && !isStream,
    isFollowedThread: rootId != null,
  );
}
