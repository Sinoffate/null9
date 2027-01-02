import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/pets/pet_drawing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('grows with its game nights, and stops at the fifth size', () {
    expect([0, 2, 3, 9, 10, 24, 25, 49, 50, 5000].map(petStage), [
      1,
      1,
      2,
      2,
      3,
      3,
      4,
      4,
      5,
      5,
    ]);
  });

  test('has a drawing for every kind, size and pose', () async {
    for (final kind in PetKind.values) {
      for (var stage = 1; stage <= 5; stage++) {
        for (final pose in PetPose.values) {
          expect(PetDrawing.loaded(kind, stage, pose), isNull);
          final drawing = await PetDrawing.load(kind, stage, pose);
          expect(PetDrawing.loaded(kind, stage, pose), drawing);
        }
      }
    }
  });

  test('has the drawings of the design', () {
    final design = {
      for (final file in Directory(
        '../docs/design/pets',
      ).listSync().whereType<File>())
        if (file.path.endsWith('.svg')) file.uri.pathSegments.last: file,
    };
    expect(design, hasLength(45));
    for (final MapEntry(key: name, value: file) in design.entries) {
      final own = File('pets/$name').readAsStringSync();
      expect(own, file.readAsStringSync(), reason: name);
      expect(own, contains('viewBox="0 -36 220 240"'), reason: name);
    }
  });

  /// The colour at a point of the drawing, which is 220 wide and starts at -36.
  Future<Color> colourAt(Picture picture, int x, int y) async {
    final recorder = PictureRecorder();
    Canvas(recorder)
      ..translate(0, 36)
      ..drawPicture(picture);
    final image = await recorder.endRecording().toImage(220, 240);
    final bytes = (await image.toByteData())!;
    final at = ((y + 36) * 220 + x) * 4;
    return Color.fromARGB(
      bytes.getUint8(at + 3),
      bytes.getUint8(at),
      bytes.getUint8(at + 1),
      bytes.getUint8(at + 2),
    );
  }

  test('puts shapes, groups and turns where they belong', () async {
    final picture = readPet(
      '<svg xmlns="x" viewBox="0 -36 220 240">'
      '<circle cx="10" cy="10" r="5" fill="#f00"/>'
      '<g transform="translate(100 0) scale(-1 2)">'
      '<ellipse cx="10" cy="20" rx="6" ry="3" fill="#00ff00"/>'
      '</g>'
      '<ellipse cx="50" cy="100" rx="20" ry="2" transform="rotate(90 50 100)" '
      'fill="#0000ff"/>'
      '<g fill="none" stroke="#ffffff" stroke-width="6">'
      '<path d="M0 150h40"/></g>'
      '</svg>',
    );
    const none = Color(0x00000000);
    expect(await colourAt(picture, 10, 10), const Color(0xffff0000));
    expect(await colourAt(picture, 90, 40), const Color(0xff00ff00));
    expect(await colourAt(picture, 110, 40), none);
    expect(await colourAt(picture, 50, 115), const Color(0xff0000ff));
    expect(await colourAt(picture, 65, 100), none);
    expect(await colourAt(picture, 20, 151), const Color(0xffffffff));
    expect(await colourAt(picture, 20, 140), none);
  });

  test('closes the eyes to blink', () async {
    const eye =
        '<svg><ellipse cx="100" cy="100" rx="8" ry="9" fill="#1a1f22"/>'
        '<circle cx="102" cy="96" r="3" fill="#fff"/>'
        '<circle cx="20" cy="96" r="3" fill="#fff"/></svg>';
    final open = readPet(eye), closed = readPet(eye, isBlinking: true);
    expect(await colourAt(open, 95, 99), const Color(0xff1a1f22));
    expect(await colourAt(closed, 100, 93), const Color(0x00000000));
    expect(await colourAt(closed, 100, 103), const Color(0xff1a1f22));
    // Not every white spot is in an eye.
    expect(await colourAt(closed, 20, 96), const Color(0xffffffff));
  });

  test('blinks every 4 to 8 seconds', () {
    final times = [
      for (var n = 0; n < 6000; n++)
        if (isBlinking(n / 10) && !isBlinking((n - 1) / 10)) n / 10,
    ];
    expect(times.first, inInclusiveRange(3, 8));
    for (final (n, time) in times.skip(1).indexed) {
      expect(time - times[n], inInclusiveRange(4, 8));
    }
    expect(times.length, greaterThan(80));
  });
}
