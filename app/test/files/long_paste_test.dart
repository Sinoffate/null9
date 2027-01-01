import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/long_paste.dart';

String _lines(int count) =>
    List.generate(count, (line) => 'line $line').join('\n');

void main() {
  test('is long from 26 lines or 2,001 characters on', () {
    expect(isLongPaste(_lines(25)), isFalse);
    expect(isLongPaste('${_lines(25)}\n'), isFalse);
    expect(isLongPaste(_lines(26)), isTrue);
    expect(isLongPaste(_lines(26).replaceAll('\n', '\r\n')), isTrue);
    expect(isLongPaste('a' * 2000), isFalse);
    expect(isLongPaste('👍' * 2000), isFalse);
    expect(isLongPaste('a' * 2001), isTrue);
  });

  test('suggests a name that fits', () {
    for (final (text, name) in [
      ('[2026-12-31 10:00] started', 'paste.txt'),
      ('[INFO] started', 'paste.txt'),
      ('{"a": 1}', 'paste.json'),
      (' \n[\n  {"a": 1}]', 'paste.json'),
      ('{ not json', 'paste.txt'),
      ('<?xml version="1.0"?>', 'paste.xml'),
      ('<!DOCTYPE html>', 'paste.html'),
      ('diff --git a/x b/x', 'paste.diff'),
      ('--- a/x\n+++ b/x\n', 'paste.diff'),
      ('#!/bin/sh\nls', 'paste.sh'),
      ('#!/usr/bin/env python3\n', 'paste.py'),
    ]) {
      expect(pasteName(text), name, reason: text);
    }
  });

  test('makes a file of exactly what was pasted', () async {
    final file = pastedFile('Größe\r\n');
    final bytes = await file.open().expand((part) => part).toList();
    expect(utf8.decode(bytes), 'Größe\r\n');
    expect(file.size, bytes.length);
    final renamed = pastedFile(file.pastedText!, name: 'b.log');
    expect((renamed.name, renamed.pastedText), ('b.log', 'Größe\r\n'));
  });

  group('while writing', () {
    late List<String> taken;
    late bool takes;
    late LongPasteFormatter formatter;
    setUp(() {
      taken = [];
      takes = true;
      formatter = LongPasteFormatter((text) {
        if (takes) taken.add(text);
        return takes;
      });
    });

    TextEditingValue value(String text, {int? from, int? to}) =>
        TextEditingValue(
          text: text,
          selection: from == null
              ? const TextSelection.collapsed(offset: -1)
              : TextSelection(baseOffset: from, extentOffset: to ?? from),
        );

    test('takes out what was pasted, and leaves the rest', () {
      final long = _lines(30);
      final after = formatter.formatEditUpdate(
        value('Look: old!', from: 6, to: 9),
        value('Look: $long!', from: 6 + long.length),
      );
      expect(taken, [long]);
      expect(after, value('Look: !', from: 6));
    });

    test('finds it where the same letters stand around it', () {
      final long = 'aaab\n' * 30;
      formatter.formatEditUpdate(
        value('aaaa', from: 2),
        value('aa${long}aa', from: 2 + long.length),
      );
      expect(taken, [long]);
    });

    test('finds it without a cursor', () {
      final long = _lines(30);
      final after = formatter.formatEditUpdate(value('x'), value('x$long'));
      expect(taken, [long]);
      expect(after.text, 'x');
    });

    test('leaves short text, and what nobody can take', () {
      final short = value('abc', from: 3);
      expect(formatter.formatEditUpdate(value('', from: 0), short), short);
      takes = false;
      final long = value(_lines(30), from: 5);
      expect(formatter.formatEditUpdate(value('', from: 0), long), long);
    });

    test('leaves a long text alone that someone writes on', () {
      final long = _lines(30);
      final more = value('${long}x', from: long.length + 1);
      expect(
        formatter.formatEditUpdate(value(long, from: long.length), more),
        more,
      );
      expect(taken, isEmpty);
    });

    test('lets a long text come back that was cut out', () {
      final long = value(_lines(30), from: 0);
      formatter.formatEditUpdate(long, value('', from: 0));
      expect(formatter.formatEditUpdate(value('', from: 0), long), long);
      expect(taken, isEmpty);
    });
  });

  test('says how long a paste is', () {
    expect(aboutPaste('a\nb\n'), '2 lines, 4 characters');
    expect(aboutPaste('👍' * 1200), '1 line, 1,200 characters');
    expect(aboutPaste('a\n' * 3000, size: 2048), '3,000 lines, 2.0 KB');
  });
}
