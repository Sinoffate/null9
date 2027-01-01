import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/text_rows.dart';

void main() {
  List<String> shown(List<String> lines, int columns) {
    final rows = TextRows(lines, columns);
    return [for (var row = 0; row < rows.length; row++) rows.textOf(row)];
  }

  test('breaks long lines where the room ends', () {
    expect(shown(['abcdef', '', 'xy'], 4), ['abcd', 'ef', '', 'xy']);
    expect(shown(['abcd'], 4), ['abcd']);
  });

  test('knows which line a row belongs to, and where a line starts', () {
    final rows = TextRows(['abcdef', '', 'xy'], 4);
    expect([for (var row = 0; row < 4; row++) rows.lineOf(row)], [0, 0, 1, 2]);
    expect([for (var line = 0; line < 3; line++) rows.rowOf(line)], [0, 2, 3]);
    expect(rows.startsLine(0), isTrue);
    expect(rows.startsLine(1), isFalse);
    expect(rows.rowOf(0, at: 3), 0);
    expect(rows.rowOf(0, at: 4), 1);
  });

  test('gives wide letters more room, and never splits one', () {
    expect(shown(['你好吗'], 4), ['你好', '吗']);
    expect(shown(['ab👩‍💻cd'], 4), ['ab👩‍💻', 'cd']);
    expect(shown(['👩‍💻'], 1), ['👩‍💻']);
  });

  test('breaks a letter with endless marks on it', () {
    final rows = shown(['a${'\u0301' * 5000}'], 80);
    expect(rows.length, greaterThan(1));
    expect(rows.every((row) => row.length < 5000), isTrue);
    expect(rows.join(), hasLength(5001));
  });

  test('knows how wide the widest row is', () {
    expect(TextRows(['ab', 'abcd', ''], 10).widest, 4);
    expect(TextRows(['a' * 25], 10).widest, 10);
    // These take the room of two letters each.
    expect(TextRows(['你好吗'], 10).widest, 6);
  });
}
