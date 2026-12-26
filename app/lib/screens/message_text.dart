import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';

final _marks = RegExp(
  r'```(?:[a-zA-Z0-9+#-]*\n)?([\s\S]+?)```\n?' // A block of code
  r'|`([^`\n]+)`' // Code in a line
  r'|\*\*([^*\n]+)\*\*' // Bold
  r'|<@([0-9a-zA-Z-]{1,36})>', // Someone's id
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
    text.replaceAllMapped(_marks, (match) {
      final username = match[4] == null ? null : usernameOf(match[4]!);
      return username == null ? match[0]! : '@$username';
    });

/// The text of a message, with code, bold words and mentions.
class MessageText extends StatelessWidget {
  const MessageText(this.text, {super.key, required this.nameOf});

  final String text;
  final String Function(String userId) nameOf;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const code = TextStyle(fontFamily: Palette.codeFont);
    final parts = <Widget>[];
    var line = <InlineSpan>[];

    void endLine() {
      if (line.isEmpty) return;
      parts.add(
        Text.rich(
          TextSpan(children: line),
          style: const TextStyle(fontSize: 16, height: 1.5),
        ),
      );
      line = [];
    }

    var at = 0;
    for (final match in _marks.allMatches(text)) {
      var before = text.substring(at, match.start);
      at = match.end;
      if (match[1] != null && before.endsWith('\n')) {
        before = before.substring(0, before.length - 1);
      }
      if (before.isNotEmpty) line.add(TextSpan(text: before));
      if (match[1] case final block?) {
        endLine();
        parts.add(_CodeBlock(block.trimRight()));
      } else if (match[2] case final words?) {
        line.add(
          TextSpan(
            text: words,
            style: code.copyWith(backgroundColor: palette.code),
          ),
        );
      } else if (match[3] case final words?) {
        line.add(
          TextSpan(
            text: words,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        );
      } else {
        line.add(
          TextSpan(
            text: '@${nameOf(match[4]!)}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: palette.warning,
            ),
          ),
        );
      }
    }
    if (at < text.length) line.add(TextSpan(text: text.substring(at)));
    endLine();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: parts,
    );
  }
}

class _CodeBlock extends StatelessWidget {
  const _CodeBlock(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: palette.code,
        border: Border.all(color: palette.line),
        borderRadius: palette.corners,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Text(
          text,
          softWrap: false,
          style: const TextStyle(
            fontFamily: Palette.codeFont,
            fontSize: 14,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}
