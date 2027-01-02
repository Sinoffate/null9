import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../state/settings.dart';
import 'pads.dart';
import 'pick.dart';

/// What the person used last. The bottom line shows its signs.
enum BigDevice { mouse, keys, pad }

/// What the open server page does for the big screen, whether that or the normal view is
/// shown.
abstract interface class BigHome {
  /// Mutes or unmutes. Null while the person can't.
  Future<void> Function()? get mute;
  Future<void> Function()? get deafen;

  /// Whether the person has to hold something to be heard, and can.
  bool get holdsToTalk;

  /// Opens the microphone of someone who holds something to talk, and closes it.
  void hold(bool isHeld);

  /// Closes it at once.
  void letGo();

  /// Leads from the normal view back to the big screen.
  void backToBig();
}

/// The pages of the big screen, as far as what stands around them needs to know.
abstract interface class BigView {
  /// Right of every page and question.
  Widget side(BuildContext context);

  /// Whether a picture fills the screen, with nothing beside it.
  bool get isFull;

  /// Whether a message stands over the page.
  bool get isAsking;

  /// What "back" does here. Null if nothing should be said about it.
  String? get backHint;

  /// One step back. On the first page, this opens "More".
  void back();

  /// Whether a step back stays on the big screen. On the first page it doesn't.
  bool get canGoBack;

  /// Takes a press for itself, such as the one that only shows the controls of a stream.
  bool takes(PadButton button);

  /// Shows the call, or what the person watches.
  void openCall();
  void openWatching([int? shareId]);
  void watch(String channelId, String userId, {String? streamId});
}

/// Null9 on a TV or a handheld, with a gamepad or a few keys.
///
/// It turns buttons and keys into moves of the selection, which is the usual focus of the app.
/// Gamepads are read only while this mode is chosen and Null9 is in front.
class BigScreen extends ChangeNotifier with WidgetsBindingObserver {
  BigScreen(this.settings, {this.pads}) {
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = WidgetsBinding.instance.lifecycleState;
    settings.addListener(_follow);
    _presses = pads?.presses.listen(
      // What a press does may close the gamepads, which then say that all of it is let go.
      (press) => scheduleMicrotask(() {
        if (_isDisposed || press.isDown && !_reads) return;
        _press(press.button, isDown: press.isDown, by: BigDevice.pad);
      }),
    );
    pads?.signs.addListener(_onPads);
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
    _follow();
  }

  /// Saved on people's devices as the chosen interface, so it stays as it is.
  static const id = 'big_screen';

  final Settings settings;
  final Pads? pads;
  late final StreamSubscription<PadPress>? _presses;
  AppLifecycleState? _lifecycle;

  static BigScreen? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BigScreenScope>()?.screen;

  /// Whether to ask once if this device should start here.
  bool asksToStart = false;

  // What is shown

  BigHome? home;
  BigView? _view;

  /// Null while the normal view is shown.
  BigView? get view => _view;
  bool get isShown => _view != null;

  bool get isChosen => settings.interface == id;

  void show(BigView view) {
    _view = view;
    tell();
  }

  void hide(BigView view) {
    if (_view != view) return;
    _view = null;
    _letGo();
    tell();
  }

  /// The pages belong to a session that is over. They go in the next frame, and until then
  /// nothing may ask them.
  void forget() {
    if (_view == null) return;
    _view = null;
    _letGo();
    notifyListeners();
    tell();
  }

  var _isTelling = false;

