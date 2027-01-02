import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:global_keys/global_keys.dart';

import '../state/settings.dart';
import 'half_of_day.dart';

/// Tells [Settings] when it is time for the theme of the day or of the night, while the
/// person has one for each.
///
/// It never changes while they type, press something, or have a menu or window open. Then it
/// looks again every second, and after a minute every 10 seconds. Without two themes it does nothing at all.
class DayChanger with WidgetsBindingObserver {
  DayChanger(
    this._settings, {
    DateTime Function()? now,
    Future<bool> Function()? systemSays,
  }) : _now = now ?? DateTime.now,
       _askSystem = systemSays ?? (() => KeySystem.current.saysLightOrDark());

  final Settings _settings;
  final DateTime Function() _now;

  /// Whether this system says if it is light or dark. Flutter calls it light if not.
  final Future<bool> Function() _askSystem;

  bool _hasAsked = false;
  bool _isOn = false;
  Timer? _next;

  /// How often a change that is due had to wait.
  int _waits = 0;

  static const _quiet = Duration(seconds: 3);

  /// Runs for [_quiet] after the last key.
  Timer? _typing;

  /// Phones send no keys while someone types, so this is the text that they type in.
  TextEditingController? _field;

  /// The mouse buttons and fingers that are down.
  final _pressed = <int>{};

  WidgetsBinding get _app => WidgetsBinding.instance;

  void start() {
    _settings.addListener(_follow);
    _follow();
  }

  void dispose() {
    _settings.removeListener(_follow);
    if (_isOn) _turnOff();
  }

  void _follow() {
    if (_settings.followsDay == _isOn) {
      if (_isOn) _check();
    } else if (_isOn) {
      _turnOff();
    } else {
      _turnOn();
    }
  }

  void _turnOn() {
    _isOn = true;
    _app
      ..addObserver(this)
      ..pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    FocusManager.instance.addListener(_findField);
    _findField();
    // The look changes now anyway.
    _settings.half = _due;
    _check();
  }

  void _turnOff() {
    _isOn = false;
    _app
      ..removeObserver(this)
      ..pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    FocusManager.instance.removeListener(_findField);
    _field?.removeListener(_typed);
    _field = null;
    _pressed.clear();
    _next?.cancel();
    _typing?.cancel();
  }

  Future<void> _ask() async {
    _hasAsked = true;
    // This leads to [_check] if it is news.
    _settings.systemSaysLightOrDark = await _askSystem();
  }

  HalfOfDay get _due => _settings.dayUsesTimes
      ? HalfOfDay.at(_now(), day: _settings.dayFrom, night: _settings.nightFrom)
      : _app.platformDispatcher.platformBrightness == Brightness.dark
      ? HalfOfDay.night
      : HalfOfDay.day;

  void _check() {
    _next?.cancel();
    if (_settings.dayFollowsSystem && !_hasAsked) unawaited(_ask());
    final due = _due;
    if (due != _settings.half) {
      if (_isBusy) {
        // A window can stay open for hours.
        _next = Timer(Duration(seconds: _waits++ < 60 ? 1 : 10), _check);
        return;
      }
      // This leads back here once more.
      _settings.half = due;
      return;
    }
    _waits = 0;
    // At the start of every minute, and not only at the next change, because the clock can be
    // set and a computer can sleep.
    if (_settings.dayUsesTimes) {
      _next = Timer(Duration(seconds: 60 - _now().second), _check);
    }
  }

  bool get _isBusy {
    // Another text can take the place of the last one without a change of focus.
    if (_findField()) _typed();
    return (_typing?.isActive ?? false) ||
        _pressed.isNotEmpty ||
        _hasSomethingOpen();
  }

  void _typed() {
    _typing?.cancel();
    _typing = Timer(_quiet, () {});
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent) _typed();
    return false;
  }

  void _onPointer(PointerEvent event) {
    switch (event) {
      case PointerDownEvent():
        _pressed.add(event.pointer);
      case PointerUpEvent() || PointerCancelEvent():
        _pressed.remove(event.pointer);
    }
  }

  /// Listens to the text that has the focus. Answers whether it is a new one.
  bool _findField() {
    final context = FocusManager.instance.primaryFocus?.context;
    final field = context != null && context.mounted
        ? context
              .findAncestorStateOfType<EditableTextState>()
              ?.widget
              .controller
        : null;
    if (field == _field) return false;
    _field?.removeListener(_typed);
    _field = field?..addListener(_typed);
    return field != null;
  }

  /// Whether there is a menu, a list of suggestions or a window over the app, or over one of
  /// its other windows.
  bool _hasSomethingOpen() {
    var isOpen = false;
    void look(Element element) {
      if (isOpen) return;
      if (element.widget case OverlayPortal(:final controller)) {
        isOpen = controller.isShowing;
      } else if (element case StatefulElement(:final NavigatorState state)) {
        // This only looks at the route on top, and closes nothing.
        state.popUntil((route) {
          isOpen = route is PopupRoute;
          return true;
        });
      }
      if (!isOpen) element.visitChildren(look);
    }

    _app.rootElement?.visitChildren(look);
    return isOpen;
  }

  @override
  void didChangePlatformBrightness() => _check();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // What answers on a Linux desktop can start later than this app.
    if (!_settings.systemSaysLightOrDark) _hasAsked = false;
    _check();
  }
}
