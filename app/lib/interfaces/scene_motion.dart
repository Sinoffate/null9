import 'dart:async';

import 'package:flutter/widgets.dart';

/// Lets a scene move, but only while someone can see it and it costs nobody anything.
///
/// It stands still while the window is hidden or behind another one, such as a game, while
/// something covers it, and for people who want less motion. A still scene costs nothing.
class SceneMotion extends StatefulWidget {
  const SceneMotion({
    super.key,
    required this.isLively,
    this.step = SceneMotion.usual,
    required this.builder,
  });

  /// Whether the scene has a reason to move.
  final bool isLively;

  /// Makes the scene. The time is in seconds, and stops while nothing moves. Whatever moves
  /// listens to it by itself, so that the rest is not made again.
  final Widget Function(BuildContext context, ValueNotifier<double> time)
  builder;

  /// Slow things look the same as with every picture that the screen can show, at a third
  /// of the work or less.
  static const usual = Duration(milliseconds: 50);

  /// The time between two pictures.
  final Duration step;

  @override
  State<SceneMotion> createState() => _SceneMotionState();
}

class _SceneMotionState extends State<SceneMotion> with WidgetsBindingObserver {
  final _time = ValueNotifier<double>(0);
  Timer? _timer;
  var _isInFront = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final state = WidgetsBinding.instance.lifecycleState;
    _isInFront = state == null || state == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(SceneMotion old) {
    super.didUpdateWidget(old);
    _look();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isInFront = state == AppLifecycleState.resumed;
    _look();
  }

  void _look() {
    final moves =
        widget.isLively &&
        _isInFront &&
        TickerMode.valuesOf(context).enabled &&
        !MediaQuery.disableAnimationsOf(context);
    if (!moves) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(
      widget.step,
      (_) => _time.value += widget.step.inMilliseconds / 1000,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _time);
}

/// Moves [child] by [offset] and turns it by [turn] as time goes by, without making it
/// again.
class Drifting extends StatelessWidget {
  const Drifting({
    super.key,
    required this.time,
    this.offset,
    this.turn,
    required this.child,
  });

  final ValueNotifier<double> time;
  final Offset Function(double time)? offset;

  /// In radians.
  final double Function(double time)? turn;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: time,
    builder: (_, child) => Transform.translate(
      offset: offset?.call(time.value) ?? Offset.zero,
      child: turn == null
          ? child
          : Transform.rotate(angle: turn!(time.value), child: child),
    ),
    child: RepaintBoundary(child: child),
  );
}
