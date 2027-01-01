import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'run_text.dart';
import 'run_timer.dart';

const runIcon = Icons.timer_outlined;

/// Builds again whenever [timer] shows another time, and rests while it stands still.
class RunClock extends StatefulWidget {
  const RunClock({
    super.key,
    required this.timer,
    required this.builder,
    this.step = const Duration(milliseconds: 100),
  });

  final RunTimer timer;
  final Widget Function(BuildContext context, Duration time) builder;

  /// How much of the time is shown.
  final Duration step;

  @override
  State<RunClock> createState() => _RunClockState();
}

class _RunClockState extends State<RunClock> {
  Timer? _next;

  @override
  void initState() {
    super.initState();
    widget.timer.addListener(_onPress);
    _wait();
  }

  @override
  void didUpdateWidget(RunClock old) {
    super.didUpdateWidget(old);
    if (old.timer == widget.timer && old.step == widget.step) return;
    old.timer.removeListener(_onPress);
    widget.timer.addListener(_onPress);
    _wait();
  }

  @override
  void dispose() {
    _next?.cancel();
    widget.timer.removeListener(_onPress);
    super.dispose();
  }

  void _onPress() {
    setState(() {});
    _wait();
  }

  void _wait() {
    _next?.cancel();
    _next = null;
    if (widget.timer.phase != RunPhase.running) return;
    final step = widget.step.inMicroseconds;
    final left = step - widget.timer.elapsed.inMicroseconds % step;
    // One more, because timers leave out what is less than a thousandth.
    _next = Timer(Duration(microseconds: left + 1000), _onPress);
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.timer.elapsed);
}

/// The time in large figures, with smaller tenths.
class RunTime extends StatelessWidget {
  const RunTime(this.time, {super.key, this.size = 54});

  final Duration time;
  final double size;

  @override
  Widget build(BuildContext context) {
    final text = runTime(time);
    final dot = text.length - 2;
    return Semantics(
      label: runTimeInWords(time),
      excludeSemantics: true,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.bottomEnd,
        child: Text.rich(
          TextSpan(
            text: text.substring(0, dot),
            children: [
              TextSpan(
                text: text.substring(dot),
                style: TextStyle(fontSize: size * 0.56),
              ),
            ],
          ),
          maxLines: 1,
          style: TextStyle(
            fontSize: size,
            height: 1,
            fontWeight: FontWeight.bold,
            // So that nothing moves while the time goes on.
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}
