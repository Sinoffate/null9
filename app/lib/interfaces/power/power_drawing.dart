import 'dart:math';

import 'package:flutter/widgets.dart';

import 'part.dart';
import 'power_look.dart';
import 'power_people.dart';
import 'power_street.dart';

/// The sky, the houses and the poles, which stay as they are until the window or the light
/// changes.
class StreetPainter extends CustomPainter {
  StreetPainter(this.look);

  final StreetLook look;

  late final _parts = streetParts(look);

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    // It covers the whole window, and the road stays at the bottom of it.
    final scale = max(
      size.width / streetBox.width,
      size.height / streetBox.height,
    );
    canvas
      ..save()
      ..clipRect(all)
      ..drawRect(
        all,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: look.sky,
            stops: const [0, 0.6, 1],
          ).createShader(all),
      )
      ..translate(
        (size.width - streetBox.width * scale) / 2,
        size.height - streetBox.height * scale,
      )
      ..scale(scale);
    for (final part in _parts) {
      part.paint(canvas);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(StreetPainter old) => look != old.look;
}

/// How far down the wire of a line hangs at [x].
double wireAt(double y, double x, double width) {
  final part = x / width;
  return y + 2 * _sag * part * (1 - part);
}

const _sag = 26.0;

/// A wire for each line, and one from this person's own down to everyone on it.
class WiresPainter extends CustomPainter {
  const WiresPainter({
    required this.look,
    required this.wires,
    required this.mine,
    required this.heads,
  });

  final StreetLook look;

  /// How far down each one is.
  final List<double> wires;

  /// The place of this person's own in [wires], or -1.
  final int mine;

  /// Where the wires to people end.
  final List<Offset> heads;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..style = PaintingStyle.stroke;
    for (final (index, y) in wires.indexed) {
      final isMine = index == mine;
      canvas.drawPath(
        Path()
          ..moveTo(0, y)
          ..quadraticBezierTo(size.width / 2, y + _sag, size.width, y),
        line
          ..color = isMine ? PowerLook.mine : look.wires
          ..strokeWidth = isMine ? 6 : 3,
      );
    }
    if (mine < 0) return;
    line
      ..color = PowerLook.mine
      ..strokeWidth = 2.5;
    for (final head in heads) {
      final top = wireAt(wires[mine], head.dx, size.width);
      canvas.drawPath(
        Path()
          ..moveTo(head.dx, top)
          ..cubicTo(
            head.dx + 26,
            top + (head.dy - top) * 0.4,
            head.dx - 18,
            top + (head.dy - top) * 0.7,
            head.dx,
            head.dy,
          ),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(WiresPainter old) =>
      look != old.look ||
      mine != old.mine ||
      '$wires$heads' != '${old.wires}${old.heads}';

  @override
  bool? hitTest(Offset position) => null;
}

/// The wave on the wire above whoever talks.
class WavePainter extends CustomPainter {
  WavePainter(this.time) : super(repaint: time);

  final ValueNotifier<double> time;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 40.0;
    final middle = size.height / 2;
    final path = Path()..moveTo(-step * 2, middle);
    for (var x = -step * 2; x < size.width; x += step) {
      path
        ..quadraticBezierTo(x + 10, -middle * 0.7, x + 20, middle)
        ..quadraticBezierTo(x + 30, size.height * 1.35, x + 40, middle);
    }
    canvas
      ..clipRect(Offset.zero & size)
      ..translate(time.value * 72 % (step * 2), 0)
      ..drawPath(
        path,
        Paint()
          ..color = PowerLook.mine
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );
  }

  @override
  bool shouldRepaint(WavePainter old) => time != old.time;

  @override
  bool? hitTest(Offset position) => null;
}

/// Someone from the waist up, with their shadow beside them. The mouth of whoever talks is
/// left out, because it moves.
class CharacterPainter extends CustomPainter {
  CharacterPainter({
    required this.look,
    required this.isTalking,
    this.street,
    this.hasMouth = true,
  });

