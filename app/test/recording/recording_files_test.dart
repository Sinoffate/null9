import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/recording/recording_files.dart';

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('null9-test'));
  tearDown(() => home.deleteSync(recursive: true));

  String? usual() => SystemRecordingFiles({'HOME': home.path}).usualFolder;
  void write(String text) => File('${home.path}/.config/user-dirs.dirs')
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  test('go to the music folder, by the name that the desktop gives it', () {
    expect(usual(), '${home.path}/Music/Null9');
    write('XDG_MUSIC_DIR="\$HOME/Musik"\nXDG_VIDEOS_DIR="\$HOME/Videos"\n');
    expect(usual(), '${home.path}/Musik/Null9');
    write('XDG_MUSIC_DIR="/data/music"\n');
    expect(usual(), '/data/music/Null9');
    // Switched off, damaged and left out.
    for (final text in ['XDG_MUSIC_DIR="\$HOME/"', 'XDG_MUSIC_DIR="x"', '#']) {
      write(text);
      expect(usual(), '${home.path}/Music/Null9', reason: text);
    }
    expect(const SystemRecordingFiles({}).usualFolder, isNull);
  }, testOn: 'linux');

  test('have a name that says when, and never replace a file', () async {
    const files = SystemRecordingFiles();
    final folder = '${home.path}/not/there';
    final now = DateTime(2026, 3, 4, 5, 6, 7);
    final first = await files.newFile(folder, now);
    expect(first, '$folder/Null9 2026-03-04 05.06.flac');
    File(first).createSync();
    final second = await files.newFile(folder, now);
    expect(second, '$folder/Null9 2026-03-04 05.06 (2).flac');
    // A link to nowhere is there too.
    Link(second).createSync('${home.path}/nowhere');
    expect(
      await files.newFile(folder, now),
      '$folder/Null9 2026-03-04 05.06 (3).flac',
    );
  }, testOn: 'linux');

  test('say that a folder can\'t be used', () {
    final file = File('${home.path}/file')..createSync();
    expect(
      const SystemRecordingFiles().newFile(file.path, DateTime(2026)),
      throwsA(isA<RecordingFolderException>()),
    );
  });
}
