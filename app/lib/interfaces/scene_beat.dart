import 'dart:async';

import 'package:flutter/widgets.dart';

/// Counts for what moves in a drawn scene, and rests whenever nobody would see it: while
/// Null9 is not in front, while [isMoving] is false, and for people who want less motion.
class SceneBeat extends StatefulWidget {
  const SceneBeat({
    super.key,
    required this.isMoving,
    required this.every,
    required this.builder,
  });

  final bool isMoving;
  final Duration every;

  /// Gets the count. Only what listens to it is built again. It is 0 at rest.
  final Widget Function(BuildContext context, ValueNotifier<int> beat) builder;

  @override
  State<SceneBeat> createState() => _SceneBeatState();
}

class _SceneBeatState extends State<SceneBeat> with WidgetsBindingObserver {
  final _beat = ValueNotifier(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(SceneBeat old) {
    super.didUpdateWidget(old);
    _look();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _look();

  void _look() {
    final state = WidgetsBinding.instance.lifecycleState;
    final isSeen = state == null || state == AppLifecycleState.resumed;
    if (widget.isMoving && isSeen && !MediaQuery.disableAnimationsOf(context)) {
      _timer ??= Timer.periodic(widget.every, (_) => _beat.value++);
      return;
    }
    _timer?.cancel();
    _timer = null;
    // Not at once, because this can run while the scene is being built.
    if (_beat.value != 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _timer == null) _beat.value = 0;
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _beat.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _beat);
}
