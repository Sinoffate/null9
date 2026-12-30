import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../files/shared_picture.dart';
import '../theme/palette.dart';
import 'seerr_api.dart';

/// A poster that Seerr passes on. It is untrusted, and goes through the same checks as pictures
/// from other people.
@immutable
class _SeerrPicture extends ImageProvider<_SeerrPicture> {
  const _SeerrPicture(this.api, this.name, this.maxSide);

  final SeerrApi api;
  final String name;
  final int maxSide;

  @override
  Future<_SeerrPicture> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _SeerrPicture key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(), scale: 1);

  Future<ui.Codec> _load() async {
    try {
      return FirstFrame(
        await openPicture(await api.poster(name), maxSide: maxSide),
      );
    } on Object {
      // Let the next try start over.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(this));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is _SeerrPicture &&
      identical(other.api, api) &&
      other.name == name &&
      other.maxSide == maxSide;

  @override
  int get hashCode => Object.hash(identityHashCode(api), name, maxSide);
}

/// The poster of a film or a series, or a sign in its place.
class Poster extends StatelessWidget {
  const Poster({super.key, required this.api, required this.title});

  final SeerrApi? api;
  final MediaTitle? title;

  static const _width = 72.0, _height = 108.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final empty = ColoredBox(
      color: palette.panel,
      child: Icon(
        title?.isFilm ?? true ? Icons.movie_outlined : Icons.tv,
        color: palette.muted,
      ),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: palette.corners,
        child: SizedBox(
          width: _width,
          height: _height,
          child: switch ((api, title?.poster)) {
            (final api?, final name?) => Image(
              image: _SeerrPicture(
                api,
                name,
                (_height * MediaQuery.devicePixelRatioOf(context)).ceil(),
              ),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => empty,
              frameBuilder: (_, child, frame, _) =>
                  frame == null ? empty : child,
            ),
            _ => empty,
          },
        ),
      ),
    );
  }
}
