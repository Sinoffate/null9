import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pick_ban/names.dart';

void main() {
  test('too many, or one that is too long, is a problem', () {
    expect(problemWithNames(['Viaduct', 'a' * mostLetters]), isNull);
    // A face is one letter for the server, and two for Dart.
    expect(problemWithNames(['😀' * mostLetters]), isNull);
    expect(
      problemWithNames(['Viaduct', 'a' * (mostLetters + 1)]),
      'A name can have 60 letters. This one has 61: ${'a' * 61}',
    );
    expect(
      problemWithNames([for (var i = 0; i < 203; i++) '$i']),
      'There is room for 200 names. Leave out 3.',
    );
  });
}
