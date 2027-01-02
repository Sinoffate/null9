import 'dart:async';
import 'dart:convert';

import 'package:null9/api/live_updates.dart';
import 'package:null9/api/models.dart';
import 'package:null9/ai/models.dart';
import 'package:null9/game_votes/game_vote.dart';

/// The server's end of live updates.
class FakeLive {
  final List<FakeSocket> sockets = [];

  /// Thrown instead of connecting while it is set.
  Object? failure;
  int attempts = 0;

  FakeSocket get socket => sockets.last;

  Future<LiveSocket> connect() async {
    attempts++;
    if (failure case final failure?) throw failure;
    sockets.add(FakeSocket());
    return socket;
  }

  void push(Json message) => socket._messages.add(jsonEncode(message));

  void ready([Map<String, int> cursors = const {}]) =>
      push({'type': 'ready', 'cursors': cursors});

  void event(
    String kind,
    int seq, {
    Message? message,
    String server = 's1',
    String? user,
    String? channel,
    ({String channel, String task})? task,
  }) => push({
    'type': 'event',
    'server_id': server,
    'seq': seq,
    'kind': kind,
    if (message != null) 'message': messageJson(message),
    'user_id': ?user,
    'channel_id': ?(channel ?? task?.channel),
    'task_id': ?task?.task,
  });

  void drop([int? code]) {
    socket.closeCode = code;
    unawaited(socket._messages.close());
  }
}

class FakeSocket implements LiveSocket {
  final _messages = StreamController<String>();
  final List<Object?> sent = [];
  bool isClosed = false;

  @override
  int? closeCode;

  @override
  Stream<String> get messages => _messages.stream;

  @override
  void send(String message) => sent.add(jsonDecode(message));

  @override
  void close() {
    isClosed = true;
    unawaited(_messages.close());
  }
}

List<Json> _playersJson(List<({String id, String name})> people) => [
  for (final (:id, :name) in people) {'user_id': id, 'name': name},
];

Json _option(VoteOption option) => {
  'votes': option.votes,
  'mine': option.mine,
  'people': [
    for (final person in option.people)
      {'user_id': person.id, 'name': person.name},
  ],
};

