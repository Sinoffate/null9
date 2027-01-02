import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The longest text that fits into the quote book, as the server has it.
const maxQuoteLength = 300;

/// Something that a person said, in the quote book of a server.
@immutable
class Quote {
  const Quote({
    required this.id,
    required this.serverId,
    this.messageId,
    this.channelId,
    required this.userId,
    required this.userName,
    required this.body,
    this.emoji = const {},
    required this.saidAt,
    required this.savedBy,
    required this.savedByName,
    this.isNew = false,
  });

  Quote.fromJson(Json json)
    : id = json['id'] as String,
      serverId = json['server_id'] as String,
      messageId = json['message_id'] as String?,
      channelId = json['channel_id'] as String?,
      userId = json['user_id'] as String,
      userName = json['user_name'] as String,
      body = json['body'] as String,
      emoji = switch (json['emoji']) {
        final Json names => names.cast<String, String>(),
        _ => const {},
      },
      saidAt = DateTime.parse(json['said_at'] as String).toLocal(),
      savedBy = json['saved_by'] as String,
      savedByName = json['saved_by_name'] as String,
      isNew = json['is_new'] as bool;

  final String id;
  final String serverId;

  /// Where it is from. Both are null for one that somebody typed.
  final String? messageId;
  final String? channelId;

  /// Who said it.
  final String userId;
  final String userName;
  final String body;

  /// The same as in the message.
  final Map<String, String> emoji;
  final DateTime saidAt;
  final String savedBy;
  final String savedByName;

  /// It is about this person, and they don't know of it yet.
  final bool isNew;
}

/// Someone typed what this person said, and wants to put it into the book.
@immutable
class QuoteQuestion {
  const QuoteQuestion({
    required this.id,
    required this.askedByName,
    required this.body,
  });

  QuoteQuestion.fromJson(Json json)
    : id = json['id'] as String,
      askedByName = json['asked_by_name'] as String,
      body = json['body'] as String;

  final String id;
  final String askedByName;
  final String body;
}

@immutable
class QuotePage {
  const QuotePage(this.quotes, {required this.hasMore});

  QuotePage.fromJson(Json json)
    : quotes = listOf(json['quotes'], Quote.fromJson),
      hasMore = json['has_more'] as bool;

  /// What was said last comes first.
  final List<Quote> quotes;
  final bool hasMore;
}

/// What came of typing a quote. One of the two is there.
@immutable
class TypedQuote {
  const TypedQuote({this.quote, this.questionId});

  TypedQuote.fromJson(Json json)
    : quote = switch (json['quote']) {
        final Json quote => Quote.fromJson(quote),
        _ => null,
      },
      questionId = json['question_id'] as String?;

  /// What the person said themselves is in the book at once.
  final Quote? quote;

  /// Someone else is asked first.
  final String? questionId;

  /// For taking it back.
  String get id => quote?.id ?? questionId!;
}

/// What the details of a server say about its quote book.
@immutable
class QuoteSummary {
  const QuoteSummary({
    this.newOnes = 0,
    this.questions = 0,
    this.hasAny = false,
    this.othersMayQuoteMe = true,
  });

  QuoteSummary.fromJson(Json json)
    : newOnes = json['new'] as int,
      questions = json['questions'] as int,
      hasAny = json['any'] as bool,
      othersMayQuoteMe = json['others_may_quote_me'] as bool;

  /// How many are about this person without them knowing.
  final int newOnes;

  /// How many wait for their yes.
  final int questions;

  /// Whether there is one that this person can see.
  final bool hasAny;
  final bool othersMayQuoteMe;
}

/// Something that the person is told: that someone quoted them, or wants to.
@immutable
class QuoteNews {
  QuoteNews.saved(Quote quote)
    : id = quote.id,
      serverId = quote.serverId,
      byName = quote.savedByName,
      body = quote.body,
      channelId = quote.channelId,
      isQuestion = false;

  QuoteNews.asked(this.serverId, QuoteQuestion question)
    : id = question.id,
      byName = question.askedByName,
      body = question.body,
      channelId = null,
      isQuestion = true;

  final String id;
  final String serverId;
  final String byName;
  final String body;
  final String? channelId;

  /// If so, nobody else can read it yet.
  final bool isQuestion;

  /// Such as "Mako saved something you said".
  String get title => isQuestion
      ? '$byName wants to quote you'
      : '$byName saved something you said';
}
