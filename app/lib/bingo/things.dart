/// As on the server.
const mostThings = 100;

/// In one line, so that each fits its field.
const mostLetters = 40;

/// How many fields a card is wide and high.
enum CardSize {
  three(3),
  four(4),
  five(5);

  const CardSize(this.fields);

  /// Null for a size that there is not.
  static CardSize? read(Object? fields) =>
      values.where((size) => size.fields == fields).firstOrNull;

  final int fields;

  int get needs => fields * fields;

  String get title => '$fields by $fields';

  /// That [found] lines are too few for a card. Null if they are enough.
  String? missing(int found) => found >= needs
      ? null
      : '$title needs $needs lines. '
            '${found == 1 ? 'There is 1' : 'There are $found'}.';
}

/// Why the server would not take [things], whatever the size of the cards. Null if it would.
String? problemWithThings(List<String> things) {
  for (final thing in things) {
    final letters = thing.runes.length;
    if (letters > mostLetters) {
      return 'A line can have $mostLetters letters. This one has $letters: '
          '$thing';
    }
  }
  final extra = things.length - mostThings;
  return extra <= 0
      ? null
      : 'There is room for $mostThings lines. Leave out $extra.';
}
