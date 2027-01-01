import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show PlatformException;

/// Copies [text] on Windows, and keeps it out of the clipboard history and away from the
/// person's other devices. Throws a [PlatformException] if that does not work, and then
/// nothing was copied.
Future<void> copySecretOnWindows(String text) async {
  // Another program may have the clipboard open for a moment.
  for (var tries = 1; ; tries++) {
    try {
      return _copy(text);
    } on PlatformException {
      if (tries == 10) rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// Without a break, because Windows opens the clipboard for one thread only.
void _copy(String text) => using((arena) {
  // Windows only takes something from a program that has a window.
  final window = _createWindow(
    0,
    'STATIC'.toNativeUtf16(allocator: arena),
    nullptr,
    0,
    0,
    0,
    0,
    0,
    _messageOnly,
    0,
    0,
    nullptr,
  );
  if (window == 0) throw _failed;
  try {
    if (_openClipboard(window) == 0) throw _failed;
    try {
      if (_emptyClipboard() == 0) throw _failed;
      // First, so that the text is never there without it. What it holds doesn't matter.
      _set(
        _registerFormat(
          'ExcludeClipboardContentFromMonitorProcessing'.toNativeUtf16(
            allocator: arena,
          ),
        ),
        const [0],
      );
      _set(_unicodeText, [...text.codeUnits, 0]);
    } finally {
      _closeClipboard();
    }
  } finally {
    _destroyWindow(window);
  }
});

/// The clipboard owns the memory once it has taken it.
void _set(int format, List<int> units) {
  if (format == 0) throw _failed;
  final memory = _globalAlloc(_moveable, units.length * 2);
  if (memory == nullptr) throw _failed;
  final place = _globalLock(memory);
  if (place == nullptr) {
    _globalFree(memory);
    throw _failed;
  }
  place.cast<Uint16>().asTypedList(units.length).setAll(0, units);
  _globalUnlock(memory);
  if (_setClipboardData(format, memory) == nullptr) {
    _globalFree(memory);
    throw _failed;
  }
}

final _failed = PlatformException(
  code: 'clipboard',
  message: 'Windows did not take the text',
);

const _messageOnly = -3;
const _unicodeText = 13;
const _moveable = 2;

final _user = DynamicLibrary.open('user32.dll');
final _kernel = DynamicLibrary.open('kernel32.dll');

final _createWindow = _user
    .lookupFunction<
      IntPtr Function(
        Uint32,
        Pointer<Utf16>,
        Pointer<Utf16>,
        Uint32,
        Int32,
        Int32,
        Int32,
        Int32,
        IntPtr,
        IntPtr,
        IntPtr,
        Pointer<Void>,
      ),
      int Function(
        int,
        Pointer<Utf16>,
        Pointer<Utf16>,
        int,
        int,
        int,
        int,
        int,
        int,
        int,
        int,
        Pointer<Void>,
      )
    >('CreateWindowExW');
final _destroyWindow = _user
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('DestroyWindow');
final _openClipboard = _user
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('OpenClipboard');
final _emptyClipboard = _user.lookupFunction<Int32 Function(), int Function()>(
  'EmptyClipboard',
);
final _closeClipboard = _user.lookupFunction<Int32 Function(), int Function()>(
  'CloseClipboard',
);
final _registerFormat = _user
    .lookupFunction<
      Uint32 Function(Pointer<Utf16>),
      int Function(Pointer<Utf16>)
    >('RegisterClipboardFormatW');
final _setClipboardData = _user
    .lookupFunction<
      Pointer<Void> Function(Uint32, Pointer<Void>),
      Pointer<Void> Function(int, Pointer<Void>)
    >('SetClipboardData');
final _globalAlloc = _kernel
    .lookupFunction<
      Pointer<Void> Function(Uint32, Size),
      Pointer<Void> Function(int, int)
    >('GlobalAlloc');
final _globalLock = _kernel
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('GlobalLock');
final _globalUnlock = _kernel
    .lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>(
      'GlobalUnlock',
    );
final _globalFree = _kernel
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('GlobalFree');
