import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../call/cover.dart';
import '../files/shared_picture.dart';
import '../state/settings.dart';

/// Why a picture can't go on the pause card, in words for the person.
class CardPictureProblem implements Exception {
  const CardPictureProblem(this.message);

  final String message;
}

/// What a person wants on their pause card, as kept on this device.
@immutable
class CardDesign {
  const CardDesign._(this.words, this.color, this.picture);

  CardDesign.of(Settings settings)
    : this._(
        settings.choice<String>(_words) ?? 'Be right back',
        Color(settings.choice<num>(_color)?.toInt() ?? 0xFF22303C),
        settings.cardPicture,
      );

  static const _words = 'pause.words';
  static const _color = 'pause.color';
  static const _sound = 'pause.sound';
  static const mostLetters = 80;

  final String words;
  final Color color;

  /// The id of a picture that stands in place of [words]. Null without one.
  final String? picture;

  static void setWords(Settings settings, String words) => settings.setChoice(
    _words,
    words.characters.take(mostLetters).toString().trim(),
  );

  static void setColor(Settings settings, Color color) =>
      settings.setChoice(_color, color.withAlpha(0xFF).toARGB32());

  /// Whether viewers still hear the computer while the card is up. Off at first.
  static bool keepsSound(Settings settings) =>
      settings.choice<bool>(_sound) ?? false;

  static void setKeepingSound(Settings settings, {required bool keeps}) =>
      settings.setChoice(_sound, keeps ? true : null);

  /// Keeps a picture that the person picked. Only its pixels are kept, so nothing else that
  /// was in the file goes along. Throws a [CardPictureProblem] if that can't be done.
  static Future<void> setPicture(Settings settings, Uint8List? file) async {
    if (file == null) {
      await settings.setCardPicture(null);
      return;
    }
    final ui.Image image;
    try {
      image = await _open(file);
    } on Exception {
      throw const CardPictureProblem(
        'Null9 can not use that file. Pick a PNG, JPEG, GIF or WebP picture.',
      );
    }
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null ||
        !await settings.setCardPicture(data.buffer.asUint8List())) {
      throw const CardPictureProblem('The picture could not be saved.');
    }
  }

  static Future<ui.Image> _open(Uint8List file) async {
    final codec = await openPicture(file, maxSide: CoverPicture.mostWidth);
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  }

  CoverColor get coverColor {
    int part(double value) => (value * 255).round().clamp(0, 255);
    return CoverColor(part(color.r), part(color.g), part(color.b));
  }

  /// Draws what viewers see. Null where that is nothing but [color].
  Future<CoverPicture?> draw(Settings settings) async {
    const width = CoverPicture.mostWidth;
    const height = CoverPicture.mostHeight;
    final own = await _ownPicture(settings);
    if (own == null && words.isEmpty) return null;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..drawColor(color, BlendMode.src);
    const all = Rect.fromLTWH(0, 0, width * 1.0, height * 1.0);
    if (own != null) {
      paintImage(
        canvas: canvas,
        rect: all,
        image: own,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      );
    } else {
      _write(canvas, all);
    }
    final drawing = recorder.endRecording();
    final image = await drawing.toImage(width, height);
    drawing.dispose();
    own?.dispose();
    final data = await image.toByteData();
    image.dispose();
    return data == null
        ? null
        : CoverPicture(width, height, data.buffer.asUint8List());
  }

  Future<ui.Image?> _ownPicture(Settings settings) async {
    if (picture == null) return null;
    final file = await settings.loadCardPicture();
    if (file == null) return null;
    try {
      return await _open(file);
    } on Exception {
      return null; // Someone changed it.
    }
  }

  /// As large as they fit.
  void _write(Canvas canvas, Rect all) {
    final room = all.deflate(120);
    for (var size = 160.0; ; size -= 20) {
      final text = TextPainter(
        text: TextSpan(
          text: words,
          style: TextStyle(
            fontFamily: 'Atkinson Hyperlegible Next',
            fontSize: size,
            height: 1.2,
            color: textOn(color),
          ),
        ),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: room.width);
      if (text.height > room.height && size > 40) {
        text.dispose();
        continue;
      }
      final place = all.center - Offset(text.width / 2, text.height / 2);
      canvas.clipRect(all);
      text.paint(canvas, Offset(place.dx, max(0, place.dy)));
      text.dispose();
      return;
    }
  }

  /// Black or white, whichever is easier to read on [color].
  static Color textOn(Color color) => color.computeLuminance() > 0.18
      ? const Color(0xFF000000)
      : const Color(0xFFFFFFFF);

  @override
  bool operator ==(Object other) =>
      other is CardDesign &&
      other.words == words &&
      other.color == color &&
      other.picture == picture;
  @override
  int get hashCode => Object.hash(words, color, picture);
}