  /// Has what stands around the pages drawn again, once this frame is done.
  void tell() {
    if (_isTelling || _isDisposed) return;
    _isTelling = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _isTelling = false;
        if (_isDisposed) return;
        // Here the selection always shows, also when a mouse was used last.
        final shows = isShown || settings.isTv
            ? FocusHighlightStrategy.alwaysTraditional
            : FocusHighlightStrategy.automatic;
        if (FocusManager.instance.highlightStrategy != shows) {
          FocusManager.instance.highlightStrategy = shows;
        }
        notifyListeners();
      })
      ..ensureVisualUpdate();
  }

  // Windows of the app over the page

  /// Sees every window that opens.
  late final NavigatorObserver observer = _Windows(this);
  final _windows = <Route<dynamic>>[];
  bool get hasWindow => _windows.isNotEmpty;

  void _onWindow(Route<dynamic> route, {required bool isNew}) {
    if (isNew) {
      _windows.add(route);
      appeared();
    } else {
      _windows.remove(route);
    }
    tell();
  }

  // Which device

  BigDevice get device => _device;
  late BigDevice _device = _usual;

  /// Nobody has a mouse at a TV.
  BigDevice get _usual => settings.isTv ? BigDevice.keys : BigDevice.mouse;

  /// Whether the signs are those of a remote.
  bool get hasRemote => settings.isTv && device != BigDevice.pad;

  /// What is printed on the gamepad that was used last.
  PadSigns get signs => _signs;
  PadSigns _signs = PadSigns.places;

  void used(BigDevice device) {
    final signs = pads?.signs.value ?? _signs;
    if (device == _device && signs == _signs) return;
    _device = device;
    _signs = signs;
    tell();
  }

  /// Whether the gamepad that the person used is not there any more.
  bool get isPadGone => _isPadGone;
  var _isPadGone = false;

  void dismissPadGone() {
    _isPadGone = false;
    tell();
  }

  void _onPads() {
    final isThere = pads!.signs.value != null;
    if (isThere) {
      _isPadGone = false;
    } else if (_reads && _device == BigDevice.pad) {
      _isPadGone = true;
    }
    tell();
  }

  // In front or not

  var _reads = false;

  /// Reads gamepads only while this mode is chosen and Null9 is in front. While nobody knows
  /// whether it is, it counts as not.
  void _follow() {
    final reads = isChosen && _lifecycle == AppLifecycleState.resumed;
    if (reads != _reads) {
      _reads = reads;
      reads ? pads?.open() : pads?.close();
    }
    if (!isChosen) {
      _isPadGone = false;
      _device = _usual;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lifecycle = state;
    if (state != AppLifecycleState.resumed) _letGo();
    _follow();
  }

  // Presses

  static const _firstRepeat = Duration(milliseconds: 500);
  static const _repeat = Duration(milliseconds: 167);

  /// How long something that appeared by itself takes no press.
  static const _pause = Duration(seconds: 1);

  /// Something that opens this soon after a press is what the person asked for.
  static const _answer = Duration(milliseconds: 400);

  Timer? _repeating;
  Timer? _pausing;
  Timer? _answering;

  /// What holds the microphone open now, if anything does.
  PadButton? _talking;

  /// A window or a message opened. If nobody asked for it, it takes no press at first.
  void appeared() {
    if (_answering != null) return;
    _pausing?.cancel();
    _pausing = Timer(_pause, () => _pausing = null);
  }

  void _asked() {
    _answering?.cancel();
    _answering = Timer(_answer, () => _answering = null);
  }

  void _letGo() {
    _repeating?.cancel();
    _repeating = null;
    if (_talking == null) return;
    _talking = null;
    home?.letGo();
  }

  void _press(PadButton button, {required bool isDown, required BigDevice by}) {
    if (!isDown) {
      if (button.isDirection) {
        _repeating?.cancel();
        _repeating = null;
      }
      if (_talking == button) {
        _talking = null;
        home?.hold(false);
      }
      return;
    }
    used(by);
    if (button == PadButton.mute) return _mute(button);
    if (button == PadButton.deafen) {
      unawaited(home?.deafen?.call());
      return;
    }
    if (_pausing != null) return;
    if (button.isDirection) {
      _repeating?.cancel();
      _repeating = Timer(_firstRepeat, () {
        _repeating = Timer.periodic(_repeat, (_) => _do(button));
      });
    }
    _do(button);
  }

  void _mute(PadButton button) {
    if (home?.holdsToTalk ?? false) {
      _talk(button);
    } else {
      unawaited(home?.mute?.call());
    }
  }

  void _talk(PadButton button) {
    if (_talking != null) return;
    _talking = button;
    home?.hold(true);
  }

  /// Android asks for a step back by itself, in place of a key.
  void stepBack() {
    if (_pausing == null) _do(PadButton.back);
  }

  void _do(PadButton button) {
    final view = _view;
    final isOnPage = view != null && !hasWindow && !view.isAsking;
    if (isOnPage && view.takes(button)) return;
    switch (button) {
      case PadButton.back:
        _asked();
        if (hasWindow) {
          unawaited(observer.navigator?.maybePop());
        } else if (view != null) {
          view.back();
        } else {
          home?.backToBig();
        }
      case PadButton.select:
        _asked();
        final context = FocusManager.instance.primaryFocus?.context;
        if (context == null) return;
        final pick = Pick.at(context);
        if (pick?.isHeldToTalk ?? false) return _talk(button);
        Actions.maybeInvoke(context, const ActivateIntent());
      case PadButton.up:
        _move(TraversalDirection.up);
      case PadButton.down:
        _move(TraversalDirection.down);
      case PadButton.left:
        _move(TraversalDirection.left);
      case PadButton.right:
        _move(TraversalDirection.right);
      case PadButton.mute || PadButton.deafen:
        break;
    }
  }

  // The selection

  /// Everything but the panel of the call.
  final page = FocusScopeNode(debugLabel: 'Page of the big screen');

  /// "More", and the panel of the call.
  final beside = FocusScopeNode(debugLabel: 'Beside the big screen');

  void _move(TraversalDirection direction) {
    final now = FocusManager.instance.primaryFocus;
    if (now == null || now is FocusScopeNode) return selectFirst();
    final isAside =
        direction == TraversalDirection.left ||
        direction == TraversalDirection.right;
    final isRight = direction == TraversalDirection.right;
    final pick = Pick.at(now.context!);
    if (pick?.onTurn case final turn? when pick!.isUpright != isAside) {
      return turn(isRight || direction == TraversalDirection.up ? 1 : -1);
    }
    if (now.focusInDirection(direction) || !isShown) return;
    if (!isAside) {
      return _scroll(now, direction == TraversalDirection.down ? 1 : -1);
    }
    if (isRight && page.hasFocus) {
      if (!_selectIn(beside)) return;
    } else if (!isRight && beside.hasFocus) {
      _selectIn(page);
    }
  }

  /// Moves what is around [now] by most of what can be seen of it. That way the text of a
  /// window can be read to its end, where nothing can be selected.
  void _scroll(FocusNode now, int way) {
    ScrollableState? found;
    void look(Element element) {
      if (found != null) return;
      if (element case StatefulElement(:final ScrollableState state)
          when state.position.axis == Axis.vertical &&
              state.position.maxScrollExtent > state.position.minScrollExtent) {
        found = state;
      } else if (element.widget case Offstage(offstage: true)) {
        return;
      } else {
        element.visitChildren(look);
      }
    }

    // The nearest thing around it that scrolls, or else what its window has.
    found = Scrollable.maybeOf(now.context!, axis: Axis.vertical);
    if (found == null) now.nearestScope?.context?.visitChildElements(look);
    final position = found?.position;
    if (position == null) return;
    unawaited(
      position.animateTo(
        (position.pixels + way * position.viewportDimension * 0.7).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      ),
    );
  }

  /// Goes back to what was selected in [scope], or selects the first thing there.
  bool _selectIn(FocusScopeNode scope) {
    final last = _innermost(scope);
    if (last.focusedChild case final node? when node.canRequestFocus) {
      node.requestFocus();
      return true;
    }
    return _selectFirstIn(last);
  }

  bool _selectFirstIn(FocusScopeNode scope) {
    final all = [
      for (final node in scope.traversalDescendants)
        if (node.context != null) node,
    ];
    if (all.isEmpty) return false;
    final careful = all.where((node) => Careful.isIn(node.context!));
    (careful.firstOrNull ?? _highest(all)).requestFocus();
    return true;
  }

  static FocusNode _highest(List<FocusNode> all) => all.reduce((a, b) {
    final rows = a.rect.top - b.rect.top;
    if (rows.abs() > 8) return rows < 0 ? a : b;
    return a.rect.left <= b.rect.left ? a : b;
  });

  /// Selects the careful answer of the window or message in front, or the first thing.
  void selectFirst() {
    // What opened a window can still have the focus, and be gone by now.
    final window = switch (_windows.lastOrNull) {
      final ModalRoute<dynamic> route => route.subtreeContext,
      _ => null,
    };
    if (window != null && _selectFirstIn(_innermost(FocusScope.of(window)))) {
      return;
    }
    if (!_selectFirstIn(_innermost(page))) _selectFirstIn(beside);
  }

  /// The window, message or page in [scope] that was used last.
  static FocusScopeNode _innermost(FocusScopeNode scope) {
    var last = scope;
    var next = last.focusedChild;
    while (next is FocusScopeNode) {
      last = next;
      next = last.focusedChild;
    }
    return last;
  }

  // Keys

  static final _keys = {
    LogicalKeyboardKey.arrowUp: PadButton.up,
    LogicalKeyboardKey.arrowDown: PadButton.down,
    LogicalKeyboardKey.arrowLeft: PadButton.left,
    LogicalKeyboardKey.arrowRight: PadButton.right,
    LogicalKeyboardKey.enter: PadButton.select,
    LogicalKeyboardKey.numpadEnter: PadButton.select,
    LogicalKeyboardKey.select: PadButton.select,
    LogicalKeyboardKey.space: PadButton.select,
    LogicalKeyboardKey.escape: PadButton.back,
    LogicalKeyboardKey.goBack: PadButton.back,
    LogicalKeyboardKey.browserBack: PadButton.back,
  };

  /// What a gamepad sends on systems that make keys of its buttons.
  static final _padKeys = {
    LogicalKeyboardKey.gameButtonA: PadButton.select,
    LogicalKeyboardKey.gameButtonB: PadButton.back,
    LogicalKeyboardKey.gameButtonX: PadButton.mute,
    LogicalKeyboardKey.gameButtonY: PadButton.deafen,
  };

  KeyEventResult _onKey(KeyEvent event) {
    if (!isShown) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final button = _keys[key] ?? _padKeys[key];
    if (button == null) return KeyEventResult.ignored;
    // From the first page on a TV, Android leads to the TV's own menu.
    if (button == PadButton.back &&
        settings.isTv &&
        !hasWindow &&
        !_view!.canGoBack) {
      return KeyEventResult.ignored;
    }
    if (_isWriting &&
        !const {
          PadButton.up,
          PadButton.down,
          PadButton.back,
        }.contains(button)) {
      return KeyEventResult.ignored;
    }
    // The system repeats keys at a speed of its own, and "select" too.
    if (event is! KeyRepeatEvent) {
      _press(
        button,
        isDown: event is KeyDownEvent,
        by: _padKeys.containsKey(key) ? BigDevice.pad : BigDevice.keys,
      );
    }
    return KeyEventResult.handled;
  }

  static bool get _isWriting {
    final context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        (context.widget is EditableText ||
            context.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  var _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    settings.removeListener(_follow);
    _letGo();
    _pausing?.cancel();
    _answering?.cancel();
    unawaited(_presses?.cancel());
    pads?.signs.removeListener(_onPads);
    pads?.dispose();
    page.dispose();
    beside.dispose();
    super.dispose();
  }
}

class _Windows extends NavigatorObserver {
  _Windows(this._screen);

  final BigScreen _screen;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) {
    if (previous != null) _screen._onWindow(route, isNew: true);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previous) {
    if (previous != null) _screen._onWindow(route, isNew: false);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previous) {
    if (previous != null) _screen._onWindow(route, isNew: false);
  }
}

class BigScreenScope extends InheritedWidget {
  const BigScreenScope({super.key, required this.screen, required super.child});

  final BigScreen screen;

  @override
  bool updateShouldNotify(BigScreenScope old) => screen != old.screen;
}
