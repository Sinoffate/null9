/// As on the server.
const mostNames = 200;

/// In one name.
const mostLetters = 60;

/// Why the server would not take [names]. Null if it would.
String? problemWithNames(List<String> names) {
  for (final name in names) {
    final letters = name.runes.length;
    if (letters > mostLetters) {
      return 'A name can have $mostLetters letters. This one has $letters: '
          '$name';
    }
  }
  final extra = names.length - mostNames;
  return extra <= 0
      ? null
      : 'There is room for $mostNames names. Leave out $extra.';
}
