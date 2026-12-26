import 'package:global_keys/global_keys.dart';
import 'package:test/test.dart';

void main() {
  test('reads back what it saved, also for a key named like a sign', () {
    for (final (key, id, label) in [
      (const Hotkey(HoldKey.f9), 'f9', 'F9'),
      (
        const Hotkey(HoldKey.m, ctrl: true, shift: true),
        'ctrl+shift+m',
        'Ctrl + Shift + M',
      ),
      (
        const Hotkey(HoldKey.arrowDown, alt: true),
        'alt+arrow-down',
        'Alt + Down',
      ),
      (
        const Hotkey(HoldButton.back, alt: true),
        'alt+mouse-back',
        'Alt + Mouse back button',
      ),
      (
        const Hotkey(HoldKey.numpadAdd, ctrl: true),
        'ctrl+numpad-add',
        'Ctrl + Number pad +',
      ),
    ]) {
      expect(key.id, id);
      expect(key.label, label);
      expect(Hotkey.fromId(id), key);
    }
  });

  test('refuses an id it would not have written', () {
    for (final id in ['', 'ctrl', 'shift+ctrl+m', 'ctrl+ctrl+m', 'ctrl+?']) {
      expect(Hotkey.fromId(id), isNull, reason: id);
    }
  });

  test('a key that types needs Ctrl or Alt', () {
    for (final key in [HoldKey.m, HoldKey.digit1, HoldKey.space]) {
      expect(Hotkey(key).problem, HotkeyProblem.types);
      expect(Hotkey(key, shift: true).problem, HotkeyProblem.types);
      expect(Hotkey(key, ctrl: true).problem, isNull);
      expect(Hotkey(key, alt: true).problem, isNull);
    }
    for (final key in [
      HoldKey.numpadDivide,
      HoldKey.numpadMultiply,
      HoldKey.numpadSubtract,
      HoldKey.numpadAdd,
    ]) {
      expect(Hotkey(key).problem, HotkeyProblem.types);
    }
    expect(const Hotkey(HoldKey.f9).problem, isNull);
    expect(const Hotkey(HoldButton.back).problem, isNull);
  });

  test('Ctrl, Shift, Alt and Caps Lock are not hotkeys by themselves', () {
    for (final key in [
      HoldKey.controlLeft,
      HoldKey.controlRight,
      HoldKey.shiftLeft,
      HoldKey.shiftRight,
      HoldKey.altLeft,
      HoldKey.altRight,
      HoldKey.capsLock,
    ]) {
      expect(Hotkey(key).problem, HotkeyProblem.incomplete);
      expect(Hotkey(key, alt: true).problem, HotkeyProblem.incomplete);
    }
  });

  test('knows the keys that people press while writing', () {
    expect(const Hotkey(HoldKey.delete).isUsedInWriting, isTrue);
    expect(const Hotkey(HoldKey.home, shift: true).isUsedInWriting, isTrue);
    expect(const Hotkey(HoldKey.home, alt: true).isUsedInWriting, isFalse);
    expect(const Hotkey(HoldKey.f9).isUsedInWriting, isFalse);
  });
}
