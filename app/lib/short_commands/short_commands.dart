import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../screens/mentions.dart' show BegunName;
import '../screens/timeline_view.dart' show tooLong;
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
  const ShortCommand(this.word, this.text, {this.isHereOnly = false});

  /// In small letters, without the slash.
  final String word;

  /// As it was saved, with the [cursorMark] if it has one.
  final String text;

  /// Whether it was saved while the app still said that these stay on the device. So it does,
  /// until the person saves it again and sees who can read it.
  final bool isHereOnly;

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

/// Who can read the short commands, given whether this device shares its settings.
String whoCanRead({required bool isShared}) => isShared
    ? 'They follow your account to your other devices, and whoever runs the server could read '
          'them. Keep no passwords here.'
    : 'They are on this device only. Keep no passwords here.';

/// The short commands of this person. Each is a setting of its own, so that two devices can
/// change different ones. See `SharedSettings`.
class ShortCommands {
  const ShortCommands(this.settings);

  final Settings settings;

  static const most = 50;
  static const prefix = 'own_command.';

  /// From before they were shared. See [ShortCommand.isHereOnly].
  static const _oldPrefix = 'short_command.';

  /// As many bytes as a server keeps for one setting.
  static const _mostBytes = 32 * 1024;

  /// Half of a character, which a server does not take.
  static final _broken = RegExp(r'\p{Cs}', unicode: true);

  /// Whether the setting [name] is for a short command.
  static bool isOne(String name) => name.startsWith(prefix);

  static bool fits(ShortCommand command) =>
      canShare(_hashed(prefix, command.word), _valueOf(command));

  /// Whether [value] can go to the person's other devices as the setting [name], and be taken
  /// from there.
  static bool canShare(String name, Object value) {
    if (value is! String || value.length > _mostBytes) return false;
    final written = _read(name, value)?.written.text;
    return written != null &&
        written.trim().isNotEmpty &&
        tooLong(written) <= 0 &&
        !_broken.hasMatch(value) &&
        utf8.encode(jsonEncode(value)).length <= _mostBytes;
  }

  /// A server takes only plain letters in the name of a setting, and words can have others.
  static String _hashed(String prefix, String word) =>
      '$prefix${sha256.convert(utf8.encode(word)).toString().substring(0, 32)}';

  static String _nameOf(ShortCommand command) =>
      _hashed(command.isHereOnly ? _oldPrefix : prefix, command.word);

  static String _valueOf(ShortCommand command) =>
      '${command.word} ${command.text}';

  /// By word.
  List<ShortCommand> get all => [
    for (final prefix in [prefix, _oldPrefix])
      for (final name in settings.choicesWith(prefix)) ?at(name),
  ]..sort((a, b) => a.word.compareTo(b.word));

  /// What the setting [name] holds, or null if that is no short command.
  ShortCommand? at(String name) => _read(name, settings.choice<String>(name));

  static ShortCommand? _read(String name, String? saved) {
    final space = saved?.indexOf(' ') ?? -1;
    if (saved == null || space < 0) return null;
    final word = saved.substring(0, space);
    if (!_word.hasMatch(word) ||
        word != word.toLowerCase() ||
        word.runes.length > _longestWord) {
      return null;
    }
    final command = ShortCommand(
      word,
      saved.substring(space + 1),
      isHereOnly: name.startsWith(_oldPrefix),
    );
    return _nameOf(command) == name ? command : null;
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
    final isTaken = all.any(
      (one) =>
          one.word == wanted &&
          (except == null || _nameOf(one) != _nameOf(except)),
    );
    if (isTaken) {
      return 'You have /$wanted already.';
    }
    return null;
  }

  /// Keeps [command], in place of [insteadOf] if there is one.
  void save(ShortCommand command, {ShortCommand? insteadOf}) {
    if (insteadOf != null && _nameOf(insteadOf) != _nameOf(command)) {
      delete(insteadOf);
    }
    settings.setChoice(_nameOf(command), _valueOf(command));
  }

  /// Saves [command] under a word that is still free, such as `rules-2`, unless its text is
  /// there already.
  void keep(ShortCommand command) {
    final known = all;
    if (known.any((one) => one.text == command.text)) return;
    final begin = String.fromCharCodes(
      command.word.runes.take(_longestWord - 4),
    );
    var n = 2;
    while (problemWith('$begin-$n') != null) {
      n++;
    }
    save(ShortCommand('$begin-$n', command.text));
  }

  void delete(ShortCommand command) =>
      settings.setChoice(_nameOf(command), null);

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
