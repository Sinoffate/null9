import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../call/watching.dart';
import 'dot_painter.dart';

/// A shared picture in [child] with the dot of whoever points at it.
class DotOver extends StatefulWidget {
  const DotOver({
    super.key,
    required this.dot,
    required this.name,
    this.onPoint,
    this.isResting = false,
    this.area = PointedDot.everything,
    required this.child,
  });

  final ValueListenable<PointedDot?> dot;

  /// Whose dot it is.
  final String name;

  /// Called with each place where this person's mouse or finger is. Null unless they point.
  final ValueChanged<PointedDot>? onPoint;

  /// This person goes on pointing in a while, once the picture is not covered any more.
  final bool isResting;

  /// The part of [child] that viewers see. Null while nobody knows, so there is no dot.
  final Rect? area;
  final Widget child;

  @override
  State<DotOver> createState() => _DotOverState();
}

class _DotOverState extends State<DotOver> with SingleTickerProviderStateMixin {
  static const _fadesFor = Duration(milliseconds: 500);
  static const _pressedFor = Duration(milliseconds: 600);

  /// How far the dot is above a finger, which would cover it.
  static const _lift = 56.0;

  /// What the arrow keys move it by, as a part of the picture.
  static const _step = 0.01, _largeStep = 0.1;

  final _picture = GlobalKey();
  final _focus = FocusNode(debugLabel: 'pointing');
  final _pressing = ValueNotifier(false);
  late final _fade = AnimationController(vsync: this, duration: _fadesFor);
  Timer? _fading;
  Timer? _releasing;
  PointedDot? _last;
  bool _isInside = false;

  @override
  void initState() {
    super.initState();
    widget.dot.addListener(_onDot);
    if (widget.onPoint != null) _takeFocus();
  }

  @override
  void didUpdateWidget(DotOver old) {
    super.didUpdateWidget(old);
    if (old.dot != widget.dot) {
      old.dot.removeListener(_onDot);
      widget.dot.addListener(_onDot);
    }
    // After a rest they may be writing somewhere else.
    if (old.onPoint == null && widget.onPoint != null && !old.isResting) {
      _takeFocus();
    }
  }

  @override
  void dispose() {
    widget.dot.removeListener(_onDot);
    _fading?.cancel();
    _releasing?.cancel();
    _fade.dispose();
    _focus.dispose();
    _pressing.dispose();
    super.dispose();
  }

  /// So that the arrow keys work at once.
  void _takeFocus() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && widget.onPoint != null) _focus.requestFocus();
  });

  void _onDot() {
    _fading?.cancel();
    _fade.value = 0;
    final dot = widget.dot.value;
    if (dot == null) return;
    _last = dot;
    _fading = Timer(DotOnShare.staysFor - _fadesFor, () {
      if (!MediaQuery.disableAnimationsOf(context)) _fade.forward();
    });
    if (!dot.isPressed) return;
    _pressing.value = true;
    _releasing?.cancel();
    _releasing = Timer(_pressedFor, () => _pressing.value = false);
  }

  Rect? _find() => switch (context.findRenderObject()) {
    final RenderBox box when box.hasSize => pictureIn(
      _picture.currentContext?.findRenderObject(),
      box,
    ),
    _ => null,
  };

  (Offset, Rect)? _place() {
    final area = widget.area;
    final dot = area == null ? null : widget.dot.value?.within(area);
    final picture = dot == null ? null : _find();
    if (picture == null) return null;
    return (
      picture.topLeft + Offset(dot!.x * picture.width, dot.y * picture.height),
      picture,
    );
  }

  void _onMouse(PointerEvent event, {bool isPressed = false}) {
    final picture = _find();
    final at = event.localPosition;
    final isInside = picture?.contains(at) ?? false;
    if (isInside != _isInside) setState(() => _isInside = isInside);
    if (!isInside) return;
    final isFinger = event.kind == PointerDeviceKind.touch;
    var y = at.dy;
    if (isFinger) {
      // It comes down to the finger at the lower edge, so that every place can be reached.
      y -= _lift * ((picture!.bottom - y) / (2 * _lift)).clamp(0, 1);
    }
    widget.onPoint?.call(
      PointedDot(
        (at.dx - picture!.left) / picture.width,
        ((y - picture.top) / picture.height).clamp(0, 1),
        isPressed: isPressed && !isFinger,
      ),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final onPoint = widget.onPoint;
    if (onPoint == null || event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isAltPressed || keys.isMetaPressed) {
      return KeyEventResult.ignored;
    }
    final step = keys.isShiftPressed ? _largeStep : _step;
    final (x, y, isPressed) = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (-step, 0.0, false),
      LogicalKeyboardKey.arrowRight => (step, 0.0, false),
      LogicalKeyboardKey.arrowUp => (0.0, -step, false),
      LogicalKeyboardKey.arrowDown => (0.0, step, false),
      LogicalKeyboardKey.enter ||
      LogicalKeyboardKey.numpadEnter => (0.0, 0.0, true),
      _ => (0.0, 0.0, false),
    };
    if (x == 0 && y == 0 && !isPressed) return KeyEventResult.ignored;
    final from = _last ?? const PointedDot(0.5, 0.5);
    onPoint(
      PointedDot(
        (from.x + x).clamp(0, 1),
        (from.y + y).clamp(0, 1),
        isPressed: isPressed,
      ),
    );
    return KeyEventResult.handled;
  }

  /// What takes the mouse while this person points. Nothing behind it hears of a click.
  Widget _taking() => Semantics(
    label: 'Point with the arrow keys. Enter makes a larger ring.',
    child: Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: MouseRegion(
        cursor: _isInside ? SystemMouseCursors.none : MouseCursor.defer,
        child: Listener(
          onPointerHover: _onMouse,
          onPointerMove: _onMouse,
          onPointerDown: (event) {
            _focus.requestFocus();
            _onMouse(event, isPressed: true);
          },
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            gestures: {
              EagerGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                    EagerGestureRecognizer.new,
                    (_) {},
                  ),
            },
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      KeyedSubtree(key: _picture, child: widget.child),
      // Only this is painted again while it moves, and not the picture.
      IgnorePointer(
        child: RepaintBoundary(
          child: CustomPaint(
            painter: DotPainter(
              place: _place,
              name: widget.name,
              isPressed: () => _pressing.value,
              fade: _fade,
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 2),
              repaint: Listenable.merge([widget.dot, _pressing, _fade]),
            ),
          ),
        ),
      ),
      if (widget.onPoint != null) _taking(),
    ],
  );
}

/// Around a large picture, in which this person can point. Others only show the dot.
class TakesPointing extends InheritedWidget {
  const TakesPointing({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TakesPointing>() != null;

  @override
  bool updateShouldNotify(TakesPointing old) => false;
}

/// The picture of a share that this person watches, with the dot on it.
class WatchedDot extends StatelessWidget {
  const WatchedDot({super.key, required this.watching, required this.share});

  final Watching watching;
  final WatchedShare share;

  @override
  Widget build(BuildContext context) {
    final pointer = share.pointer;
    return DotOver(
      dot: watching.dotOf(share),
      name: pointer == null || pointer.isMe ? 'You' : pointer.name,
      onPoint: share.turn == PointingTurn.on && TakesPointing.of(context)
          ? (spot) => watching.point(share, spot)
          : null,
      isResting: share.turn == PointingTurn.resting,
      child: watching.pictureOf(share),
    );
  }
}
