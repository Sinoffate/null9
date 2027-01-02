import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/channel_copy/copied_files.dart';

import 'samples.dart';

void main() {
  Uint8List bytes(String start, [int size = 64]) =>
      Uint8List(size)..setAll(0, latin1.encode(start));
  FileKind kindOf(Uint8List content) => FileKind.of(content);

  test('knows pictures, sound and video by their content', () {
    expect(kindOf(png).show, Show.picture);
    expect(kindOf(bytes('OggS')).show, Show.sound);
    expect(kindOf(bytes('fLaC')).show, Show.sound);
    expect(kindOf(bytes('ID3\x04')).show, Show.sound);
    expect(kindOf(bytes('RIFF\x00\x00\x00\x00WAVE')).show, Show.sound);
    expect(kindOf(bytes('\x00\x00\x00\x18ftypisom')).show, Show.video);
    expect(kindOf(bytes('\x00\x00\x00\x18ftypM4A ')).show, Show.sound);
    expect(kindOf(bytes('\x1A\x45\xDF\xA3\x9FB\x82\x84webm')).show, Show.video);
    for (final other in [
      '<svg xmlns="http://www.w3.org/2000/svg">',
      '<!doctype html>',
      'MZ',
      '%PDF-1.7',
      'RIFF\x00\x00\x00\x00AVI ',
      '\x1A\x45\xDF\xA3',
      '\x00\x00\x00\x18ftypxxxx',
      '',
    ]) {
      expect(kindOf(bytes(other)).show, Show.none, reason: other);
    }
    expect(kindOf(Uint8List(0)).show, Show.none);
  });

  group('names', () {
    String name(String from, Uint8List content) =>
        FileNames().nameFor(from, kindOf(content));

    test('what the app does not know can not be opened by a double click', () {
      for (final from in ['a.exe', 'a.html', 'a.svg', 'a.png', 'a.pdf', 'a']) {
        expect(name(from, bytes('MZ')), '$from.saved');
      }
    });

    test('the ending says what the content is', () {
      expect(name('a.png', png), 'a.png');
      expect(name('a.PNG', png), 'a.PNG');
      expect(name('a.html', png), 'a.html.png');
      expect(name('a', png), 'a.png');
      expect(name('a.ogg', bytes('OggS')), 'a.ogg');
      expect(name('a.exe', bytes('ID3\x04')), 'a.exe.mp3');
    });

    test('have no paths and no signs that turn text', () {
      expect(name('../../x/b.exe', bytes('MZ')), 'b.exe.saved');
      expect(name(r'C:\Windows\b.exe', bytes('MZ')), 'b.exe.saved');
      expect(name('a\u202Egnp.exe', bytes('MZ')), 'a_gnp.exe.saved');
      expect(name('a\u200B\u2060\uFEFF.png', png), 'a.png');
      expect(name('a.exe:x', bytes('MZ')), 'a.exe_x.saved');
      expect(name('..', bytes('MZ')), 'file.saved');
      expect(name('', bytes('MZ')), 'file.saved');
      expect(name('.bashrc', bytes('MZ')), '_.bashrc.saved');
    });

    test('are none that Windows keeps for itself', () {
      for (final from in [
        'CON',
        'nul.png',
        'Com1.tar.gz',
        'LPT¹',
        'AUX .txt',
      ]) {
        expect(name(from, bytes('MZ')), startsWith('_'), reason: from);
      }
      expect(name('nul.png', png), '_nul.png');
      expect(name('console.txt', bytes('MZ')), 'console.txt.saved');
      expect(name('a.png. . ', png), 'a.png');
    });

    test('are short enough for every disk, and keep their ending', () {
      final long = name('${'ä' * 300}.png', png);
      expect(utf8.encode(long).length, lessThan(200));
      expect(long, endsWith('.png'));
      expect(name('👩‍💻' * 100, bytes('MZ')), isNot(contains('\uFFFD')));
      expect(utf8.encode(name('😀' * 100, bytes('MZ'))).length, lessThan(200));
      expect(
        utf8.decode(utf8.encode(name('😀' * 100, bytes('MZ')))),
        isNot(contains('\uFFFD')),
      );
    });

    test('are never the same twice, also on disks that ignore case', () {
      final names = FileNames();
      final kind = kindOf(png);
      expect(
        [
          for (final n in ['a.png', 'A.png', 'a.png', 'a (2).png'])
            names.nameFor(n, kind),
        ],
        ['a.png', 'A (2).png', 'a (3).png', 'a (2) (2).png'],
      );
      names.take('b.png');
      expect(names.nameFor('B.png', kind), 'B (2).png');
    });
  });

  test('the name of a folder', () {
    expect(
      folderName('netcode', DateTime(2026, 12, 30)),
      'netcode, 30 December 2026',
    );
    expect(folderName('../a/b', DateTime(2026, 12, 30)), 'b, 30 December 2026');
    expect(folderName('con', DateTime(2026, 1, 3)), '_con, 3 January 2026');
  });
}
