import 'package:flutter_test/flutter_test.dart';
import 'package:null9/bingo/bingo.dart';

import 'games.dart';

void main() {
  group('reading it', () {
    test('takes everything that the server says', () {
      final game = read(
        gameJson(
          marked: {0},
          marks: {0: 3},
          hasLine: true,
          called: {
            'tess': [8, 9, 10],
          },
          winners: ['dax'],
        ),
      );
      expect(game.title, 'Bad horror films');
      expect(game.size, 3);
      expect(game.count, 12);
      expect(game.things[0].text, things[0]);
      expect(game.things[0].marks, 3);
      expect(game.card!.fields, hasLength(9));
      expect(game.card!.marked, {0});
      expect(game.card!.hasLine, isTrue);
      expect(game.called.single.by, 'tess');
      expect(game.called.single.line.first.text, 'A cat scares someone');
      expect(game.winners, ['dax']);
      expect(game.players, hasLength(4));
      expect(game.streamId, isNull);
      expect(game.end, isNull);
    });

    test('knows who may see less', () {
      final game = read(
        gameJson(hasCard: false, players: null, streamId: 's1', inCall: false),
      );
      expect(game.card, isNull);
      expect(game.things, isEmpty);
      expect(game.players, isNull);
      expect(game.count, 12);
      expect(game.streamId, 's1');
      expect(game.isInCall, isFalse);
      expect(read(gameJson()).isInCall, isTrue);
    });

    test('knows how it ended', () {
      BingoEnd? end(String how) => read(gameJson(ended: how)).end;
      expect(end('time_up'), BingoEnd.timeUp);
      expect(end('stopped'), BingoEnd.stopped);
      expect(end('something new'), BingoEnd.stopped);
    });

    test('leaves another kind of round, or what makes no sense, alone', () {
      Object? with_(Map<String, Object?> change) =>
          Bingo.fromJson({...gameJson(), ...change});
      expect(with_({}), isNotNull);
      expect(with_({'kind': 'ready_check'}), isNull);
      expect(with_({'size': 6}), isNull);
      expect(with_({'things': 'x'}), isNull);
      expect(with_({'things': <Object?>[]}), isNull);
      expect(with_({'winners': null}), isNull);
      Object? card(List<int> fields, int marked) => with_({
        'your_card': {
          'fields': fields,
          'marked': List.filled(marked, false),
          'has_line': false,
        },
      });
      expect(card([0, 1, 2, 3, 4, 5, 6, 7, 8], 9), isNotNull);
      expect(card([0, 1, 2, 3, 4, 5, 6, 7, 12], 9), isNull);
      expect(card([0, 1, 2, 3, 4, 5, 6, 7, -1], 9), isNull);
      expect(card([0, 1, 2, 3, 4, 5, 6, 7, 7], 9), isNull);
      expect(card([0, 1, 2, 3], 4), isNull);
      expect(card([0, 1, 2, 3, 4, 5, 6, 7, 8], 8), isNull);
    });
  });

  test('a full line goes across, down or from corner to corner', () {
    final card = read(gameJson()).card!;
    Set<int> full(Set<int> marked) => card.fullFields(marked);
    expect(full({0, 1}), isEmpty);
    expect(full({3, 4, 5, 8}), {3, 4, 5});
    expect(full({1, 4, 7}), {1, 4, 7});
    expect(full({0, 4, 8}), {0, 4, 8});
    expect(full({2, 4, 6}), {2, 4, 6});
    expect(full({1, 2, 3}), isEmpty);
    expect(card.missing({}), 3);
    expect(card.missing({0, 1, 5}), 1);
    expect(card.missing({0, 1, 2}), 0);
  });
}
