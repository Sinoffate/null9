import 'dart:math';
import 'dart:ui';

import 'package:flutter/services.dart' show rootBundle;

import '../api/models.dart';
import '../interfaces/shape_path.dart';

/// The animals that the app has drawings of. Their names are also the server's words.
enum PetKind {
  pebble('Pebble'),
  moth('Moth'),
  newt('Newt');

  const PetKind(this.label);

  final String label;

  /// Null for one that only a newer version knows.
  static PetKind? of(Pet pet) => values.asNameMap()[pet.kind];
}

enum PetPose { awake, up, asleep }

/// How large a pet is after so many game nights, from 1 to 5.
int petStage(int gameNights) => switch (gameNights) {
  < 3 => 1,
  < 10 => 2,
  < 25 => 3,
  < 50 => 4,
  _ => 5,
};

/// Whether the eyes of a pet are closed for a moment, so many seconds after it was first
/// there.
bool isBlinking(double time) {
  const every = 6;
  final turn = time ~/ every;
  // Not at even times, which would look like a clock.
  final at = turn * every + 4 + Random(turn).nextDouble() * 1.7;
  return time >= at && time < at + 0.2;
}

/// A pet of one kind and size in one pose.
class PetDrawing {
  PetDrawing._(String svg)
    : eyesOpen = readPet(svg),
      eyesClosed = readPet(svg, isBlinking: true);

  final Picture eyesOpen, eyesClosed;

  /// How large the drawing is, and how much of that is above its zero.
  static const size = Size(220, 240), top = 36.0;

  /// Where the feet are, in every drawing.
  static const ground = 190.0;

  static final _loaded = <String, PetDrawing>{};

  static String _name(PetKind kind, int stage, PetPose pose) =>
      '${kind.name}-$stage-${pose.name}';

  /// The drawing if it was loaded before.
  static PetDrawing? loaded(PetKind kind, int stage, PetPose pose) =>
      _loaded[_name(kind, stage, pose)];

  static Future<PetDrawing> load(PetKind kind, int stage, PetPose pose) async {
    final name = _name(kind, stage, pose);
    final svg = await rootBundle.loadString('pets/$name.svg', cache: false);
    return _loaded[name] ??= PetDrawing._(svg);
  }
}

/// Reads what the app's own drawings of pets use of SVG: groups, paths, circles and ellipses.
/// Anything else is a mistake in the drawing, and throws.
Picture readPet(String svg, {bool isBlinking = false}) {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  // What the shapes in each open group have from it.
  final groups = [const <String, String>{}];
  var isAfterEye = false;
  for (final tag in _tag.allMatches(svg)) {
    if (tag[1]!.isNotEmpty) {
      canvas.restore();
      groups.removeLast();
      continue;
    }
    final own = {
      for (final match in _attribute.allMatches(tag[3]!)) match[1]!: match[2]!,
    };
    final all = {...groups.last, ...own};
    canvas.save();
    _move(canvas, own['transform']);
    double number(String name) => double.parse(all[name]!);
    final wasAfterEye = isAfterEye;
    isAfterEye = false;
    switch (tag[2]!) {
      case 'svg' || 'g':
        groups.add(all..remove('transform'));
        // Its end restores the canvas.
        continue;
      case 'path':
        _paint(canvas, shapePath(all['d']!), all);
      // The light in an eye.
      case 'circle' when isBlinking && wasAfterEye:
        break;
      case 'circle':
        final centre = Offset(number('cx'), number('cy'));
        final circle = Rect.fromCircle(center: centre, radius: number('r'));
        _paint(canvas, Path()..addOval(circle), all);
      case 'ellipse':
        final (x, y, rx) = (number('cx'), number('cy'), number('rx'));
        isAfterEye = all['fill'] == _eye;
        if (isBlinking && isAfterEye) {
          // As in the drawings of a sleeping one.
          _paint(
            canvas,
            shapePath('M${x - rx} ${y}q$rx ${rx * 0.9} ${2 * rx} 0'),
            {'stroke': _eye, 'stroke-width': '3.5', 'stroke-linecap': 'round'},
          );
        } else {
          final ellipse = Rect.fromCenter(
            center: Offset(x, y),
            width: 2 * rx,
            height: 2 * number('ry'),
          );
          _paint(canvas, Path()..addOval(ellipse), all);
        }
      case final other:
        throw FormatException('Not in a drawing', other);
    }
    canvas.restore();
  }
  return recorder.endRecording();
}

const _eye = '#1a1f22';
final _tag = RegExp(r'<(/?)([a-z]+)([^>]*)>');
final _attribute = RegExp(r'([\w-]+)="([^"]*)"');
final _step = RegExp(r'([a-z]+)\(([^)]*)\)');

void _move(Canvas canvas, String? transform) {
  for (final step in _step.allMatches(transform ?? '')) {
    final by = step[2]!
        .trim()
        .split(RegExp('[ ,]+'))
        .map(double.parse)
        .toList();
    switch ((step[1]!, by)) {
      case ('translate', [final x, final y]):
        canvas.translate(x, y);
      case ('scale', [final x, final y]):
        canvas.scale(x, y);
      case ('rotate', [final degrees]):
        canvas.rotate(degrees * pi / 180);
      case ('rotate', [final degrees, final x, final y]):
        canvas
          ..translate(x, y)
          ..rotate(degrees * pi / 180)
          ..translate(-x, -y);
      default:
        throw FormatException('Not in a drawing', transform);
    }
  }
}

void _paint(Canvas canvas, Path path, Map<String, String> look) {
  final opacity = double.parse(look['opacity'] ?? '1');
  Paint? paint(String? colour) => switch (colour) {
    null || 'none' => null,
    _ => Paint()..color = _colour(colour).withValues(alpha: opacity),
  };
  if (paint(look['fill']) case final fill?) canvas.drawPath(path, fill);
  if (paint(look['stroke']) case final line?) {
    canvas.drawPath(
      path,
      line
        ..style = PaintingStyle.stroke
        ..strokeWidth = double.parse(look['stroke-width']!)
        ..strokeCap = look['stroke-linecap'] == 'round'
            ? StrokeCap.round
            : StrokeCap.butt
        ..strokeJoin = look['stroke-linejoin'] == 'round'
            ? StrokeJoin.round
            : StrokeJoin.miter,
    );
  }
}

/// From "#rgb" or "#rrggbb".
Color _colour(String code) {
  final digits = code.substring(1);
  final long = digits.length == 3
      ? [for (final digit in digits.split('')) '$digit$digit'].join()
      : digits;
  return Color(0xff000000 | int.parse(long, radix: 16));
}
