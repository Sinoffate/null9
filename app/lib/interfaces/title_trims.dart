import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme/palette.dart';
import 'arcade/arcade_look.dart';
import 'bridge/bridge_look.dart';
import 'campfire/campfire_look.dart';
import 'dive/dive_look.dart';
import 'game/game_colours.dart';
import 'grim/grim_colours.dart';
import 'power/power_look.dart';
import 'radio/radio_look.dart';

/// Draws on the title bar of the window, over the colour of the bar. The app's name stands
/// at the left and the buttons at the right, so only quiet things may be there.
typedef TitleTrim = void Function(Canvas canvas, Size size, Palette palette);

Paint _fill(Color colour) => Paint()..color = colour;
Paint _line(Color colour, double width) => Paint()
  ..color = colour
  ..style = PaintingStyle.stroke
  ..strokeWidth = width;

/// The part between the name and the buttons.
Rect _middle(Size size) =>
    Rect.fromLTRB(116, 0, max(116, size.width - 146), size.height);

void _under(Canvas canvas, Size size, Color colour, double height) =>
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - height, size.width, height),
      _fill(colour),
    );

/// Slots of a loudspeaker over a strip of brass.
void radioTrim(Canvas canvas, Size size, Palette palette) {
  final middle = _middle(size);
  final slot = Paint()
    ..color = RadioLook.body.withValues(alpha: 0.45)
    ..strokeWidth = 3
    ..strokeCap = StrokeCap.round;
  for (var x = middle.left + 6; x < middle.right - 4; x += 10) {
    canvas.drawLine(Offset(x, 9), Offset(x, size.height - 11), slot);
  }
  _under(canvas, size, RadioLook.brass, 2);
}

/// Waves with a few bubbles above them.
void diveTrim(Canvas canvas, Size size, Palette palette) {
  final middle = _middle(size);
  for (final (colour, height, shift) in [
    (const Color(0xFF0B6373), 10.0, 0.0),
    (const Color(0xFF0E7F8C), 6.0, 20.0),
  ]) {
    final wave = Path()..moveTo(0, size.height);
    // They run out before the buttons.
    for (var x = 0.0; x <= middle.right; x += 4) {
      final rest = min(1.0, (middle.right - x) / 90);
      wave.lineTo(
        x,
        size.height - (height - 2.5 * sin((x + shift) / 13)) * rest,
      );
    }
    wave
      ..lineTo(middle.right, size.height)
      ..close();
    canvas.drawPath(wave, _fill(colour));
  }
  final random = Random(4);
  final bubble = _line(DiveLook.glow.withValues(alpha: 0.5), 1);
  for (var x = middle.left + 20; x < middle.right - 44; x += 60) {
    canvas.drawCircle(
      Offset(x + random.nextDouble() * 40, 6 + random.nextDouble() * 10),
      1.5 + random.nextDouble() * 2,
      bubble,
    );
  }
}

/// A night sky, and the light of a fire from below.
void campfireTrim(Canvas canvas, Size size, Palette palette) {
  final light = Rect.fromLTRB(0, size.height - 14, size.width, size.height);
  canvas.drawRect(
    light,
    Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          CampfireLook.glowEdge.withValues(alpha: 0),
          CampfireLook.glowEdge.withValues(alpha: 0.55),
        ],
      ).createShader(light),
  );
  final random = Random(7);
  final middle = _middle(size);
  for (var x = middle.left; x < middle.right; x += 34) {
    final at = Offset(x + random.nextDouble() * 30, random.nextDouble() * 26);
    // Sparks low down, stars above.
    canvas.drawCircle(
      at,
      0.8 + random.nextDouble() * 0.7,
      _fill(
        (at.dy > 15 ? CampfireLook.glow : CampfireLook.moon).withValues(
          alpha: 0.75,
        ),
      ),
    );
  }
}

/// The frame of a window in an old game, with notched corners.
void gameTrim(Canvas canvas, Size size, Palette palette) {
  void frame(double inset, double thick, Color colour) {
    final Size(width: w, height: h) = size;
    final paint = _fill(colour);
    canvas
      ..drawRect(
        Rect.fromLTRB(inset + 2, inset, w - inset - 2, inset + thick),
        paint,
      )
      ..drawRect(
        Rect.fromLTRB(inset + 2, h - inset - thick, w - inset - 2, h - inset),
        paint,
      )
      ..drawRect(
        Rect.fromLTRB(inset, inset + 2, inset + thick, h - inset - 2),
        paint,
      )
      ..drawRect(
        Rect.fromLTRB(w - inset - thick, inset + 2, w - inset, h - inset - 2),
        paint,
      );
  }

  canvas.drawRect(Offset.zero & size, _fill(GameColours.window));
  frame(0, 2, GameColours.frame);
  frame(3, 1, GameColours.innerFrame);
}

