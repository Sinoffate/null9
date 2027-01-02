import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// Why the model gives no answers.
enum AiProblem {
  addressNotAllowed,
  noAnswer,
  wrongModel,
  wrongKey,

  /// One that this version of the app does not know.
  other;

  static AiProblem read(Object? kind) => switch (kind) {
    'address_not_allowed' => addressNotAllowed,
    'no_answer' => noAnswer,
    'wrong_model' => wrongModel,
    'wrong_key' => wrongKey,
    _ => other,
  };
}

/// How the AI of the host does, for the people who run the machine. It never has a question,
/// or who asked one.
@immutable
class AiMachine {
  AiMachine.fromJson(Json json)
    : isOn = json['is_on'] as bool,
      model = json['model'] as String?,
      words = json['words'] as String?,
      address = json['address'] as String?,
      place = json['place'] as String?,
      othersCouldRead = json['others_could_read'] as bool,
      lastTook = switch (json['last_answer']) {
        final Json last => Duration(milliseconds: last['milliseconds'] as int),
        _ => null,
      },
      problem = switch (json['problem']) {
        final Json problem => (
          kind: AiProblem.read(problem['kind']),
          since: DateTime.parse(problem['since'] as String).toLocal(),
        ),
        _ => null,
      },
      askedInADay = json['asked_in_a_day'] as int,
      channels = json['channels'] as int,
      servers = json['servers'] as int,
      test = switch (json['test']) {
        final Json test => (
          isRunning: test['is_running'] as bool,
          text: test['text'] as String?,
        ),
        _ => null,
      };

  final bool isOn;

  /// Null while none is connected.
  final String? model;

  /// What members read in its place.
  final String? words;
  final String? address;

  /// Where [address] is, in the server's words. Null if it is not allowed or not found.
  final String? place;

  /// Whether the way to the model is not encrypted in a home network.
  final bool othersCouldRead;

  /// How long the last answer took.
  final Duration? lastTook;

  /// Null once the model answers again.
  final ({AiProblem kind, DateTime since})? problem;
  final int askedInADay;

  /// Where people can ask it.
  final int channels;
  final int servers;

  /// The last test question. Its text is null while it runs, and if none came.
  final ({bool isRunning, String? text})? test;
}