  final CharacterLook look;

  /// In full colour. Everyone else is grey and dim.
  final bool isTalking;

  /// Null without a shadow.
  final StreetLook? street;
  final bool hasMouth;

  /// The figure, and the room for its shadow at the right.
  static const box = Size(310, 380);

  late final _parts = characterParts(look);

  static final _random = Random(4);
  static final _specks = [
    for (var n = 0; n < 34; n++)
      (
        Offset(_random.nextDouble() * 240, _random.nextDouble() * 380),
        2 + 13.0 * pow(_random.nextDouble(), 4),
        _random.nextDouble() * pi,
      ),
  ];

  /// Less colour and less light.
  Color _dim(Color colour) {
    const keep = 0.55;
    final light = street == StreetLook.night ? 0.64 : 0.82;
    final grey = colour.r * 0.213 + colour.g * 0.715 + colour.b * 0.072;
    double toned(double part) => (grey + (part - grey) * keep) * light;
    return Color.from(
      alpha: colour.a,
      red: toned(colour.r),
      green: toned(colour.g),
      blue: toned(colour.b),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.height / box.height);
    if (street case final street?) _paintShadow(canvas, street);
    final tone = isTalking || street == null ? null : _dim;
    for (final part in _parts) {
      part.paint(canvas, tone);
    }
    if (hasMouth && !isTalking) closedMouth.paint(canvas, tone);
    canvas.restore();
  }

  void _paintShadow(Canvas canvas, StreetLook street) {
    final outline = shadowOf(look);
    canvas
      ..save()
      ..translate(58, 0)
      ..clipRect(const Rect.fromLTRB(0, 0, 252, 380))
      ..drawPath(
        outline,
        Paint()..color = street.shadow.withValues(alpha: 0.88),
      )
      ..clipPath(outline);
    final speck = Paint()..color = PowerLook.speck;
    for (final (at, size, turn) in _specks) {
      canvas
        ..save()
        ..translate(at.dx, at.dy)
        ..rotate(turn)
        ..drawPath(
          Path()
            ..moveTo(0, -size)
            ..quadraticBezierTo(size * 0.2, -size * 0.2, size * 0.7, 0)
            ..quadraticBezierTo(size * 0.3, size * 0.3, 0, size)
            ..quadraticBezierTo(-size * 0.2, size * 0.2, -size * 0.6, 0)
            ..quadraticBezierTo(-size * 0.3, -size * 0.3, 0, -size),
          speck,
        )
        ..restore();
    }
    if (street == StreetLook.night) {
      canvas.drawPath(_eyes, Paint()..color = const Color(0xE6FFFFFF));
    }
    canvas.restore();
  }

  static final _eyes = Part(
    'M92 92Q104 84 112 94Q102 100 92 92ZM148 92Q136 84 128 94Q138 100 148 92Z',
  ).path;

  @override
  bool shouldRepaint(CharacterPainter old) =>
      look != old.look ||
      isTalking != old.isTalking ||
      street != old.street ||
      hasMouth != old.hasMouth;

  @override
  bool? hitTest(Offset position) => null;
}

/// What the reflection in the window hides.
class BackingPainter extends CustomPainter {
  const BackingPainter(this.look);

  final StreetLook look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.height / figureBox.height)
      ..drawPath(
        shadowOf(CharacterLook.reflection),
        Paint()..color = look.wall.withValues(alpha: 0.85),
      );
  }

  @override
  bool shouldRepaint(BackingPainter old) => look != old.look;

  @override
  bool? hitTest(Offset position) => null;
}

/// The mouth of someone who talks, and their eyelids now and then.
class FacePainter extends CustomPainter {
  FacePainter({required this.look, required this.time}) : super(repaint: time);

  final CharacterLook look;
  final ValueNotifier<double> time;

