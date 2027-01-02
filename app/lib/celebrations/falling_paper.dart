import 'dart:math';

import 'package:flutter/widgets.dart';

/// Colored paper that falls once when someone first sees it, and then lies still. It stands
/// beside words, never behind them, and says nothing to a screen reader.
class FallingPaper extends StatefulWidget {
  const FallingPaper({super.key, required this.isNew, required this.onSeen});

  /// Whether this person has not seen it yet.
  final bool isNew;

  /// Called once it is on screen in a window in front, if it [isNew].
  final VoidCallback onSeen;

  @override
  State<FallingPaper> createState() => _FallingPaperState();
}

class _FallingPaperState extends State<FallingPaper>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _fall = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
    value: widget.isNew ? 0 : 1,
  );
  late bool _isWaiting = widget.isNew;
  ScrollPosition? _scroll;
  bool _looksSoon = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll?.removeListener(_lookSoon);
    _scroll = _isWaiting ? Scrollable.maybeOf(context)?.position : null;
    _scroll?.addListener(_lookSoon);
    _lookSoon();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _lookSoon();

  /// Looks once everything has its place.
  void _lookSoon() {
    if (!_isWaiting || _looksSoon) return;
    _looksSoon = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _looksSoon = false;
        if (mounted) _look();
      })
      ..ensureVisualUpdate();
  }

  void _look() {
    final state = WidgetsBinding.instance.lifecycleState;
    final isInFront = state == null || state == AppLifecycleState.resumed;
    if (!_isWaiting || !isInFront || !TickerMode.valuesOf(context).enabled) {
      return;
    }
    if (!_isOnScreen) return;
    _isWaiting = false;
    _scroll?.removeListener(_lookSoon);
    _scroll = null;
    if (MediaQuery.disableAnimationsOf(context)) {
      _fall.value = 1;
    } else {
      _fall.forward();
    }
    widget.onSeen();
  }

  /// Whether the middle of it is inside the list around it. Lists build more than they show.
  bool get _isOnScreen {
    final box = context.findRenderObject();
    final list = Scrollable.maybeOf(context)?.context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    if (list is! RenderBox) return true;
    final middle = box.localToGlobal(
      box.size.center(Offset.zero),
      ancestor: list,
    );
    return (Offset.zero & list.size).contains(middle);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_lookSoon);
    _fall.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        // Nobody who wants less motion waits for it to come down.
        painter: _PaperPainter(
          MediaQuery.disableAnimationsOf(context)
              ? const AlwaysStoppedAnimation(1)
              : _fall,
        ),
      ),
    ),
  );
}

/// One piece of paper, where it comes to lie. [x] and [y] are parts of the whole.
typedef _Piece = ({
  double x,
  double y,
  double turn,
  double length,
  double delay,
  Color colour,
});

class _PaperPainter extends CustomPainter {
  _PaperPainter(this.fall) : super(repaint: fall);

  final Animation<double> fall;

  static const _colours = [
    Color(0xFFE3B341),
    Color(0xFF6CC5B0),
    Color(0xFFE39BB0),
    Color(0xFF7FA8E0),
    Color(0xFFA9C46C),
  ];

  /// The same on every device. None reaches the edges.
  static final List<_Piece> _pieces = _spread();

  static List<_Piece> _spread() {
    final random = Random(9);
    const rows = 6;
    const columns = 3;
    return [
      for (var i = 0; i < rows * columns; i++)
        (
          x: (i % columns + 0.2 + random.nextDouble() * 0.6) / columns,
          y: (i ~/ columns + 0.2 + random.nextDouble() * 0.6) / rows,
          turn: random.nextDouble() * pi,
          length: 8 + random.nextDouble() * 4,
          delay: random.nextDouble() * 0.3,
          colour: _colours[i % _colours.length],
        ),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final paint = Paint();
    for (final piece in _pieces) {
      final time = ((fall.value - piece.delay) / (1 - piece.delay)).clamp(0, 1);
      if (time == 0) continue;
      final left = 1 - Curves.easeOut.transform(time.toDouble());
      canvas
        ..save()
        ..translate(
          piece.x * size.width + sin(left * 2 * pi) * 6,
          piece.y * size.height - left * (size.height + 20),
        )
        ..rotate(piece.turn + left * 2 * pi)
        ..drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: piece.length,
              height: 6,
            ),
            const Radius.circular(1),
          ),
          paint..color = piece.colour,
        )
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_PaperPainter old) => old.fall != fall;
}
