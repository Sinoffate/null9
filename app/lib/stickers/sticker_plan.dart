import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../theme/palette.dart' show Palette;

enum StickerShape {
  asItIs('As it is'),
  round('Round'),
  cut('Cut by hand');

  const StickerShape(this.label);

  final String label;
}

/// The most letters that someone can write on a sticker.
const longestStickerWords = 20;

/// What to make from a picture. Places are in its own pixels.
@immutable
class StickerPlan {
  const StickerPlan({
    required this.shape,
    required this.kept,
    this.line = const [],
    this.hasOutline = true,
    this.words = '',
  });

  final StickerShape shape;

  /// The part of the picture that stays. A round one has it around the circle.
  final Rect kept;

  /// The corners of what was cut out.
  final List<Offset> line;
  final bool hasOutline;
  final String words;

  /// What stays of the picture.
  Path get path => switch (shape) {
    StickerShape.asItIs => Path()..addRect(kept),
    StickerShape.round => Path()..addOval(kept),
    StickerShape.cut => Path()..addPolygon(line, true),
  };

  static const _wordsColour = Color(0xFF101F22);
  static const _white = Color(0xFFFFFFFF);

  /// Of the longer side of the picture.
  static const _outline = 0.035, _letters = 0.25;

  /// How much of the height of the words lies over the picture.
  static const _overlap = 0.6;

  TextPainter _text(Paint? edge, double size) => TextPainter(
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
    maxLines: 1,
    text: TextSpan(
      text: words,
      style: TextStyle(
        fontFamily: Palette.textFont,
        fontWeight: FontWeight.w800,
        fontSize: size,
        height: 1.1,
        foreground: edge ?? (Paint()..color = _wordsColour),
      ),
    ),
  )..layout();

  /// The same in a place of its own, no larger than [side] on either side. Nothing is drawn
  /// larger than it is in the picture.
  StickerLayout layout(double side) {
    final longest = kept.longestSide;
    final edge = hasOutline ? longest * _outline : 0.0;
    var width = kept.width + 2 * edge, height = kept.height + 2 * edge;
    var size = 0.0, wordsEdge = 0.0;
    var wordsAt = Offset.zero;
    var left = edge;
    if (words.isNotEmpty) {
      size = longest * _letters;
      final wide = _text(null, size);
      // Long words get smaller, and can stand out a little on both sides.
      final room = max(kept.width, longest * 0.6) * 1.1;
      if (wide.width > room) size *= room / wide.width;
      wide.dispose();
      final text = _text(null, size);
      wordsEdge = size * 0.13;
      final wordsWidth = text.width + 2 * wordsEdge;
      if (wordsWidth > width) {
        left += (wordsWidth - width) / 2;
        width = wordsWidth;
      }
      final top = edge + kept.height - text.height * _overlap;
      wordsAt = Offset((width - text.width) / 2, top);
      height = max(height, top + text.height + wordsEdge);
      text.dispose();
    }
    final scale = side / max(width, height);
    return StickerLayout._(
      this,
      scale,
      Size(width, height),
      Offset(left, edge),
      edge,
      size,
      wordsAt,
      wordsEdge,
    );
  }
}

/// Where everything on a sticker goes.
class StickerLayout {
  StickerLayout._(
    this._plan,
    this._scale,
    this._whole,
    this._pictureAt,
    this._edge,
    this._letters,
    this._wordsAt,
    this._wordsEdge,
  );

  final StickerPlan _plan;
  final double _scale;

  /// Before it is scaled.
  final Size _whole;
  final Offset _pictureAt;
  final double _edge;
  final double _letters;
  final Offset _wordsAt;
  final double _wordsEdge;

  /// How large all of it is.
  Size get size => _whole * _scale;

  /// The same as whole pixels.
  (int, int) get pixels =>
      (max(1, size.width.round()), max(1, size.height.round()));

  /// Draws it from [picture], which is one frame of the picture at any size. The picture is
  /// [source] pixels large in its file.
  void paint(Canvas canvas, ui.Image picture, Size source) {
    canvas.save();
    canvas.scale(_scale);
    _paintPicture(canvas, picture, source);
    if (_plan.words.isNotEmpty) _paintWords(canvas);
    canvas.restore();
  }

  void _paintPicture(Canvas canvas, ui.Image picture, Size source) {
    final StickerPlan(:kept, :path) = _plan;
    final part = Rect.fromLTWH(
      kept.left * picture.width / source.width,
      kept.top * picture.height / source.height,
      kept.width * picture.width / source.width,
      kept.height * picture.height / source.height,
    );
    final smooth = Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true;
    void stamp(Offset by) {
      canvas.save();
      canvas.translate(
        _pictureAt.dx - kept.left + by.dx,
        _pictureAt.dy - kept.top + by.dy,
      );
      canvas.clipPath(path);
      canvas.drawImageRect(picture, part, kept, smooth);
      canvas.restore();
    }

    if (_edge > 0) {
      // White, in the shape of whatever can be seen: also around a picture that is see-through
      // in places.
      canvas.saveLayer(
        null,
        Paint()
          ..colorFilter = const ColorFilter.mode(
            StickerPlan._white,
            BlendMode.srcIn,
          ),
      );
      for (var i = 0; i < _stamps; i++) {
        stamp(Offset.fromDirection(2 * pi * i / _stamps, _edge));
      }
      canvas.restore();
    }
    stamp(Offset.zero);
  }

  static const _stamps = 32;

  void _paintWords(Canvas canvas) {
    final edge = _plan._text(
      Paint()
        ..color = StickerPlan._white
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = _wordsEdge * 2,
      _letters,
    );
    final text = _plan._text(null, _letters);
    edge.paint(canvas, _wordsAt);
    text.paint(canvas, _wordsAt);
    edge.dispose();
    text.dispose();
  }
}