/// As the server writes it.
Json messageJson(Message message, {DateTime? createdAt}) => {
  'id': message.id,
  'channel_id': message.channelId,
  'seq': message.seq,
  'author_id': message.authorId,
  'author_username': message.authorId,
  'author_name': message.authorName,
  'thread_root_id': message.threadRootId,
  'body': message.body,
  'kind': ?switch (message.kind) {
    MessageKind.person => null,
    MessageKind.aiAnswer => 'ai_answer',
    MessageKind.aiNews || MessageKind.server => 'ai_allowed',
    MessageKind.gameNews => 'game_news',
    MessageKind.celebration => 'celebration',
  },
  if (message.aiAnswer case final answer?)
    'ai_answer': {
      'text': answer.text,
      'cut_off': answer.isCutOff,
      'question_id': answer.questionId,
      'asked_by': answer.askedBy,
      'asked_by_name': answer.askedByName,
      'given': answer.given,
      'changed': switch (answer.changed) {
        final changed? => {
          'message_id': changed.messageId,
          'name': changed.name,
          'at': changed.at.toUtc().toIso8601String(),
        },
        null => null,
      },
    },
  'ai_question': ?message.aiState?.code,
  'nonce': message.nonce,
  'created_at': (createdAt ?? message.createdAt).toUtc().toIso8601String(),
  'edited_at': message.isEdited ? '2026-12-26T14:00:00Z' : null,
  'deleted': message.isDeleted,
  'reactions': [
    for (final reaction in message.reactions)
      {
        'emoji': reaction.emoji,
        'count': reaction.count,
        'mine': reaction.mine,
        'people': [
          for (final person in reaction.people)
            {'user_id': person.id, 'name': person.name},
        ],
      },
  ],
  'reply_count': message.replyCount,
  'last_reply_at': message.lastReplyAt?.toUtc().toIso8601String(),
  'last_reply_by': message.lastReplyBy,
  if (message.celebration case final about?) ...{
    'celebration': {
      'month': about.month,
      'day': about.day,
      'people': [
        for (final person in about.people)
          {
            'user_id': person.userId,
            'name': person.name,
            'words': person.words,
            'years': person.years,
          },
      ],
    },
  },
  if (message.previews.isNotEmpty)
    'previews': [
      for (final preview in message.previews)
        {
          'id': preview.id,
          'url': preview.url,
          'title': preview.title,
          'description': preview.description,
          'picture': switch (preview.picture) {
            final size? => {'width': size.width, 'height': size.height},
            null => null,
          },
        },
    ],
  if (message.freeTimes case final times?)
    'free_times': {
      'title': times.title,
      'days': [for (final day in times.days) day.toJson()],
      'ends_at': times.endsAt.toIso8601String(),
      'answered': times.answered,
      'people': [
        for (final person in times.people)
          {'user_id': person.id, 'name': person.name},
      ],
      'mine': times.isMine,
      'event': switch (times.event) {
        (:final id, :final startsAt) => {
          'id': id,
          'starts_at': startsAt.toUtc().toIso8601String(),
        },
        null => null,
      },
      'answers_deleted': times.areAnswersDeleted,
    },
  if (message.players case final ask?)
    'players': {
      'game': ask.game,
      'places': ask.places,
      'starts_at': ask.startsAt?.toUtc().toIso8601String(),
      'ends_at': ask.endsAt.toUtc().toIso8601String(),
      'state': ask.state.code,
      'started_at': ask.startedAt?.toUtc().toIso8601String(),
      'new_channel': ask.isNewChannel,
      'needs_channel': ask.needsChannel,
      'people': _playersJson(ask.people),
      'spots': ask.spots == null
          ? null
          : [
              for (final spot in ask.spots!)
                {
                  'id': spot.id,
                  'name': spot.name,
                  'places': spot.places,
                  'people': _playersJson(spot.people),
                  'standing_by': _playersJson(spot.standingBy),
                },
            ],
      'standing_by_any': _playersJson(ask.standingByAny),
      'mine': ask.isMine,
      'may_join': ask.mayJoin,
      'channel_id': ask.channelId,
    },
  if (message.gameVote case final vote?)
    'game_vote': {
      'games': [
        for (final game in vote.games) {'name': game.name, ..._option(game)},
      ],
      'times': [
        for (final time in vote.times)
          {
            'starts_at': time.startsAt.toUtc().toIso8601String(),
            ..._option(time),
          },
      ],
      'ends_at': vote.endsAt.toUtc().toIso8601String(),
      'state': vote.state.name,
      'reason': vote.reason?.name,
      'voters': vote.voters,
      'tie': switch (vote.tie) {
        final tie? => {
          'games': tie.games,
          'times': tie.times,
          'until': tie.until.toUtc().toIso8601String(),
        },
        null => null,
      },
      'game': vote.game,
      'time': vote.time,
      'channel_id': vote.channelId,
      'event_id': vote.eventId,
    },
  if (message.decision case final mark?)
    'decision': {
      'id': mark.id,
      'line': mark.line,
      'marked_by': mark.markedBy,
      'marked_by_name': mark.markedByName,
      'replaced_by': mark.replacedBy,
    },
  if (message.news case final news?)
    'game_news': {
      'app_id': news.appId,
      'name': news.name,
      'title': news.title,
      'link': news.link,
    },
  if (message.poll case final poll?)
    'poll': {
      'question': poll.question,
      'several': poll.several,
      'ends_at': poll.endsAt.toUtc().toIso8601String(),
      'ended': poll.isEnded,
      'voters': poll.voters,
      'answers': [
        for (final answer in poll.answers)
          {
            'text': answer.text,
            'votes': answer.votes,
            'mine': answer.mine,
            'people': [
              for (final person in answer.people)
                {'user_id': person.id, 'name': person.name},
            ],
          },
      ],
    },
  if (message.isStream) ...{
    'is_stream': true,
    'video_from': message.videoFrom,
    'stream_ended_at': message.streamEndedAt?.toUtc().toIso8601String(),
  },
  'pinned': message.isPinned,
  'files': [
    for (final file in message.files)
      {'id': file.id, 'name': file.name, 'size': file.size},
  ],
};
