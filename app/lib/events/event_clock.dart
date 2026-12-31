import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'planned_events.dart';

/// Counts from the seconds. The time of the next minute can lie an hour back on the night when
/// the clocks change.
Duration untilNextMinute(DateTime now) =>
    const Duration(minutes: 1) -
    Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );

/// Builds again when the events change and at every full minute, so that what it says about
/// the time stays right.
class EventClock extends StatefulWidget {
  const EventClock({super.key, required this.events, required this.builder});

  final PlannedEvents events;
  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  State<EventClock> createState() => _EventClockState();
}

class _EventClockState extends State<EventClock> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _wait();
  }

  void _wait() {
    _timer = Timer(untilNextMinute(widget.events.now()), () {
      setState(() {});
      _wait();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.events,
    builder: (context, _) => widget.builder(context, widget.events.now()),
  );
}
