import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/image_check.dart';
import 'package:null9/files/photo_details.dart';
import 'package:null9/screenshots/drawing.dart';
import 'package:screenshot/screenshot.dart';

const _black = Color(0xFF000000);
const _red = Color(0xFFE5342B);

/// A pattern in which every pixel depends on [seed].
Pixels _picture(int width, int height, [int seed = 0]) => Pixels(
  width,
  height,
  Uint8List.fromList([
    for (var i = 0; i < width * height; i++) ...[
      i * 7 + seed,
      i * 3 + seed,
      i + seed,
      255,
    ],
  ]),
);

Future<Pixels> _read(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  return pixelsOf((await codec.getNextFrame()).image);
}

List<int> _at(Pixels pixels, int x, int y) =>
    pixels.bytes.sublist((y * pixels.width + x) * 4).take(4).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const cover = Mark(MarkKind.cover, [
    Offset(10.4, 5.2),
    Offset(29.1, 14.6),
  ], color: _black);

  test('the file holds nothing of what is below a cover', () async {
    // Two pictures that share only what lies outside of the cover.
    final secret = _picture(60, 40), other = _picture(60, 40, 91);
    for (var y = 0; y < 40; y++) {
      for (var x = 0; x < 60; x++) {
        if (x >= 10 && x < 30 && y >= 5 && y < 15) continue;
        other.bytes.setAll((y * 60 + x) * 4, _at(secret, x, y));
      }
    }
    expect(other.bytes, isNot(secret.bytes));
    const arrow = Mark(MarkKind.arrow, [
      Offset(2, 2),
      Offset(40, 30),
    ], color: _red);
    Future<Uint8List> fileOf(Pixels pixels, List<Mark> marks) {
      final drawing = Drawing(pixels);
      marks.forEach(drawing.add);
      return drawing.render();
    }

    for (final marks in [
      [cover],
      [cover, arrow],
      [arrow, cover],
    ]) {
      // Byte for byte the same file, so it can't say which of the two it was.
      expect(await fileOf(secret, marks), await fileOf(other, marks));
    }
    expect(await fileOf(secret, [arrow]), isNot(await fileOf(other, [arrow])));
  });

  test('a cover takes every pixel that it touches, and no other', () async {
    final picture = _picture(60, 40);
    final result = await _read(await (Drawing(picture)..add(cover)).render());
    expect((result.width, result.height), (60, 40));
    for (var y = 0; y < 40; y++) {
      for (var x = 0; x < 60; x++) {
        final isCovered = x >= 10 && x < 30 && y >= 5 && y < 15;
        expect(
          _at(result, x, y),
          isCovered ? [0, 0, 0, 255] : _at(picture, x, y),
          reason: '$x, $y',
        );
      }
    }
  });

  test('a cover also hides what was drawn before it', () async {
    const box = Mark(MarkKind.box, [
      Offset(15, 8),
      Offset(25, 12),
    ], color: _red);
    final picture = _picture(60, 40);
    Future<Uint8List> fileOf(List<Mark> marks) {
      final drawing = Drawing(picture);
      marks.forEach(drawing.add);
      return drawing.render();
    }

    expect(await fileOf([box, cover]), await fileOf([cover]));
    expect(await fileOf([cover, box]), isNot(await fileOf([cover])));
  });

  test('the file has no notes in it', () async {
    final png = await (Drawing(_picture(60, 40))..add(cover)).render();
    expect(readImageFacts(png)?.format, ImageFormat.png);
    expect(removePhotoDetails(png), png);
  });

  test('every kind of mark changes the picture', () async {
    final picture = _picture(200, 160);
    final plain = await Drawing(picture).render();
    for (final kind in MarkKind.values) {
      final mark = Mark(
        kind,
        [const Offset(20, 20), if (kind != MarkKind.text) const Offset(90, 70)],
        color: _red,
        text: 'here',
      );
      final drawing = Drawing(picture)..add(mark);
      expect(drawing.marks, hasLength(1));
      expect(await drawing.render(), isNot(plain), reason: kind.title);
      expect(drawing.markAt(const Offset(30, 30), 2), 0, reason: kind.title);
      expect(drawing.markAt(const Offset(190, 150), 2), isNull);
    }
  });

  test('a press without a drag leaves nothing', () {
    final drawing = Drawing(_picture(60, 40));
    for (final kind in MarkKind.values) {
      drawing.add(
        Mark(kind, [
          const Offset(9, 9),
          if (kind != MarkKind.pen) const Offset(10, 10),
        ], color: _red),
      );
    }
    expect(drawing.marks, isEmpty);
    expect(drawing.canUndo, isFalse);
  });

  test('small steps of one mark go back together', () {
    final drawing = Drawing(_picture(60, 40))
      ..add(cover)
      ..add(cover);
    for (var i = 0; i < 5; i++) {
      drawing.change(
        1,
        drawing.marks[1].moved(const Offset(1, 0)),
        isSmall: true,
      );
    }
    drawing.change(0, cover.moved(const Offset(0, 1)), isSmall: true);
    drawing.undo();
    expect(drawing.marks.first, cover);
    expect(drawing.marks.last.points.first, const Offset(15.4, 5.2));
    drawing.undo();
    expect(drawing.marks, [cover, cover]);
  });

  test('steps go back and forward', () {
    final drawing = Drawing(_picture(60, 40))..add(cover);
    expect(drawing.chosen, 0);
    drawing.change(0, cover.moved(const Offset(5, 0)));
    expect(drawing.marks.single.points.first, const Offset(15.4, 5.2));
    drawing.undo();
    expect(drawing.marks.single, cover);
    drawing.undo();
    expect(drawing.marks, isEmpty);
    expect(drawing.canUndo, isFalse);
    drawing
      ..redo()
      ..redo();
    expect(drawing.marks.single.points.first, const Offset(15.4, 5.2));
    expect(drawing.canRedo, isFalse);
    drawing
      ..undo()
      ..remove(0);
    expect(drawing.canRedo, isFalse);
    expect(drawing.marks, isEmpty);
  });
}
