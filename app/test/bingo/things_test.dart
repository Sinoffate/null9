import 'package:flutter_test/flutter_test.dart';
import 'package:null9/bingo/things.dart';

void main() {
  test('too many, or one that is too long, is a problem', () {
    expect(problemWithThings(['It rains', 'a' * mostLetters]), isNull);
    // A face is one letter for the server, and two for Dart.
    expect(problemWithThings(['😀' * mostLetters]), isNull);
    expect(
      problemWithThings(['It rains', 'a' * (mostLetters + 1)]),
      'A line can have 40 letters. This one has 41: ${'a' * 41}',
    );
    expect(
      problemWithThings([for (var i = 0; i < 103; i++) '$i']),
      'There is room for 100 lines. Leave out 3.',
    );
  });

  test('a card needs a line for each field', () {
    expect(CardSize.five.needs, 25);
    expect(CardSize.five.missing(18), '5 by 5 needs 25 lines. There are 18.');
    expect(CardSize.five.missing(1), '5 by 5 needs 25 lines. There is 1.');
    expect(CardSize.five.missing(25), isNull);
    expect(CardSize.read(4), CardSize.four);
    expect(CardSize.read(6), isNull);
  });
}
