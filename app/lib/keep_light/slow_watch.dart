import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../call/call_service.dart';
import '../state/settings.dart';
import '../streamer_mode/streamer_mode.dart';

/// How far the offer to keep Null9 light is.
enum OfferStep {
  none,
  asks,

  /// The person just said yes, and can still take it back in the same place.
  accepted,
  declined,
}

/// Notices when Null9 draws too slowly while the person uses it, and then offers to keep it
/// light. It looks only at how long the app's own pictures take, and keeps and sends nothing.
class SlowWatch extends ChangeNotifier {
  SlowWatch(this._settings, this._calls, {this._now = DateTime.now}) {
    for (final one in _what) {
      one.addListener(_look);
    }
    _look();
  }

  final Settings _settings;
  final CallService _calls;
  final DateTime Function() _now;
  late final List<Listenable> _what = [
    _settings,
    _calls.state,
    _calls.streaming.state,
  ];

  /// How many slow seconds it takes.
  static const enough = 10;

  /// A picture that takes longer is slow: fewer than 30 in a second look jerky.
  static const _longest = Duration(microseconds: 33333);

  /// How long after a press, a key or the wheel the person still counts as using the app.
  static const _inUse = Duration(seconds: 3);

  bool _isLooking = false;
  bool _isSlow = false;
  OfferStep _step = OfferStep.none;

  /// Until what the answer did is no longer said.
  Timer? _untilClosed;

  /// When the person last used the app, in microseconds as the pictures have it.
  int? _lastUse;

  /// The second that the pictures below are from.
  int? _second;
  int _slowPictures = 0;
  int _quickPictures = 0;

  /// Goes up with each slow second and down with each quick one, so that a short hitch now
  /// and then never adds up.
  int _slowSeconds = 0;

  static const _saysFor = Duration(seconds: 10);

  OfferStep get step => _step;

  void accept() =>
      _answer(OfferStep.accepted, () => _settings.keepsLight = true);

  /// It never asks again on this device.
  void decline() => _answer(OfferStep.declined, _settings.refuseLight);

  void undo() {
    _settings.keepsLight = false;
    close();
  }

  void close() {
    _untilClosed?.cancel();
    _set(OfferStep.none);
  }

  void _answer(OfferStep step, VoidCallback keep) {
    _untilClosed = Timer(_saysFor, close);
    // First, because the settings tell everyone at once.
    _set(step);
    keep();
  }

  void _set(OfferStep step) {
    if (step == _step) return;
    _step = step;
    notifyListeners();
  }

  /// Nothing would change for someone whose system already asks for less motion.
  bool get _isWanted =>
      _settings.triesLater &&
      !_settings.keepsLight &&
      !_settings.refusesLight &&
      !WidgetsBinding
          .instance
          .platformDispatcher
          .accessibilityFeatures
          .disableAnimations;

  /// A share takes a lot of the computer's power itself, and others see the screen.
  void _look() {
    final mayAsk = _isWanted && !StreamerMode.sharesNow(_calls);
    _listen(mayAsk && !_isSlow);
    switch (_step) {
      case OfferStep.none when mayAsk && _isSlow:
        _set(OfferStep.asks);
      case OfferStep.asks when !mayAsk:
      // They turned it off on the page "Look" meanwhile.
      case OfferStep.accepted
          when !_settings.keepsLight && _settings.refusesLight:
        close();
      default:
    }
  }

  void _listen(bool isLooking) {
    if (isLooking == _isLooking) return;
    _isLooking = isLooking;
    final binding = WidgetsBinding.instance;
    if (isLooking) {
      binding.addTimingsCallback(_onPictures);
      binding.pointerRouter.addGlobalRoute(_onPointer);
      HardwareKeyboard.instance.addHandler(_onKey);
      return;
    }
    binding.removeTimingsCallback(_onPictures);
    binding.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _second = null;
    _slowPictures = _quickPictures = _slowSeconds = 0;
  }

  void _use() => _lastUse = _now().microsecondsSinceEpoch;

  void _onPointer(PointerEvent event) {
    // Moving the mouse over the window on the way to another one is no use of it.
    if (event is PointerDownEvent ||
        event is PointerMoveEvent ||
        event is PointerSignalEvent ||
        event is PointerPanZoomUpdateEvent) {
      _use();
    }
  }

  /// Takes no key from anyone.
  bool _onKey(KeyEvent _) {
    _use();
    return false;
  }

  /// Two pictures of the screen, where that shows fewer than 60 in a second.
  static Duration get _limit {
    final rate =
        WidgetsBinding
            .instance
            .platformDispatcher
            .views
            .firstOrNull
            ?.display
            .refreshRate ??
        0;
    return rate < 1
        ? _longest
        : Duration(
            microseconds: max(
              _longest.inMicroseconds,
              // A little less, because 59.9 is usual too.
              1900000 ~/ rate,
            ),
          );
  }

  /// Flutter hands them over about once a second.
  void _onPictures(List<FrameTiming> pictures) {
    final state = WidgetsBinding.instance.lifecycleState;
    final isInFront = state == null || state == AppLifecycleState.resumed;
    final limit = _limit;
    for (final one in pictures) {
      final at = one.timestampInMicroseconds(FramePhase.rasterFinishWallTime);
      final lastUse = _lastUse;
      if (!isInFront ||
          lastUse == null ||
          (at - lastUse).abs() > _inUse.inMicroseconds) {
        continue;
      }
      final second = at ~/ Duration.microsecondsPerSecond;
      if (second != _second) _endSecond();
      _second = second;
      // Two threads work on them at the same time, so the slower one decides.
      final took = one.buildDuration > one.rasterDuration
          ? one.buildDuration
          : one.rasterDuration;
      took > limit ? _slowPictures++ : _quickPictures++;
    }
    if (_slowSeconds < enough) return;
    _isSlow = true;
    _look();
  }

  void _endSecond() {
    if (_slowPictures > _quickPictures) {
      _slowSeconds++;
    } else if (_quickPictures > 0) {
      _slowSeconds = max(0, _slowSeconds - 1);
    }
    _slowPictures = _quickPictures = 0;
  }

  @override
  void dispose() {
    _untilClosed?.cancel();
    _listen(false);
    for (final one in _what) {
      one.removeListener(_look);
    }
    super.dispose();
  }
}
