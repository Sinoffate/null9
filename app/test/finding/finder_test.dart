import 'package:flutter_test/flutter_test.dart';
import 'package:null9/finding/finder.dart';

const _noise = Findable('Background noise', words: 'echo fan keyboard');
const _microphone = Findable('Microphone', words: 'input headset');
const _test = Findable('Test my microphone', words: 'echo check');
const _look = Findable('Look', words: 'theme design');
const _theme = Findable('Theme', words: 'dark light');
const _all = [_noise, _microphone, _test, _look, _theme];

void main() {
  List<String> namesFor(String query) => [
    for (final found in bestFor(
      query,
      _all,
      also: (one) => one == _theme ? 'Look' : '',
    ))
      found.name,
  ];

  test('nothing is found for nothing', () {
    expect(namesFor(''), isEmpty);
    expect(namesFor('  '), isEmpty);
    expect(namesFor('?!'), isEmpty);
  });

  test('a name is found by how it begins, without capitals and accents', () {
    expect(namesFor('BACK'), ['Background noise']);
    expect(namesFor('bäckground'), ['Background noise']);
  });

  test('other words find it too', () {
    expect(namesFor('echo'), ['Background noise', 'Test my microphone']);
  });

  test('the name that fits best is first', () {
    expect(namesFor('mic'), ['Microphone', 'Test my microphone']);
    expect(namesFor('test microphone'), ['Test my microphone']);
    expect(namesFor('look'), ['Look', 'Theme']);
    expect(namesFor('theme'), ['Theme', 'Look']);
  });

  test('every word has to fit, but small ones may be missing', () {
    expect(namesFor('noise theme'), isEmpty);
    expect(namesFor('how do I test the microphone?'), ['Test my microphone']);
  });

  test('small typing mistakes do not matter', () {
    for (final typed in [
      'micorphone',
      'micrphone',
      'microphonne',
      'mikrophone',
    ]) {
      expect(namesFor(typed), [
        'Microphone',
        'Test my microphone',
      ], reason: typed);
    }
    expect(namesFor('thmee'), ['Theme', 'Look']);
  });

  test('a mistake counts only where nothing fits as it is', () {
    const some = [Findable('Share'), Findable('Shape')];
    expect([for (final one in bestFor('shape', some)) one.name], ['Shape']);
  });

  test('short words have to be right', () {
    expect(namesFor('fam'), isEmpty);
    expect(namesFor('printer'), isEmpty);
  });
}
