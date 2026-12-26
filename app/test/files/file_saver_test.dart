import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/file_saver.dart';

void main() {
  late Directory folder;
  late File old;
  setUp(() {
    folder = Directory.systemTemp.createTempSync('null9-test');
    old = File('${folder.path}/notes.txt')..writeAsStringSync('old');
  });
  tearDown(() => folder.deleteSync(recursive: true));

  test('offers only a plain name, whatever the server calls it', () {
    expect(safeFileName('Größe v2.tar.gz'), 'Größe v2.tar.gz');
    expect(safeFileName(r'..\..\Startup\run.bat'), 'run.bat');
    expect(safeFileName('/etc/passwd'), 'passwd');
    expect(safeFileName('%APPDATA%.txt'), '_APPDATA_.txt');
    expect(safeFileName('a:b\n.txt'), 'a_b_.txt');
    // Would show as "photo_exe.jpg".
    expect(safeFileName('photo_\u202Egpj.exe'), 'photo__gpj.exe');
    for (final empty in ['', '..', 'folder/', ' . ']) {
      expect(safeFileName(empty), 'file');
    }
  });

  test('replaces the file that the person picked', () async {
    await saveTo(old.path, (file) => file.writeAsString('new'));
    expect(old.readAsStringSync(), 'new');
    expect(folder.listSync(), hasLength(1));
  });

  test('leaves the old file alone when the download stops', () async {
    await expectLater(
      saveTo(old.path, (file) async {
        await file.writeAsString('ne');
        throw const HttpException('gone');
      }),
      throwsA(isA<HttpException>()),
    );
    expect(old.readAsStringSync(), 'old');
    expect(folder.listSync(), hasLength(1));
  });
}
