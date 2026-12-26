import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/image_check.dart';
import 'package:null9/files/outgoing_file.dart';

void main() {
  final asked = <String>[];
  late bool sendsAnyway;
  setUp(() {
    asked.clear();
    sendsAnyway = true;
  });

  Uint8List picture(String name) =>
      File('test/files/pictures/$name').readAsBytesSync();

  Future<OutgoingFile?> prepare(
    String name,
    List<int> content, {
    bool cleansPhotos = true,
    int? size,
  }) => prepareFile(
    (
      name: name,
      size: size ?? content.length,
      read: (end) =>
          Stream.value(content.sublist(0, min(end ?? 1 << 40, content.length))),
    ),
    cleansPhotos: cleansPhotos,
    askAnyway: (name) async {
      asked.add(name);
      return sendsAnyway;
    },
  );

  Future<List<int>> contentOf(OutgoingFile? file) async => [
    for (final part in await file!.open().toList()) ...part,
  ];

  bool hasSecret(List<int> content) =>
      latin1.decode(content).contains('SECRET');

  test('takes the details out of a photo, whatever it is called', () async {
    for (final name in ['plain.jpg', 'notes.png', 'lossy.webp']) {
      final original = picture(name);
      expect(hasSecret(original), isTrue);
      final file = await prepare('notes.txt', original);
      final content = await contentOf(file);
      expect(file!.isCleaned, isTrue);
      expect(file.pickedName, 'notes.txt');
      expect(file.size, content.length);
      expect(hasSecret(content), isFalse);
      expect(readImageFacts(Uint8List.fromList(content))!.width, 48);
    }
    expect(asked, isEmpty);
  });

  test('sends a cleaned photo without the name that its camera gave', () async {
    const names = {
      'plain.jpg': 'photo.jpg',
      'notes.png': 'photo.png',
      'lossy.webp': 'photo.webp',
    };
    for (final MapEntry(key: name, value: sent) in names.entries) {
      final file = await prepare('PXL_20261226_101500123.jpg', picture(name));
      expect(file!.name, sent);
    }
  });

  test('leaves a photo alone when the person wants that', () async {
    final original = picture('plain.jpg');
    final file = await prepare('a.jpg', original, cleansPhotos: false);
    expect(await contentOf(file), original);
    expect(file!.isCleaned, isFalse);
    expect(file.name, 'a.jpg');
  });

  test('sends other files as they are', () async {
    final file = await prepare('a.txt', [1, 2, 3]);
    expect(await contentOf(file), [1, 2, 3]);
    expect(asked, isEmpty);
  });

  test('asks about photos that it can not clean', () async {
    final photos = {
      'phone.heic': [0, 0, 0, 24, ...'ftypheic'.codeUnits, 0, 0],
      'camera.dng': [0x49, 0x49, 0x2A, 0, 8, 0, 0, 0],
      'damaged.jpg': [0xFF, 0xD8, 0xFF, 0xE1, 0xFF],
    };
    for (final MapEntry(key: name, value: content) in photos.entries) {
      expect((await prepare(name, content))!.isCleaned, isFalse);
      expect(asked.last, name);
      sendsAnyway = false;
      expect(await prepare(name, content), isNull);
      sendsAnyway = true;
    }
    final huge = picture('plain.jpg');
    await prepare('huge.jpg', huge, size: maxImageBytes + 1);
    expect(asked.last, 'huge.jpg');
  });

  test('knows raw photos and JPEG XL by their content', () async {
    final starts = {
      'Canon CR3': [0, 0, 0, 24, ...'ftypcrx '.codeUnits],
      'Panasonic RW2': [0x49, 0x49, 0x55, 0],
      'Olympus ORF': 'IIRO'.codeUnits,
      'older Olympus ORF': 'IIRS'.codeUnits,
      'first Olympus ORF': 'MMOR'.codeUnits,
      'Fujifilm RAF': 'FUJIFILMCCD-RAW '.codeUnits,
      'JPEG XL': [0xFF, 0x0A, 0, 0],
      'JPEG XL in a box': [0, 0, 0, 12, ...'JXL '.codeUnits],
    };
    for (final MapEntry(key: kind, value: start) in starts.entries) {
      asked.clear();
      await prepare('notes.txt', start);
      expect(asked, ['notes.txt'], reason: kind);
    }
  });

  test('asks about a file with the name of a photo', () async {
    for (final name in ['a.heic', 'a.DNG', 'a.b.jxl', 'a.jpg']) {
      asked.clear();
      sendsAnyway = false;
      expect(await prepare(name, [1, 2, 3]), isNull);
      expect(asked, [name]);
    }
    asked.clear();
    await prepare('heic', [1, 2, 3]);
    await prepare('a.heic.txt', [1, 2, 3]);
    expect(asked, isEmpty);
  });
}
