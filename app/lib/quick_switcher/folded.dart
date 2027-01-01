/// The same letter without its accents, for the languages with Latin letters and Greek.
const _plain = {
  'a': 'àáâãäåāăąǎǟǡǻȁȃȧạảấầẩẫậắằẳẵặ',
  'ae': 'æǽǣ',
  'b': 'ḃḅḇ',
  'c': 'çćĉċčḉ',
  'd': 'ďđðḋḍḏḑḓ',
  'e': 'èéêëēĕėęěȅȇȩẹẻẽếềểễệḕḗḙḛḝ',
  'f': 'ḟ',
  'g': 'ĝğġģǧǵḡ',
  'h': 'ĥħȟḣḥḧḩḫẖ',
  'i': 'ìíîïĩīĭįıǐȉȋḭḯỉị',
  'j': 'ĵǰ',
  'k': 'ķǩḱḳḵ',
  'l': 'ĺļľŀłḷḹḻḽ',
  'm': 'ḿṁṃ',
  'n': 'ñńņňŉǹṅṇṉṋ',
  'o': 'òóôõöøōŏőơǒǫǭǿȍȏȫȭȯȱọỏốồổỗộớờởỡợṍṏṑṓ',
  'oe': 'œ',
  'p': 'ṕṗ',
  'r': 'ŕŗřȑȓṙṛṝṟ',
  's': 'śŝşšșſṡṣṥṧṩ',
  'ss': 'ß',
  't': 'ţťŧțṫṭṯṱẗ',
  'th': 'þ',
  'u': 'ùúûüũūŭůűųưǔǖǘǚǜȕȗụủứừửữựṳṵṷṹṻ',
  'v': 'ṽṿ',
  'w': 'ŵẁẃẅẇẉẘ',
  'x': 'ẋẍ',
  'y': 'ýÿŷȳẏỳỵỷỹẙ',
  'z': 'źżžẑẓẕ',
  'α': 'ά',
  'ε': 'έ',
  'η': 'ή',
  'ι': 'ίϊΐ',
  'ο': 'ό',
  'υ': 'ύϋΰ',
  'ω': 'ώ',
  'σ': 'ς',
  // People write a name with either.
  ' ': '-_\t\n\u00a0',
};

final _plainOf = {
  for (final MapEntry(:key, :value) in _plain.entries)
    for (final rune in value.runes) rune: key,
};

/// Where a query stands in a name.
typedef FoldedMatch = ({
  /// 0 if the name begins with it, 1 if one of its words does, and 2 if it is inside a word.
  int rank,

  /// Where it stands in [Folded.name].
  int start,
  int end,
});

/// A name as it is searched: without capitals and accents, and with spaces for hyphens.
class Folded {
  Folded(this.name) {
    final text = StringBuffer();
    var at = 0;
    for (final rune in name.runes) {
      for (final small in String.fromCharCode(rune).toLowerCase().runes) {
        // Accents that are a character of their own.
        if (small >= 0x300 && small <= 0x36f) continue;
        final plain = _plainOf[small] ?? String.fromCharCode(small);
        text.write(plain);
        for (var i = 0; i < plain.length; i++) {
          _origins.add(at);
        }
      }
      at += rune > 0xffff ? 2 : 1;
    }
    _origins.add(name.length);
    this.text = text.toString();
  }

  final String name;
  late final String text;

  /// Where each character of [text] comes from in [name], and the end of [name].
  final _origins = <int>[];

  /// The best place of [query], which is folded too. Null if it is nowhere.
  FoldedMatch? find(String query) {
    var at = text.indexOf(query);
    if (at < 0) return null;
    var rank = at == 0 ? 0 : 2;
    if (rank == 2) {
      for (var next = at; next >= 0; next = text.indexOf(query, next + 1)) {
        if (!_between.contains(text[next - 1])) continue;
        at = next;
        rank = 1;
        break;
      }
    }
    final start = _origins[at];
    var end = at + query.length;
    // One letter can have become two, and is found whole.
    while (end < text.length && _origins[end] == _origins[end - 1]) {
      end++;
    }
    return (rank: rank, start: start, end: _origins[end]);
  }

  static const _between = ' .,:;/\\|()[]{}<>"\'&+#@*!?~=';
}
