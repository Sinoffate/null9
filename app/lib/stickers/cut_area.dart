import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/palette.dart';
import 'sticker_plan.dart';

/// Which part of a picture becomes a sticker, while someone chooses it.
class CutChoice extends ChangeNotifier {
  CutChoice(this.picture) : _middle = picture.center(Offset.zero);

  /// The size of the picture. Places are in its own pixels.
  final Size picture;

  static const mostZoom = 5.0;

  StickerShape _shape = StickerShape.asItIs;
  double _zoom = 1;

  /// The place in the picture that is in the middle of the area.
  Offset _middle;
  Size _area = const Size(430, 300);

  /// The line so far, and how many corners it had before each step, to take them back.
  final List<Offset> _line = [];
  final List<int> _steps = [];
  bool _isClosed = false;

  /// What the arrow keys move. Null while nobody uses them.
  Offset? _point;

  StickerShape get shape => _shape;
  set shape(StickerShape shape) {
    _shape = shape;
    notifyListeners();
  }

  double get zoom => _zoom;
  set zoom(double zoom) => zoomAt(zoom, _area.center(Offset.zero));

  List<Offset> get line => List.unmodifiable(_line);
  bool get hasLine => _line.isNotEmpty;

  /// Whether the line came back to its start.
  bool get isClosed => _isClosed;

  /// Whether there is something to make a sticker from.
  bool get isReady => _shape != StickerShape.cut || _isClosed;

  /// How many pixels of the screen one of the picture takes.
  double get scale =>
      min(_area.width / picture.width, _area.height / picture.height) * _zoom;

  Offset toPicture(Offset onScreen) =>
      _middle + (onScreen - _area.center(Offset.zero)) / scale;

  Offset toScreen(Offset inPicture) =>
      (inPicture - _middle) * scale + _area.center(Offset.zero);

  Rect get _whole => Offset.zero & picture;

  /// The part of the picture that can be seen now.
  Rect get seen => Rect.fromPoints(
    toPicture(Offset.zero),
    toPicture(_area.bottomRight(Offset.zero)),
  ).intersect(_whole);

  Rect get kept {
    switch (_shape) {
      case StickerShape.asItIs:
        return seen;
      case StickerShape.round:
        return Alignment.center.inscribe(Size.square(seen.shortestSide), seen);
      case StickerShape.cut:
        if (_line.isEmpty) return Rect.zero;
        var all = _line.first & Size.zero;
        for (final corner in _line) {
          all = all.expandToInclude(corner & Size.zero);
        }
        return all;
    }
  }

  StickerPlan plan({required bool hasOutline, required String words}) =>
      StickerPlan(
        shape: _shape,
        kept: kept,
        line: line,
        hasOutline: hasOutline,
        words: words,
      );

  /// Called while the area is being laid out, so it tells nobody.
  // ignore: use_setters_to_change_properties
  void hasArea(Size area) => _area = area;

  void move(Offset onScreen) {
    _middle -= onScreen / scale;
    _stay();
    notifyListeners();
  }

  /// Zooms so that what is at [focus] stays there.
  void zoomAt(double zoom, Offset focus) {
    final before = toPicture(focus);
    _zoom = zoom.clamp(1, mostZoom);
    _middle += before - toPicture(focus);
    _stay();
    notifyListeners();
  }

  /// Keeps the picture in the area.
  void _stay() {
    double within(double at, double half, double all) =>
        half * 2 >= all ? all / 2 : at.clamp(half, all - half);
    final half = _area.center(Offset.zero) / scale;
    _middle = Offset(
      within(_middle.dx, half.dx, picture.width),
      within(_middle.dy, half.dy, picture.height),
    );
  }

  Offset _inPicture(Offset onScreen) {
    final place = toPicture(onScreen);
    return Offset(
      place.dx.clamp(0, picture.width),
      place.dy.clamp(0, picture.height),
    );
  }

  /// How close to its start the line closes, on the screen.
  static const _close = 12.0;

  /// The line has to be this long before, or it would close at once.
  static const _shortest = 60.0;

  double get _length {
    var length = 0.0;
    for (var i = 1; i < _line.length; i++) {
      length += (_line[i] - _line[i - 1]).distance;
    }
    return length * scale;
  }

  bool _isAtStart(Offset onScreen, double close) =>
      _line.length > 2 &&
      (toScreen(_line.first) - onScreen).distance <= close &&
      _length >= _shortest;

  /// Starts to draw at a place on the screen, or goes on from where the line ended.
  void startDrawing(Offset onScreen) {
    if (_isClosed) _clear();
    _point = null;
    _steps.add(_line.length);
    _line.add(_inPicture(onScreen));
    notifyListeners();
  }

  void draw(Offset onScreen) {
    if (_isClosed || _steps.isEmpty) return;
    if ((toScreen(_line.last) - onScreen).distance < 2) return;
    if (_isAtStart(onScreen, _close)) {
      _isClosed = true;
    } else {
      _line.add(_inPicture(onScreen));
    }
    notifyListeners();
  }

