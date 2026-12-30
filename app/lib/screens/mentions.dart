import '../api/models.dart';

final _codeOrMention = RegExp(
  r'```[\s\S]*?```|`[^`\n]+`|<@([0-9a-zA-Z-]{1,36})>',
);

/// Not in the middle of a word, such as in a mail address.
final _codeOrAt = RegExp(r'```[\s\S]*?```|`[^`\n]+`|(?<![\w@.])@');

final _username = RegExp('[A-Za-z0-9._-]{2,32}');

/// What cannot follow a name, because the name would go on.
final _goesOn = RegExp(r'[\p{L}\p{M}\p{N}_]|[.-][\p{L}\p{N}]', unicode: true);

/// Turns `@` and a name of one of [people] into the mention that the server understands.
/// A username always works. A display name does if only one person has it.
String writeMentions(String text, Iterable<Member> people) {
  final written = StringBuffer();
  var done = 0;
  for (final match in _codeOrAt.allMatches(text)) {
    if (match[0] != '@' || match.start < done) continue;
    final found = _personAt(text, match.end, people);
    if (found == null) continue;
    written
      ..write(text.substring(done, match.start))
      ..write('<@${found.id}>');
    done = found.end;
  }
  return '$written${text.substring(done)}';
}

/// Who is named at [start], and where the name ends. The longest name counts, so that
/// "Ann Lee" is not taken for "ann".
({String id, int end})? _personAt(
  String text,
  int start,
  Iterable<Member> people,
) {
  final byUsername = _usernameAt(text, start, people);
  var length = byUsername == null ? 0 : byUsername.end - start;
  final named = <Member>[];
  for (final person in people) {
    final name = person.displayName;
    final end = start + name.length;
    if (name.length < 2 || name.length <= length && named.isEmpty) continue;
    if (name.length < length || end > text.length) continue;
    if (text.substring(start, end).toLowerCase() != name.toLowerCase()) {
      continue;
    }
    if (_goesOn.matchAsPrefix(text, end) != null) continue;
    if (name.length > length) named.clear();
    length = name.length;
    named.add(person);
  }
  return switch (named) {
    [] => byUsername,
    [final one] => (id: one.id, end: start + length),
    // Nobody can tell who is meant.
    _ => null,
  };
}

({String id, int end})? _usernameAt(
  String text,
  int start,
  Iterable<Member> people,
) {
  final typed = _username.matchAsPrefix(text, start)?[0]?.toLowerCase();
  if (typed == null) return null;
  // A name can end a sentence.
  for (var end = typed.length; end >= 2; end--) {
    final name = typed.substring(0, end);
    for (final person in people) {
      if (person.username == name) return (id: person.id, end: start + end);
    }
    if (!'.-_'.contains(typed[end - 1])) break;
  }
  return null;
}

/// The reverse of [writeMentions], for editing a message.
String readMentions(String text, String? Function(String id) usernameOf) =>
    text.replaceAllMapped(_codeOrMention, (match) {
      final id = match[1];
      final username = id == null ? null : usernameOf(id);
      return username == null ? match[0]! : '@$username';
    });

final _begunMention = RegExp(r'(?<![\w@.])@([^\s@`]{0,40})$');

/// Two letters at least, because a colon is common.
final _begunEmoji = RegExp(r'(?<![\w:]):([A-Za-z0-9_]{2,32})$');

/// What someone is writing: where its first character is, and the name after it.
typedef BegunName = ({int start, String name});

/// The mention that someone is writing just before [cursor]: where its `@` is, and the
/// part of the name after it. Null if they write something else, or code.
BegunName? mentionBefore(String text, int cursor) =>
    _nameBefore(_begunMention, text, cursor);

/// The same for an emoji, which begins with a colon.
BegunName? emojiBefore(String text, int cursor) =>
    _nameBefore(_begunEmoji, text, cursor);

BegunName? _nameBefore(RegExp begun, String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  final before = text.substring(0, cursor);
  final match = begun.firstMatch(before);
  if (match == null) return null;
  final blocks = before.split('```');
  if (blocks.length.isEven) return null;
  if ('`'.allMatches(blocks.last.split('\n').last).length.isOdd) return null;
  return (start: match.start, name: match[1]!);
}

/// Those of [people] whose username, or a word of whose display name, begins with [name].
/// The best matches come first.
List<Member> peopleCalled(String name, Iterable<Member> people) {
  final wanted = name.toLowerCase();
  int? rank(Member person) {
    final shown = person.displayName.toLowerCase();
    if (person.username == wanted) return 0;
    if (person.username.startsWith(wanted) || shown.startsWith(wanted)) {
      return 1;
    }
    return shown.split(' ').any((word) => word.startsWith(wanted)) ? 2 : null;
  }

  final ranks = <List<Member>>[[], [], []];
  for (final person in people) {
    if (rank(person) case final rank?) ranks[rank].add(person);
  }
  return [for (final people in ranks) ...people];
}