  late final _lids = lidParts(look);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.height / figureBox.height);
    // Lids over glasses would hide their frame.
    if (!look.hasGlasses && time.value % 5.3 > 5.05) {
      for (final lid in _lids) {
        lid.paint(canvas);
      }
    }
    final beat = time.value % 0.42 / 0.42;
    final open = beat < 0.35
        ? 1.0
        : beat < 0.65
        ? 0.25
        : 0.7;
    canvas
      ..translate(0, 124)
      ..scale(1, open)
      ..translate(0, -124);
    openMouth.paint(canvas);
  }

  @override
  bool shouldRepaint(FacePainter old) => look != old.look || time != old.time;

  @override
  bool? hitTest(Offset position) => null;
}

/// The grey noise of a screen with something new. It stands still.
class StaticPainter extends CustomPainter {
  const StaticPainter();

  static const _dot = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final random = Random(4);
    final paint = Paint();
    for (var y = 0.0; y < size.height; y += _dot) {
      for (var x = 0.0; x < size.width; x += _dot * 2) {
        final light = 30 + random.nextInt(90);
        paint.color = Color.fromARGB(255, light, light + 4, light + 6);
        canvas.drawRect(Rect.fromLTWH(x, y, _dot * 2, _dot), paint);
      }
    }
  }

  @override
  bool shouldRepaint(StaticPainter old) => false;

  @override
  bool? hitTest(Offset position) => null;
}

/// Dark lines over a screen, faint enough to read everything below them.
class ScanlinePainter extends CustomPainter {
  const ScanlinePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()..color = const Color(0x24000000);
    for (var y = 2.0; y < size.height; y += 4) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, 2), line);
    }
  }

  @override
  bool shouldRepaint(ScanlinePainter old) => false;

  @override
  bool? hitTest(Offset position) => null;
}

/// The blades of the fan in the machine under the screen.
class FanPainter extends CustomPainter {
  const FanPainter();

  static final _blades = Part(
    'M52 52C30 40 34 8 56 4C70 20 66 40 52 52C64 30 96 34 100 56C84 70 64 66 52 52'
    'C74 64 70 96 48 100C34 84 38 64 52 52C40 74 8 70 4 48C20 34 40 38 52 52Z',
    fill: const Color(0xFF5B5460),
  );

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawCircle(
        size.center(Offset.zero),
        size.width / 2,
        Paint()..color = PowerLook.plate,
      )
      ..scale(size.width / 104);
    _blades.paint(canvas);
  }

  @override
  bool shouldRepaint(FanPainter old) => false;

  @override
  bool? hitTest(Offset position) => null;
}

/// For the card in the settings.
class PowerPicture extends StatelessWidget {
  const PowerPicture({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: _PowerPicturePainter(),
      child: const SizedBox.expand(),
    ),
  );
}

class _PowerPicturePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const look = StreetLook.night;
    canvas.clipRect(Offset.zero & size);
    StreetPainter(look).paint(canvas, size);
    final height = size.height * 0.74;
    final width = height * figureBox.aspectRatio;
    const places = [0.32, 0.7];
    WiresPainter(
      look: look,
      wires: [size.height * 0.1, size.height * 0.22],
      mine: 0,
      heads: [
        for (final part in places)
          Offset(size.width * part, size.height - height * 0.96),
      ],
    ).paint(canvas, size);
    for (final (index, part) in places.indexed) {
      canvas
        ..save()
        ..translate(size.width * part - width / 2, size.height - height);
      CharacterPainter(
        look: CharacterLook.of(const ['orrin', 'vee'][index]),
        isTalking: index == 1,
        street: look,
      ).paint(canvas, Size(width, height));
      if (index == 1) {
        canvas.scale(height / figureBox.height);
        openMouth.paint(canvas);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PowerPicturePainter old) => false;
}

/// The case of a monitor.
BoxDecoration monitorCase({double radius = 14}) => BoxDecoration(
  color: PowerLook.plastic,
  borderRadius: BorderRadius.circular(radius),
  border: Border.all(color: PowerLook.plasticEdge, width: 2),
);
