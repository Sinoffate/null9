import 'package:flutter_test/flutter_test.dart';
import 'package:null9/message_body/markup.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/message_body/table_text.dart';

/// What the cells of the tables in [text] say.
List<List<List<String>>> _tables(String text) => [
  for (final table in tablesIn(parseMessage(text, hasTables: true)))
    [
      for (final row in table.rows)
        [for (final cell in row) cell.map((run) => run.text).join()],
    ],
];

/// What the cells say once [lines] are a message.
List<List<String>> _shown(String lines) => wordsIn(
  parseMessage(lines, hasTables: true).single as TableBlock,
  (id) => id,
);

void main() {
  group('lines with bars', () {
    test('become a table, also below other text', () {
      const table = [
        ['Name', 'Points'],
        ['Mako', '1,280'],
      ];
      expect(_tables('| Name | Points |\n| Mako | 1,280 |'), [table]);
      expect(_tables('|Name|Points|\n|Mako|1,280|'), [table]);
      expect(_tables('Look:\n| Name | Points |\n| Mako | 1,280 |\nNice'), [
        table,
      ]);
      // As on GitHub.
      expect(_tables('| Name | Points |\n| :--- | ---: |\n| Mako | 1,280 |'), [
        table,
      ]);
      expect(_tables('> | Name | Points |\n> | Mako | 1,280 |'), [table]);
    });

    test('fill up short rows, and lose no cell of a long one', () {
      expect(_tables('| a | b |\n| c | d |\n| | e |'), [
        [
          ['a', 'b'],
          ['c', 'd'],
          ['', 'e'],
        ],
      ]);
      expect(_tables('| a | b | c |\n| d | e |').single.last, ['d', 'e', '']);
      expect(_tables('| a | b |\n| c | d | e |'), isEmpty);
    });

    test('stay text where they are no table', () {
      for (final text in [
        '| a | b |',
        '| a | b |\n| --- | --- |',
        '| a |\n| b |',
        'a | b\nc | d',
        '| a | b\n| c | d',
        '|| hidden || and\n|| more ||',
        '```\n| a | b |\n| c | d |\n```',
        '| a | b |\n\n| c | d |',
      ]) {
        expect(_tables(text), isEmpty, reason: text);
      }
      const typed = '| a | b |\n| c | d | e |';
      final shown = parseMessage(typed, hasTables: true).single;
      expect((shown as ParagraphBlock).runs.single.text, typed);
    });

    test('are none without the switch', () {
      final blocks = parseMessage('| a | b |\n| c | d |');
      expect(blocks.single, isA<ParagraphBlock>());
    });

    test('have formatting, links and mentions in their cells', () {
      final table = tablesIn(
        parseMessage(
          '| Who | Where |\n'
          '| **Ann** | https://a.example/x |\n'
          '| <@0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01> | `a \\| b` |',
          hasTables: true,
        ),
      ).single;
      expect(table.rows[1][0].single.bold, isTrue);
      expect(table.rows[1][1].single.link!.uri.host, 'a.example');
      expect(table.rows[2][0].single.mention, isTrue);
      expect(table.rows[2][1].single.code, isTrue);
      expect(table.rows[2][1].single.text, 'a | b');
    });
  });

  group('a table that is too much', () {
    String table(int rows, int columns) =>
        List.filled(rows + 1, '|${' a |' * columns}').join('\n');

    test('shows as text', () {
      expect(_tables(table(50, 12)), hasLength(1));
      expect(_tables(table(51, 12)), isEmpty);
      expect(_tables(table(50, 13)), isEmpty);
      // All of it is one run, and not 50 rows of it.
      expect(_tables(table(300, 2)), isEmpty);
    });

    test('shows as text if many small ones make it', () {
      final many = List.filled(150, table(1, 3)).join('\n\n');
      final shown = parseMessage(many, hasTables: true).single;
      expect((shown as ParagraphBlock).runs.single.text, many);
    });

    test('is read fast', () {
      final watch = Stopwatch()..start();
      for (final text in [
        '|${r'\|' * 7900}',
        '| a ' * 3900,
        '|${' a |' * 3900}\n|${' a |' * 50}',
        '| a | a |\n' * 1500,
        '|${' ${'*' * 20}a |' * 300}\n| b |',
        '| [${'[' * 3000} | a |\n| a | a |',
        '${'> ' * 19}| a | a |\n' * 150,
      ]) {
        parseMessage(text, hasTables: true);
      }
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('a paste', () {
    test('from a spreadsheet becomes rows', () {
      const rows = [
        ['Name', 'Points'],
        ['Mako', '1,280'],
        ['', '5'],
      ];
      expect(pastedRows('Name\tPoints\nMako\t1,280\n\t5'), rows);
      expect(pastedRows('Name\tPoints\r\nMako\t1,280\r\n\t5\r\n'), rows);
      expect(pastedRows('Name\tPoints\nMako\t1,280\n\t5\n\t\n\t\n'), rows);
      expect(pastedRows('a\tb\nc\t'), [
        ['a', 'b'],
        ['c', ''],
      ]);
    });

    test('from a web page becomes rows', () {
      // As Chromium copies it.
      expect(pastedRows('\nName\tPoints\nTess\t940\nOrrin\t\n'), [
        ['Name', 'Points'],
        ['Tess', '940'],
        ['Orrin', ''],
      ]);
    });

    test('keeps a cell with a line break or quotes as one', () {
      expect(pastedRows('a\tb\n"two\nlines"\t"say ""hi"""\n'), [
        ['a', 'b'],
        ['two lines', 'say "hi"'],
      ]);
      // Only a quote, as in 5".
      expect(pastedRows('a\tb\n"x\ty\n'), [
        ['a', 'b'],
        ['"x', 'y'],
      ]);
      expect(pastedRows('a\tb\n"x" y\tz\n'), [
        ['a', 'b'],
        ['"x" y', 'z'],
      ]);
    });

    test('of something else stays text', () {
      for (final text in [
        'a\tb',
        'a\nb',
        'a\tb\nc',
        'a\tb\tc\nd\te',
        '\tif (a) {\n\t  b();',
        '\t\ta\n\t\tb\n\t\tc',
        '\t\n\t\n',
        '',
      ]) {
        expect(pastedRows(text), isNull, reason: text);
      }
    });

    test('comes back from its lines as it was', () {
      const rows = [
        ['a|b', r'c\', r'd\|e', ''],
        ['---', '---', ':---', '---'],
        ['', r'\', '||', 'x  y'],
      ];
      final lines = withBars(rows);
      expect(_tables(lines).single.length, 3);
      final read = _shown(lines);
      expect(read, [rows[0], rows[1], rows[2]]);
    });

    test('keeps its backslashes', () {
      const rows = [
        [r'\\server\share', r'C:\Users'],
        [r'\*', r'a\\'],
      ];
      expect(_shown(withBars(rows)), rows);
    });

    test('goes into a file that spreadsheets read', () {
      const rows = [
        ['a', 'b, c'],
        ['say "hi"', 'd'],
      ];
      final csv = asCsv(rows);
      expect(csv, '\uFEFFa,"b, c"\r\n"say ""hi""",d\r\n');
      expect(separated(csv.substring(1), ','), rows);
    });
  });

  group('the start of a file', () {
    test('is read with the sign that is between its cells', () {
      for (final separator in [',', ';', '\t']) {
        expect(rowsOfFile(['a${separator}b', 'c${separator}d', 'e'], most: 2), [
          ['a', 'b'],
          ['c', 'd'],
        ], reason: separator);
      }
      expect(rowsOfFile(['a;b', '"1,5', 'x";2,5'], most: 11), [
        ['a', 'b'],
        ['1,5 x', '2,5'],
      ]);
    });

    test('is none if it holds something else', () {
      expect(rowsOfFile(['a,b', 'c'], most: 11), isNull);
      expect(rowsOfFile(['Just text.', 'More'], most: 11), isNull);
      expect(rowsOfFile(['a,b', '"c,d'], most: 11), isNull);
      expect(rowsOfFile(['a${',a' * 12}', 'b${',b' * 12}'], most: 11), isNull);
    });
  });

  group('copied for a spreadsheet', () {
    for (final sign in ['=', '+', '-', '@', '＝', '＋', '－', '＠']) {
      test('a cell that starts with $sign gets a mark', () {
        for (final start in [
          '',
          '"',
          "'",
          ' ',
          '\u202E',
          '\u0000',
          '\uFEFF"',
        ]) {
          final (:text, :marked) = forSpreadsheet([
            ['${start}x', '$start${sign}cmd|x'],
          ]);
          expect(marked, 1, reason: start);
          final cell = text.split('\t').last;
          expect(cell, startsWith("'"), reason: start);
          expect(cell, endsWith('${sign}cmd|x'));
        }
      });
    }

    test('numbers stay numbers', () {
      const cells = ['-5', '+1,280.5', '-1.280,5', '-5 %', '−3', '5-3', 'a=b'];
      expect(forSpreadsheet([cells]), (text: cells.join('\t'), marked: 0));
    });

    test('no cell can become two', () {
      for (final between in ['\t', '\n', '\r', '\u2028', '\u000B', '\u0085']) {
        final text = forSpreadsheet([
          ['a$between=b', 'c'],
        ]).text;
        expect(text.split('\t'), hasLength(2), reason: between);
        expect(text, startsWith('a'));
        expect(text, isNot(contains('\n')));
      }
    });

    test('a cell that starts with a quote keeps it', () {
      expect(
        forSpreadsheet([
          ['"Nice" one', 'a "b"'],
        ]).text,
        '"""Nice"" one"\ta "b"',
      );
    });
  });

  group('sorting', () {
    List<String> sorted(List<String> cells, {bool isDown = false}) => [
      for (final at in sortedPlaces(cells, isDown: isDown)) cells[at],
    ];

    test('puts numbers in the order of numbers', () {
      expect(sorted(['9', '', '1,280', '-3', '10.5'], isDown: true), [
        '1,280',
        '10.5',
        '9',
        '-3',
        '',
      ]);
      expect(sorted(['1.280,5', '900', '2,5']), ['2,5', '900', '1.280,5']);
      expect(sorted(['10 %', '9%', '100 %']), ['9%', '10 %', '100 %']);
      expect(sorted(['€10', '9 €', '1 000 €']), ['9 €', '€10', '1 000 €']);
    });

    test('puts words in the order of the alphabet, and counts in them', () {
      expect(sorted(['b', '', 'Level 10', 'level 9', 'A']), [
        'A',
        'b',
        'level 9',
        'Level 10',
        '',
      ]);
      expect(sorted(['20:00', '9:00', 'late']), ['9:00', '20:00', 'late']);
    });

    test('leaves equal ones as they were', () {
      expect(sortedPlaces(['b', 'a', 'b', 'a'], isDown: false), [1, 3, 0, 2]);
      expect(sortedPlaces(['b', 'a', 'b', 'a'], isDown: true), [0, 2, 1, 3]);
    });

    test('knows a column of numbers', () {
      expect(styleOfNumbers(['1', '', '2.5']), NumberStyle.point);
      expect(styleOfNumbers(['1.000', '2,5']), NumberStyle.comma);
      expect(styleOfNumbers(['1', 'x']), isNull);
      expect(styleOfNumbers(['', '']), isNull);
      expect(styleOfNumbers(['1,280.5', '1.280,5']), isNull);
      expect(styleOfNumbers(['.', '-', '%']), isNull);
    });
  });
}
