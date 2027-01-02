import 'dart:math';
import 'dart:typed_data';

import 'package:screenshot/screenshot.dart';
import 'package:test/test.dart';

/// Every pixel is different, and depends on [seed].
Pixels picture(int width, int height, [int seed = 0]) => Pixels(
  width,
  height,
  Uint8List.fromList([
    for (var y = 0; y < height; y++)
      for (var x = 0; x < width; x++) ...[x + seed, y + seed, seed, 255],
  ]),
);

List<int> at(Pixels pixels, int x, int y) =>
    pixels.bytes.sublist((y * pixels.width + x) * 4).take(4).toList();

void main() {
  test('takes only as many bytes as the size needs', () {
    expect(() => Pixels(2, 2, Uint8List(15)), throwsArgumentError);
    expect(() => Pixels(0, 2, Uint8List(0)), throwsArgumentError);
  });

  group('A cover', () {
    test('leaves nothing of what was there', () {
      const cover = Cover(Rectangle(3, 2, 5, 4), red: 1, green: 2, blue: 3);
      final original = picture(12, 10);
      final other = Pixels(12, 10, Uint8List.fromList(original.bytes));
      for (var y = 2; y < 6; y++) {
        for (var x = 3; x < 8; x++) {
          other.bytes.setAll((y * 12 + x) * 4, [200, 100, x * y, 9]);
        }
      }
      final covered = original.covered([cover]);
      // Two pictures that differ only below the cover become the same.
      expect(covered.bytes, other.covered([cover]).bytes);
      expect(at(covered, 3, 2), [1, 2, 3, 255]);
      expect(at(covered, 7, 5), [1, 2, 3, 255]);
    });

    test('leaves everything else alone, also the original', () {
      final original = picture(12, 10);
      final before = Uint8List.fromList(original.bytes);
      final covered = original.covered(const [Cover(Rectangle(3, 2, 5, 4))]);
      expect(original.bytes, before);
      for (final (x, y) in [(2, 2), (3, 1), (8, 5), (7, 6), (0, 0), (11, 9)]) {
        expect(at(covered, x, y), at(original, x, y));
      }
    });

    test('can go over the edge or lie outside', () {
      final original = picture(4, 4);
      final covered = original.covered(const [
        Cover(Rectangle(-5, -5, 7, 7)),
        Cover(Rectangle(10, 10, 5, 5)),
      ]);
      expect(at(covered, 1, 1), [0, 0, 0, 255]);
      expect(at(covered, 2, 2), at(original, 2, 2));
    });
  });

  group('A part', () {
    test('has the pixels from its place', () {
      final original = picture(12, 10);
      final cut = original.cutOut(const Rectangle(3, 2, 5, 4))!;
      expect((cut.width, cut.height), (5, 4));
      expect(at(cut, 0, 0), at(original, 3, 2));
      expect(at(cut, 4, 3), at(original, 7, 5));
    });

    test('is cut off at the edges', () {
      final original = picture(12, 10);
      final cut = original.cutOut(const Rectangle(10, 8, 50, 50))!;
      expect((cut.width, cut.height), (2, 2));
      expect(original.cutOut(const Rectangle(12, 0, 5, 5)), isNull);
      expect(original.cutOut(const Rectangle(50, 0, 5, 5)), isNull);
    });
  });

  group('Several screens', () {
    // The second one stands to the left of the first, and lower.
    final first = ScreenPicture(
      left: 0,
      top: 0,
      scale: 1,
      pixels: picture(10, 8, 1),
    );
    final second = ScreenPicture(
      left: -6,
      top: 4,
      scale: 1.5,
      pixels: picture(6, 8, 100),
    );

    test('take up one space', () {
      expect(areaOf([first, second]), const Rectangle(-6, 0, 16, 12));
    });

    test('can share a part, which is black where there is no screen', () {
      final cut = cutOutOf([first, second], const Rectangle(-2, 2, 4, 4))!;
      expect((cut.width, cut.height), (4, 4));
      expect(at(cut, 0, 0), [0, 0, 0, 255]);
      expect(at(cut, 2, 0), at(first.pixels, 0, 2));
      expect(at(cut, 0, 2), at(second.pixels, 4, 0));
      expect(at(cut, 3, 3), at(first.pixels, 1, 5));
    });

    test('have no part where there is none', () {
      expect(cutOutOf([first, second], const Rectangle(50, 0, 5, 5)), isNull);
      expect(cutOutOf([first, second], const Rectangle(-6, 0, 3, 3)), isNull);
    });
  });

  test('knows a black picture, whatever its alpha', () {
    expect(Pixels.black(3, 3).isBlack, isTrue);
    expect(Pixels(1, 1, Uint8List(4)).isBlack, isTrue);
    final almost = Pixels.black(3, 3)..bytes[34] = 1;
    expect(almost.isBlack, isFalse);
  });
}
