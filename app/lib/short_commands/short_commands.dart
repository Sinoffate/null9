import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../screens/mentions.dart' show BegunName;
import '../state/command_names.dart';
import '../state/settings.dart';

/// Where the cursor goes in the text of a short command.
const cursorMark = '{cursor}';

/// What the app says of a word that Null9 uses itself by now.
const needsNewWord = 'Needs a new word';

/// In place of the text of a short command.
const hiddenText = 'Hidden by streamer mode';

const _longestWord = 32;
const _letters = r'[\p{L}\p{M}\p{N}_-]';
final _word = RegExp('^$_letters+\$', unicode: true);

/// Only at the very start of a message, as in `/rules`.
final _begun = RegExp('^/($_letters*)\$', unicode: true);

/// The short command that someone is writing just before [cursor], or null.
BegunName? shortCommandBefore(String text, int cursor) {
  if (cursor < 1 || cursor > text.length) return null;
  final match = _begun.firstMatch(text.substring(0, cursor));
  return match == null ? null : (start: 0, name: match[1]!);
}

/// A text that a person saved under a word of their own.
class ShortCommand {
  const ShortCommand(this.word, this.text);

  /// In small letters, without the slash.
  final String word;

  /// As it was saved, with the [cursorMark] if it has one.
  final String text;

  /// Whether a command of Null9 has the same word by now.
  bool get needsNewWord => commandNames.contains(word);

  /// The text for the message box, and where the cursor goes in it.
  ({String text, int cursor}) get written {
    final mark = text.indexOf(cursorMark);
    final written = text.replaceAll(cursorMark, '');
    return (text: written, cursor: mark < 0 ? written.length : mark);
  }

  /// The text in one line, for a list.
  String get summary => written.text.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// The short commands of this person. Each is a setting of its own, so that two devices can
/// change different ones once they share their settings.
class ShortCommands {
  const ShortCommands(this.settings);

  final Settings settings;

  static const most = 50;
  static const _prefix = 'short_command.';

  /// A server takes only plain letters in the name of a setting, and words can have others.
  static String _nameOf(String word) =>
      '$_prefix${sha256.convert(utf8.encode(word)).toString().substring(0, 32)}';

  /// By word.
  List<ShortCommand> get all =>
      [for (final name in settings.choicesWith(_prefix)) ?_read(name)]
        ..sort((a, b) => a.word.compareTo(b.word));

  ShortCommand? _read(String name) {
    final saved = settings.choice<String>(name);
    final space = saved?.indexOf(' ') ?? -1;
    if (saved == null || space < 0) return null;
    final word = saved.substring(0, space);
    if (!_word.hasMatch(word) || _nameOf(word) != name) return null;
    return ShortCommand(word, saved.substring(space + 1));
  }

  bool get isFull => all.length >= most;

  /// Why [word] can't be used, or null. [except] is the command that gets it.
  String? problemWith(String word, {ShortCommand? except}) {
    final wanted = word.toLowerCase();
    if (!_word.hasMatch(wanted)) {
      return 'Use letters, numbers, - and _ only, without a space.';
    }
    if (wanted.runes.length > _longestWord) {
      return 'Use $_longestWord characters at most.';
    }
    if (commandNames.contains(wanted)) {
      return 'Null9 uses /$wanted. Take another word.';
    }
    if (wanted != except?.word && all.any((one) => one.word == wanted)) {
      return 'You have /$wanted already.';
    }
    return null;
  }

  /// Keeps [command], in place of [insteadOf] if there is one.
  void save(ShortCommand command, {ShortCommand? insteadOf}) {
    if (insteadOf != null && insteadOf.word != command.word) delete(insteadOf);
    settings.setChoice(
      _nameOf(command.word),
      '${command.word} ${command.text}',
    );
  }

  void delete(ShortCommand command) =>
      settings.setChoice(_nameOf(command.word), null);

  /// Those whose word begins with [typed], the one that is exactly it first.
  List<ShortCommand> called(String typed) {
    final wanted = typed.toLowerCase();
    // The shortest word is first already, because the others begin with it.
    return [
      for (final one in all)
        if (one.word.startsWith(wanted)) one,
    ];
  }
}