/// An iron plate with rivets, and a strip of brass.
void grimTrim(Canvas canvas, Size size, Palette palette) {
  _under(canvas, size, GrimColours.rust, 3);
  _under(canvas, size, GrimColours.brass, 1);
  final middle = _middle(size);
  for (var x = middle.left + 12; x < middle.right; x += 46) {
    final at = Offset(x, size.height / 2 - 1);
    canvas
      ..drawCircle(at, 3.5, _fill(GrimColours.rust))
      ..drawCircle(at.translate(-0.8, -0.8), 1.6, _fill(GrimColours.gold));
  }
}

/// The two rules below the head of a newspaper.
void paperTrim(Canvas canvas, Size size, Palette palette) {
  final ink = palette.listText;
  canvas
    ..drawRect(Rect.fromLTWH(0, size.height - 2, size.width, 2), _fill(ink))
    ..drawRect(
      Rect.fromLTWH(0, size.height - 4, size.width, 1),
      _fill(ink.withValues(alpha: 0.6)),
    );
}

/// Wires from pole to pole, with a few birds.
void powerTrim(Canvas canvas, Size size, Palette palette) {
  final middle = _middle(size);
  final colour = PowerLook.glow.withValues(alpha: 0.55);
  // They fade out before the name and the buttons.
  final wire = _line(colour, 1)
    ..shader = LinearGradient(
      colors: [
        colour.withValues(alpha: 0),
        colour,
        colour,
        colour.withValues(alpha: 0),
      ],
      stops: const [0, 0.08, 0.85, 1],
    ).createShader(middle);
  const span = 190.0;
  // Where the wire hangs, from 0 at a pole to 1 at the next.
  double drop(double at) => 4 * 5 * at * (1 - at);
  for (final y in const [8.0, 15.0]) {
    for (var x = 0.0; x < size.width; x += span) {
      canvas.drawPath(
        Path()
          ..moveTo(x, y)
          ..quadraticBezierTo(x + span / 2, y + 10, x + span, y),
        wire,
      );
    }
  }
  for (var x = span; x < middle.right - 60; x += span) {
    canvas
      ..drawRect(Rect.fromLTWH(x - 1.5, 3, 3, size.height), _fill(colour))
      ..drawRect(Rect.fromLTWH(x - 9, 7, 18, 2), _fill(colour))
      ..drawRect(Rect.fromLTWH(x - 9, 14, 18, 2), _fill(colour));
  }
  for (final at in const [0.3, 0.36, 0.62]) {
    final x = middle.left - 116 + span * (1 + at);
    if (x > middle.right - 60) return;
    canvas.drawOval(
      Rect.fromCenter(center: Offset(x, 12 + drop(at)), width: 7, height: 5),
      _fill(PowerLook.glow),
    );
  }
}

/// Lamps in a row, every third of them lit.
void arcadeTrim(Canvas canvas, Size size, Palette palette) {
  final middle = _middle(size);
  for (var n = 0; middle.left + n * 14 < middle.right; n++) {
    final isLit = n % 3 == 0;
    canvas.drawCircle(
      Offset(middle.left + n * 14, size.height - 6),
      isLit ? 2.2 : 1.6,
      _fill(
        isLit
            ? ArcadeLook.lamp.withValues(alpha: 0.8)
            : ArcadeLook.dust.withValues(alpha: 0.5),
      ),
    );
  }
}

/// Stars that fly by, over a strip of lights.
void bridgeTrim(Canvas canvas, Size size, Palette palette) {
  final middle = _middle(size);
  final random = Random(11);
  for (var x = middle.left; x < middle.right - 30; x += 28) {
    final at = Offset(
      x + random.nextDouble() * 20,
      5 + random.nextDouble() * 18,
    );
    canvas.drawLine(
      at,
      at.translate(3 + random.nextDouble() * 9, 0),
      _line(BridgeLook.ink.withValues(alpha: 0.35), 1.4),
    );
  }
  _under(canvas, size, BridgeLook.panel, 4);
  for (var x = 14.0; x < size.width; x += 46) {
    canvas.drawRect(
      Rect.fromLTWH(x, size.height - 3, 18, 2),
      _fill(BridgeLook.mint.withValues(alpha: 0.6)),
    );
  }
}

/// The line that a terminal draws.
void lineTrim(Canvas canvas, Size size, Palette palette) =>
    _under(canvas, size, palette.listAccent, 1);
