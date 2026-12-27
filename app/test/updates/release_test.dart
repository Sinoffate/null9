import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';

void main() {
  test('the installed version has patch notes, newest first', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version: ([^+\s]+)',
      multiLine: true,
    ).firstMatch(pubspec)![1]!;
    final releases = parseChangelog(File('CHANGELOG.md').readAsStringSync());
    expect(releases.first.version.toString(), version);
    expect(releases.every((release) => release.notes.isNotEmpty), isTrue);
    for (var i = 1; i < releases.length; i++) {
      expect(
        releases[i - 1].version.compareTo(releases[i].version),
        isPositive,
      );
    }
  });

  test('orders versions by number, not by letter', () {
    AppVersion v(String text) => AppVersion.tryParse(text)!;
    expect(v('0.10.0').compareTo(v('0.9.9')), isPositive);
    expect(v('1.0.0').compareTo(v('0.99.99')), isPositive);
    expect(v('0.3.1').compareTo(v('0.3.2')), isNegative);
    expect(v('0.3.1'), v('0.3.1'));
  });

  test('orders test versions before the stable one they lead to', () {
    AppVersion v(String text) => AppVersion.tryParse(text)!;
    final sorted = [
      for (final text in [
        '0.3.0-test.9',
        '0.3.0-test.10',
        '0.3.0',
        '0.3.1-test.2',
        '0.3.1',
      ])
        v(text),
    ];
    expect([...sorted.reversed]..sort(), sorted);
    expect('${v('0.3.0-test.10')}', '0.3.0-test.10');
    expect(v('0.3.0-test.1').isTest, isTrue);
    expect(v('0.3.0').isTest, isFalse);
    expect(v('0.3.0-test.1'), isNot(v('0.3.0')));
  });

  test('accepts only its own two forms as a version', () {
    for (final text in [
      'v0.3.0',
      '0.3',
      '0.3.0-beta',
      '0.3.0-test',
      '0.3.0-test.',
      '0.3.0-test.1.2',
      '0.3.0-test.1\n',
      '0.3.0-test.999999',
      '0.3.0\n',
      ' 0.3.0',
      '999999.0.0',
      '',
    ]) {
      expect(AppVersion.tryParse(text), isNull, reason: text);
    }
  });

  test('splits a changelog into versions and notes', () {
    final releases = parseChangelog('''
# Patch notes

## 0.3.0 - 2027-01-31

Two lines
of text.

### New

- One that
  wraps.
- Two **as typed**.

## 0.2.0
- Old.
''');
    expect(releases.map((release) => '${release.version}'), ['0.3.0', '0.2.0']);
    expect(releases.first.label, '2027-01-31');
    expect(releases.last.label, isNull);
    expect(releases.first.notes, [
      (kind: NoteKind.paragraph, text: 'Two lines of text.'),
      (kind: NoteKind.heading, text: 'New'),
      (kind: NoteKind.item, text: 'One that wraps.'),
      (kind: NoteKind.item, text: 'Two **as typed**.'),
    ]);
  });

  test('refuses a changelog heading that is not a version', () {
    expect(() => parseChangelog('## Soon\n- A.'), throwsFormatException);
  });
}
