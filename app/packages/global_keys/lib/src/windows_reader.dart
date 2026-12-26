import 'dart:ffi';

import 'hold_trigger.dart';
import 'polling_watcher.dart';

/// Windows answers "not down" when the screen is locked, and while a program running as
/// administrator is in front.
class WindowsReader implements KeyReader {
  WindowsReader._(this._keyState, this._virtualKey);

  factory WindowsReader.open() {
    final user32 = DynamicLibrary.open('user32.dll');
    return WindowsReader._(
      user32.lookupFunction<Int16 Function(Int32), int Function(int)>(
        'GetAsyncKeyState',
      ),
      user32.lookupFunction<
        Uint32 Function(Uint32, Uint32),
        int Function(int, int)
      >('MapVirtualKeyW'),
    );
  }

  final int Function(int) _keyState;
  final int Function(int, int) _virtualKey;

  @override
  bool isDown(HoldTrigger trigger) {
    final code = switch (trigger) {
      HoldButton(:final windows) => windows,
      HoldKey(:final vk?) => vk,
      // Linux numbers the character keys as the PC keyboard's scan codes, which is what
      // Windows wants here. The answer depends on the current layout.
      HoldKey(:final linux) => _virtualKey(linux, _scanCodeToVirtualKey),
    };
    // The top bit, and so the sign, says that the key is down.
    return code != 0 && _keyState(code) < 0;
  }

  static const _scanCodeToVirtualKey = 1;

  @override
  void close() {}
}
