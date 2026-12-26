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
