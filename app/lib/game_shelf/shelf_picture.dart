import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../files/image_check.dart';
import '../files/shared_picture.dart' show openPicture;
import '../profiles/make_picture.dart' show PictureProblem;
import '../profiles/person_picture.dart';
import '../profiles/picture_format.dart';
import '../profiles/profile_pictures.dart';
import '../theme/make_theme_picture.dart' show drawPixels;
import '../theme/palette.dart';
import '../screens/parts.dart' show Avatar;

/// The longest side, and the bits of each color to leave out. The last one always fits.
const _tries = [(960, 0), (960, 2), (640, 2), (480, 3), (320, 3)];

/// How wide a picture is for its height.
const shelfPictureShape = 16 / 9;

/// Draws a picture that the person picked again, small enough for the shelf. Only the pixels
/// go in, so nothing else that was in the file comes along. A picture that moves stands still.
///
/// Throws a [PictureProblem] if that can't be done.
Future<Uint8List> makeShelfPicture(Uint8List file) async {
  final facts = readImageFacts(file);
  if (facts == null) throw PictureProblem.unknown;
  if (!isSafeToDecode(facts)) throw PictureProblem.tooLarge;
  final ui.Image image;
  try {
    final codec = await openPicture(file, maxSide: _tries.first.$1);
    try {
      image = (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } on Exception {
    throw PictureProblem.unknown;
  }
  try {
    for (final (side, bits) in _tries) {
      final scale = min(1, side / max(image.width, image.height));
      final width = max(1, (image.width * scale).round());
      final height = max(1, (image.height * scale).round());
      final pixels = await drawPixels(
        image,
        width,
        height,
        behind: const ui.Color(0xFF202020),
      );
      if (await _pack(pixels, width, height, bits) case final png?) return png;
    }
  } finally {
    image.dispose();
  }
  throw StateError('The smallest picture always fits');
}

/// Null if it is too large. Apart from the rest, so that the other thread gets only this.
Future<Uint8List?> _pack(Uint8List pixels, int width, int height, int bits) =>
    Isolate.run(() {
      final png = writeBackdrop(pixels, width, height, bits: bits);
      return png.length > largestShelfPicture ? null : png;
    });

/// The picture of a game, or its first letter on a color.
class ShelfPicture extends StatelessWidget {
  const ShelfPicture({
    super.key,
    required this.name,
    required this.picture,
    this.width,
    this.letterSize = 40,
    this.shape = shelfPictureShape,
  });

  final String name;
  final String? picture;

  /// Null fills the room that there is.
  final double? width;
  final double letterSize;

  /// How wide it is for its height. What does not fit is cut off.
  final double shape;

  @override
  Widget build(BuildContext context) {
    final session = ProfileScope.of(context)?.notifier;
    final letter = ColoredBox(
      color: Avatar.colourOf(name),
      child: Center(
        child: Text(
          name.characters.firstOrNull?.toUpperCase() ?? '',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: letterSize,
            fontWeight: FontWeight.bold,
            color: const Color(0xFF0C2528),
          ),
        ),
      ),
    );
    // The name stands beside it.
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        child: ClipRRect(
          borderRadius: context.palette.corners,
          child: AspectRatio(
            aspectRatio: shape,
            child: switch (picture) {
              final id? when session != null => Image(
                image: ProfileImage(
                  session.shelfPictures,
                  id,
                  isMoving: false,
                  side: 480,
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                frameBuilder: (_, image, frame, _) =>
                    frame == null ? letter : image,
                errorBuilder: (_, _, _) => letter,
              ),
              _ => letter,
            },
          ),
        ),
      ),
    );
  }
}
