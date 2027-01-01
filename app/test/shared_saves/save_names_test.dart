import 'package:flutter_test/flutter_test.dart';
import 'package:null9/shared_saves/save_exception.dart';
import 'package:null9/shared_saves/save_names.dart';

void main() {
  SaveProblem? problemOf(String path) {
    try {
      partsOfSavePath(path);
      return null;
    } on SaveRefused catch (refused) {
      return refused.problem;
    }
  }

  test('takes the names that games give their files', () {
    expect(partsOfSavePath('level.dat'), ['level.dat']);
    expect(partsOfSavePath('region/r.-1.0.mca'), ['region', 'r.-1.0.mca']);
    for (final name in [
      'Größe & co (2) [neu].sav',
      '.hidden',
      ' starts with a space',
      'console.txt',
      'com10',
      '世界/セーブ.dat',
      '👨\u200D👩\u200D👧/level.dat',
    ]) {
      expect(problemOf(name), null, reason: name);
    }
  });

  test('refuses names that lead out of the folder', () {
    for (final name in [
      '..',
      '../evil.txt',
      'a/../../evil.txt',
      'a/..',
      '/etc/passwd',
      '//server/share/evil.txt',
      r'..\evil.txt',
      r'\evil.txt',
      r'a\b.txt',
      r'C:\evil.txt',
      'C:/evil.txt',
      'C:evil.txt',
      'a.txt:hidden',
      '.',
      './a.txt',
      'a//b.txt',
      '',
    ]) {
      expect(problemOf(name), SaveProblem.leadsElsewhere, reason: name);
    }
  });

  test('refuses names that a system changes or gives a meaning to', () {
    for (final name in [
      'CON',
      'nul',
      'a/Aux.txt',
      'com1.sav',
      'LPT9',
      'COM\u00B9',
      'lpt\u00B3.txt',
      'CONIN\$',
      'conout\$.txt',
      'nul .txt',
      'ends with a dot.',
      '...',
      'ends with a space ',
      'folder /a.txt',
      'a?.txt',
      'a*.txt',
      'a|b',
      'a"b',
      '<a>',
      'a\u0000.txt',
      'a\nb.txt',
      'a\u007F',
      'a\u0085',
    ]) {
      expect(problemOf(name), SaveProblem.badName, reason: name);
    }
  });

  test('refuses shortcuts, and what a system acts on by itself', () {
    for (final name in [
      'winter.lnk',
      'winter.url',
      'winter.website',
      'winter.pif',
      'winter.scf',
      'winter.appref-ms',
      'winter.library-ms',
      'winter.search-ms',
      'winter.searchConnector-ms',
      'winter.desktop',
      'desktop.ini',
      'autorun.inf',
      '.directory',
      // Windows shows such a folder as a part of itself.
      'winter.{21EC2020-3AEA-1069-A2DD-08002B30309D}/a.txt',
    ]) {
      for (final path in [name, name.toUpperCase(), 'region/deep/$name']) {
        expect(problemOf(path), SaveProblem.actsByItself, reason: path);
      }
      for (final end in ['.', ' ', '. ']) {
        expect(problemOf('$name$end'), isNotNull, reason: '$name$end');
      }
    }
  });

  test('takes names that only look like those', () {
    for (final name in [
      'desktop.ini.bak',
      'my desktop.ini',
      'desktop',
      'lnk',
      'winter.lnk.dat',
      'autorun.txt',
      'winter {1}.dat',
    ]) {
      expect(problemOf(name), null, reason: name);
    }
  });

  test('refuses names that turn text around', () {
    for (final sign in ['\u202E', '\u2066', '\u200F', '\u061C']) {
      expect(problemOf('photo${sign}gpj.exe'), SaveProblem.badName);
    }
  });

  test('refuses names that are too long for a disk', () {
    expect(problemOf('a' * 255), null);
    expect(problemOf('a' * 256), SaveProblem.badName);
    // Linux counts bytes.
    expect(problemOf('ä' * 128), SaveProblem.badName);
    expect(problemOf(List.filled(32, 'a').join('/')), null);
    expect(problemOf(List.filled(33, 'a').join('/')), SaveProblem.badName);
    expect(problemOf(List.filled(5, 'a' * 250).join('/')), SaveProblem.badName);
  });

  test('shows what can not be seen as a box', () {
    expect(shownSaveName('Welt/level.dat'), 'Welt/level.dat');
    expect(shownSaveName('a\u202Eb\u200Bc\nd\u{E0041}e\u3164'), 'a□b□c□d□e□');
  });

  test('shows only the start of a very long name', () {
    final shown = shownSaveName('x' * 5000);
    expect(shown, '${'x' * 200}…');
  });
}
