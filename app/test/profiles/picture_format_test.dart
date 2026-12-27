import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/profiles/make_picture.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/profiles/profile_pictures.dart';

import 'drawings.dart';

/// The parts of a PNG file, to put a changed one together.
typedef _Part = (String kind, List<int> data);

List<_Part> _partsOf(Uint8List file) {
  final data = ByteData.sublistView(file);
  final parts = <_Part>[];
  for (var at = 8; at < file.length;) {
    final size = data.getUint32(at);
    parts.add((
      ascii.decode(file.sublist(at + 4, at + 8)),
      file.sublist(at + 8, at + 8 + size),
    ));
    at += size + 12;
  }
  return parts;
}

Uint8List _fileOf(List<_Part> parts) {
  final file = BytesBuilder()
    ..add([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void number(int value) =>
      file.add((ByteData(4)..setUint32(0, value)).buffer.asUint8List());
  for (final (kind, data) in parts) {
    final body = [...ascii.encode(kind), ...data];
    number(data.length);
    file.add(body);
    number(_checksum(body));
  }
  return file.takeBytes();
}

int _checksum(List<int> bytes) {
  var sum = 0xFFFFFFFF;
  for (final byte in bytes) {
    sum ^= byte;
    for (var i = 0; i < 8; i++) {
      sum = sum.isOdd ? 0xEDB88320 ^ (sum >> 1) : sum >> 1;
    }
  }
  return sum ^ 0xFFFFFFFF;
}

Future<List<({Uint8List pixels, int side, int time})>> _open(
  Uint8List file, {
  bool isMoving = true,
}) async {
  final codec = await openProfilePicture(file, isMoving: isMoving);
  return [
    for (var i = 0; i < codec.frameCount; i++)
      await codec.getNextFrame().then((frame) async {
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        return (
          pixels: data!.buffer.asUint8List(),
          side: frame.image.width,
          time: frame.duration.inMilliseconds,
        );
      }),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('what the app writes', () {
    test('is read back as it was', () async {
      final pixels = noise(stillSide, 1);
      final file = writeStill(pixels);
      expect(isProfilePicture(file), isTrue);
      expect((await _open(file)).single.pixels, pixels);
    });

    test('moves as it did', () async {
      // A small blue block moves over noise, and then a hole appears.
      final back = noise(movingSide, 2);
      Uint8List withBlock(int left, List<int> colour) {
        final pixels = Uint8List.fromList(back);
        for (var y = 10; y < 20; y++) {
          for (var x = left; x < left + 10; x++) {
            pixels.setAll((y * movingSide + x) * 4, colour);
          }
        }
        return pixels;
      }

      final frames = [
        (pixels: withBlock(0, blue), milliseconds: 100),
        (pixels: withBlock(30, blue), milliseconds: 60),
        // The same again only makes the one before longer.
        (pixels: withBlock(30, blue), milliseconds: 60),
        (pixels: withBlock(50, [0, 0, 0, 0]), milliseconds: 200),
        (pixels: withBlock(118, red), milliseconds: 100),
      ];
      final file = writeMoving(frames)!;
      expect(isProfilePicture(file), isTrue);
      final read = await _open(file);
      expect([for (final frame in read) frame.time], [100, 120, 200, 100]);
      expect(read[0].pixels, frames[0].pixels);
      expect(read[1].pixels, frames[1].pixels);
      expect(read[2].pixels, frames[3].pixels);
      expect(read[3].pixels, frames[4].pixels);
      expect(
        (await _open(file, isMoving: false)).single.pixels,
        frames[0].pixels,
      );
    });

    test('is nothing without movement', () {
      final frame = (pixels: plain(movingSide, red), milliseconds: 100);
      expect(writeMoving([frame, frame]), isNull);
    });

    test('has no frame that is too short, and takes as long', () async {
      final file = writeMoving([
        for (var i = 0; i < 60; i++)
          (pixels: plain(movingSide, [i, 0, 0, 255]), milliseconds: 20),
      ])!;
      expect(isProfilePicture(file), isTrue);
      final times = [for (final frame in await _open(file)) frame.time];
      expect(times, everyElement(greaterThanOrEqualTo(minFrameTime)));
      expect(times.reduce((a, b) => a + b), 1200);
    });

    test('fits, whatever it shows', () async {
      final file = writeMoving([
        for (var i = 0; i < 150; i++)
          (pixels: noise(movingSide, i), milliseconds: 50),
      ])!;
      expect(file.length, lessThanOrEqualTo(maxPictureBytes));
      expect(isProfilePicture(file), isTrue);
      expect(isProfilePicture(writeStill(noise(stillSide, 5))), isTrue);
    });
  });

  group('refuses', () {
    void refuses(String what, Uint8List Function() file) =>
        test(what, () => expect(isProfilePicture(file()), isFalse));

    refuses('nothing', () => Uint8List(0));
    refuses('a file that ends early', () => stillPicture.sublist(0, 60));
    refuses(
      'more after the end',
      () => Uint8List.fromList([...stillPicture, 0]),
    );
    refuses('damaged parts', () => Uint8List.fromList(stillPicture)..[50] ^= 1);
    refuses('a file that is too long', () => Uint8List(maxPictureBytes + 1));
    for (final kind in ['tEXt', 'iCCP', 'PLTE', 'eXIf', 'zzZz']) {
      refuses('a $kind part', () {
        final parts = _partsOf(stillPicture);
        return _fileOf([
          parts[0],
          (kind, const [1]),
          ...parts.skip(1),
        ]);
      });
    }
    refuses('other sizes', () {
      final parts = _partsOf(stillPicture);
      final header = [...parts[0].$2]..[2] = 2;
      return _fileOf([('IHDR', header), ...parts.skip(1)]);
    });
    refuses('other kinds of colour', () {
      final parts = _partsOf(stillPicture);
      final header = [...parts[0].$2]..[9] = 2;
      return _fileOf([('IHDR', header), ...parts.skip(1)]);
    });
    refuses('pixels that unpack to much more', () {
      final bomb = zlib.encode(Uint8List(300 * 1000 * 1000));
      return _fileOf([
        _partsOf(stillPicture)[0],
        ('IDAT', bomb),
        ('IEND', const []),
      ]);
    });
    refuses('too few pixels', () {
      return _fileOf([
        _partsOf(stillPicture)[0],
        ('IDAT', zlib.encode(Uint8List(100))),
        ('IEND', const []),
      ]);
    });

    /// [change] gets the control part of the second frame.
    Uint8List withSecond(void Function(ByteData control) change) {
      final parts = _partsOf(movingPicture);
      final at = parts.lastIndexWhere((part) => part.$1 == 'fcTL');
      final data = Uint8List.fromList(parts[at].$2);
      change(ByteData.sublistView(data));
      parts[at] = ('fcTL', data);
      return _fileOf(parts);
    }

    test('nothing in an unchanged one', () {
      expect(isProfilePicture(withSecond((_) {})), isTrue);
    });
    refuses('a frame out of order', () => withSecond((c) => c.setUint32(0, 9)));
    refuses('a frame outside it', () => withSecond((c) => c.setUint32(12, 1)));
    refuses('a frame too short', () => withSecond((c) => c.setUint16(20, 39)));
    refuses('a wrong number of frames', () {
      final parts = _partsOf(movingPicture);
      parts[1] = ('acTL', [0, 0, 0, 3, 0, 0, 0, 0]);
      return _fileOf(parts);
    });
    refuses('too many frames', () {
      final parts = _partsOf(movingPicture);
      parts[1] = ('acTL', [0, 0, 0, 101, 0, 0, 0, 0]);
      return _fileOf(parts);
    });
  });

  group('a picked file', () {
    Uint8List read(String name) =>
        File('test/files/pictures/$name').readAsBytesSync();

    for (final name in [
      'notes.png',
      'plain.jpg',
      'sideways.jpg',
      'lossy.webp',
      'lossless.webp',
    ]) {
      test('like $name becomes a still picture', () async {
        final picture = await makePicture(read(name));
        expect(isProfilePicture(picture), isTrue);
        expect((await _open(picture)).single.side, stillSide);
      });
    }

    test('that moves goes on moving, without its notes', () async {
      final picture = await makePicture(read('moving.gif'));
      expect(isProfilePicture(picture), isTrue);
      final frames = await _open(picture);
      expect(frames, hasLength(2));
      expect(frames.first.side, movingSide);
      expect(latin1.decode(picture), isNot(contains('SECRET')));
    });

    test('that is no picture is refused', () async {
      await expectLater(
        makePicture(utf8.encode('Not a picture')),
        throwsA(PictureProblem.unknown),
      );
      await expectLater(
        makePicture(read('plain.jpg').sublist(0, 200)),
        throwsA(isA<PictureProblem>()),
      );
    });

    test('that is far too large is refused before it is opened', () async {
      final header = [..._partsOf(stillPicture)[0].$2]
        ..setAll(0, [0, 1, 0, 0, 0, 1, 0, 0]);
      await expectLater(
        makePicture(
          _fileOf([('IHDR', header), ..._partsOf(stillPicture).skip(1)]),
        ),
        throwsA(PictureProblem.tooLarge),
      );
    });
  });
}
