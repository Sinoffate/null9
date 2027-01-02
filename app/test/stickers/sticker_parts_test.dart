import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/files/image_check.dart';
import 'package:null9/profiles/make_picture.dart' show PictureProblem;
import 'package:null9/profiles/picture_format.dart';
import 'package:null9/stickers/cut_area.dart';
import 'package:null9/stickers/make_sticker.dart';
import 'package:null9/stickers/sticker_plan.dart';
import 'package:null9/stickers/sticker_to_send.dart';

import '../profiles/drawings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(Image, Uint8List)> opened(Uint8List png) async {
    final codec = await instantiateImageCodec(png);
    final image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(
      format: ImageByteFormat.rawStraightRgba,
    );
    return (image, data!.buffer.asUint8List());
  }

  Uint8List fromPixels(int width, int height) => writeSticker(
    [
      (
        pixels: Uint8List.fromList([
          for (var i = 0; i < width * height; i++) ...red,
        ]),
        milliseconds: 0,
      ),
    ],
    width,
    height,
  );

  test('a sticker has any shape up to its size', () {
    expect(isStickerPicture(fromPixels(320, 100)), isTrue);
    expect(isStickerPicture(fromPixels(1, 320)), isTrue);
    expect(isStickerPicture(fromPixels(321, 100)), isFalse);
    expect(isStickerPicture(Uint8List(0)), isFalse);
    final cut = fromPixels(40, 40);
    expect(
      isStickerPicture(Uint8List.sublistView(cut, 0, cut.length - 5)),
      isFalse,
    );
  });

  test('a private one has one of a few sizes, and looks the same', () async {
    for (final file in [fromPixels(40, 30), stillPicture]) {
      final padded = padSticker(file);
      expect(padded.length, 64 * 1024);
      expect(readImageFacts(padded), readImageFacts(file));
      expect((await opened(padded)).$2, (await opened(file)).$2);
    }
    final large = writeSticker(
      [(pixels: noise(200, 1), milliseconds: 0)],
      200,
      200,
    );
    expect(large.length, greaterThan(128 * 1024));
    expect(padSticker(large).length, 256 * 1024);
  });

  test('a private message says which sticker it has', () {
    const server = '11111111-1111-4111-8111-111111111111';
    const id = '22222222-2222-4222-8222-222222222222';
    const origin = (id: id, serverId: server);
    final type = typeOfSticker(origin)!;
    expect(stickerOfType(type), origin);
    expect(typeOfSticker(null), isNull);
    expect(typeOfSticker((id: id, serverId: null)), isNull);
    for (final other in [
      'application/octet-stream',
      'image/png',
      '$type ',
      '$type\n',
      'image/png; sticker=../$id',
      'image/png; sticker=$server/${id}0',
    ]) {
      expect(stickerOfType(other), isNull, reason: other);
    }
  });

  group('what is made', () {
    late StickerSource source;

    setUp(() async => source = await StickerSource.open(stillPicture));
    tearDown(() => source.dispose());

    Future<(Image, Uint8List)> make(StickerPlan plan) async {
      final made = await source.make(plan);
      expect(isStickerPicture(made), isTrue);
      return opened(made);
    }

    int opacity((Image, Uint8List) made, double x, double y) {
      final (image, pixels) = made;
      final column = (image.width * x).floor(),
          row = (image.height * y).floor();
      return pixels[(row * image.width + column) * 4 + 3];
    }

    final whole = Offset.zero & Size.square(stillSide.toDouble());

    test('round has nothing in its corners', () async {
      final made = await make(
        StickerPlan(shape: StickerShape.round, kept: whole, hasOutline: false),
      );
      expect(made.$1.width, stickerSide);
      expect(opacity(made, 0.02, 0.02), 0);
      expect(opacity(made, 0.5, 0.5), 255);
    });

    test('only what is inside of the line is kept', () async {
      final side = stillSide.toDouble();
      final made = await make(
        StickerPlan(
          shape: StickerShape.cut,
          kept: whole,
          line: [Offset.zero, Offset(side, 0), Offset(0, side)],
          hasOutline: false,
        ),
      );
      expect(opacity(made, 0.2, 0.2), 255);
      expect(opacity(made, 0.8, 0.8), 0);
    });

    test('the outline is white', () async {
      final (image, pixels) = await make(
        StickerPlan(shape: StickerShape.asItIs, kept: whole),
      );
      final edge = (image.height ~/ 2 * image.width + 3) * 4;
      expect(pixels.sublist(edge, edge + 4), [255, 255, 255, 255]);
    });

    test('long words still fit', () async {
      final (image, _) = await make(
        StickerPlan(
          shape: StickerShape.round,
          kept: whole,
          words: 'W' * longestStickerWords,
        ),
      );
      expect(image.width, lessThanOrEqualTo(stickerSide));
      expect(image.height, lessThanOrEqualTo(stickerSide));
    });

    test('a moving picture goes on moving, and is smaller', () async {
      final moving = await StickerSource.open(movingPicture);
      addTearDown(moving.dispose);
      final made = await moving.make(
        StickerPlan(
          shape: StickerShape.asItIs,
          kept: Offset.zero & moving.size,
          hasOutline: false,
        ),
      );
      final codec = await instantiateImageCodec(made);
      expect(codec.frameCount, 2);
      expect((await codec.getNextFrame()).image.width, movingStickerSide);
    });

    test('what is no picture is refused', () {
      expect(
        StickerSource.open(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<PictureProblem>()),
      );
    });
  });

  group('choosing what to cut', () {
    test('zoom and moving stay inside of the picture', () {
      final choice = CutChoice(const Size(1000, 500))
        ..hasArea(const Size(400, 200))
        ..zoom = 2;
      expect(choice.seen.size, const Size(500, 250));
      choice.move(const Offset(9999, 9999));
      expect(choice.seen.topLeft, Offset.zero);
      choice.zoom = 99;
      expect(choice.zoom, CutChoice.mostZoom);
      choice
        ..zoom = 1
        ..shape = StickerShape.round;
      expect(choice.kept, const Rect.fromLTWH(250, 0, 500, 500));
      expect(choice.isReady, isTrue);
      choice.shape = StickerShape.cut;
      expect(choice.isReady, isFalse);
    });
  });
}
