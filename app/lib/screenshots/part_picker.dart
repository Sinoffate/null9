import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:screenshot/screenshot.dart';

import 'drawing.dart';

/// Shows what the screens showed a moment ago, for the person to pick a part. Fills a window
/// that lies over all screens.
class PartPicker extends StatefulWidget {
  const PartPicker({
    super.key,
    required this.screens,
    required this.onPicked,
    required this.onClosed,
  });

  final List<ScreenPicture> screens;

  /// Gets the part, in the space of [areaOf].
  final ValueChanged<Rectangle<int>> onPicked;
  final VoidCallback onClosed;

  @override
  State<PartPicker> createState() => _PartPickerState();
}

class _PartPickerState extends State<PartPicker> {
  final _focus = FocusNode(debugLabel: 'screens');
  final _images = <ui.Image>[];
  late final _area = areaOf(widget.screens);

  /// Below this, a press was not meant to pick anything.
  static const _least = 4;

  /// Two corners, in pixels from the corner of [_area].
  Offset? _from, _to;
  var _isDragging = false;

  /// Where the mouse is.
  Offset? _pointer;

  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  Future<void> _prepare() async {
    for (final screen in widget.screens) {
      final image = await imageOf(screen.pixels);
      if (!mounted) return image.dispose();
      setState(() => _images.add(image));
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    for (final image in _images) {
      image.dispose();
    }
    super.dispose();
  }

  Rectangle<int>? get _part {
    final (from, to) = (_from, _to);
    if (from == null || to == null) return null;
    final box = Rect.fromPoints(from, to);
    final left = box.left.floor(), top = box.top.floor();
    return Rectangle(
      left,
      top,
      box.right.ceil() - left,
      box.bottom.ceil() - top,
    ).intersection(Rectangle(0, 0, _area.width, _area.height));
  }

  /// Where [screen] is, from the corner of [_area].
  Rectangle<int> _placeOf(ScreenPicture screen) => Rectangle(
    screen.left - _area.left,
    screen.top - _area.top,
    screen.pixels.width,
    screen.pixels.height,
  );

  /// The one with the mouse on it. Until the mouse moves here, nothing says where it is.
  ScreenPicture get _screen => widget.screens.firstWhere((screen) {
    final at = _pointer;
    return at != null &&
        _placeOf(screen).containsPoint(Point(at.dx.floor(), at.dy.floor()));
  }, orElse: () => widget.screens.first);

  void _pick(Rectangle<int> part) => widget.onPicked(
    Rectangle(
      part.left + _area.left,
      part.top + _area.top,
      part.width,
      part.height,
    ),
  );

  void _up() {
    if (!_isDragging) return;
    _isDragging = false;
    final part = _part;
    if (part != null && part.width >= _least && part.height >= _least) {
      _pick(part);
    } else {
      setState(() => _from = _to = null);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.escape:
        widget.onClosed();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (event is KeyDownEvent) _pick(_part ?? _placeOf(_screen));
        return KeyEventResult.handled;
    }
    final keys = HardwareKeyboard.instance;
    final step = keys.isControlPressed ? 1.0 : 20.0;
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => Offset(-step, 0),
      LogicalKeyboardKey.arrowRight => Offset(step, 0),
      LogicalKeyboardKey.arrowUp => Offset(0, -step),
      LogicalKeyboardKey.arrowDown => Offset(0, step),
      _ => null,
    };
    if (by == null || _isDragging) return KeyEventResult.ignored;
    setState(() {
      if (_from == null) {
        final place = _placeOf(_screen);
        _from = Offset(
          place.left + place.width / 4,
          place.top + place.height / 4,
        );
        _to = _from! + Offset(place.width / 2, place.height / 2);
      } else {
        if (!keys.isShiftPressed) _from = _inside(_from! + by);
        _to = _inside(_to! + by);
      }
    });
    return KeyEventResult.handled;
  }

