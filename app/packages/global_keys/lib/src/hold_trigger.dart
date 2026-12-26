/// The key or mouse button a person holds to talk.
///
/// A key is a place on the keyboard, not a letter: the key right of Tab is [HoldKey.q] on
/// every layout.
sealed class HoldTrigger {
  /// Saved with the person's settings, so it must never change.
  String get id;

  /// The name on a US keyboard.
  String get label;

  static HoldTrigger? fromId(String id) {
    for (final trigger in <HoldTrigger>[
      ...HoldKey.values,
      ...HoldButton.values,
    ]) {
      if (trigger.id == id) return trigger;
    }
    return null;
  }
}

/// Left and right click are left out, because they would open the microphone all the time.
enum HoldButton implements HoldTrigger {
  middle('mouse-middle', 'Middle mouse button', x11: 2, windows: 0x04),
  back('mouse-back', 'Mouse back button', x11: 8, windows: 0x05),
  forward('mouse-forward', 'Mouse forward button', x11: 9, windows: 0x06);

  const HoldButton(
    this.id,
    this.label, {
    required this.x11,
    required this.windows,
  });

  @override
  final String id;
  @override
  final String label;

  /// The X11 button number.
  final int x11;

  /// The Windows virtual-key code.
  final int windows;
}

enum HoldKey implements HoldTrigger {
  a('a', 'A', usb: 0x04, linux: 30, typed: 'a'),
  b('b', 'B', usb: 0x05, linux: 48, typed: 'b'),
  c('c', 'C', usb: 0x06, linux: 46, typed: 'c'),
  d('d', 'D', usb: 0x07, linux: 32, typed: 'd'),
  e('e', 'E', usb: 0x08, linux: 18, typed: 'e'),
  f('f', 'F', usb: 0x09, linux: 33, typed: 'f'),
  g('g', 'G', usb: 0x0a, linux: 34, typed: 'g'),
  h('h', 'H', usb: 0x0b, linux: 35, typed: 'h'),
  i('i', 'I', usb: 0x0c, linux: 23, typed: 'i'),
  j('j', 'J', usb: 0x0d, linux: 36, typed: 'j'),
  k('k', 'K', usb: 0x0e, linux: 37, typed: 'k'),
  l('l', 'L', usb: 0x0f, linux: 38, typed: 'l'),
  m('m', 'M', usb: 0x10, linux: 50, typed: 'm'),
  n('n', 'N', usb: 0x11, linux: 49, typed: 'n'),
  o('o', 'O', usb: 0x12, linux: 24, typed: 'o'),
  p('p', 'P', usb: 0x13, linux: 25, typed: 'p'),
  q('q', 'Q', usb: 0x14, linux: 16, typed: 'q'),
  r('r', 'R', usb: 0x15, linux: 19, typed: 'r'),
  s('s', 'S', usb: 0x16, linux: 31, typed: 's'),
  t('t', 'T', usb: 0x17, linux: 20, typed: 't'),
  u('u', 'U', usb: 0x18, linux: 22, typed: 'u'),
  v('v', 'V', usb: 0x19, linux: 47, typed: 'v'),
  w('w', 'W', usb: 0x1a, linux: 17, typed: 'w'),
  x('x', 'X', usb: 0x1b, linux: 45, typed: 'x'),
  y('y', 'Y', usb: 0x1c, linux: 21, typed: 'y'),
  z('z', 'Z', usb: 0x1d, linux: 44, typed: 'z'),
  digit1('1', '1', usb: 0x1e, linux: 2, typed: '1'),
  digit2('2', '2', usb: 0x1f, linux: 3, typed: '2'),
  digit3('3', '3', usb: 0x20, linux: 4, typed: '3'),
  digit4('4', '4', usb: 0x21, linux: 5, typed: '4'),
  digit5('5', '5', usb: 0x22, linux: 6, typed: '5'),
  digit6('6', '6', usb: 0x23, linux: 7, typed: '6'),
  digit7('7', '7', usb: 0x24, linux: 8, typed: '7'),
  digit8('8', '8', usb: 0x25, linux: 9, typed: '8'),
  digit9('9', '9', usb: 0x26, linux: 10, typed: '9'),
  digit0('0', '0', usb: 0x27, linux: 11, typed: '0'),
  space('space', 'Space', usb: 0x2c, linux: 57, typed: 'space'),
  minus('minus', '-', usb: 0x2d, linux: 12, typed: 'minus'),
  equal('equal', '=', usb: 0x2e, linux: 13, typed: 'equal'),
  bracketLeft('bracket-left', '[', usb: 0x2f, linux: 26, typed: 'bracketleft'),
  bracketRight(
    'bracket-right',
    ']',
    usb: 0x30,
    linux: 27,
    typed: 'bracketright',
  ),
  backslash('backslash', r'\', usb: 0x31, linux: 43, typed: 'backslash'),
  semicolon('semicolon', ';', usb: 0x33, linux: 39, typed: 'semicolon'),
  quote('quote', "'", usb: 0x34, linux: 40, typed: 'apostrophe'),
  backquote('backquote', '`', usb: 0x35, linux: 41, typed: 'grave'),
  comma('comma', ',', usb: 0x36, linux: 51, typed: 'comma'),
  period('period', '.', usb: 0x37, linux: 52, typed: 'period'),
  slash('slash', '/', usb: 0x38, linux: 53, typed: 'slash'),
  capsLock('caps-lock', 'Caps Lock', usb: 0x39, linux: 58, vk: 0x14),
  f1('f1', 'F1', usb: 0x3a, linux: 59, vk: 0x70, shortcut: 'F1'),
  f2('f2', 'F2', usb: 0x3b, linux: 60, vk: 0x71, shortcut: 'F2'),
  f3('f3', 'F3', usb: 0x3c, linux: 61, vk: 0x72, shortcut: 'F3'),
  f4('f4', 'F4', usb: 0x3d, linux: 62, vk: 0x73, shortcut: 'F4'),
  f5('f5', 'F5', usb: 0x3e, linux: 63, vk: 0x74, shortcut: 'F5'),
  f6('f6', 'F6', usb: 0x3f, linux: 64, vk: 0x75, shortcut: 'F6'),
  f7('f7', 'F7', usb: 0x40, linux: 65, vk: 0x76, shortcut: 'F7'),
  f8('f8', 'F8', usb: 0x41, linux: 66, vk: 0x77, shortcut: 'F8'),
  f9('f9', 'F9', usb: 0x42, linux: 67, vk: 0x78, shortcut: 'F9'),
  f10('f10', 'F10', usb: 0x43, linux: 68, vk: 0x79, shortcut: 'F10'),
  f11('f11', 'F11', usb: 0x44, linux: 87, vk: 0x7a, shortcut: 'F11'),
  f12('f12', 'F12', usb: 0x45, linux: 88, vk: 0x7b, shortcut: 'F12'),
  scrollLock('scroll-lock', 'Scroll Lock', usb: 0x47, linux: 70, vk: 0x91),
  pause('pause', 'Pause', usb: 0x48, linux: 119, vk: 0x13, shortcut: 'Pause'),
  insert(
    'insert',
    'Insert',
    usb: 0x49,
    linux: 110,
    vk: 0x2d,
    shortcut: 'Insert',
  ),
  home('home', 'Home', usb: 0x4a, linux: 102, vk: 0x24, shortcut: 'Home'),
  pageUp(
    'page-up',
    'Page Up',
    usb: 0x4b,
    linux: 104,
    vk: 0x21,
    shortcut: 'Page_Up',
  ),
  delete(
    'delete',
    'Delete',
    usb: 0x4c,
    linux: 111,
    vk: 0x2e,
    shortcut: 'Delete',
  ),
  end('end', 'End', usb: 0x4d, linux: 107, vk: 0x23, shortcut: 'End'),
  pageDown(
    'page-down',
    'Page Down',
    usb: 0x4e,
    linux: 109,
    vk: 0x22,
    shortcut: 'Page_Down',
  ),
  arrowRight(
    'arrow-right',
    'Right',
    usb: 0x4f,
    linux: 106,
    vk: 0x27,
    shortcut: 'Right',
  ),
  arrowLeft(
    'arrow-left',
    'Left',
    usb: 0x50,
    linux: 105,
    vk: 0x25,
    shortcut: 'Left',
  ),
  arrowDown(
    'arrow-down',
    'Down',
    usb: 0x51,
    linux: 108,
    vk: 0x28,
    shortcut: 'Down',
  ),
  arrowUp('arrow-up', 'Up', usb: 0x52, linux: 103, vk: 0x26, shortcut: 'Up'),
  // Windows gives the number pad other codes while Num Lock is off, so they are left out.
  numpadDivide(
    'numpad-divide',
    'Number pad /',
    usb: 0x54,
    linux: 98,
    vk: 0x6f,
    shortcut: 'KP_Divide',
  ),
  numpadMultiply(
    'numpad-multiply',
    'Number pad *',
    usb: 0x55,
    linux: 55,
    vk: 0x6a,
    shortcut: 'KP_Multiply',
  ),
  numpadSubtract(
    'numpad-subtract',
    'Number pad -',
    usb: 0x56,
    linux: 74,
    vk: 0x6d,
    shortcut: 'KP_Subtract',
  ),
  numpadAdd(
    'numpad-add',
    'Number pad +',
    usb: 0x57,
    linux: 78,
    vk: 0x6b,
    shortcut: 'KP_Add',
  ),
  f13('f13', 'F13', usb: 0x68, linux: 183, vk: 0x7c, shortcut: 'F13'),
  f14('f14', 'F14', usb: 0x69, linux: 184, vk: 0x7d, shortcut: 'F14'),
  f15('f15', 'F15', usb: 0x6a, linux: 185, vk: 0x7e, shortcut: 'F15'),
  f16('f16', 'F16', usb: 0x6b, linux: 186, vk: 0x7f, shortcut: 'F16'),
  controlLeft('control-left', 'Left Ctrl', usb: 0xe0, linux: 29, vk: 0xa2),
  shiftLeft('shift-left', 'Left Shift', usb: 0xe1, linux: 42, vk: 0xa0),
  altLeft('alt-left', 'Left Alt', usb: 0xe2, linux: 56, vk: 0xa4),
  controlRight('control-right', 'Right Ctrl', usb: 0xe4, linux: 97, vk: 0xa3),
  shiftRight('shift-right', 'Right Shift', usb: 0xe5, linux: 54, vk: 0xa1),
  altRight('alt-right', 'Right Alt', usb: 0xe6, linux: 100, vk: 0xa5);

  const HoldKey(
    this.id,
    this.label, {
    required this.usb,
    required this.linux,
    this.vk,
    this.typed,
    this.shortcut,
  }) : assert(
         (vk == null) == (typed != null),
         'a key types a character or has a fixed code',
       );

  @override
  final String id;
  @override
  final String label;

  /// The key's number in the USB keyboard standard, which Flutter reports for each press.
  final int usb;

  /// The key's number in the Linux kernel. X11 adds 8 to it.
  final int linux;

  /// The Windows virtual-key code, for keys that have the same one on every layout.
  final int? vk;

  /// The X name of the character this key types on a US keyboard.
  final String? typed;

  /// The X name of a key that types nothing.
  final String? shortcut;

  /// Holding a key like this also types into whatever is in front, so the app should warn.
  bool get typesText => switch (this) {
    numpadDivide || numpadMultiply || numpadSubtract || numpadAdd => true,
    _ => typed != null,
  };

  /// The name for the desktop's shortcut service, or null if it can't use this key.
  String? get shortcutName => shortcut ?? typed;

  /// The key for a press that Flutter reports, or null if it can't be used.
  static HoldKey? fromUsb(int usage) {
    const keyboardPage = 0x00070000;
    for (final key in values) {
      if (key.usb | keyboardPage == usage) return key;
    }
    return null;
  }
}
