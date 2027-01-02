import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../screens/parts.dart';
import '../streamer_mode/streamer_mode.dart';
import '../theme/palette.dart';
import 'board.dart';
import 'board_controller.dart';
import 'safe_words.dart';

/// The board itself, to draw on with a mouse, a pen or a finger. It fills the space it gets.
/// Two fingers, or the wheel of a mouse, zoom in on a part of the board.
class BoardSurface extends StatefulWidget {
  const BoardSurface({
    super.key,
    required this.controller,
    required this.nameOf,
    this.label = 'Whiteboard',
    this.movesView = false,
    this.onPress,
    this.background,
    this.hasGrid = false,
  });

  final BoardController controller;

  /// The name of an account, to show beside what they point at or draw.
  final String Function(String author) nameOf;

  /// What a screen reader calls the board.
  final String label;

  /// Whether the pointer moves the view for now, whatever the tool is.
  final bool movesView;

  /// The person pressed the board, or is done with writing on it.
  final VoidCallback? onPress;
  final ui.Image? background;

  /// Whether squares show behind what is drawn.
  final bool hasGrid;

  @override
  State<BoardSurface> createState() => _BoardSurfaceState();
}

/// What a finger or the mouse does while it is down.
enum _Use { draw, write, moveView }

class _BoardSurfaceState extends State<BoardSurface>
    with SingleTickerProviderStateMixin {
  /// Runs only while something fades.
  late final Ticker _ticker = createTicker((_) => _fade());
  final _frame = ValueNotifier(0);
  final _finished = _FinishedPicture();

  /// Hides what may not be on a stream.
  StreamerMode? _streamer;
  final _safe = SafeWords();
  BoardShape _shownAs(BoardShape shape) => _safe.of(shape, _streamer);

  /// The fingers and the mouse button that are down, by the place they are at.
  final _down = <int, Offset>{};
  int? _first;
  _Use? _use;

  /// Someone who draws with a pen moves the board with a finger.
  bool _hasPen = false;

  Size _size = Size.zero;

  /// Runs while the board moves or changes its size. Until then, its picture only moves too.
  Timer? _rests;
  static const _rest = Duration(milliseconds: 150);

  /// 1 shows the whole board.
  double _zoom = 1;
  static const _mostZoom = 8.0;

  /// How large the board was when the fingers touched the touchpad.
  double _padZoom = 1;

  /// The place on the board in the middle of the screen.
  Offset _middle = boardSize.center(Offset.zero);

  /// Where the person writes, and the words that they change, if any.
  ({Offset place, BoardText? old})? _writing;
  final _words = TextEditingController();
  final _field = FocusNode(debugLabel: 'Words on the whiteboard');

  BoardController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.live.addListener(_onLive);
    _field.addListener(_onField);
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
    _rests?.cancel();
    _ticker.dispose();
    _frame.dispose();
    _finished.dispose();
    _words.dispose();
    _field.dispose();
    super.dispose();
  }

  void _onLive() {
    final isBusy =
        _controller.trails.isNotEmpty ||
        _controller.seen.isNotEmpty ||
        _controller.denied != null;
    if (isBusy && !_ticker.isActive) _ticker.start();
  }

  void _fade() {
    if (!_controller.dropOld()) _ticker.stop();
    _frame.value++;
  }

  void _startMoving() {
    _rests?.cancel();
    _rests = Timer(_rest, () => setState(() => _rests = null));
  }

  double get _scale =>
      min(_size.width / boardSize.width, _size.height / boardSize.height) *
      _zoom;
  _Look get _look =>
      _Look(_scale, _size.center(Offset.zero) - _middle * _scale);

  Offset _toBoard(Offset place) => (place - _look.corner) / _scale;

  /// Zooms so that [place] on the screen keeps showing [spot] of the board.
  void _show(double zoom, Offset place, Offset spot) => setState(() {
    _startMoving();
    _zoom = zoom.clamp(1, _mostZoom).toDouble();
    final middle = spot + (_size.center(Offset.zero) - place) / _scale;
    // Nobody can lose the board: its edge goes no further than that of the screen.
    double within(double at, double board, double screen) {
      final half = screen / _scale / 2;
      return half * 2 >= board ? board / 2 : at.clamp(half, board - half);
    }

    _middle = Offset(
      within(middle.dx, boardSize.width, _size.width),
      within(middle.dy, boardSize.height, _size.height),
    );
  });

  _Use _useOf(PointerDownEvent event) {
    if (widget.movesView ||
        !_controller.canUse(_controller.tool) ||
        _controller.tool == BoardTool.move ||
        _hasPen && event.kind == PointerDeviceKind.touch) {
      return _Use.moveView;
    }
    return _controller.tool == BoardTool.text ? _Use.write : _Use.draw;
  }

  void _onDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons != kPrimaryButton) {
      return;
    }
    // This press only finishes the words. If they can't go on the board now, they wait in
    // their field, and the other tools work.
    if (_writing != null &&
        (_finishWords() || _controller.tool == BoardTool.text)) {
      return;
    }
    widget.onPress?.call();
    if (event.kind == PointerDeviceKind.stylus) _hasPen = true;
    _down[event.pointer] = event.localPosition;
    if (_down.length == 1) {
      _first = event.pointer;
      _use = _useOf(event);
      if (_use == _Use.draw) _controller.begin(_toBoard(event.localPosition));
    } else {
      // The first finger was not meant to draw.
      if (_use == _Use.draw) _controller.cancel();
      _use = _Use.moveView;
    }
  }

  void _onMove(PointerMoveEvent event) {
    final before = _down[event.pointer];
    if (before == null) return;
    final now = event.localPosition;
    if (_use == _Use.moveView && _down.length == 1) {
      _show(_zoom, now, _toBoard(before));
    } else if (_use == _Use.moveView && _down.length == 2) {
      final other = _down.entries
          .firstWhere((finger) => finger.key != event.pointer)
          .value;
      final spot = _toBoard((before + other) / 2);
      final apart = max(1.0, (before - other).distance);
      final wider = max(1.0, (now - other).distance) / apart;
      _show(_zoom * wider, (now + other) / 2, spot);
    } else if (_use == _Use.draw && event.pointer == _first) {
      _controller.move(
        _toBoard(now),
        isEven: HardwareKeyboard.instance.isShiftPressed,
      );
    }
    _down[event.pointer] = now;
  }

  void _onUp(PointerUpEvent event) {
    if (_down.remove(event.pointer) == null) return;
    if (event.pointer != _first) return;
    if (_use == _Use.draw) _controller.end();
    if (_use == _Use.write) _startWords(_toBoard(event.localPosition));
    // A finger that is left over after zooming only moves the board.
    _use = _Use.moveView;
  }

  void _onCancel(PointerCancelEvent event) {
    _down.remove(event.pointer);
    if (event.pointer == _first && _use == _Use.draw) _controller.cancel();
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_down.isNotEmpty) return;
      final zoom = _zoom * exp(-event.scrollDelta.dy / 400);
      _show(zoom, event.localPosition, _toBoard(event.localPosition));
    });
  }

  /// Two fingers on the touchpad of a laptop.
  void _onPad(PointerPanZoomUpdateEvent event) {
    if (_down.isNotEmpty) return;
    final place = event.localPosition + event.localPan;
    final spot = _toBoard(place - event.localPanDelta);
    _show(_padZoom * event.scale, place, spot);
  }

  void _startWords(Offset place) {
    final old = _controller.ownTextAt(place);
    if (old == null && _controller.isFull) return;
    // The letters stand around the place, and not below it.
    final letters = _controller.width.text;
    final top = min(
      place.dy - letters * 0.6,
      boardSize.height - letters * 1.25,
    );
    setState(() {
      _writing = (
        place: old?.place ?? onBoard(Offset(place.dx, top)),
        old: old,
      );
      _words.text = old?.words ?? '';
    });
    _controller.rewritten = old;
    _field.requestFocus();
  }

  void _onField() {
    if (!_field.hasFocus) _finishWords();
  }

  /// Answers whether nothing waits to be written any more.
  bool _finishWords({bool keeps = true}) {
    final writing = _writing;
    if (writing == null || !mounted) return true;
    if (keeps &&
        !_controller.write(writing.place, _words.text, old: writing.old)) {
      return false;
    }
    setState(() => _writing = null);
    _controller.rewritten = null;
    // Back to the board, so that its keys work again.
    if (_field.hasFocus) {
      _field.unfocus();
      widget.onPress?.call();
    }
    return true;
  }

  Widget _wordsField(BuildContext context) {
    final (:place, :old) = _writing!;
    final corner = place * _scale + _look.corner;
    final size = (old?.width ?? _controller.width).text * _scale;
    final left = corner.dx.clamp(0, max(0, _size.width - 160)).toDouble();
    return Positioned(
      left: left,
      top: corner.dy.clamp(0, max(0, _size.height - size * 1.25)).toDouble(),
      width: _size.width - left,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _finishWords(keeps: false),
        },
        child: Semantics(
          label: 'Words on the board',
          child: TextField(
            controller: _words,
            focusNode: _field,
            inputFormatters: [
              TextInputFormatter.withFunction((_, now) {
                final words = cutWords(now.text);
                return words == now.text
                    ? now
                    : TextEditingValue(
                        text: words,
                        selection: TextSelection.collapsed(
                          offset: words.length,
                        ),
                      );
              }),
            ],
            onSubmitted: (_) => _finishWords(),
            cursorColor: Colors.white,
            style: BoardText.styleOf(
              // Small letters on a phone are hard to write.
              max(12, size) / MediaQuery.textScalerOf(context).scale(1),
            ).copyWith(color: (old?.colour ?? _controller.colour).colour),
            decoration: const InputDecoration(
              isCollapsed: true,
              filled: true,
              fillColor: Color(0x9910191B),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
      ),
    );
  }

  String _describe() {
    final shapes = _controller.shapes;
    final words = [
      for (final shape in shapes)
        if (_shownAs(shape) case BoardText(:final words)) words,
    ];
    // There are few people and thousands of shapes, and finding a name takes long.
    final authors = {for (final shape in shapes) shape.author};
    final people = {for (final author in authors) widget.nameOf(author)};
    return [
      '${widget.label}.',
      if (shapes.isEmpty) 'Empty.' else 'Drawn by ${people.join(', ')}.',
      if (words.isNotEmpty) 'Written on it: ${words.join(', ')}',
    ].join(' ');
  }

  MouseCursor get _cursor {
    if (widget.movesView ||
        !_controller.canUse(_controller.tool) ||
        _controller.tool == BoardTool.move) {
      return SystemMouseCursors.grab;
    }
    return _controller.tool == BoardTool.text
        ? SystemMouseCursors.text
        : SystemMouseCursors.precise;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _streamer = StreamerScope.maybeOf(context);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (!_size.isEmpty && _size != constraints.biggest) _startMoving();
      _size = constraints.biggest;
      final palette = context.palette;
      return ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Takes every touch, so that a list around the board does not scroll away.
            RawGestureDetector(
              gestures: {
                _TakesAll: GestureRecognizerFactoryWithHandlers<_TakesAll>(
                  _TakesAll.new,
                  (_) {},
                ),
              },
              child: Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: _onDown,
                onPointerMove: _onMove,
                onPointerUp: _onUp,
                onPointerCancel: _onCancel,
                onPointerSignal: _onSignal,
                onPointerPanZoomStart: (_) => _padZoom = _zoom,
                onPointerPanZoomUpdate: _onPad,
                child: ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) => MouseRegion(
                    cursor: _cursor,
                    child: Semantics(
                      container: true,
                      label: _describe(),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          RepaintBoundary(
                            child: CustomPaint(
                              painter: _FinishedPainter(
                                _controller,
                                _look,
                                widget.background,
                                widget.hasGrid,
                                _finished,
                                MediaQuery.devicePixelRatioOf(context),
                                isMoving: _rests != null,
                                shownAs: _shownAs,
                                isSafe: _streamer?.hidesDetails ?? false,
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
                                shownAs: _shownAs,
                                isSafe: _streamer?.hidesDetails ?? false,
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
            if (_writing != null) _wordsField(context),
            if (_zoom > 1)
              Positioned(
                right: 8,
                top: 8,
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
        ),
      );
    },
  );
}

/// Takes touches, and what fingers do on a touchpad, before a list around the board can.
class _TakesAll extends EagerGestureRecognizer {
  @override
  void addAllowedPointerPanZoom(PointerPanZoomStartEvent event) {
    super.addAllowedPointerPanZoom(event);
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    stopTrackingPointer(event.pointer);
  }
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
    this.hasGrid,
    this.picture,
    this.pixelRatio, {
    required this.isMoving,
    required this.shownAs,
    required this.isSafe,
  }) : super(repaint: controller);

  final BoardController controller;
  final _Look look;
  final ui.Image? background;
  final bool hasGrid;
  final _FinishedPicture picture;
  final double pixelRatio;
  final bool isMoving;
  final BoardShape Function(BoardShape) shownAs;

  /// Whether [shownAs] hides something now.
  final bool isSafe;

  @override
  void paint(Canvas canvas, Size size) =>
      picture.paint(canvas, controller.shapes.map(shownAs).toList(), (
        look: look,
        background: background,
        hasGrid: hasGrid,
        size: size,
        pixelRatio: pixelRatio,
      ), isMoving: isMoving);

  @override
  bool shouldRepaint(_FinishedPainter old) =>
      old.controller != controller ||
      old.look != look ||
      old.background != background ||
      old.hasGrid != hasGrid ||
      old.pixelRatio != pixelRatio ||
      old.isMoving != isMoving ||
      old.isSafe != isSafe;
}

typedef _Setup = ({
  _Look look,
  ui.Image? background,
  bool hasGrid,
  Size size,
  double pixelRatio,
});

/// Keeps what is finished as one picture. Otherwise the graphics card would draw every shape
/// again for each step of a stroke, and a new shape would cost as much as all others.
///
/// While the board moves, the picture only moves along, a little blurred. Drawing thousands of
/// shapes again for each step would take too long.
class _FinishedPicture {
  var _sharp = _Layer();

  /// The whole board, from before the person zoomed in, for what [_sharp] doesn't reach.
  _Layer? _whole;

  void paint(
    Canvas canvas,
    List<BoardShape> shapes,
    _Setup setup, {
    required bool isMoving,
  }) {
    if (setup.size.isEmpty) return;
    if (isMoving && _sharp.hasPicture) {
      for (final layer in [?_whole, _sharp]) {
        layer
          ..goOn(shapes, setup)
          ..paint(canvas, setup.look);
      }
      return;
    }
    if (setup.showsAll) {
      _whole?.dispose();
      _whole = null;
    } else if (_sharp.showsAll) {
      _whole?.dispose();
      _whole = _sharp;
      _sharp = _Layer();
    }
    _sharp
      ..update(shapes, setup)
      ..paint(canvas, setup.look);
  }

  void dispose() {
    _sharp.dispose();
    _whole?.dispose();
  }
}

extension on _Setup {
  /// Whether no part of the board is outside of the picture.
  bool get showsAll {
    final board = look.corner & boardSize * look.scale;
    return (Offset.zero & size).inflate(1).expandToInclude(board) ==
        (Offset.zero & size).inflate(1);
  }
}

/// A picture of the board as it looked with one [_Setup].
class _Layer {
  ui.Image? _image;
  _Setup? _setup;
  List<BoardShape> _drawn = const [];

  bool get hasPicture => _image != null;
  bool get showsAll => _setup?.showsAll ?? false;

  /// Brings it up to date, in the place and the size that it has.
  void goOn(List<BoardShape> shapes, _Setup now) {
    final (:look, background: _, hasGrid: _, :size, :pixelRatio) = _setup!;
    update(shapes, (
      look: look,
      background: now.background,
      hasGrid: now.hasGrid,
      size: size,
      pixelRatio: pixelRatio,
    ));
  }

  void update(List<BoardShape> shapes, _Setup setup) {
    final (:look, :background, :hasGrid, :size, :pixelRatio) = setup;
    final before = _setup == setup ? _image : null;
    final changed = before == null ? null : _changedFrom(_drawn, shapes);
    _drawn = shapes;
    if (changed != null && changed.isEmpty) return;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (before != null) canvas.drawImage(before, Offset.zero, Paint());
    final here = changed == null ? null : _pixelsOf(changed, look, pixelRatio);
    if (here != null) {
      canvas
        ..clipRect(here, doAntiAlias: false)
        ..drawRect(here, Paint()..blendMode = BlendMode.clear);
    }
    canvas.scale(pixelRatio);
    look.applyTo(canvas);
    paintBoard(
      canvas,
      here == null
          ? shapes
          : shapes.where(
              (shape) =>
                  _pixelsOf(shape.bounds, look, pixelRatio).overlaps(here),
            ),
      background: background,
      hasGrid: hasGrid,
    );
    final picture = recorder.endRecording();
    _image = picture.toImageSync(
      (size.width * pixelRatio).ceil(),
      (size.height * pixelRatio).ceil(),
    );
    picture.dispose();
    before?.dispose();
    _setup = setup;
  }

  /// Whole pixels, so that nothing shows where a part was drawn again.
  static Rect _pixelsOf(Rect part, _Look look, double pixelRatio) {
    final scale = look.scale * pixelRatio;
    final corner = part.topLeft * scale + look.corner * pixelRatio;
    final pixels = (corner & part.size * scale).inflate(1);
    return Rect.fromLTRB(
      pixels.left.floorToDouble(),
      pixels.top.floorToDouble(),
      pixels.right.ceilToDouble(),
      pixels.bottom.ceilToDouble(),
    );
  }

  /// The part of the board where something came or went. Empty if it is the same, and null if
  /// all of it has to be drawn again.
  static Rect? _changedFrom(List<BoardShape> before, List<BoardShape> now) {
    final old = Set<BoardShape>.identity()..addAll(before);
    final all = Set<BoardShape>.identity()..addAll(now);
    final stayed = before.where(all.contains).iterator;
    var changed = Rect.zero;
    void add(BoardShape shape) => changed = changed.isEmpty
        ? shape.bounds
        : changed.expandToInclude(shape.bounds);
    for (final shape in now) {
      if (!old.contains(shape)) {
        add(shape);
      } else if (!stayed.moveNext() || !identical(stayed.current, shape)) {
        // They cover each other in another order.
        return null;
      }
    }
    before.where((shape) => !all.contains(shape)).forEach(add);
    return changed;
  }

  void paint(Canvas canvas, _Look look) {
    final (look: own, background: _, hasGrid: _, size: _, :pixelRatio) =
        _setup!;
    final scale = look.scale / own.scale;
    final corner = look.corner - own.corner * scale;
    canvas
      ..save()
      ..translate(corner.dx, corner.dy)
      ..scale(scale / pixelRatio)
      ..drawImage(
        _image!,
        Offset.zero,
        Paint()
          ..filterQuality = scale == 1
              ? FilterQuality.none
              : FilterQuality.medium,
      )
      ..restore();
  }

  void dispose() => _image?.dispose();
}

/// What people draw and point at right now.
class _LivePainter extends CustomPainter {
  _LivePainter(
    this.controller,
    this.look,
    this.nameOf,
    Listenable news, {
    required this.shownAs,
    required this.isSafe,
  }) : super(repaint: news);

  final BoardController controller;
  final _Look look;
  final String Function(String author) nameOf;
  final BoardShape Function(BoardShape) shownAs;
  final bool isSafe;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    look.applyTo(canvas);
    canvas.clipRect(Offset.zero & boardSize);
    for (final draft in controller.drafts.values) {
      shownAs(draft).paint(canvas);
    }
    canvas.restore();
    controller.trails.forEach((author, trail) => _trail(canvas, author, trail));
    controller.seen.forEach((author, seen) {
      final place = _onScreen(seen.place), colour = Avatar.colourOf(author);
      _cursor(canvas, place, colour);
      _tag(canvas, size, nameOf(author), place, colour);
    });
    if (controller.denied case (:final author, :final at)) {
      final words = '${nameOf(author)} drew this';
      _tag(canvas, size, words, _onScreen(at.place), Avatar.colourOf(author));
    }
  }

  Offset _onScreen(Offset place) => place * look.scale + look.corner;

  /// As wide on every screen, however far someone zoomed in.
  void _trail(Canvas canvas, String author, List<PointedAt> trail) {
    final paint = Paint()
      ..color = Avatar.colourOf(author)
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < trail.length; i++) {
      canvas.drawLine(
        _onScreen(trail[i - 1].place),
        _onScreen(trail[i].place),
        paint..strokeWidth = 7 * controller.strengthOf(trail[i]),
      );
    }
    if (author == controller.me) {
      final last = trail.last;
      canvas.drawCircle(
        _onScreen(last.place),
        6 * controller.strengthOf(last),
        paint,
      );
    }
  }

  /// The arrow of a mouse, with its tip at [tip].
  void _cursor(Canvas canvas, Offset tip, Color colour) {
    final arrow =
        (Path()
              ..lineTo(5, 18)
              ..lineTo(9, 10)
              ..lineTo(18, 7)
              ..close())
            .shift(tip);
    canvas
      ..drawPath(arrow, Paint()..color = colour)
      ..drawPath(
        arrow,
        Paint()
          ..color = boardColour
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 1.5,
      );
  }

  void _tag(
    Canvas canvas,
    Size size,
    String words,
    Offset place,
    Color colour,
  ) {
    if (!(Offset.zero & size).contains(place)) return;
    final text = TextPainter(
      text: TextSpan(
        text: words,
        style: TextStyle(
          fontFamily: Palette.textFont,
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: Palette.inkOn(colour),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: min(200, size.width));
    // Beside the place, and inside the board.
    final corner = Offset(
      max(0, min(place.dx + 20, size.width - text.width - 10)),
      max(0, min(place.dy + 18, size.height - text.height - 4)),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 2,
        ).inflateRect(corner & text.size),
        const Radius.circular(5),
      ),
      Paint()..color = colour,
    );
    text
      ..paint(canvas, corner)
      ..dispose();
  }

  @override
  bool shouldRepaint(_LivePainter old) =>
      old.controller != controller || old.look != look || old.isSafe != isSafe;
}
