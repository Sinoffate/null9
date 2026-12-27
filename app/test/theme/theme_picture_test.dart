import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/theme/make_theme_picture.dart';
import 'package:null9/theme/theme_picture.dart';

import '../profiles/png_files.dart';

/// Colours that differ from dot to dot, from [seed].
Uint8List _dots(int width, int height, {int seed = 1}) {
  final random = Random(seed);
  return Uint8List.fromList([
    for (var i = 0; i < width * height; i++) ...[
      random.nextInt(256),
      random.nextInt(256),
      random.nextInt(256),
      255,
    ],
  ]);
}

void main() {
  test('a picture comes back as it was, less what was left out', () {
    // Smooth, so that every kind of difference is used, and then rough.
    final smooth = Uint8List.fromList([
      for (var y = 0; y < 40; y++)
        for (var x = 0; x < 30; x++) ...[x * 8, y * 6, (x * y) & 0xFF, 255],
    ]);
    for (final pixels in [smooth, _dots(30, 40)]) {
      final read = readBackdrop(writeBackdrop(pixels, 30, 40, bits: 0))!;
      expect((read.width, read.height), (30, 40));
      expect(read.pixels, pixels);
      final less = readBackdrop(writeBackdrop(pixels, 30, 40, bits: 3))!;
      for (var i = 0; i < pixels.length; i++) {
        final wanted = i % 4 == 3 ? 255 : pixels[i] & 0xF8;
        expect(less.pixels[i], wanted);
      }
    }
  });

  test('is known by what is in it', () {
    ThemePicture made(int seed) => ThemePicture.check(
      writeBackdrop(_dots(4, 4, seed: seed), 4, 4, bits: 0),
    )!;
    expect(made(1), made(1));
    expect(made(1), isNot(made(2)));
    expect(made(1).id, matches(RegExp(r'^[0-9a-f]{64}$')));
    expect(ThemePicture.kept(made(1).id, made(1).png), made(1));
    expect(ThemePicture.kept(made(1).id, made(2).png), isNull);
  });

  group('refuses', () {
    final fine = writeBackdrop(_dots(4, 3), 4, 3, bits: 0);
    final [header, dots, end] = partsOf(fine);
    Uint8List packed(List<int> rows) =>
        Uint8List.fromList(ZLibEncoder().convert(rows));
    PngPart sized(
      int width,
      int height, [
      List<int> kind = const [8, 2, 0, 0, 0],
    ]) {
      final sizes = ByteData(8)
        ..setUint32(0, width)
        ..setUint32(4, height);
      return ('IHDR', [...sizes.buffer.asUint8List(), ...kind]);
    }

    test('nothing in one of ours', () {
      expect(readBackdrop(fileOf([header, dots, end])), isNotNull);
      final (_, data) = dots;
      final halves = [('IDAT', data.sublist(0, 9)), ('IDAT', data.sublist(9))];
      expect(readBackdrop(fileOf([header, ...halves, end])), isNotNull);
    });

    final damaged = Uint8List.fromList(fine);
    damaged[50] ^= 1;
    for (final MapEntry(key: what, value: file) in {
      'nothing at all': Uint8List(0),
      'another kind of file': Uint8List.fromList('GIF89a'.codeUnits),
      'a damaged file': damaged,
      'more after the end': Uint8List.fromList([...fine, 0]),
      'a note': fileOf([header, ('tEXt', 'at home'.codeUnits), dots, end]),
      'a note at the end': fileOf([
        header,
        dots,
        ('eXIf', const [1]),
        end,
      ]),
      'a profile picture': writeStill(Uint8List(stillSide * stillSide * 4)),
      'no pixels': fileOf([header, end]),
      'opacity': fileOf([
        sized(4, 3, const [8, 6, 0, 0, 0]),
        dots,
        end,
      ]),
      'interlacing': fileOf([
        sized(4, 3, const [8, 2, 0, 0, 1]),
        dots,
        end,
      ]),
      'no width': fileOf([sized(0, 3), dots, end]),
      'no height': fileOf([sized(4, 0), dots, end]),
      'too much width': fileOf([sized(1601, 1), dots, end]),
      'an enormous size': fileOf([sized(0xFFFFFFFF, 0xFFFFFFFF), dots, end]),
      'fewer pixels than it says': fileOf([sized(4, 4), dots, end]),
      'more pixels than it says': fileOf([sized(4, 2), dots, end]),
      'a small file that unpacks to a lot': fileOf([
        sized(4, 3),
        ('IDAT', packed(Uint8List(50 * 1000 * 1000))),
        end,
      ]),
      'an unknown kind of difference': fileOf([
        sized(1, 1),
        ('IDAT', packed(const [5, 1, 2, 3])),
        end,
      ]),
      'too many bytes': Uint8List(maxBackdropBytes + 1)..setAll(0, fine),
    }.entries) {
      test(what, () => expect(ThemePicture.check(file), isNull));
    }

    test('any file that is cut off', () {
      for (var size = 0; size < fine.length; size++) {
        expect(readBackdrop(Uint8List.sublistView(fine, 0, size)), isNull);
      }
    });
  });

  testWidgets('a picked file is drawn again, without its notes', (
    tester,
  ) async {
    await tester.runAsync(() async {
      for (final name in [
        'plain.jpg',
        'notes.png',
        'lossy.webp',
        'moving.gif',
      ]) {
        final file = File('test/files/pictures/$name').readAsBytesSync();
        final made = await makeThemePicture(file, behind: Colors.black);
        expect(partsOf(made.png).map((part) => part.$1), [
          'IHDR',
          'IDAT',
          'IEND',
        ], reason: name);
      }
      for (final bad in [
        Uint8List(0),
        Uint8List.fromList('<svg/>'.codeUnits),
      ]) {
        await expectLater(
          makeThemePicture(bad, behind: Colors.black),
          throwsA(isA<ThemePictureProblem>()),
        );
      }
    });
  });

  test('the smallest try fits, whatever it shows', () {
    final png = writeBackdrop(_dots(480, 480), 480, 480, bits: 3);
    expect(png.length, lessThan(maxBackdropBytes));
  });

  testWidgets('takes little memory in a preview', (tester) async {
    await tester.runAsync(() async {
      Future<(int, int)> sizeOf(int width, int height, bool isSmall) async {
        final pixels = Uint8List(width * height * 4);
        final picture = ThemePicture.check(
          writeBackdrop(pixels, width, height, bits: 0),
        )!;
        final loaded = Completer<ImageInfo>();
        ThemePictureImage(picture, isSmall: isSmall)
            .resolve(ImageConfiguration.empty)
            .addListener(
              ImageStreamListener((info, _) => loaded.complete(info)),
            );
        final info = await loaded.future;
        final size = (info.image.width, info.image.height);
        info.dispose();
        return size;
      }

      expect(await sizeOf(1600, 800, false), (1600, 800));
      expect(await sizeOf(1600, 800, true), (480, 240));
      expect(await sizeOf(1, 1600, true), (1, 480));
      // It does not grow.
      expect(await sizeOf(30, 20, true), (30, 20));
    });
  });

  testWidgets('draws exactly the pixels', (tester) async {
    await tester.runAsync(() async {
      final pixels = _dots(5, 4);
      final picture = ThemePicture.check(writeBackdrop(pixels, 5, 4, bits: 0))!;
      await tester.pumpWidget(Image(image: ThemePictureImage(picture)));
      await precacheImage(
        ThemePictureImage(picture),
        tester.element(find.byType(Image)),
      );
      await tester.pump();
      final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
      expect((await image.toByteData())!.buffer.asUint8List(), pixels);
    });
  });
}
