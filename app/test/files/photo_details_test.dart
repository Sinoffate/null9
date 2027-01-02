import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/photo_details.dart';

Uint8List _read(String name) =>
    File('test/files/pictures/$name').readAsBytesSync();

/// The size and pixels of every frame, as Flutter draws them.
Future<List<List<int>>> _draw(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  final frames = <List<int>>[];
  for (var i = 0; i < codec.frameCount; i++) {
    final image = (await codec.getNextFrame()).image;
    final pixels = await image.toByteData();
    frames.add([image.width, image.height, ...pixels!.buffer.asUint8List()]);
  }
  return frames;
}

void main() {
  const names = [
    'plain.jpg',
    'sideways.jpg',
    'notes.png',
    'lossy.webp',
    'lossless.webp',
    'moving.gif',
  ];

  for (final name in names) {
    test('cleans $name without changing how it looks', () async {
      final before = _read(name);
      final after = removePhotoDetails(before)!;
      if (name != 'lossless.webp') {
        expect(latin1.decode(before), contains('SECRET'));
      }
      expect(latin1.decode(after), isNot(contains('SECRET')));
      expect(await _draw(after), await _draw(before));
      expect(removePhotoDetails(after), after);
    });
  }

  test('removes the small preview at the start of a JPEG', () async {
    final jpeg = _read('plain.jpg');
    expect(latin1.decode(jpeg.sublist(6, 10)), 'JFIF');
    final secret = 'SECRET123'.codeUnits; // Three pixels.
    final before = Uint8List.fromList([
      0xFF, 0xD8, 0xFF, 0xE0, 0, 16 + secret.length, //
      ...jpeg.sublist(6, 18), 3, 1, ...secret,
      ...jpeg.skip(20),
    ]);
    final after = removePhotoDetails(before)!;
    expect(latin1.decode(after), isNot(contains('SECRET')));
    expect(after.sublist(0, 20), jpeg.sublist(0, 20));
    expect(await _draw(after), await _draw(before));
  });

  test('refuses a JPEG with a bare marker between its parts', () {
    final jpeg = _read('plain.jpg');
    final size = latin1.decode(jpeg).indexOf('\u00FF\u00C0');
    final end = size + 2 + ByteData.sublistView(jpeg).getUint16(size + 2);
    final bytes = Uint8List.fromList([
      ...jpeg.take(end), 0xFF, 0xD0, //
      ...jpeg.skip(end),
    ]);
    expect(removePhotoDetails(bytes), isNull);
  });

  test('keeps a sideways photo upright', () async {
    final [width, height, ...] = (await _draw(
      removePhotoDetails(_read('sideways.jpg'))!,
    )).single;
    expect([width, height], [32, 48]);
  });

  test('knows the shape of a picture once it is upright', () {
    expect(readPictureShape(_read('plain.jpg')), (width: 48, height: 32));
    expect(readPictureShape(_read('sideways.jpg')), (width: 32, height: 48));
    expect(readPictureShape(removePhotoDetails(_read('sideways.jpg'))!), (
      width: 32,
      height: 48,
    ));
    expect(readPictureShape(Uint8List.fromList([1, 2])), isNull);
  });

  test('refuses a file that ends too early or is no picture', () {
    for (final name in names) {
      final bytes = _read(name);
      expect(
        removePhotoDetails(Uint8List.sublistView(bytes, 0, bytes.length ~/ 2)),
        isNull,
        reason: name,
      );
    }
    expect(removePhotoDetails(utf8.encode('hello')), isNull);
  });

  test('survives damaged files', () {
    final random = Random(9);
    for (final name in names) {
      final original = _read(name);
      for (var i = 0; i < 2000; i++) {
        final bytes = Uint8List.fromList(original);
        for (var j = 0; j < 4; j++) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        removePhotoDetails(
          Uint8List.sublistView(bytes, 0, random.nextInt(bytes.length + 1)),
        );
      }
    }
  });
}
