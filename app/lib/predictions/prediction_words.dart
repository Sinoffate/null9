import 'prediction.dart';

String _points(int count) => count == 1 ? '1 point' : '$count points';

/// What an app says about a [prediction] to the person with the id [me].
class PredictionWords {
  const PredictionWords(
    this.prediction, {
    required this.me,
    required this.nameOf,
  });

  final Prediction prediction;
  final String me;
  final String Function(String id) nameOf;

  bool get isMine => prediction.startedBy == me;
  String get _asker => nameOf(prediction.startedBy);

  /// Beside the word "Prediction".
  String get state => switch (prediction) {
    Prediction(result: PredictionResult(why: PredictionEnd.settled)) =>
      isMine ? 'You asked' : '$_asker asked',
    Prediction(result: PredictionResult()) => 'Called off',
    Prediction(isClosed: true) => 'Closed',
    _ => isMine ? 'You ask' : '$_asker asks',
  };

  String get guessed => switch (prediction.guessed) {
    0 => 'Nobody has guessed yet',
    1 => '1 person has guessed',
    final count => '$count people have guessed',
  };

  /// What the person guessed, below the answer.
  static String onIt(OwnGuess own) =>
      own.points == 0 ? 'Without points' : _points(own.points);

  /// How it ended, for this person. Null before that, and if there is nothing to add to the
  /// answer that was right.
  String? get end => switch (prediction.result) {
    null => null,
    PredictionResult(why: PredictionEnd.settled, :final right?) => _settled(
      right,
    ),
    final result => '${_reason(result)} ${_back(result)}',
  };

  String? _settled(int right) {
    if (prediction.guessed == 0) return 'Nobody guessed.';
    final own = prediction.own;
    if (prediction.result!.isReturned) {
      return 'No points were on this answer. Everyone gets their points back.';
    }
    if (own == null) return null;
    final now = prediction.points;
    if (own.answer != right) {
      final on = own.points == 0 ? '' : ' with ${_points(own.points)}';
      return 'You guessed “${prediction.answers[own.answer].text}”$on. '
          'You have $now left this evening.';
    }
    return own.points == 0
        ? 'You were right, without points on it. You have $now now.'
        : 'You put in ${own.points} and get ${own.gets ?? 0}. '
              'You have $now now.';
  }

  String _reason(PredictionResult result) => switch (result.why) {
    PredictionEnd.streamEnded => 'The stream has ended.',
    PredictionEnd.callEnded => 'The call has ended.',
    PredictionEnd.askerGone =>
      isMine ? 'You were gone for too long.' : "$_asker didn't come back.",
    PredictionEnd.newDay =>
      'A new day has started, and you have 100 points again.',
    PredictionEnd.settled || PredictionEnd.calledOff => switch (result.by) {
      null => 'It was called off.',
      final by when by == me => 'You called it off.',
      final by => '${nameOf(by)} called it off.',
    },
  };

  String _back(PredictionResult result) => switch (prediction.own) {
    _ when result.why == PredictionEnd.newDay =>
      'Nobody won or lost any with this one.',
    OwnGuess(points: > 0 && final points) =>
      'You have your ${_points(points)} back.',
    _ => 'Everyone has their points back.',
  };
}
