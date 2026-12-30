import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'board.dart';
import 'board_controller.dart';

/// The board itself, to draw on with a mouse, a pen or a finger. Two fingers, or the wheel
/// of a mouse, zoom in on a part of it.
class BoardSurface extends StatefulWidget {
  const BoardSurface({
    super.key,
    required this.controller,
    required this.nameOf,
    required this.onWrite,
    this.background,
  });

  final BoardController controller;

  /// The name of an account, to show beside what they point at or draw.
  final String Function(String author) nameOf;

  /// The person picked a place for words.
  final void Function(Offset place) onWrite;
  final ui.Image? background;

  @override
  State<BoardSurface> createState() => _BoardSurfaceState();
}

class _BoardSurfaceState extends State<BoardSurface>
    with SingleTickerProviderStateMixin {
  /// Runs only while something fades.
  late final Ticker _ticker = createTicker((_) => _fade());
  final _frame = ValueNotifier(0);
  final _finished = _FinishedPicture();

  /// The fingers and the mouse button that are down, by the place they are at.
  final _down = <int, Offset>{};
  int? _drawing;
  bool _isPinching = false;

  Size _size = Size.zero;

  /// 1 shows the whole board.
  double _zoom = 1;
  static const _mostZoom = 8.0;

  /// The place on the board in the middle of the screen.
  Offset _middle = boardSize.center(Offset.zero);

  BoardController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.live.addListener(_onLive);
  }

  @override
  void didUpdateWidget(BoardSurface old) {
    super.didUpdateWidget(old);
    if (old.controller == widget.controller) return;
    old.controller.live.removeListener(_onLive);
    _controller.live.addListener(_onLive);
  }

  @override
  void dispose() {
    _controller.live.removeListener(_onLive);
    _ticker.dispose();
    _frame.dispose();
    _finished.dispose();
    super.dispose();
  }

  void _onLive() {
    if (_controller.trails.isNotEmpty && !_ticker.isActive) _ticker.start();
  }

  void _fade() {
    if (!_controller.dropOldTrails()) _ticker.stop();
    _frame.value++;
  }

  double get _scale => _size.width / boardSize.width * _zoom;
  _Look get _look =>
      _Look(_scale, _size.center(Offset.zero) - _middle * _scale);

  Offset _toBoard(Offset place) => (place - _look.corner) / _scale;

  /// Zooms so that [place] on the screen keeps showing [spot] of the board.
  void _show(double zoom, Offset place, Offset spot) => setState(() {
    _zoom = zoom.clamp(1, _mostZoom).toDouble();
    final middle = spot + (_size.center(Offset.zero) - place) / _scale;
    // The edge of the board stays at the edge of the surface.
    final half = boardSize / 2 / _zoom;
    _middle = Offset(
      middle.dx.clamp(half.width, boardSize.width - half.width).toDouble(),
      middle.dy.clamp(half.height, boardSize.height - half.height).toDouble(),
    );
  });

  void _onDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryButton) {
      return;
    }
    _down[event.pointer] = event.localPosition;
    if (_down.length == 1) {
      _drawing = event.pointer;
      _controller.begin(_toBoard(event.localPosition));
    } else {
      // The first finger was not meant to draw.
      _drawing = null;
      _isPinching = true;
      _controller.cancel();
    }
  }

  void _onMove(PointerMoveEvent event) {
    final before = _down[event.pointer];
    if (before == null) return;
    if (_isPinching && _down.length == 2) {
      final other = _down.entries
          .firstWhere((finger) => finger.key != event.pointer)
          .value;
      final spot = _toBoard((before + other) / 2);
      final apart = max(1.0, (before - other).distance);
      final now = max(1.0, (event.localPosition - other).distance);
      _show(_zoom * now / apart, (event.localPosition + other) / 2, spot);
    } else if (event.pointer == _drawing) {
      _controller.move(_toBoard(event.localPosition));
    }
    _down[event.pointer] = event.localPosition;
  }

  void _onUp(PointerUpEvent event) {
    if (event.pointer == _drawing) {
      if (_controller.tool == BoardTool.text) {
        if (_controller.mayDraw && !_controller.isFull) {
          widget.onWrite(onBoard(_toBoard(event.localPosition)));
        }
      } else {
        _controller.end();
      }
    }
    _lift(event.pointer);
  }

  void _onCancel(PointerCancelEvent event) {
    if (event.pointer == _drawing) _controller.cancel();
    _lift(event.pointer);
  }

  void _lift(int pointer) {
    _down.remove(pointer);
    if (pointer == _drawing) _drawing = null;
    // A finger that is left over after zooming does not draw.
    if (_down.isEmpty) _isPinching = false;
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_drawing != null) return;
      final zoom = _zoom * exp(-event.scrollDelta.dy / 400);
      _show(zoom, event.localPosition, _toBoard(event.localPosition));
    });
  }

  String _describe() {
    final shapes = _controller.shapes;
    final words = [
      for (final shape in shapes)
        if (shape is BoardText) shape.words,
    ];
    return [
      switch (shapes.length) {
        0 => 'Whiteboard, empty.',
        1 => 'Whiteboard with 1 shape.',
        final many => 'Whiteboard with $many shapes.',
      },
      if (words.isNotEmpty) 'Written on it: ${words.join(', ')}',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: boardSize.aspectRatio,
    child: LayoutBuilder(
      builder: (context, constraints) {
        _size = constraints.biggest;
        final palette = context.palette;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Takes every touch, so that a list around the board does not scroll away.
            RawGestureDetector(
              gestures: {
                EagerGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      EagerGestureRecognizer
                    >(EagerGestureRecognizer.new, (_) {}),
              },
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: _onCancel,
                onPointerSignal: _onSignal,
                child: ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) => MouseRegion(
                    cursor: !_controller.mayDraw
                        ? MouseCursor.defer
                        : _controller.tool == BoardTool.text
                        ? SystemMouseCursors.text
                        : SystemMouseCursors.precise,
                    child: Semantics(
                      container: true,
                      label: _describe(),
                      child: ClipRect(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              child: CustomPaint(
                                painter: _FinishedPainter(
                                  _controller,
                                  _look,
                                  widget.background,
                                  _finished,
                                  MediaQuery.devicePixelRatioOf(context),
                                ),
                              ),
                            ),
                            RepaintBoundary(
                              child: CustomPaint(
                                painter: _LivePainter(
                                  _controller,
                                  _look,
                                  widget.nameOf,
                                  Listenable.merge([_controller.live, _frame]),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (_zoom > 1)
              Positioned(
                right: 8,
                bottom: 8,
                child: IconButton(
                  tooltip: 'Show the whole board',
                  style: IconButton.styleFrom(
                    backgroundColor: palette.panel,
                    foregroundColor: palette.text,
                  ),
                  onPressed: () => _show(1, Offset.zero, Offset.zero),
                  icon: const Icon(Icons.zoom_out_map),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// Which part of the board shows: its size on the screen, and where its corner is.
@immutable
class _Look {
  const _Look(this.scale, this.corner);

  final double scale;
  final Offset corner;

  void applyTo(Canvas canvas) => canvas
    ..translate(corner.dx, corner.dy)
    ..scale(scale);

  @override
  bool operator ==(Object other) =>
      other is _Look && other.scale == scale && other.corner == corner;

  @override
  int get hashCode => Object.hash(scale, corner);
}

class _FinishedPainter extends CustomPainter {
  _FinishedPainter(
    this.controller,
    this.look,
    this.background,
    this.picture,
    this.pixelRatio,
  ) : super(repaint: controller);

  final BoardController controller;
  final _Look look;
  final ui.Image? background;
  final _FinishedPicture picture;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) => picture.paint(
    canvas,
    controller.shapes.toList(),
    (look: look, background: background, size: size, pixelRatio: pixelRatio),
  );

  @override
  bool shouldRepaint(_FinishedPainter old) =>
      old.controller != controller ||
      old.look != look ||
      old.background != background ||
      old.pixelRatio != pixelRatio;
}

typedef _Setup = ({
  _Look look,
  ui.Image? background,
  Size size,
  double pixelRatio,
});

/// Keeps what is finished as one picture. Otherwise the graphics card would draw every shape
/// again for each step of a stroke, and a new shape would cost as much as all others.
class _FinishedPicture {
  ui.Image? _image;
  _Setup? _setup;
  List<BoardShape> _drawn = const [];

  void paint(Canvas canvas, List<BoardShape> shapes, _Setup setup) {
    final (:look, :background, :size, :pixelRatio) = setup;
    final width = (size.width * pixelRatio).ceil();
    final height = (size.height * pixelRatio).ceil();
    if (width == 0 || height == 0) return;
    final before = _image;
    final goesOn = before != null && _setup == setup && _startsWith(shapes);
    if (!goesOn || shapes.length != _drawn.length) {
      final recorder = ui.PictureRecorder();
      final all = Canvas(recorder);
      if (goesOn) all.drawImage(before, Offset.zero, Paint());
      all.scale(pixelRatio);
      look.applyTo(all);
      if (goesOn) {
        all.clipRect(Offset.zero & boardSize);
        for (final shape in shapes.skip(_drawn.length)) {
          shape.paint(all);
        }
      } else {
        paintBoard(all, shapes, background: background);
      }
      final picture = recorder.endRecording();
      _image = picture.toImageSync(width, height);
      picture.dispose();
      before?.dispose();
      _setup = setup;
      _drawn = shapes;
    }
    canvas
      ..save()
      ..scale(1 / pixelRatio)
      ..drawImage(_image!, Offset.zero, Paint())
      ..restore();
  }

  /// Whether nothing went away, so that only new shapes are missing.
  bool _startsWith(List<BoardShape> shapes) {
    if (shapes.length < _drawn.length) return false;
    for (var i = 0; i < _drawn.length; i++) {
      if (!identical(shapes[i], _drawn[i])) return false;
    }
    return true;
  }

  void dispose() => _image?.dispose();
}

/// What people draw and point at right now.
class _LivePainter extends CustomPainter {
  _LivePainter(this.controller, this.look, this.nameOf, Listenable news)
    : super(repaint: news);

  final BoardController controller;
  final _Look look;
  final String Function(String author) nameOf;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    look.applyTo(canvas);
    canvas.clipRect(Offset.zero & boardSize);
    for (final draft in controller.drafts.values) {
      draft.paint(canvas);
    }
    canvas.restore();
    for (final MapEntry(key: author, value: draft)
        in controller.drafts.entries) {
      final place = switch (draft) {
        BoardStroke(:final points) => points.last,
        BoardFigure(:final to) => to,
        BoardText(:final place) => place,
      };
      if (author != controller.me) {
        _name(canvas, size, author, _onScreen(place), 1);
      }
    }
    controller.trails.forEach((author, trail) {
      _trail(canvas, size, author, trail);
    });
  }

  Offset _onScreen(Offset place) => place * look.scale + look.corner;

  static const _pointerColour = Color(0xFFFF4D6D);

  /// The same size on every screen, however far someone zoomed in.
  void _trail(Canvas canvas, Size size, String author, List<PointedAt> trail) {
    for (var i = 1; i < trail.length; i++) {
      final strength = controller.strengthOf(trail[i]);
      canvas.drawLine(
        _onScreen(trail[i - 1].place),
        _onScreen(trail[i].place),
        Paint()
          ..color = _pointerColour
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 6 * strength,
      );
    }
    final last = trail.last, strength = controller.strengthOf(last);
    final place = _onScreen(last.place);
    canvas
      ..drawCircle(
        place,
        7,
        Paint()..color = Colors.white.withValues(alpha: strength),
      )
      ..drawCircle(
        place,
        5,
        Paint()..color = _pointerColour.withValues(alpha: strength),
      );
    if (author != controller.me) _name(canvas, size, author, place, strength);
  }

  void _name(
    Canvas canvas,
    Size size,
    String author,
    Offset place,
    double strength,
  ) {
    if (!(Offset.zero & size).contains(place)) return;
    final text = TextPainter(
      text: TextSpan(
        text: nameOf(author),
        style: TextStyle(
          fontFamily: Palette.textFont,
          fontSize: 13,
          color: Colors.white.withValues(alpha: strength),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: min(160, size.width));
    // Beside the place, and inside the board.
    final corner = Offset(
      min(place.dx + 14, size.width - text.width - 6),
      min(place.dy + 10, size.height - text.height - 4),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (corner & text.size).inflate(4),
        const Radius.circular(4),
      ),
      Paint()..color = Colors.black.withValues(alpha: 0.75 * strength),
    );
    text
      ..paint(canvas, corner)
      ..dispose();
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.controller != controller || old.look != look;
}
