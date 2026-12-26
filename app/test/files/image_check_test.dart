import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/image_check.dart';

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
