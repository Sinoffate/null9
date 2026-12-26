import 'hold_trigger.dart';

/// Why a [Hotkey] can't be used.
enum HotkeyProblem {
  /// Typing a text would set it off.
  types,

  /// Ctrl, Shift, Alt or Caps Lock without another key.
  incomplete,
}

/// A key or mouse button that sets off an action when it is pressed, with any of Ctrl,
/// Shift and Alt.
class Hotkey {
  const Hotkey(
    this.trigger, {
    this.ctrl = false,
    this.shift = false,
    this.alt = false,
  });

  /// Reads what [id] wrote. Null for anything else.
  static Hotkey? fromId(String id) {
    final parts = id.split('+');
    final trigger = HoldTrigger.fromId(parts.last);
    if (trigger == null) return null;
    final hotkey = Hotkey(
      trigger,
      ctrl: parts.contains('ctrl'),
      shift: parts.contains('shift'),
      alt: parts.contains('alt'),
    );
    return hotkey.id == id ? hotkey : null;
  }

  final HoldTrigger trigger;
  final bool ctrl;
  final bool shift;

  /// The left Alt key. The right one types characters on many keyboards.
  final bool alt;

  /// Saved with the person's settings, so it must never change.
  String get id => [
    if (ctrl) 'ctrl',
    if (shift) 'shift',
    if (alt) 'alt',
    trigger.id,
  ].join('+');

  String get label => [
    if (ctrl) 'Ctrl',
    if (shift) 'Shift',
    if (alt) 'Alt',
    trigger.label,
  ].join(' + ');

  static const _incomplete = {
    HoldKey.controlLeft,
    HoldKey.controlRight,
    HoldKey.shiftLeft,
    HoldKey.shiftRight,
    HoldKey.altLeft,
    HoldKey.altRight,
    HoldKey.capsLock,
  };

  static const _writing = {
    HoldKey.insert,
    HoldKey.delete,
    HoldKey.home,
    HoldKey.end,
    HoldKey.pageUp,
    HoldKey.pageDown,
    HoldKey.arrowUp,
    HoldKey.arrowDown,
    HoldKey.arrowLeft,
    HoldKey.arrowRight,
  };

  /// Null if it can be used.
  HotkeyProblem? get problem {
    if (_incomplete.contains(trigger)) return HotkeyProblem.incomplete;
    if (ctrl || alt) return null;
    return switch (trigger) {
      HoldKey(typesText: true) => HotkeyProblem.types,
      _ => null,
    };
  }

  /// People press it while writing, so the app should warn.
  bool get isUsedInWriting => !ctrl && !alt && _writing.contains(trigger);

  @override
  bool operator ==(Object other) => other is Hotkey && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Hotkey($id)';
}