  /// A hand that lets go near the start meant to reach it.
  void endDrawing(Offset onScreen) {
    if (_isClosed || _steps.isEmpty) return;
    if (_isAtStart(onScreen, _close * 2)) _isClosed = true;
    notifyListeners();
  }

  /// Takes the last corner or stroke back.
  void takeBack() {
    if (_isClosed) {
      _isClosed = false;
    } else if (_steps.isNotEmpty) {
      _line.removeRange(_steps.removeLast(), _line.length);
    }
    notifyListeners();
  }

  void startAgain() {
    _clear();
    notifyListeners();
  }

  void _clear() {
    _line.clear();
    _steps.clear();
    _isClosed = false;
  }

  /// Where the arrow keys are, on the screen.
  Offset? get point => switch (_point) {
    final point? => toScreen(point),
    null => null,
  };

  void showPoint() {
    _point ??= _line.lastOrNull ?? _middle;
    notifyListeners();
  }

  void hidePoint() {
    _point = null;
    notifyListeners();
  }

  void movePoint(Offset onScreen) {
    final now = _point = _inPicture(
      (point ?? _area.center(Offset.zero)) + onScreen,
    );
    // The picture follows a point that would leave the area.
    final at = toScreen(now);
    const edge = 16.0;
    final inside = Offset(
      at.dx.clamp(edge, max(edge, _area.width - edge)),
      at.dy.clamp(edge, max(edge, _area.height - edge)),
    );
    if (at != inside) move(inside - at);
    notifyListeners();
  }

  /// Sets a corner where the arrow keys are, or closes the line there.
  void setCorner() {
    final point = this.point;
    if (point == null) return showPoint();
    if (_isClosed) _clear();
    if (_isAtStart(point, _close)) {
      _isClosed = true;
    } else {
      _steps.add(_line.length);
      _line.add(_point!);
    }
    notifyListeners();
  }

  /// For a screen reader.
  String get inWords => switch (_shape) {
    StickerShape.asItIs => 'Everything that can be seen stays',
    StickerShape.round => 'A circle in the middle stays',
    StickerShape.cut when _isClosed => 'The line is closed',
    StickerShape.cut => switch (_steps.length) {
      0 => 'No corner yet',
      1 => '1 corner',
      final count => '$count corners',
    },
  };
}

/// The picture, where someone moves, zooms and cuts it.
class CutArea extends StatefulWidget {
  const CutArea({super.key, required this.choice, required this.picture});

  final CutChoice choice;
  final ui.Image picture;

  @override
  State<CutArea> createState() => _CutAreaState();
}

class _CutAreaState extends State<CutArea> {
  final _focus = FocusNode();
  Offset _last = Offset.zero;
  int _hands = 0;
  double _zoomBefore = 1;
  bool _isDrawing = false;

