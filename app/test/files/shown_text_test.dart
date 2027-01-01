import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/shown_text.dart';

void main() {
  SharedText? read(List<int> bytes, {bool isCut = false}) =>
      readSharedText(Uint8List.fromList(bytes), isCut: isCut);
  List<String>? linesOf(String text) => read(utf8.encode(text))?.lines;

  test('splits lines whichever way they end', () {
    expect(linesOf('a\nb\r\nc\rd\n'), ['a', 'b', 'c', 'd']);
    expect(linesOf('a\n\n'), ['a', '']);
  });

  test('shows a mark for every sign that hides or turns text', () {
    for (final sign in [
      0x00AD, 0x061C, 0x034F, 0x115F, 0x200B, 0x200C, 0x200D, 0x200E, 0x200F, //
      0x2028, 0x2029, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E, 0x2060, 0x2066, //
      0x2067, 0x2068, 0x2069, 0x3164, 0xFE00, 0xFE0F, 0xFFA0, 0xFFF9, //
      0x07, 0x08, 0x1B, 0x7F, 0x85, 0x9B, 0xE0041, 0xE0101,
    ]) {
      final code = sign.toRadixString(16).toUpperCase().padLeft(4, '0');
      expect(
        linesOf('a${String.fromCharCode(sign)}b')!.single,
        [startsWith('a[U+$code, '), endsWith(']b')].reduce(allOf),
        reason: code,
      );
    }
    // Also at the start of a file, where only the first one says how it is written.
    expect(linesOf('\uFEFF\uFEFFa'), ['[U+FEFF, hidden]a']);
  });

  test('a mark says what the sign does, and where it is', () {
    final text = read(utf8.encode('plain\na\u202Eb\u200B\u200B\u200Bc'))!;
    expect(text.lines[1], 'a[U+202E, turns text]b[U+200B, hidden, 3 times]c');
    expect(text.marksIn(0), isEmpty);
    expect(
      [
        for (final mark in text.marksIn(1))
          text.lines[1].substring(mark.start, mark.end),
      ],
      ['[U+202E, turns text]', '[U+200B, hidden, 3 times]'],
    );
  });

  test('a file of nothing but hidden signs stays small', () {
    final text = read(utf8.encode('\u200B\u200C' * 100000))!;
    expect(text.lines.single.length, lessThan(400000));
    expect(text.lines.single, endsWith(hiddenSign));
    expect(text.marksIn(0), hasLength(5000));
  });

  test('copies one line the same way', () {
    final text = read(utf8.encode('a\n\tb\u001B\u202Ec'))!;
    expect(text.copiedLine(1), '\tbc');
  });

  test('leaves letters and emoji of all kinds alone', () {
    for (final text in ['Größe', 'שלום', '你好', '👩‍💻 ❤️ 👍🏽', 'e\u0301']) {
      expect(linesOf(text), [text]);
    }
  });

  test('keeps columns apart where there are tabs', () {
    expect(linesOf('\ta\nab\tc'), ['    a', 'ab  c']);
  });

  test('reads what Windows writes', () {
    expect(read([0xFF, 0xFE, 0x61, 0, 0x0D, 0, 0x0A, 0, 0xE9, 0])?.lines, [
      'a',
      'é',
    ]);
    expect(read([0xFE, 0xFF, 0, 0x61])?.lines, ['a']);
    expect(read([0xEF, 0xBB, 0xBF, 0x61])?.lines, ['a']);
  });

  test('answers null for what is no text', () {
    expect(read([0x50, 0x4B, 3, 4, 0, 0, 1]), isNull);
    expect(read([]), isNull);
  });

  test('shows a mark for letters that it can not read', () {
    expect(read([0x61, 0xFF, 0x62])?.lines, ['a\uFFFDb']);
  });

  test('leaves out the half line at the end of a file that was cut', () {
    final text = read(utf8.encode('one\ntwo\nthr'), isCut: true)!;
    expect(text.lines, ['one', 'two']);
    expect(text.isCut, isTrue);
    expect(text.copied, 'one\ntwo');
    // Nothing would be left of a single long one.
    expect(read([0x61, 0xC3], isCut: true)!.lines, ['a']);
  });

  test('copies the text without what could press keys in a terminal', () {
    expect(
      read(utf8.encode('\tls\r\n\u001B[201~rm\u202E\n'))!.copied,
      // The last command waits for the person.
      '\tls\n[201~rm',
    );
  });
}
