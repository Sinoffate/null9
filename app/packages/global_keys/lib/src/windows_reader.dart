import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'hold_trigger.dart';
import 'polling_watcher.dart';

/// Windows answers "not down" when the screen is locked, and while a program running as
/// administrator is in front.
class WindowsReader implements HidingKeyReader {
  WindowsReader._(
    this._keyState,
    this._virtualKey,
    this._frontWindow,
    this._processOf,
  );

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
      user32.lookupFunction<IntPtr Function(), int Function()>(
        'GetForegroundWindow',
      ),
      user32.lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId'),
    );
  }

  final int Function(int) _keyState;
  final int Function(int, int) _virtualKey;
  final int Function() _frontWindow;
  final int Function(int, Pointer<Uint32>) _processOf;
  final Pointer<Uint32> _process = calloc<Uint32>();

  @override
  int get front {
    final window = _frontWindow();
    if (window == 0) return 0;
    _process.value = 0;
    _processOf(window, _process);
    return _process.value;
  }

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
  void close() => calloc.free(_process);
}