  CutChoice get _choice => widget.choice;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _onFocus() {
    final isTouch =
        FocusManager.instance.highlightMode == FocusHighlightMode.touch;
    if (_focus.hasFocus && !isTouch && _choice.shape == StickerShape.cut) {
      _choice.showPoint();
    } else {
      _choice.hidePoint();
    }
    setState(() {});
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final step = HardwareKeyboard.instance.isShiftPressed ? 24.0 : 4.0;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    final cuts = _choice.shape == StickerShape.cut;
    if (by != null) {
      cuts ? _choice.movePoint(by) : _choice.move(-by);
      return KeyEventResult.handled;
    }
    if (!cuts) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.enter ||
          LogicalKeyboardKey.numpadEnter ||
          LogicalKeyboardKey.space:
        if (event is KeyDownEvent) _choice.setCorner();
      case LogicalKeyboardKey.backspace:
        _choice.takeBack();
      case _:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _onStart(ScaleStartDetails details) {
    _zoomBefore = _choice.zoom;
    _isDrawing =
        details.pointerCount == 1 &&
        _choice.shape == StickerShape.cut &&
        !HardwareKeyboard.instance.isShiftPressed;
    if (_isDrawing) _choice.startDrawing(details.localFocalPoint);
  }

  void _onUpdate(ScaleUpdateDetails details) {
    if (_isDrawing) return _choice.draw(details.localFocalPoint);
    _choice.move(details.focalPointDelta);
    if (details.scale != 1) {
      _choice.zoomAt(_zoomBefore * details.scale, details.localFocalPoint);
    }
  }

  void _onEnd(ScaleEndDetails _) {
    if (_isDrawing) _choice.endDrawing(_last);
    _isDrawing = false;
  }

  void _onDown(PointerDownEvent event) {
    _hands++;
    // A second finger moves and zooms, so the first one did not mean to draw.
    if (_hands > 1 && _isDrawing) {
      _isDrawing = false;
      _choice.takeBack();
    }
    _last = event.localPosition;
    // After a text field that had the focus gave it up because of this press.
    scheduleMicrotask(_focus.requestFocus);
  }

  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    // Otherwise the window around it would scroll.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _choice.zoomAt(
        _choice.zoom * exp(-event.scrollDelta.dy / 400),
        event.localPosition,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: _choice,
      builder: (context, child) => Semantics(
        container: true,
        label: 'The picture',
        value: _choice.inWords,
        hint: _choice.shape == StickerShape.cut
            ? 'The arrow keys move the point, Enter sets a corner, and Backspace takes '
                  'the last one back'
            : 'The arrow keys move the picture',
        child: child,
      ),
      child: Focus(
        focusNode: _focus,
        onKeyEvent: _onKey,
        child: Listener(
          onPointerDown: _onDown,
          onPointerUp: (_) => _hands--,
          onPointerCancel: (_) => _hands--,
          onPointerMove: (event) => _last = event.localPosition,
          onPointerSignal: _onWheel,
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            gestures: {
              _EagerScale: GestureRecognizerFactoryWithHandlers<_EagerScale>(
                _EagerScale.new,
                (recognizer) => recognizer
                  ..onStart = _onStart
                  ..onUpdate = _onUpdate
                  ..onEnd = _onEnd,
              ),
            },
            child: Container(
              foregroundDecoration: BoxDecoration(
                border: Border.all(
                  color: _focus.hasFocus ? palette.accent : palette.line,
                  width: _focus.hasFocus ? 2 : 1,
                ),
                borderRadius: palette.corners,
              ),
              child: ClipRRect(
                borderRadius: palette.corners,
                child: LayoutBuilder(
                  builder: (context, box) {
                    _choice.hasArea(box.biggest);
                    return CustomPaint(
                      size: box.biggest,
                      painter: _CutPainter(_choice, widget.picture, palette),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes every press at once. Otherwise the page around it would scroll in place of it.
class _EagerScale extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _CutPainter extends CustomPainter {
  _CutPainter(this._choice, this._picture, this._palette)
    : super(repaint: _choice);

  final CutChoice _choice;
  final ui.Image _picture;
  final Palette _palette;

  @override
  void paint(Canvas canvas, Size size) {
    final whole = Offset.zero & size;
    canvas.drawRect(whole, Paint()..color = _palette.main);
    final at = Rect.fromPoints(
      _choice.toScreen(Offset.zero),
      _choice.toScreen(_choice.picture.bottomRight(Offset.zero)),
    );
    canvas.drawImageRect(
      _picture,
      Offset.zero & Size(_picture.width.toDouble(), _picture.height.toDouble()),
      at,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final cuts = _choice.shape == StickerShape.cut;
    final line = [for (final one in _choice.line) _choice.toScreen(one)];
    final kept = switch (_choice.shape) {
      StickerShape.asItIs => null,
      StickerShape.round =>
        Path()..addOval(
          Rect.fromPoints(
            _choice.toScreen(_choice.kept.topLeft),
            _choice.toScreen(_choice.kept.bottomRight),
          ),
        ),
      StickerShape.cut when _choice.isClosed => Path()..addPolygon(line, true),
      StickerShape.cut => null,
    };
    if (kept != null) {
      canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(whole)
          ..addPath(kept, Offset.zero),
        Paint()..color = const Color(0x99000000),
      );
      _drawLine(canvas, kept);
    } else if (cuts && line.isNotEmpty) {
      _drawLine(canvas, Path()..addPolygon(line, false));
      // Where it has to come back to.
      _drawDot(canvas, line.first, 6);
    }
    if (_choice.point case final point? when cuts) {
      _drawDot(canvas, point, 5);
      for (final (width, colour) in _twoLines) {
        final paint = Paint()
          ..color = colour
          ..strokeWidth = width;
        canvas
          ..drawLine(point.translate(-14, 0), point.translate(14, 0), paint)
          ..drawLine(point.translate(0, -14), point.translate(0, 14), paint);
      }
    }
  }

  /// Dark below bright, so that it can be seen on every picture.
  List<(double, Color)> get _twoLines => [
    (5, const Color(0xFF101F22)),
    (2.5, _bright),
  ];

  static const _bright = Color(0xFFFFCC4D);

  void _drawDot(Canvas canvas, Offset at, double radius) => canvas
    ..drawCircle(at, radius + 1.5, Paint()..color = const Color(0xFF101F22))
    ..drawCircle(at, radius, Paint()..color = _bright);

  void _drawLine(Canvas canvas, Path path) {
    final [(wide, dark), (narrow, bright)] = _twoLines;
    Paint pen(double width, Color colour) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..color = colour;
    canvas.drawPath(path, pen(wide, dark));
    final dashes = Path();
    for (final part in path.computeMetrics()) {
      for (var at = 0.0; at < part.length; at += 14) {
        dashes.addPath(part.extractPath(at, at + 8), Offset.zero);
      }
    }
    canvas.drawPath(dashes, pen(narrow, bright));
  }

  @override
  bool shouldRepaint(_CutPainter old) =>
      old._picture != _picture || old._palette != _palette;
}
