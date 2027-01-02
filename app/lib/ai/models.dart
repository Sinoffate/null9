import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Who a message is from. Only the server can choose another kind than [person].
enum MessageKind {
  person,

  /// The host's own AI answered. See [AiAnswer].
  aiAnswer,

  /// The server says where people can ask the AI, or no longer can.
  aiNews,

  /// News of a game, which the server posts. See [Message.news].
  gameNews,

  /// People's days, which the server posts. See [Message.celebration].
  celebration,

  /// The server itself says something else. Also any kind that this version of the app does
  /// not know, so that nobody takes it for a person's message.
  server;

  /// Whether it looks like a message, with a name above it that means what it says.
  bool get isPost => switch (this) {
    person || gameNews || celebration => true,
    aiAnswer || aiNews || server => false,
  };

  static MessageKind read(Object? kind) => switch (kind) {
    null => person,
    'ai_answer' => aiAnswer,
    'ai_allowed' || 'ai_turned_off' || 'ai_host_off' || 'ai_host_on' => aiNews,
    'game_news' => gameNews,
    'celebration' => celebration,
    _ => server,
  };
}

/// What the server says about the AI of its host.
@immutable
class ServerAi {
  const ServerAi({required this.isOn, required this.words, this.setupId});

  ServerAi.fromJson(Json json)
    : isOn = json['is_on'] as bool,
      words = json['words'] as String,
      setupId = json['setup_id'] as String?;

  /// False while the host has it turned off for the whole machine.
  final bool isOn;

  /// What the host calls the model.
  final String words;

  /// Another one after the host changed the model or its address.
  final String? setupId;
}

/// Since when the AI is allowed in a channel.
@immutable
class ChannelAi {
  const ChannelAi({required this.since, this.allowedByName});

  ChannelAi.fromJson(Json json)
    : since = DateTime.parse(json['since'] as String).toLocal(),
      allowedByName = json['allowed_by_name'] as String?;

  final DateTime since;

  /// Null if they deleted their account.
  final String? allowedByName;
}

/// What an AI wrote, and what it was given for that.
@immutable
class AiAnswer {
  const AiAnswer({
    required this.text,
    this.isCutOff = false,
    required this.questionId,
    this.askedBy,
    this.askedByName,
    this.given = 1,
    this.changed,
  });

  AiAnswer.fromJson(Json json)
    : text = json['text'] as String,
      isCutOff = json['cut_off'] as bool,
      questionId = json['question_id'] as String,
      askedBy = json['asked_by'] as String?,
      askedByName = json['asked_by_name'] as String?,
      given = json['given'] as int,
      changed = switch (json['changed']) {
        final Json changed => (
          messageId: changed['message_id'] as String,
          name: changed['name'] as String,
          at: DateTime.parse(changed['at'] as String).toLocal(),
        ),
        _ => null,
      };

  /// Never trusted, and never read as anything but plain text.
  final String text;
  final bool isCutOff;
  final String questionId;

  /// Null if they deleted their account.
  final String? askedBy;
  final String? askedByName;

  /// How many messages the model got, with the question.
  final int given;

  /// The last change to one of those messages, if there was one.
  final ({String messageId, String name, DateTime at})? changed;
}

/// What became of a question to the AI.
enum AiState {
  waiting('waiting'),
  answered('answered'),
  stopped('stopped'),
  dropped('dropped'),
  noAnswer('no_answer'),
  nothingSaid('nothing_said'),
  lost('lost');

  const AiState(this.code);

  final String code;

  /// Null for a message that asked nothing, and for a state that this app does not know.
  static AiState? read(Object? code) =>
      values.where((state) => state.code == code).firstOrNull;
}

/// A question in the line.
@immutable
class AiWaiting {
  const AiWaiting({
    required this.questionId,
    this.ahead = 0,
    this.isAnswering = false,
  });

  AiWaiting.fromJson(Json json)
    : questionId = json['question_id'] as String,
      ahead = json['ahead'] as int,
      isAnswering = json['answering'] as bool;

  final String questionId;

  /// How many are before it on the whole machine.
  final int ahead;
  final bool isAnswering;
}

/// Whether [text] asks the AI: it has `@ai` as a word of its own. The server decides the same
/// way.
bool asksAi(String text) => _word.hasMatch(text);

final _word = RegExp(
  r'(?<![\p{Alphabetic}\p{N}_])@ai(?![\p{Alphabetic}\p{N}_])',
  caseSensitive: false,
  unicode: true,
);
