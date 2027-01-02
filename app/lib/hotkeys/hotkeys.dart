import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:global_keys/global_keys.dart';

import '../call/call_service.dart';
import '../voice_input/voice_input.dart';
import '../voice_input/voice_settings.dart';
import 'hotkey_choices.dart';

/// Watches a person's hotkeys, and tells which action one of them asks for.
class Hotkeys extends ChangeNotifier {
  Hotkeys({
    required this.voice,
    required this._watchers,
    required this._save,
    this._choices = const HotkeyChoices(),
  }) {
    _subscriptions = [
      _watchers.hotkeys.presses.listen(_onPress),
      _watchers.held.changes.listen(_onHeld),
      for (final lost in [_watchers.hotkeys.lost, _watchers.held.lost])
        lost.listen((_) => unawaited(_watch())),
    ];
    voice.addListener(_tellSystem);
    voice.calls.state.addListener(_onCall);
    voice.calls.streaming.state.addListener(_onCall);
    _tellSystem();
  }

  /// Has the talk key, which shares the keyboard with the hotkeys.
  final VoiceInput voice;
  final KeyWatchers _watchers;

  /// Keeps the choices on this device.
  final void Function(HotkeyChoices choices) _save;

  late final List<StreamSubscription<void>> _subscriptions;
  final _presses = StreamController<HotkeyUse>.broadcast();
  final _holds = StreamController<(HotkeyUse, HeldSign)>.broadcast(sync: true);
  var _results = const <String, StartResult>{};
  var _isInCall = false;
  var _isSignedIn = false;
  var _takesScreenshots = false;
  var _isStreaming = false;
  var _isDisposed = false;

  /// Counts starts, so that an older one still in progress gives way.
  var _turn = 0;

  /// How long after choosing a key the hotkeys stay quiet. The system can report the press
  /// that chose it a little later than the window did.
  static const afterChoosing = Duration(milliseconds: 300);
  void Function(HotkeyUse taken)? _onTaken;
  var _isQuiet = false;
  Timer? _quiet;

  /// The action whose key was pressed. Each press comes once.
  Stream<HotkeyUse> get presses => _presses.stream;

  /// What happens to the keys that the person holds, other than to talk.
  Stream<(HotkeyUse, HeldSign)> get holds => _holds.stream;

  HotkeyChoices get choices => _choices;
  HotkeyChoices _choices;

  /// What came of asking the system for this action's key, or null before that was tried.
  StartResult? resultOf(HotkeyUse action) =>
      action == HotkeyAction.talk ? voice.keyResult : _results[action.id];

  /// What the key for [action] is called here. Null without one.
  String? labelOf(HotkeyUse action) => switch (_results[action.id]) {
    Watching(:final chosenByDesktop?) when _choices[action] != null =>
      chosenByDesktop,
    _ => _choices[action]?.label,
  };

  /// The change that the person refused in the desktop's prompt, until the next change.
  (HotkeyUse, Hotkey)? get refused => _refused;
  (HotkeyUse, Hotkey)? _refused;

  /// Without this, the hotkeys that need someone signed in only work in a call.
  set isSignedIn(bool isSignedIn) =>
      _switchKeys(() => _isSignedIn = isSignedIn);

  /// Whether [HotkeyAction.screenshot] does anything. Until it is set, its key is nobody's.
  bool get takesScreenshots => _takesScreenshots;
  set takesScreenshots(bool takes) {
    if (_isDisposed || takes == _takesScreenshots) return;
    _switchKeys(() => _takesScreenshots = takes);
    _tellSystem();
    notifyListeners();
  }

  /// Does [change], and watches again if it makes other keys work now.
  void _switchKeys(VoidCallback change) {
    final (old, oldHeld) = (_wantedNow, _heldNow);
    change();
    if (!mapEquals(old, _wantedNow) || !mapEquals(oldHeld, _heldNow)) {
      unawaited(_watch());
    }
  }

  /// What the system is asked about during a call.
  Map<String, Hotkey> _wantedOf(HotkeyChoices choices) =>
      {...choices.duringCall}..removeWhere(
        (id, _) => id == HotkeyAction.screenshot.id && !_takesScreenshots,
      );

