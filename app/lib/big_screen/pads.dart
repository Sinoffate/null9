import 'dart:async';

import 'package:flutter/foundation.dart';

import 'linux_pads.dart';
import 'windows_pads.dart';

/// What the buttons of a gamepad do in Null9, by their place on it.
enum PadButton {
  up,
  down,
  left,
  right,

  /// The lower one of the four.
  select,

  /// The right one.
  back,

  /// The left one.
  mute,

  /// The upper one.
  deafen;

  bool get isDirection => index <= right.index;
}

/// What is printed on the four buttons of a gamepad.
enum PadSigns {
  /// A, B, X and Y as on an Xbox gamepad.
  letters,

  /// The same letters in Nintendo's places.
  nintendo,

  /// Cross, circle, square and triangle.
  shapes,

  /// Unknown, so their place says which is meant.
  places,
}

/// A button that went down or came up.
typedef PadPress = ({PadButton button, bool isDown});

/// The gamepads of this computer. They are read only between [open] and [close], so that a
/// press in a game never gets here.
abstract class Pads {
  /// Null where there is no way to read them. Android gives their buttons to the app as keys.
  static Pads? forThisSystem() => switch (defaultTargetPlatform) {
    TargetPlatform.linux => LinuxPads(),
    TargetPlatform.windows => WindowsPads(),
    _ => null,
  };

  Stream<PadPress> get presses;

  /// What is printed on the gamepad that was used last. Null while there is none, and while
  /// this is closed.
  ValueListenable<PadSigns?> get signs;

  /// How long ago a button of a gamepad went down or came up here. Null before the first.
  Duration? get sinceLast;

  /// [idleTime] of the system, or how long the gamepads were not used if that is shorter. No
  /// system counts them, and someone on the couch would seem to be away.
  static Future<Duration?> Function() withThem(
    Future<Duration?> Function() idleTime,
    Pads? pads,
  ) => () async {
    final idle = await idleTime();
    final since = pads?.sinceLast;
    return idle == null || since == null || idle < since ? idle : since;
  };

  /// Starts to read. What is held already doesn't count until it is pressed again.
  void open();

  /// Stops, and lets go of everything that is held.
  void close();

  void dispose();
}

/// [Pads] that are asked again and again while they are open, because no system tells an app
/// in the same way.
abstract class PolledPads implements Pads {
  static const _often = Duration(milliseconds: 10);

  final _presses = StreamController<PadPress>.broadcast(sync: true);
  final _held = <Object, Set<PadButton>>{};
  Timer? _timer;
  final _sinceLast = Stopwatch();

  @override
  Duration? get sinceLast => _sinceLast.isRunning ? _sinceLast.elapsed : null;

  @override
  Stream<PadPress> get presses => _presses.stream;

  @override
  final ValueNotifier<PadSigns?> signs = ValueNotifier(null);

  @protected
  bool get isOpen => _timer != null;

  /// Reads what is new.
  @visibleForTesting
  void poll();

  /// Forgets every gamepad.
  @protected
  void forgetAll();

  @override
  void open() {
    if (isOpen) return;
    _timer = Timer.periodic(_often, (_) => poll());
    poll();
  }

  @override
  void close() {
    if (!isOpen) return;
    _timer!.cancel();
    _timer = null;
    for (final pad in _held.keys.toList()) {
      letGo(pad);
    }
    forgetAll();
    signs.value = null;
  }

  @override
  void dispose() {
    close();
    unawaited(_presses.close());
    signs.dispose();
  }

  /// Says that [button] of [pad] is down now, or not.
  @protected
  void set(Object pad, PadButton button, {required bool isDown}) {
    final held = _held.putIfAbsent(pad, () => {});
    if (isDown ? !held.add(button) : !held.remove(button)) return;
    _sinceLast
      ..reset()
      ..start();
    if (!_presses.isClosed) _presses.add((button: button, isDown: isDown));
  }

  /// [pad] is gone, or nobody knows any more what is held on it.
  @protected
  void letGo(Object pad) {
    final held = _held.remove(pad);
    for (final button in held ?? const <PadButton>{}) {
      _presses.add((button: button, isDown: false));
    }
  }
}

/// Turns the way of a stick into presses. It has to go most of the way out, and come back
/// some, so that a shaking thumb doesn't press twice.
class StickAxis {
  StickAxis({this.isBack = false, this.isAhead = false});

  static const _out = 0.6, _in = 0.4;

  /// Whether it is out to the left or up.
  bool isBack;

  /// Whether it is out to the right or down.
  bool isAhead;

  /// [value] is from -1, left or up, to 1.
  void move(double value) {
    isBack = value < (isBack ? -_in : -_out);
    isAhead = value > (isAhead ? _in : _out);
  }
}
