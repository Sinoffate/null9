import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../interfaces/scene_motion.dart';
import 'pet_drawing.dart';

/// A pet that breathes and blinks while someone can see it. It has no words of its own, so
/// whatever shows it says what it is.
class PetPicture extends StatefulWidget {
  const PetPicture({
    super.key,
    required this.kind,
    required this.stage,
    required this.pose,
    this.isLively = true,
  });

  final PetKind kind;
  final int stage;
  final PetPose pose;
  final bool isLively;

  @override
  State<PetPicture> createState() => _PetPictureState();
}

class _PetPictureState extends State<PetPicture> {
  /// Stays until the next one is loaded.
  PetDrawing? _drawing;
  PetPose? _drawn;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PetPicture old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind ||
        old.stage != widget.stage ||
        old.pose != widget.pose) {
      _load();
    }
  }

  void _load() {
    final PetPicture(:kind, :stage, :pose) = widget;
    void show(PetDrawing drawing) {
      _drawing = drawing;
      _drawn = pose;
    }

    if (PetDrawing.loaded(kind, stage, pose) case final drawing?) {
      return show(drawing);
    }
    unawaited(
      PetDrawing.load(kind, stage, pose).then((drawing) {
        final now = widget;
        if (mounted && (now.kind, now.stage, now.pose) == (kind, stage, pose)) {
          setState(() => show(drawing));
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: PetDrawing.size.aspectRatio,
    child: SceneMotion(
      isLively: widget.isLively && _drawing != null,
      // Enough for something this small and slow.
      step: const Duration(milliseconds: 100),
      builder: (context, time) => AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: switch (_drawing) {
          null => const SizedBox.expand(),
          final drawing => RepaintBoundary(
            key: ObjectKey(drawing),
            child: CustomPaint(
              size: Size.infinite,
              painter: _PetPainter(
                drawing,
                time,
                isAsleep: _drawn == PetPose.asleep,
              ),
            ),
          ),
        },
      ),
    ),
  );
}

class _PetPainter extends CustomPainter {
  _PetPainter(this.drawing, this.time, {required this.isAsleep})
    : super(repaint: time);

  final PetDrawing drawing;
  final ValueNotifier<double> time;
  final bool isAsleep;

  @override
  void paint(Canvas canvas, Size size) {
    final now = time.value;
    final breath = (1 - cos(2 * pi * now / (isAsleep ? 6 : 4))) / 2;
    canvas
      ..scale(size.width / PetDrawing.size.width)
      ..translate(0, PetDrawing.top + PetDrawing.ground)
      ..scale(1, 1 + 0.02 * breath)
      ..translate(0, -PetDrawing.ground)
      ..drawPicture(
        !isAsleep && isBlinking(now) ? drawing.eyesClosed : drawing.eyesOpen,
      );
  }

  @override
  bool shouldRepaint(_PetPainter old) =>
      drawing != old.drawing || isAsleep != old.isAsleep || time != old.time;
}