  Map<String, Hotkey> get _wantedNow =>
      _isInCall ? _wantedOf(_choices) : _outsideCall;

  /// What the person can hold now.
  Map<String, HoldTrigger> get _heldNow => _isInCall
      ? _choices.held
      : _isStreaming
      ? _choices.heldWhileStreaming
      : const {};

  Future<void> _startHeld(Map<String, HoldTrigger> keys) async => keys.isEmpty
      ? await _watchers.held.stop()
      : await _watchers.held.start(keys);

  bool _worksOutsideCall(HotkeyUse use) => switch (use.reach) {
    HotkeyReach.always => use != HotkeyAction.screenshot || _takesScreenshots,
    HotkeyReach.signedIn => _isSignedIn,
    HotkeyReach.streaming => _isStreaming,
    HotkeyReach.call || HotkeyReach.app => false,
  };

  /// What the system watches without a call: only what works then, so that other apps keep
  /// the rest. A desktop on Wayland has to be asked for all keys at once, forgets what a
  /// request leaves out, and keeps every key from other apps. So there it is all of them
  /// for the key for screenshots and, during a stream, for that of the pause card.
  /// Otherwise it is nothing.
  Map<String, Hotkey> get _outsideCall {
    if (_watchers.asksForAllAtOnce) {
      final wanted = _wantedOf(_choices);
      final isNeeded =
          wanted.containsKey(HotkeyAction.screenshot.id) ||
          _isStreaming && wanted.containsKey(HotkeyAction.cover.id);
      return isNeeded ? wanted : const {};
    }
    return {..._choices.outsideCall}
      ..removeWhere((id, _) => !_worksOutsideCall(HotkeyUse.fromId(id)!));
  }

  /// Whether even those that work without a call do nothing outside one.
  bool get restsOutsideCalls =>
      _watchers.asksForAllAtOnce &&
      !_wantedOf(_choices).containsKey(HotkeyAction.screenshot.id);

  Future<void> change(HotkeyChoices choices) async {
    final old = _choices;
    _set(choices);
    for (final use in choices.uses) {
      if (choices[use] != old[use]) {
        voice.giveUpKey(choices[use]!.trigger);
      }
    }
    if (mapEquals(_wantedOf(old), _wantedOf(choices)) &&
        mapEquals(old.held, choices.held)) {
      return;
    }
    // Desktops on Wayland ask for permission the first time. Ask while the person is in
    // the settings, not in the middle of their next call.
    await _watch(triesAll: true);
    if (_choices != choices) return;
    for (final action in choices.uses) {
      final hotkey = choices[action]!;
      if (hotkey == old[action]) continue;
      if (_results[action.id] is! Refused) continue;
      _set(choices.having(action, old[action]));
      _refused = (action, hotkey);
      notifyListeners();
      return _watch(triesAll: true);
    }
  }

  void _set(HotkeyChoices choices) {
    _choices = choices;
    _refused = null;
    _save(choices);
    _tellSystem();
    notifyListeners();
  }

  /// Until [endChoosing], no hotkey does anything. [onTaken] hears about a key that the
  /// desktop keeps from the window, because it belongs to that action already.
  void beginChoosing(void Function(HotkeyUse taken) onTaken) {
    _quiet?.cancel();
    _isQuiet = true;
    _onTaken = onTaken;
  }

  void endChoosing() {
    _onTaken = null;
    _quiet?.cancel();
    _quiet = Timer(afterChoosing, () => _isQuiet = false);
  }

