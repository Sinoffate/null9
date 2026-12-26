final _codeOrMention = RegExp(
  r'```[\s\S]*?```|`[^`\n]+`|<@([0-9a-zA-Z-]{1,36})>',
);

final _codeOrName = RegExp(
  r'```[\s\S]*?```|`[^`\n]+`|(?<![\w@.])@([a-z0-9._-]{2,32})',
);

/// Turns each `@username` into the mention that the server understands.
/// [idOf] gives null for a name that nobody has.
String writeMentions(String text, String? Function(String username) idOf) =>
    text.replaceAllMapped(_codeOrName, (match) {
      final typed = match[1];
      if (typed == null) return match[0]!;
      // A name can end a sentence.
      for (var end = typed.length; end >= 2; end--) {
        if (idOf(typed.substring(0, end)) case final id?) {
          return '<@$id>${typed.substring(end)}';
        }
        if (!'.-_'.contains(typed[end - 1])) break;
      }
      return match[0]!;
    });

/// The reverse of [writeMentions], for editing a message.
String readMentions(String text, String? Function(String id) usernameOf) =>
    text.replaceAllMapped(_codeOrMention, (match) {
      final id = match[1];
      final username = id == null ? null : usernameOf(id);
      return username == null ? match[0]! : '@$username';
    });
