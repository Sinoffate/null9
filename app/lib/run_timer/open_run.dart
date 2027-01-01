import 'dart:async';

import 'package:flutter/foundation.dart';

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
    unawaited(_presses?.cancel());
    _timer?.dispose();
    super.dispose();
  }
}
