import 'package:flutter_test/flutter_test.dart';
import 'package:null9/mods/toml_tables.dart';

void main() {
  test('reads each table with its texts, and what stands above them', () {
    final tables = readTomlTables('''
modLoader="javafml" # a comment
clientSideOnly = true
[[mods]]
modId = 'one' #mandatory
"version" = "1.0"
[[dependencies.one]]
    modId="minecraft"
[[ mods ]]
modId="two"
''');
    expect(tables.map((table) => table.name), [
      '',
      'mods',
      'dependencies.one',
      'mods',
    ]);
    expect(tables[0].values, {
      'modLoader': 'javafml',
      'clientSideOnly': 'true',
    });
    expect(tables[1].values, {'modId': 'one', 'version': '1.0'});
    expect(tables[3].values, {'modId': 'two'});
  });

  test('takes nothing inside a text, a list or a comment for a line', () {
    for (final value in [
      "'''\n[[mods]]\nmodId='no'\n'''",
      '"""\n[[mods]]\nmodId=\\"""no\n"""',
      '[\n "]", [\'[\'], # ]\n "[[mods]]"\n]',
      '{ a = "}", b = { c = 1 } }',
      '"#" # [[mods]]',
    ]) {
      final tables = readTomlTables('[[mods]]\na=$value\nmodId="yes"\r\n');
      expect(tables, hasLength(2), reason: value);
      expect(tables.last.values['modId'], 'yes', reason: value);
    }
  });

  test('reads signs written as numbers', () {
    final tables = readTomlTables(
      r'a = "q\"b\\c\td\u00e9\U0001F600"'
      '\n'
      r"b = 'q\n'",
    );
    expect(tables.single.values, {'a': 'q"b\\c\tdé😀', 'b': r'q\n'});
  });

  test('refuses what is no TOML', () {
    for (final text in [
      'just words',
      'a = "never ends',
      'a = "over\nlines"',
      "a = '''never ends",
      'a = [1, 2',
      r'a = "\uZZZZ"',
      r'a = "\UFFFFFFFF"',
      r'a = "\uD800"',
      '[[mods',
      '[ ]',
      '= 1',
      'a =',
    ]) {
      expect(() => readTomlTables(text), throwsFormatException, reason: text);
    }
  });

  test('bears very deep lists', () {
    expect(() => readTomlTables('a = ${'[' * 1000000}'), throwsFormatException);
  });

  test('is quick with long lines that never end', () {
    final watch = Stopwatch()..start();
    for (final start in ['[', 'a', 'a =', 'a = "', "a = '''", 'a = [']) {
      for (final sign in [' ', 'a ', r'\\', '"', "'''"]) {
        try {
          readTomlTables(start + sign * 300000);
        } on FormatException {
          // Only the time counts.
        }
      }
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  }, timeout: const Timeout(Duration(seconds: 30)));
}
