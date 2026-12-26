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

  test('keeps a sideways photo upright', () async {
    final [width, height, ...] = (await _draw(
      removePhotoDetails(_read('sideways.jpg'))!,
    )).single;
    expect([width, height], [32, 48]);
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
