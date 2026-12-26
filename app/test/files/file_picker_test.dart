import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/file_picker.dart';

Future<List<int>> _all(Stream<List<int>> parts) async => [
  for (final part in await parts.toList()) ...part,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reads a file on the disk, and its start', () async {
    final folder = Directory.systemTemp.createTempSync('null9-test');
    addTearDown(() => folder.deleteSync(recursive: true));
    final path = '${folder.path}/my notes #1.txt';
    File(path).writeAsBytesSync([1, 2, 3]);
    final file = await fileAt(path);
    expect((file.name, file.size), ('my notes #1.txt', 3));
    expect(await _all(file.read(null)), [1, 2, 3]);
    expect(await _all(file.read(2)), [1, 2]);
  });

  group('on Android', () {
    final log = <String>[];
    List<Uint8List> parts = [];
    var isGone = false;

    setUp(() {
      log.clear();
      isGone = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('null9/files'), (
            call,
          ) async {
            log.add('${call.method} ${call.arguments}');
            switch (call.method) {
              case 'pick':
                return [
                  {'place': 'content://a', 'name': 'a.txt', 'size': 4},
                ];
              case 'open':
                parts = [
                  Uint8List.fromList([1, 2]),
                  Uint8List.fromList([3, 4]),
                ];
                return 7;
              case 'read':
                if (isGone) throw PlatformException(code: 'read');
                return parts.isEmpty ? null : parts.removeAt(0);
            }
            return null;
          });
    });

    test('reads a file in parts and closes it', () async {
      final [file] = await const AndroidFilePicker().pick();
      expect((file.name, file.size), ('a.txt', 4));
      expect(await _all(file.read(null)), [1, 2, 3, 4]);
      expect(log.sublist(1), [
        'open content://a',
        'read 7',
        'read 7',
        'read 7',
        'close 7',
      ]);
      expect(await _all(file.read(3)), [1, 2, 3]);
      expect(log.last, 'close 7');
    });

    test('says when it can no longer be read', () async {
      final [file] = await const AndroidFilePicker().pick();
      isGone = true;
      await expectLater(
        _all(file.read(null)),
        throwsA(isA<FileSystemException>()),
      );
      expect(log.last, 'close 7');
    });
  });
}
