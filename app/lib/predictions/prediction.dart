import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// What someone asks: a question, and answers of which one will turn out right.
@immutable
class NewPrediction {
  const NewPrediction({
    required this.question,
    required this.answers,
    this.seconds,
    this.streamId,
  });

  static const longestQuestion = 120;
  static const longestAnswer = 60;
  static const mostAnswers = 6;

  final String question;
  final List<String> answers;

  /// Null if it closes only when whoever asks says so.
  final int? seconds;

  /// The stream of this device whose viewers can guess too.
  final String? streamId;

  Json toJson() => {
    'question': question,
    'answers': answers,
    'seconds': ?seconds,
    'stream_id': ?streamId,
  };
}

@immutable
class PredictionAnswer {
  const PredictionAnswer(this.text, {this.points, this.people});

  final String text;

  /// What is on it, and from how many people. Null until it closed.
  final int? points, people;
}

/// What this person guessed.
@immutable
class OwnGuess {
  const OwnGuess({required this.answer, required this.points, this.gets});

  /// The place of the answer.
  final int answer;
  final int points;

  /// What they get at the end, with what they put in. Null before that.
  final int? gets;
}

/// Why a prediction is over.
enum PredictionEnd {
  settled,
  calledOff,
  streamEnded,
  callEnded,
  askerGone,
  newDay;

  static PredictionEnd _read(Object? json) => switch (json) {
    'settled' => settled,
    'stream_ended' => streamEnded,
    'call_ended' => callEnded,
    'asker_gone' => askerGone,
    'new_day' => newDay,
    // A newer server can have other reasons. None of them costs points.
    _ => calledOff,
  };
}

/// How someone did this evening in one channel.
typedef EveningGain = ({String userId, int gained});

@immutable
class PredictionResult {
  const PredictionResult({
    required this.why,
    this.by,
    this.right,
    this.isReturned = true,
    this.best = const [],
  });

  final PredictionEnd why;

  /// The id of the person who ended it, if someone did.
  final String? by;

  /// The place of the answer that was right. Null if nobody said what happened.
  final int? right;

  /// Whether everyone got their points back.
  final bool isReturned;

  /// The best first. Empty for someone who did not take part.
  final List<EveningGain> best;
}

/// A question to guess at with points, as the server lets this person see it. Until it closes,
/// that is only what they chose themselves and how many people have guessed.
@immutable
class Prediction {
  const Prediction({
    required this.id,
    required this.startedBy,
    required this.question,
    required this.answers,
    required this.heardAt,
    this.isInCall = true,
    this.streamId,
    this.isClosed = false,
    this.secondsLeft,
    this.guessed = 0,
    this.points = 100,
    this.own,
    this.awaySecondsLeft,
    this.result,
  });

  /// Null for one that this version of the app can't show.
  static Prediction? fromJson(Json json, {required DateTime heardAt}) {
    try {
      final answers = [
        for (final answer in (json['answers'] as List).cast<Json>())
          PredictionAnswer(
            answer['text'] as String,
            points: answer['points'] as int?,
            people: answer['people'] as int?,
          ),
      ];
      int place(Object? json) => switch (json) {
        final int place when place >= 0 && place < answers.length => place,
        _ => throw const FormatException('Not one of the answers'),
      };
      final own = json['own'] as Json?;
      final ended = json['ended'] as Json?;
      return Prediction(
        id: json['id'] as String,
        startedBy: json['started_by'] as String,
        question: json['question'] as String,
        answers: answers,
        heardAt: heardAt,
        isInCall: json['in_call'] as bool,
        streamId: json['stream_id'] as String?,
        isClosed: json['closed'] as bool,
        secondsLeft: json['seconds_left'] as int?,
        guessed: json['guessed'] as int,
        points: json['points'] as int,
        own: own == null
            ? null
            : OwnGuess(
                answer: place(own['answer']),
                points: own['points'] as int,
                gets: own['gets'] as int?,
              ),
        awaySecondsLeft: json['away_seconds_left'] as int?,
        result: ended == null
            ? null
            : PredictionResult(
                why: PredictionEnd._read(ended['why']),
                by: ended['by'] as String?,
                right: ended['right'] == null ? null : place(ended['right']),
                isReturned: ended['returned'] as bool,
                best: [
                  for (final one
                      in (ended['best'] as List? ?? const []).cast<Json>())
                    (
                      userId: one['user_id'] as String,
                      gained: one['gained'] as int,
                    ),
                ],
              ),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  final String id;
  final String startedBy;
  final String question;
  final List<PredictionAnswer> answers;

  /// When the server said all this, by the clock of this device.
  final DateTime heardAt;

  /// Whether it is for the people in the call.
  final bool isInCall;

  /// The stream whose viewers it is for. Null if it is only for the call.
  final String? streamId;

  /// Whether nobody can guess any more.
  final bool isClosed;

  /// At [heardAt]. Null if it closes only when whoever asked says so.
  final int? secondsLeft;

  /// How many people have guessed.
  final int guessed;

  /// What this person has left this evening.
  final int points;
  final OwnGuess? own;

  /// At [heardAt], how long whoever asked can still stay away. Null while they are there.
  final int? awaySecondsLeft;

  /// Null while it goes on.
  final PredictionResult? result;

  /// What this person can put in, with what they put in before.
  int get available => points + (own?.points ?? 0);

  /// The seconds until it closes, at [now].
  int? closesIn(DateTime now) => _left(secondsLeft, now);

  /// The seconds until it ends because whoever asked is gone, at [now].
  int? waitsFor(DateTime now) => _left(awaySecondsLeft, now);

  // The clock of a device can be set back meanwhile.
  int? _left(int? seconds, DateTime now) => seconds == null
      ? null
      : max(0, seconds - max(0, now.difference(heardAt).inSeconds));
}
