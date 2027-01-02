import 'dart:async';

import 'package:flutter/widgets.dart';

import '../hotkeys/hotkey_choices.dart';
import '../state/settings.dart';
import 'run.dart';
import 'run_timer.dart';
import 'saved_runs.dart';

/// The run timer that the person has open, if any, with its hotkeys.
class OpenRun extends ChangeNotifier {
  OpenRun(this._settings, {Stream<HotkeyUse>? presses, this._now}) {
    _presses = presses?.listen(_onPress);
  }

  final Settings _settings;
  final Duration Function()? _now;
  late final StreamSubscription<HotkeyUse>? _presses;

  RunTimer? get timer => _timer;
  RunTimer? _timer;

  /// In place of the one that was open.
  void open(Run run) {
    _timer?.dispose();
    _timer = RunTimer(run, keep: _settings.saveRun, now: _now);
    notifyListeners();
  }

  void close() {
    if (_timer == null) return;
    _timer!.dispose();
    _timer = null;
    notifyListeners();
  }

  /// Whether the page on screen has the timer itself, with its buttons or as a line.
  bool get isOnPage => _cards + _lines > 0;

  /// Whether that is the one with its buttons.
  bool get hasCardOnPage => _cards > 0;
  int _cards = 0, _lines = 0;
  bool _isGone = false;

  void _count({int cards = 0, int lines = 0}) {
    _cards += cards;
    _lines += lines;
    // Pages come and go while others are built, which can't be told of it then.
    scheduleMicrotask(() {
      if (!_isGone) notifyListeners();
    });
  }

  void _onPress(HotkeyUse use) {
    if (use is! RunHotkey) return;
    switch (use) {
      case RunHotkey.split:
        _timer?.startOrSplit();
      case RunHotkey.undo:
        _timer?.undo();
      case RunHotkey.stop:
        _timer?.stop();
    }
  }

  @override
  void dispose() {
    _isGone = true;
    unawaited(_presses?.cancel());
    _timer?.dispose();
    super.dispose();
  }
}

/// Tells [open] that the page on screen shows its timer in [child].
class RunOnPage extends StatefulWidget {
  const RunOnPage({
    super.key,
    required this.open,
    required this.isCard,
    required this.child,
  });

  final OpenRun open;
  final bool isCard;
  final Widget child;

  @override
  State<RunOnPage> createState() => _RunOnPageState();
}

class _RunOnPageState extends State<RunOnPage> {
  void _count(RunOnPage page, int by) =>
      page.isCard ? page.open._count(cards: by) : page.open._count(lines: by);

  @override
  void initState() {
    super.initState();
    _count(widget, 1);
  }

  @override
  void didUpdateWidget(RunOnPage old) {
    super.didUpdateWidget(old);
    if (old.open == widget.open && old.isCard == widget.isCard) return;
    _count(old, -1);
    _count(widget, 1);
  }

  @override
  void dispose() {
    _count(widget, -1);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
