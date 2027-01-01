import 'package:flutter_test/flutter_test.dart';
import 'package:null9/move_in/clean_text.dart';

String _name(String text, [int longest = 60]) =>
    cleanName(text, longest, ifEmpty: 'channel');

void main() {
  test('keeps ordinary names', () {
    for (final name in ['general', 'Größe 9', 'おしゃべり', '#1 *', 'a-b_c']) {
      expect(_name(name), name);
    }
  });

  test('takes out what nobody can see', () {
    expect(_name('ad\u200Bmin'), 'admin');
    expect(_name('\u202Enimda'), 'nimda');
    expect(_name('a\u0007b\u{E0041}c'), 'abc');
    expect(_name('a\u200Db'), 'ab');
    expect(_name('a\uFE0Fb'), 'ab');
    expect(_name('half \uD83D'), 'half');
  });

  test('puts it on one line', () {
    expect(_name('  two\n words\t here '), 'two words here');
  });

  test('gives a name to one of which nothing is left', () {
    expect(_name('\u3164\u200B '), 'channel');
    expect(cleanLine('\u3164', 60), '');
  });

  test('keeps emoji and the joiners that languages need', () {
    for (final name in [
      '👩‍💻 dev',
      '🏳️‍🌈',
      '❤️',
      '1️⃣ first',
      '👍🏽',
      '🇩🇪',
      '\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645',
      '\u0915\u094D\u200D\u0937',
    ]) {
      expect(_name(name), name);
    }
  });

  test('cuts between characters, and leaves no joiner at the end', () {
    expect(_name('😀😀😀', 2), '😀😀');
    expect(_name('👩‍💻', 2), '👩');
    expect(_name('one two', 4), 'one');
  });
}
