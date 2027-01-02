import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/terminals.dart';
import 'package:null9/terminal/terminal_screen.dart';

import 'fake_terminal.dart';

void main() {
  late TerminalScreen screen;
  setUp(() => screen = TerminalScreen());

  List<String> rows() => [
    for (final row in screen.rows) row.map((run) => run.text).join(),
  ];
  List<String?> lines() => [
    for (final line in screen.lines) line?.map((run) => run.text).join(),
  ];

  test('starts with a whole picture, and changes single rows', () {
    screen.add(picture(4, 'a'));
    expect(screen.isEmpty, isTrue);
    screen.add(picture(5, 'b', whole: true));
    expect(rows(), ['b', '', '', '', '']);
    screen.add(picture(6, 'c', row: 2));
    expect(rows(), ['b', '', 'c', '', '']);
    screen.add(picture(7, 'd', whole: true, height: 6, columns: 30));
    expect(rows(), ['d', '', '', '', '', '']);
    expect(screen.columns, 30);
  });

  test('waits for the next whole picture after one is missing', () {
    screen
      ..add(picture(1, 'a', whole: true))
      ..add(picture(3, 'c', row: 1))
      ..add(picture(4, 'd', row: 2));
    expect(rows(), ['a', '', '', '', '']);
    screen
      ..add(picture(5, 'e', whole: true))
      ..add(picture(6, 'f', row: 1));
    expect(rows(), ['e', 'f', '', '', '']);
  });

  test('never goes back to an older picture', () {
    screen
      ..add(picture(0xffffffff, 'a', whole: true))
      ..add(picture(0, 'b', whole: true));
    expect(rows().first, 'b');
    screen
      ..add(picture(0xfffffffe, 'c', whole: true))
      ..add(picture(0, 'd', whole: true));
    expect(rows().first, 'b');
    // Another terminal counts from the start again.
    screen
      ..startAnew()
      ..add(picture(0xf0000000, 'e', whole: true));
    expect(rows().first, 'e');
  });

  test('a changed row of another size changes nothing', () {
    screen
      ..add(picture(1, 'a', whole: true))
      ..add(picture(2, 'b', height: 100, row: 99))
      ..add(picture(3, 'c'));
    expect(rows(), ['a', '', '', '', '']);
  });

  test('keeps the lines that left, and says where some are missing', () {
    screen
      ..add(picture(1, '', whole: true, firstLine: 7, lines: ['7', '8']))
      ..add(picture(2, '', firstLine: 9, lines: ['9']));
    expect(lines(), ['7', '8', '9']);
    // A picture that is missing takes its lines with it, but not those of the next one.
    screen.add(picture(4, '', firstLine: 12, lines: ['12']));
    expect(lines(), ['7', '8', '9', null, '12']);
    screen
      ..add(picture(5, '', firstLine: 20))
      ..add(picture(6, '', firstLine: 30, lines: ['30']));
    expect(lines(), ['7', '8', '9', null, '12', null, '30']);
  });

  test('a screen reader hears the last row that says something', () {
    expect(screen.lastRow, 'Empty');
    screen.add(
      TerminalPicture(
        number: 1,
        isWhole: true,
        left: TerminalLeft.nothing,
        columns: 10,
        height: 3,
        firstLine: 0,
        lines: const [],
        rows: [
          for (final (place, text) in const ['ready', '   ', ''].indexed)
            TerminalRow(
              place: place,
              runs: [
                if (text.isNotEmpty)
                  TerminalRun(
                    text: text,
                    columns: text.length,
                    isWide: false,
                    isMarked: false,
                    color: 0xffffff,
                    behind: 0x800000,
                    bold: false,
                    underlined: false,
                  ),
              ],
            ),
        ],
      ),
    );
    expect(screen.lastRow, 'ready');
  });

  test('keeps only so many lines', () {
    for (var i = 0; i < 5; i++) {
      screen.add(
        picture(
          i,
          '',
          whole: true,
          firstLine: i * 1000,
          lines: [for (var j = 0; j < 1000; j++) '${i * 1000 + j}'],
        ),
      );
    }
    expect(screen.lines, hasLength(TerminalScreen.mostLines));
    expect(lines().first, '3000');
    screen.clear();
    expect(screen.lines, isEmpty);
    expect(screen.isEmpty, isTrue);
  });
}