  /// Handles a key that this app's window received, while [held] are down. Returns whether
  /// it was a hotkey. With [onlyInCall], those for the window do nothing, because the key is
  /// for something else.
  bool pressInWindow(
    KeyEvent event,
    Set<PhysicalKeyboardKey> held, {
    bool onlyInCall = false,
  }) {
    // Right Alt is AltGr, which types characters.
    if (_isQuiet ||
        event is! KeyDownEvent ||
        held.contains(PhysicalKeyboardKey.altRight)) {
      return false;
    }
    final key = HoldKey.fromUsb(event.physicalKey.usbHidUsage);
    if (key == null) return false;
    final pressed = Hotkey(
      key,
      ctrl:
          held.contains(PhysicalKeyboardKey.controlLeft) ||
          held.contains(PhysicalKeyboardKey.controlRight),
      shift:
          held.contains(PhysicalKeyboardKey.shiftLeft) ||
          held.contains(PhysicalKeyboardKey.shiftRight),
      alt: held.contains(PhysicalKeyboardKey.altLeft),
    );
    for (final action in _choices.uses) {
      // Nothing tells for certain that the window hears about the release.
      if (action.isHeld || _choices[action] != pressed) continue;
      if (onlyInCall && action.reach != HotkeyReach.call) return false;
      // The system reports this press as well, so it must not count here too.
      final works = switch (action.reach) {
        HotkeyReach.app => true,
        HotkeyReach.call => _isInCall,
        HotkeyReach.signedIn => _isInCall || _isSignedIn,
        HotkeyReach.streaming => _isInCall || _isStreaming,
        HotkeyReach.always => _worksOutsideCall(action),
      };
      final isWatched =
          _results[action.id] is Watching &&
          (_isInCall
              ? action.reach != HotkeyReach.app
              : _outsideCall.containsKey(action.id));
      if (!works || isWatched) return false;
      _presses.add(action);
      return true;
    }
    return false;
  }

  void _onPress(String id) {
    final action = HotkeyUse.fromId(id);
    if (action == null) return;
    if (_isQuiet) {
      _onTaken?.call(action);
    } else if (_isInCall || _worksOutsideCall(action)) {
      _presses.add(action);
    }
  }

  void _onHeld((String, HeldSign) change) {
    final (id, sign) = change;
    final action = HotkeyUse.fromId(id);
    if (action == null) return;
    if (sign == HeldSign.down) {
      if (_isQuiet) return _onTaken?.call(action);
      if (!_isInCall && !_worksOutsideCall(action)) return;
    }
    _holds.add((action, sign));
  }

  void _tellSystem() => _watchers.onChosen?.call(
    talkKey: voice.settings.mode == VoiceMode.pushToTalk
        ? voice.settings.talkKey
        : null,
    held: _choices.held,
    hotkeys: _wantedOf(_choices),
  );

  void _onCall() {
    final isInCall = switch (voice.calls.state.value.phase) {
      CallPhase.inCall || CallPhase.reconnecting => true,
      CallPhase.idle || CallPhase.joining => false,
    };
    final isStreaming = voice.calls.streaming.state.value.isOn;
    if (isInCall == _isInCall && isStreaming == _isStreaming) return;
    if (isInCall == _isInCall) {
      return _switchKeys(() => _isStreaming = isStreaming);
    }
    _isInCall = isInCall;
    _isStreaming = isStreaming;
    unawaited(_watch());
  }

  Future<void> _stop() =>
      Future.wait([_watchers.hotkeys.stop(), _watchers.held.stop()]);

  /// Watches the hotkeys that work now. [triesAll] also tries the others for a moment, to
  /// find out whether they will work.
  Future<void> _watch({bool triesAll = false}) async {
    final turn = ++_turn;
    final wanted = _wantedOf(_choices);
    if (_isInCall || triesAll) {
      final [pressed, held] = await Future.wait([
        _watchers.hotkeys.start(wanted),
        _watchers.held.start(_choices.held),
      ]);
      if (turn != _turn || _isDisposed) return;
      _results = {...pressed, ...held};
    }
    if (!_isInCall) {
      final outside = _outsideCall;
      final held = _heldNow;
      if (outside.isEmpty) {
        await (_watchers.hotkeys.stop(), _startHeld(held)).wait;
      } else if (triesAll && mapEquals(outside, wanted)) {
        await _startHeld(held);
      } else {
        final (results, _) = await (
          _watchers.hotkeys.start(outside),
          _startHeld(held),
        ).wait;
        if (turn != _turn) return;
        _results = {..._results, ...results};
      }
    }
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _quiet?.cancel();
    voice.removeListener(_tellSystem);
    voice.calls.state.removeListener(_onCall);
    voice.calls.streaming.state.removeListener(_onCall);
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_stop());
    unawaited(_presses.close());
    unawaited(_holds.close());
    super.dispose();
  }
}
