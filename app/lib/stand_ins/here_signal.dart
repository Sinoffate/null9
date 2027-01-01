import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../api/null9_api.dart';

/// Hears when someone uses Null9: a key, a click or a touch in a window of it that is in front.
/// An open window alone says nothing, and neither do keys that only the system hands on, such
/// as those for push to talk.
///
/// It hears that something was pressed, and not what. Nothing of it is kept.
class AppUse with WidgetsBindingObserver {
  AppUse() {
    WidgetsBinding.instance.addObserver(this);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    HardwareKeyboard.instance.addHandler(_onKey);
    SemanticsBinding.instance.addSemanticsActionListener(_onSemantics);
  }

  final _uses = StreamController<({bool isFirst})>.broadcast(sync: true);

  /// `isFirst` is for the first use since Null9 started or came to the front.
  Stream<({bool isFirst})> get uses => _uses.stream;

  bool _isFirst = true;

  void _used() {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final isFirst = _isFirst;
    _isFirst = false;
    _uses.add((isFirst: isFirst));
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _used();
  }

  bool _onKey(KeyEvent event) {
    // Flutter makes up the others, such as for a key that was held while the window came to
    // the front.
    if (event is KeyDownEvent && !event.synthesized) _used();
    return false;
  }

  /// The touch of someone with a screen reader arrives only as this.
  void _onSemantics(SemanticsActionEvent event) {
    if (_pressed.contains(event.type)) _used();
  }

  /// Without those that a screen reader can send by itself, such as for what it reads now.
  static const _pressed = {
    SemanticsAction.tap,
    SemanticsAction.longPress,
    SemanticsAction.increase,
    SemanticsAction.decrease,
    SemanticsAction.setText,
    SemanticsAction.dismiss,
    SemanticsAction.customAction,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _isFirst = true;
  }

  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    HardwareKeyboard.instance.removeHandler(_onKey);
    SemanticsBinding.instance.removeSemanticsActionListener(_onSemantics);
    unawaited(_uses.close());
  }
}

/// Tells the server that someone uses this device, which keeps a [stand-in](../../../docs/stepping-in.md)
/// from getting the servers of this person: with the first use, and then once an hour at most.
/// If that doesn't arrive, it tries again until it does.
///
/// It says nothing but that. It runs for everyone, since the app can't know who will pick a
/// stand-in, and a device that stays silent could cost someone their server.
class HereSignal {
  HereSignal(this._say, {required Stream<({bool isFirst})> uses}) {
    _listening = uses.listen(_onUse);
  }

  static const every = Duration(hours: 1);
  static const _firstWait = Duration(seconds: 30);
  static const _longestWait = Duration(minutes: 10);

  final Future<void> Function() _say;
  late final StreamSubscription<void> _listening;

  /// Runs while the server needs to hear nothing more.
  Timer? _rest;
  Timer? _again;
  Duration _wait = _firstWait;
  bool _isSaying = false;
  bool _isDisposed = false;

  final _isWaiting = ValueNotifier(false);

  /// Whether someone was here and the server doesn't know it yet, because it didn't answer.
  ValueListenable<bool> get isWaiting => _isWaiting;

  void _onUse(({bool isFirst}) use) {
    if (_isSaying || _isWaiting.value) return;
    if (use.isFirst || _rest == null) unawaited(_tell());
  }

  /// To call after every new connection.
  void reconnected() {
    if (_isWaiting.value) unawaited(_tell());
  }

  Future<void> _tell() async {
    if (_isSaying) return;
    _isSaying = true;
    _again?.cancel();
    var hasArrived = true;
    try {
      await _say();
    } on ApiException catch (error) {
      // An older server doesn't know it, and the session is over for one that signed out.
      hasArrived = const {
        ApiProblem.notFound,
        ApiProblem.signedOut,
      }.contains(error.problem);
    } finally {
      _isSaying = false;
    }
    if (_isDisposed) return;
    _isWaiting.value = !hasArrived;
    if (hasArrived) {
      _wait = _firstWait;
      _rest?.cancel();
      _rest = Timer(every, () => _rest = null);
    } else {
      _again = Timer(_wait, () => unawaited(_tell()));
      _wait = _wait * 2 > _longestWait ? _longestWait : _wait * 2;
    }
  }

  void dispose() {
    _isDisposed = true;
    unawaited(_listening.cancel());
    _rest?.cancel();
    _again?.cancel();
    _isWaiting.dispose();
  }
}
