import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/image_check.dart';

int _find(Uint8List bytes, List<int> wanted) {
  for (var i = 0; i + wanted.length <= bytes.length; i++) {
    if (listEquals(bytes.sublist(i, i + wanted.length), wanted)) return i;
  }
  throw StateError('Not found');
}

void main() {
  test('reads the format and size from the content', () {
    const formats = {
      'plain.jpg': ImageFormat.jpeg,
      'sideways.jpg': ImageFormat.jpeg,
      'notes.png': ImageFormat.png,
      'lossy.webp': ImageFormat.webp,
      'lossless.webp': ImageFormat.webp,
      'moving.gif': ImageFormat.gif,
    };
    for (final MapEntry(key: name, value: format) in formats.entries) {
      final facts = readImageFacts(
        File('test/files/pictures/$name').readAsBytesSync(),
      );
      expect(facts, (format: format, width: 48, height: 32), reason: name);
    }
  });

  test('refuses other files, whatever they start with', () {
    for (final text in [
      '',
      'hello',
      '<svg xmlns="http://www.w3.org/2000/svg"/>',
      'GIF89a',
      '\u0089PNG\r\n\u001A\n',
      '\u00FF\u00D8\u00FF\u00E0\u0000\u0000',
      'RIFF    WEBPVP8X',
    ]) {
      final bytes = Uint8List.fromList(text.codeUnits);
      expect(readImageFacts(bytes), isNull, reason: text);
    }
  });

  test('counts a first GIF frame that is larger than its picture', () {
    final gif = File('test/files/pictures/moving.gif').readAsBytesSync();
    final frame = _find(gif, [0x2C, 0, 0, 0, 0, 48, 0, 32, 0]);
    ByteData.sublistView(gif)
      ..setUint16(frame + 1, 100, Endian.little)
      ..setUint16(frame + 5, 60000, Endian.little)
      ..setUint16(frame + 7, 50000, Endian.little);
    final facts = readImageFacts(gif)!;
    expect(facts, (format: ImageFormat.gif, width: 60100, height: 50000));
    expect(isSafeToDecode(facts), isFalse);
  });

  test('refuses a JPEG that hides its size behind a bare marker', () {
    final jpeg = File('test/files/pictures/plain.jpg').readAsBytesSync();
    for (final marker in [0x01, 0xD0, 0xD7]) {
      final bytes = Uint8List.fromList([
        0xFF, 0xD8, 0xFF, marker, //
        ...jpeg.skip(2),
      ]);
      expect(readImageFacts(bytes), isNull);
    }
  });

  test('refuses a small file that claims an enormous picture', () {
    final png = File('test/files/pictures/notes.png').readAsBytesSync();
    ByteData.sublistView(png)
      ..setUint32(16, 60000)
      ..setUint32(20, 60000);
    expect(isSafeToDecode(readImageFacts(png)!), isFalse);
    expect(
      isSafeToDecode((format: ImageFormat.jpeg, width: 8000, height: 6000)),
      isTrue,
    );
    expect(
      isSafeToDecode((format: ImageFormat.png, width: 16000, height: 16000)),
      isFalse,
    );
  });
}
