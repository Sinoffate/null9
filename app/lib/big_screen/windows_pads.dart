import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import 'pads.dart';

/// What Windows says about one gamepad: XINPUT_GAMEPAD.
typedef XPad = ({int buttons, int x, int y});

/// Gamepads under Windows that speak like an Xbox gamepad, or that Steam makes so.
class WindowsPads extends PolledPads {
  WindowsPads({this._ask = _askWindows});

  /// Null for a gamepad that is not there.
  final XPad? Function(int number) _ask;

  static const _most = 4;

  /// The gamepads that are there, with the way of the stick of each.
  final _there = <int, _Sticks>{};
  final _sinceLook = Stopwatch();

  /// Asking for one that is not there takes Windows long.
  static const _look = Duration(seconds: 1);

  @override
  void poll() {
    final looks = !_sinceLook.isRunning || _sinceLook.elapsed >= _look;
    if (looks) {
      _sinceLook
        ..reset()
        ..start();
    }
    for (var number = 0; number < _most; number++) {
      final before = _there[number];
      if (before == null && !looks) continue;
      final now = _ask(number);
      if (now == null) {
        if (_there.remove(number) != null) letGo(number);
        continue;
      }
      final sticks = _there[number] ??= _Sticks();
      sticks.move(now);
      final held = heldOn(now, sticks);
      if (before == null) {
        // These count once they were let go.
        sticks.older = held;
        continue;
      }
      sticks.older.retainAll(held);
      for (final button in PadButton.values) {
        set(
          number,
          button,
          isDown: held.contains(button) && !sticks.older.contains(button),
        );
      }
    }
    signs.value = _there.isEmpty ? null : PadSigns.letters;
  }

  @override
  void forgetAll() {
    _there.clear();
    _sinceLook
      ..stop()
      ..reset();
  }

  static Set<PadButton> heldOn(XPad now, StickWays sticks) => {
    for (final (bit, button) in const [
      (0x0001, PadButton.up),
      (0x0002, PadButton.down),
      (0x0004, PadButton.left),
      (0x0008, PadButton.right),
      (0x1000, PadButton.select),
      (0x2000, PadButton.back),
      (0x4000, PadButton.mute),
      (0x8000, PadButton.deafen),
    ])
      if (now.buttons & bit != 0) button,
    if (sticks.x.isBack) PadButton.left,
    if (sticks.x.isAhead) PadButton.right,
    // Up is more here, not less.
    if (sticks.y.isAhead) PadButton.up,
    if (sticks.y.isBack) PadButton.down,
  };

  /// The folder of Windows itself. By its name alone, Windows would take a file that lies
  /// beside Null9 or in the folder that it was started from.
  static String? _systemFolder() {
    final folder = calloc<Uint16>(_longest);
    try {
      // Windows has this one loaded already, in every program.
      final length = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<
            Uint32 Function(Pointer<Utf16>, Uint32),
            int Function(Pointer<Utf16>, int)
          >('GetSystemDirectoryW')(folder.cast(), _longest);
      if (length == 0 || length >= _longest) return null;
      return folder.cast<Utf16>().toDartString(length: length);
    } finally {
      calloc.free(folder);
    }
  }

  static const _longest = 260;

  static final int Function(int, Pointer<_XState>)? _getState = () {
    final folder = _systemFolder();
    if (folder == null) return null;
    for (final name in ['xinput1_4.dll', 'xinput9_1_0.dll']) {
      try {
        return DynamicLibrary.open('$folder\\$name').lookupFunction<
          Uint32 Function(Uint32, Pointer<_XState>),
          int Function(int, Pointer<_XState>)
        >('XInputGetState');
      } on ArgumentError {
        // The next one is older.
      }
    }
    return null;
  }();

  static XPad? _askWindows(int number) {
    final ask = _getState;
    if (ask == null) return null;
    final state = calloc<_XState>();
    try {
      if (ask(number, state) != 0) return null;
      final _XState(:buttons, :leftX, :leftY) = state.ref;
      return (buttons: buttons, x: leftX, y: leftY);
    } finally {
      calloc.free(state);
    }
  }
}

@visibleForTesting
class StickWays {
  final x = StickAxis();
  final y = StickAxis();

  void move(XPad now) {
    x.move(now.x / 32767);
    y.move(now.y / 32767);
  }
}

class _Sticks extends StickWays {
  /// What was held before Null9 looked.
  Set<PadButton> older = {};
}

final class _XState extends Struct {
  @Uint32()
  external int packet;
  @Uint16()
  external int buttons;
  @Uint8()
  external int leftTrigger;
  @Uint8()
  external int rightTrigger;
  @Int16()
  external int leftX;
  @Int16()
  external int leftY;
  @Int16()
  external int rightX;
  @Int16()
  external int rightY;
}
