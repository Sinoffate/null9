import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import '../theme/theme_picture.dart';
import 'picture_format.dart';
import 'profile_pictures.dart';

const bannerShape = bannerWidth / bannerHeight;

/// The banner of someone's profile. Empty while it loads, and if it is not one.
class ProfileBanner extends StatelessWidget {
  const ProfileBanner(this.image, {super.key});

  final ImageProvider image;

  @override
  Widget build(BuildContext context) {
    final empty = ColoredBox(color: context.palette.line);
    return AspectRatio(
      aspectRatio: bannerShape,
      child: Image(
        image: image,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        gaplessPlayback: true,
        frameBuilder: (_, image, frame, _) => frame == null ? empty : image,
        errorBuilder: (_, _, _) => empty,
      ),
    );
  }
}

/// Someone's banner from the server. The app checks and unpacks it by itself, and gives the
/// system only pixels.
@immutable
class BannerImage extends ImageProvider<BannerImage> {
  const BannerImage(this.banners, this.id);

  final ProfilePictures banners;
  final String id;

  @override
  Future<BannerImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    BannerImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(_load());

  Future<ImageInfo> _load() async {
    try {
      final read = await _unpack(await banners.load(id));
      if (read == null) throw const FormatException('Not a banner');
      return ImageInfo(image: await imageOfPixels(read));
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  static Future<({int width, int height, Uint8List pixels})?> _unpack(
    Uint8List png,
  ) => Isolate.run(() => readBackdrop(png, maxBytes: maxBannerBytes));

  @override
  bool operator ==(Object other) =>
      other is BannerImage &&
      identical(other.banners, banners) &&
      other.id == id;

  @override
  int get hashCode => Object.hash(identityHashCode(banners), id);
}

/// The top of a profile with a banner: the picture lies half over it, with the [words]
/// beside it.
class BannerHeader extends StatelessWidget {
  const BannerHeader({
    super.key,
    required this.banner,
    required this.picture,
    required this.words,
    this.onClose,
  });

  /// How large the [picture] has to be.
  static const pictureSize = 96.0;

  /// Beside the picture, and below everything.
  static const inset = 24.0;

  final Widget banner;
  final Widget picture;
  final List<Widget> words;

  /// Null where there is nothing to close.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            banner,
            if (onClose case final close?)
              Positioned(
                top: 12,
                right: 12,
                // The banner can have any color.
                child: IconButton(
                  tooltip: 'Close',
                  style: IconButton.styleFrom(
                    backgroundColor: palette.bar,
                    foregroundColor: palette.listText,
                    minimumSize: const Size.square(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: palette.corners,
                    ),
                  ),
                  onPressed: close,
                  icon: const Icon(Icons.close),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: inset - _edge),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16 - _edge,
            children: [
              // It takes only the height of its lower half.
              Align(
                alignment: Alignment.bottomCenter,
                widthFactor: 1,
                heightFactor: 0.5,
                child: Container(
                  padding: const EdgeInsets.all(_edge),
                  decoration: BoxDecoration(
                    color: palette.panel,
                    borderRadius: BorderRadius.circular(pictureSize * 0.32),
                  ),
                  child: picture,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: words,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// How much of the window shows around the picture.
  static const _edge = 5.0;
}
