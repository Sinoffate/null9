import 'dart:math';

/// Something that the search of the settings finds.
class Findable {
  const Findable(this.name, {this.words = ''});

  /// What the results call it.
  final String name;

  /// Other words that someone may type for it, and what other apps call it.
  final String words;
}

/// Those of [all] that fit [query], the best first. [also] has more words for one of them,
/// such as the page it is on, which count least.
///
/// Every word of [query] has to fit, except for small ones such as "my". Typing mistakes
/// are forgiven only where nothing fits without that.
List<T> bestFor<T extends Findable>(
  String query,
  Iterable<T> all, {
  String Function(T one)? also,
}) {
  var wanted = _wordsOf(query);
  final large = [...wanted.where((word) => !_small.contains(word))];
  if (large.isNotEmpty) wanted = large;
  if (wanted.isEmpty) return const [];
  final entries = [
    for (final (index, one) in all.indexed)
      (
        one: one,
        index: index,
        name: _wordsOf(one.name),
        words: _wordsOf(one.words),
        also: _wordsOf(also?.call(one) ?? ''),
      ),
  ];
  for (final forgives in const [false, true]) {
    int? costOf(String word, List<String> those, int cost) => those
        .map((other) => _cost(word, other, forgives: forgives))
        .nonNulls
        .map((found) => found + cost)
        .fold<int?>(null, (best, one) => min(best ?? one, one));
    final found = [
      for (final entry in entries)
        if (_sum([
              for (final word in wanted)
                costOf(word, entry.name, 0) ??
                    costOf(word, entry.words, 10) ??
                    costOf(word, entry.also, 20),
            ])
            case final cost?)
          (
            one: entry.one,
            index: entry.index,
            // "Microphone" before "Test my microphone".
            cost: cost * 100 + min<int>(entry.name.length, 99),
          ),
    ];
    if (found.isEmpty) continue;
    found.sort(
      (a, b) => a.cost == b.cost ? a.index - b.index : a.cost - b.cost,
    );
    return [for (final entry in found) entry.one];
  }
  return const [];
}

/// Null if one of them is.
int? _sum(List<int?> costs) =>
    costs.contains(null) ? null : costs.nonNulls.fold<int>(0, (a, b) => a + b);

/// How badly [typed] fits the beginning of [word]. Null if it doesn't.
int? _cost(String typed, String word, {required bool forgives}) {
  if (word == typed) return 0;
  if (word.startsWith(typed)) return 1;
  final most = switch (typed.length) {
    < 4 => 0,
    < 7 => 1,
    _ => 2,
  };
  if (!forgives || most == 0 || typed[0] != word[0]) return null;
  // Someone may not have typed all of it.
  for (var mistakes = 1; mistakes <= most; mistakes++) {
    for (
      var length = typed.length - mistakes;
      length <= min(word.length, typed.length + mistakes);
      length++
    ) {
      if (length > 0 &&
          length <= word.length &&
          _mistakes(typed, word.substring(0, length)) <= mistakes) {
        return 1 + mistakes;
      }
    }
  }
  return null;
}

/// How many letters are wrong, missing, too many, or changed places.
int _mistakes(String a, String b) {
  var beforeLast = <int>[];
  var last = [for (var j = 0; j <= b.length; j++) j];
  for (var i = 1; i <= a.length; i++) {
    final row = [i];
    for (var j = 1; j <= b.length; j++) {
      var least = min(
        min(last[j], row[j - 1]) + 1,
        last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
      if (i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
        least = min(least, beforeLast[j - 2] + 1);
      }
      row.add(least);
    }
    beforeLast = last;
    last = row;
  }
  return last.last;
}

/// Too common to say what someone looks for.
const _small = {
  ...{'a', 'an', 'the', 'i', 'me', 'my', 'you', 'your', 'it', 'is', 'are'},
  ...{'do', 'does', 'can', 'how', 'to', 'in', 'on', 'of', 'for', 'and', 'or'},
};

/// The words of [text] in small letters, without accents. All names here are in English, so
/// the few accents that someone types by habit are enough.
List<String> _wordsOf(String text) => [
  for (final word
      in text
          .toLowerCase()
          .replaceAllMapped(_accents, (match) => _plain[match[0]]!)
          // "don't" is one word.
          .replaceAll(RegExp("['’]"), '')
          .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true)))
    if (word.isNotEmpty) word,
];

final _plain = {
  for (final MapEntry(:key, :value) in const {
    'a': 'àáâãäå',
    'c': 'ç',
    'e': 'èéêë',
    'i': 'ìíîï',
    'n': 'ñ',
    'o': 'òóôõöø',
    'u': 'ùúûü',
    'y': 'ýÿ',
  }.entries)
    for (final letter in value.split('')) letter: key,
};
final _accents = RegExp('[${_plain.keys.join()}]');
