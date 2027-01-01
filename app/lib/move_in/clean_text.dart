/// The longest names and topics that the server takes, in characters.
const longestRoleName = 40;
const longestChannelName = 60;
const longestTopic = 250;
const longestHeading = 40;

/// A name from another server as the server here takes it: on one line, without characters
/// that nobody can see, and cut. The rules are those of `text.rs` in the server. [ifEmpty]
/// is for one of which nothing is left.
String cleanName(String text, int longest, {required String ifEmpty}) {
  final name = cleanLine(text, longest);
  return name.isEmpty ? ifEmpty : name;
}

/// The same, but it may be empty.
String cleanLine(String text, int longest) {
  final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = _seen(oneLine).take(longest).toList();
  // Cutting can leave a joiner at the end.
  return String.fromCharCodes(_seen(String.fromCharCodes(short))).trim();
}

/// Only the characters that can be seen, or that do something where they are.
List<int> _seen(String text) {
  final seen = <int>[];
  final all = text.runes.toList();
  for (final (index, one) in all.indexed) {
    final before = seen.lastOrNull ?? 0;
    final after = index + 1 < all.length ? all[index + 1] : 0;
    final stays = switch (one) {
      0x200C || 0x200D => _joins(before, one, after),
      // Selects how a symbol looks, or makes a keycap.
      0xFE0E ||
      0xFE0F => _isSymbol(before) || _isKeycap(before) && after == 0x20E3,
      _ => !_hidden.hasMatch(String.fromCharCode(one)),
    };
    if (stays) seen.add(one);
  }
  return seen;
}

bool _joins(int before, int joiner, int after) {
  if (joiner == 0x200D && _isSymbol(after)) {
    return _isSymbol(before) || _isSkinTone(before) || before == 0xFE0F;
  }
  if (joiner == 0x200C && _isArabic(before) && _isArabic(after)) return true;
  bool isIndian(int one) => one >= 0x900 && one <= 0xDFF;
  return isIndian(before) &&
      isIndian(after) &&
      (_dropsVowel.contains(before) || _dropsVowel.contains(after));
}

const _dropsVowel = {
  0x94D, 0x9CD, 0xA4D, 0xACD, 0xB4D, 0xBCD, 0xC4D, 0xCCD, 0xD4D, 0xDCA, //
};

bool _isArabic(int one) => _arabic.hasMatch(String.fromCharCode(one));
bool _isSymbol(int one) =>
    !_isKeycap(one) &&
    !_isSkinTone(one) &&
    !(one >= 0x1F1E6 && one <= 0x1F1FF) &&
    _emoji.hasMatch(String.fromCharCode(one));
bool _isKeycap(int one) =>
    one >= 0x30 && one <= 0x39 || one == 0x23 || one == 0x2A;
bool _isSkinTone(int one) => one >= 0x1F3FB && one <= 0x1F3FF;

// The analyzer's own copy of the rules for patterns knows no emoji. The app's does.
// ignore: valid_regexps
final _emoji = RegExp(r'^\p{Emoji}$', unicode: true);
final _arabic = RegExp(
  r'^(?=\p{Alphabetic})[\u0600-\u06FF\u0750-\u077F\u0870-\u08FF]$',
  unicode: true,
);

/// Control characters, text direction, blank letters and characters without a picture.
/// Broken halves of a character go too.
final _hidden = RegExp(
  r'[\p{Cc}\p{Cs}\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F\u200B\u200E\u200F'
  r'\u2028-\u202E\u2060-\u206F\u2800\u3164\uFE00-\uFE0D\uFEFF\uFFA0\uFFF0-\uFFFC'
  r'\u{13430}-\u{13442}\u{16FE4}\u{1BCA0}-\u{1BCA3}\u{1D159}\u{1D173}-\u{1D17A}'
  r'\u{E0000}-\u{E0FFF}]',
  unicode: true,
);
