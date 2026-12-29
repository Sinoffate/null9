import 'dart:io';

import 'package:call_recorder/call_recorder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const recorder = CallRecorder();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('recorder'));
  tearDown(() async {
    await recorder.stop();
    folder.deleteSync(recursive: true);
  });

  test('writes a file that grows while it goes on', () async {
    final path = '${folder.path}/a call ü.flac';
    recorder.start(path);
    expect(recorder.problem, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(recorder.length, greaterThan(const Duration(milliseconds: 200)));
    await recorder.stop();
    expect(recorder.problem, isNull);
    expect(String.fromCharCodes(File(path).readAsBytesSync().take(4)), 'fLaC');
    expect(
      () => recorder.start(path),
      throwsA(
        isA<RecorderException>().having(
          (e) => e.problem,
          'problem',
          RecorderProblem.alreadyThere,
        ),
      ),
    );
  });

  test('says when the folder is no good', () {
    expect(
      () => recorder.start('${folder.path}/gone/a.flac'),
      throwsA(isA<RecorderException>()),
    );
    expect(recorder.freeSpace('${folder.path}/gone'), isNull);
    expect(recorder.freeSpace(folder.path), greaterThan(0));
  });

  test('has somewhere to hand over sound', () {
    expect(CallRecorder.address, isNot(0));
  });
}
