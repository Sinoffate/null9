import 'package:flutter_test/flutter_test.dart';
import 'package:null9/predictions/prediction.dart';
import 'package:null9/predictions/prediction_words.dart';

import 'samples.dart';

void main() {
  String? end(Map<String, Object?> json, {String me = 'ann'}) =>
      PredictionWords(read(json), me: me, nameOf: nameOf).end;

  Map<String, Object?> settled({
    int right = 1,
    Object? own,
    bool returned = false,
    int points = 125,
  }) => closedJson({
    'points': points,
    'own': ?own,
    'ended': {
      'why': 'settled',
      'by': 'mako',
      'right': right,
      'returned': returned,
      'best': [
        {'user_id': 'tess', 'gained': 60},
        {'user_id': 'vee', 'gained': -15},
      ],
    },
  });

  test('reads what the server says', () {
    final open = read(
      predictionJson({
        'stream_id': 's1',
        'points': 75,
        'own': {'answer': 0, 'points': 25},
      }),
    );
    expect(open.answers.map((one) => one.points), everyElement(isNull));
    expect((open.streamId, open.isClosed, open.guessed), ('s1', false, 4));
    expect(open.available, 100);
    final over = read(settled(own: {'answer': 1, 'points': 25, 'gets': 50}));
    expect(over.answers[1].people, 3);
    expect(over.own!.gets, 50);
    expect(over.result!.right, 1);
    expect(over.result!.best.last, (userId: 'vee', gained: -15));
  });

  test('counts down by itself, and not below nothing', () {
    final one = read(predictionJson({'away_seconds_left': 580}));
    DateTime after(int seconds) => heardAt.add(Duration(seconds: seconds));
    expect(one.closesIn(after(2)), 40);
    expect(one.waitsFor(after(2)), 578);
    expect(one.closesIn(after(99)), 0);
    // The clock was set back.
    expect(one.closesIn(after(-99)), 42);
    expect(read(closedJson()).closesIn(after(0)), isNull);
  });

  test('leaves alone what makes no sense', () {
    for (final wrong in [
      {
        'own': {'answer': 3, 'points': 1},
      },
      {
        'ended': {'why': 'settled', 'right': -1, 'returned': false},
      },
      {'answers': 'many'},
      {'question': null},
    ]) {
      final json = predictionJson(wrong);
      expect(Prediction.fromJson(json, heardAt: heardAt), isNull);
    }
    // A reason from a newer server costs nobody their points.
    final newer = predictionJson({
      'ended': {'why': 'rained_off', 'returned': true},
    });
    expect(end(newer), 'It was called off. Everyone has their points back.');
  });

  test('says how it went for each person', () {
    expect(
      end(settled(own: {'answer': 1, 'points': 25, 'gets': 50})),
      'You put in 25 and get 50. You have 125 now.',
    );
    expect(
      end(settled(own: {'answer': 0, 'points': 25, 'gets': 0}, points: 75)),
      'You guessed “Under 5 minutes” with 25 points. You have 75 left this '
      'evening.',
    );
    expect(
      end(settled(own: {'answer': 1, 'points': 0, 'gets': 0}, points: 0)),
      'You were right, without points on it. You have 0 now.',
    );
    expect(
      end(settled(right: 2, returned: true)),
      'No points were on this answer. Everyone gets their points back.',
    );
    expect(end(settled(), me: 'mako'), isNull);
    expect(
      end({...settled(returned: true), 'guessed': 0}, me: 'mako'),
      'Nobody guessed.',
    );
  });

  test('says why there is no result', () {
    String? without(String why, {String? by, int own = 0, String me = 'ann'}) =>
        end(
          closedJson({
            if (own > 0) 'own': {'answer': 0, 'points': own, 'gets': own},
            'ended': {'why': why, 'by': ?by, 'returned': true},
          }),
          me: me,
        );
    expect(
      without('called_off', by: 'mako', own: 25),
      'Mako called it off. You have your 25 points back.',
    );
    expect(
      without('called_off', by: 'mako', me: 'mako'),
      'You called it off. Everyone has their points back.',
    );
    expect(
      without('stream_ended'),
      'The stream has ended. Everyone has their points back.',
    );
    expect(
      without('call_ended', own: 1),
      'The call has ended. You have your 1 point back.',
    );
    expect(
      without('asker_gone'),
      "Mako didn't come back. Everyone has their points back.",
    );
    expect(
      without('new_day', own: 25),
      'A new day has started, and you have 100 points again. Nobody won or '
      'lost any with this one.',
    );
  });
}
