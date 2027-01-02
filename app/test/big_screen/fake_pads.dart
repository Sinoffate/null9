import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:null9/big_screen/pads.dart';

/// A gamepad that a test holds.
class FakePads implements Pads {
  final _presses = StreamController<PadPress>.broadcast(sync: true);
  final _held = <PadButton>{};

  /// How often it was opened.
  int opened = 0;
  bool isOpen = false;

  /// What is printed on the gamepad that is plugged in. Null for none.
  PadSigns? printed = PadSigns.letters;

  @override
  Stream<PadPress> get presses => _presses.stream;

  @override
  final ValueNotifier<PadSigns?> signs = ValueNotifier(null);

  @override
  Duration? sinceLast;

  @override
  void open() {
    opened++;
    isOpen = true;
    signs.value = printed;
  }

  @override
  void close() {
    isOpen = false;
    _held.toList().forEach(release);
    signs.value = null;
  }

  @override
  void dispose() => unawaited(_presses.close());

  /// As for the real ones, nobody hears a press while it is closed.
  void hold(PadButton button) {
    if (!isOpen || printed == null) return;
    _held.add(button);
    _presses.add((button: button, isDown: true));
  }

  void release(PadButton button) {
    if (_held.remove(button)) _presses.add((button: button, isDown: false));
  }

  void plugIn(PadSigns? printed) {
    this.printed = printed;
    if (printed == null) _held.toList().forEach(release);
    if (isOpen) signs.value = printed;
  }
}
