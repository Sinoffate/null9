import 'package:flutter_test/flutter_test.dart';
import 'package:null9/read_aloud/spoken_text.dart';

const ann = '0f8fad5b-d9cb-469f-a165-70867728950e';
const bob = '7c9e6679-7425-40de-944b-e07fc1f90ae7';

String spoken(String body) =>
    spokenText(body, (id) => id == ann ? 'Ann Lee' : null);

void main() {
  for (final (body, said) in [
    ('**Left** door, *now*', 'Left door, now'),
    ('one\ntwo', 'one two'),
    ('one\n\ntwo?\n\nthree', 'one. two? three'),
    ('- one\n- two', 'one. two'),
    ('> their words\n\nmine', 'their words. mine'),
    ('hey <@$ann> and <@$bob>', 'hey Ann Lee and someone'),
    ('nice :party_cat:', 'nice party cat'),
    ('at 12:30:45', 'at 12:30:45'),
    // What has no sound.
    ('see https://example.org/a/very/long?path=1 now', 'see link now'),
    ('see [the map](https://example.org) now', 'see the map now'),
    ('run `rm -r x` now', 'run code now'),
    ('look\n\n```sh\nrm -r x\n```', 'look. code'),
    ('...', ''),
    ('', ''),
    ('🎉', '🎉'),
    // What the writer hid.
    ('the killer is ||the butler||!', 'the killer is spoiler !'),
    ('||**all** of\nit||', 'spoiler'),
    ('||a|| b ||c||', 'spoiler b spoiler'),
    ('`a || b || c`', 'code'),
    ('||`a||b` ghost|| no', 'spoiler no'),
    ('a || b', 'a || b'),
    // Long rows, and characters that nobody sees.
    ('nooooooooo!!!!!!!!', 'nooo!!!'),
    ('🎉🎉🎉🎉🎉', '🎉🎉🎉'),
    ('a\u202eb', 'ab'),
  ]) {
    test('says "$said"', () => expect(spoken(body), said));
  }

  test('shortens a long message between two words', () {
    final said = spoken('word ' * 100);
    expect(said.length, lessThanOrEqualTo(201));
    expect(said, endsWith(' word…'));
    expect(spoken('ab' * 200), hasLength(201));
  });

  test('shortens a name', () {
    expect(spokenName('Ann\nLee'), 'Ann Lee');
    expect(spokenName('ab' * 40), hasLength(41));
  });
}