  Offset _inside(Offset point) => Offset(
    point.dx.clamp(0, _area.width.toDouble()),
    point.dy.clamp(0, _area.height.toDouble()),
  );

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _onKey,
    child: LayoutBuilder(
      builder: (context, box) {
        // One pixel on one pixel, where the window is as large as it should be.
        final scale = min(
          box.maxWidth / _area.width,
          box.maxHeight / _area.height,
        );
        Offset at(Offset place) => _inside(place / scale);
        final part = _part;
        return Semantics(
          label: 'Pick a part of the screen',
          value: part == null
              ? 'Nothing is picked yet'
              : '${part.width} by ${part.height} pixels',
          hint:
              'Enter takes the part, or this whole screen. The arrow keys move the '
              'part, and with Shift they resize it. Escape closes.',
          child: MouseRegion(
            cursor: SystemMouseCursors.precise,
            onHover: (event) =>
                setState(() => _pointer = at(event.localPosition)),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                _focus.requestFocus();
                if (event.buttons == kSecondaryButton) return widget.onClosed();
                if (event.buttons != kPrimaryButton) return;
                setState(() {
                  _isDragging = true;
                  _from = _to = _pointer = at(event.localPosition);
                });
              },
              onPointerMove: (event) {
                if (!_isDragging) return;
                setState(() => _to = _pointer = at(event.localPosition));
              },
              onPointerUp: (_) => _up(),
              onPointerCancel: (_) => _isDragging = false,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _Painter(
                        scale: scale,
                        images: [
                          for (final (i, image) in _images.indexed)
                            (_placeOf(widget.screens[i]), image),
                        ],
                        part: part,
                      ),
                    ),
                  ),
                  _words(part, scale, box.biggest),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );

  /// The size of the part above it, or what to do.
  Widget _words(Rectangle<int>? part, double scale, Size box) {
    final screen = _screen;
    // The window has one scale for its text, and the screens can have others.
    final size = 15 * screen.scale / MediaQuery.devicePixelRatioOf(context);
    final place = part ?? _placeOf(screen);
    final Offset corner;
    if (part == null) {
      corner = Offset(place.left + place.width / 2, place.top + 40) * scale;
    } else {
      final top = place.top * scale - size * 2.4;
      corner = Offset(place.left * scale, top < 0 ? place.top * scale : top);
    }
    return Positioned(
      left: corner.dx,
      top: corner.dy,
      child: FractionalTranslation(
        translation: Offset(part == null ? -0.5 : 0, 0),
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: size * 0.7,
                vertical: size * 0.35,
              ),
              color: const Color(0xE6000000),
              child: Text(
                part == null
                    ? 'Drag over a part. Enter takes this whole screen. '
                          'Escape closes.'
                    : '${part.width} × ${part.height}',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: size,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Painter extends CustomPainter {
  const _Painter({
    required this.scale,
    required this.images,
    required this.part,
  });

  final double scale;
  final List<(Rectangle<int>, ui.Image)> images;
  final Rectangle<int>? part;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawColor(const Color(0xFF000000), BlendMode.src)
      ..scale(scale);
    for (final (place, image) in images) {
      canvas.drawImage(
        image,
        Offset(place.left.toDouble(), place.top.toDouble()),
        Paint(),
      );
    }
    final all = Offset.zero & size / scale;
    const dark = Color(0x80000000);
    final part = this.part;
    if (part == null) {
      canvas.drawRect(all, Paint()..color = dark);
      return;
    }
    final bright = Rect.fromLTWH(
      part.left.toDouble(),
      part.top.toDouble(),
      part.width.toDouble(),
      part.height.toDouble(),
    );
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(all)
        ..addRect(bright),
      Paint()..color = dark,
    );
    for (final (color, width) in const [
      (Color(0xFF000000), 3.0),
      (Color(0xFFFFFFFF), 1.0),
    ]) {
      canvas.drawRect(
        bright.inflate(1),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width,
      );
    }
  }

  @override
  bool shouldRepaint(_Painter old) => true;
}
