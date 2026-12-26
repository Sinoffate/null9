import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'hold_trigger.dart';
import 'polling_watcher.dart';

final class _ButtonMask extends Struct {
  @Int32()
  external int length;
  external Pointer<Uint8> bits;
}

typedef _QueryPointerC = Int32 Function(
  Pointer<Void>,
  Int32,
  UnsignedLong,
  Pointer<UnsignedLong>,
  Pointer<UnsignedLong>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<_ButtonMask>,
  Pointer<Int32>,
  Pointer<Int32>,
);
typedef _QueryPointer = int Function(
  Pointer<Void>,
  int,
  int,
  Pointer<UnsignedLong>,
  Pointer<UnsignedLong>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<Double>,
  Pointer<_ButtonMask>,
  Pointer<Int32>,
  Pointer<Int32>,
);

/// X11 only answers for the whole keyboard at once. This looks at the one bit it was asked
/// about and clears the rest.
class X11Reader implements KeyReader {
  X11Reader._(this._x11, this._xi, this._display) {
    _root = _x11
        .lookupFunction<
          UnsignedLong Function(Pointer<Void>),
          int Function(Pointer<Void>)
        >('XDefaultRootWindow')(_display);
    _hasPointerQuery = _checkInputExtension();
  }

  factory X11Reader.open() {
    final x11 = DynamicLibrary.open('libX11.so.6');
    final display = x11
        .lookupFunction<
          Pointer<Void> Function(Pointer<Utf8>),
          Pointer<Void> Function(Pointer<Utf8>)
        >('XOpenDisplay')(nullptr);
    if (display == nullptr) throw StateError('no X11 display');
    return X11Reader._(x11, DynamicLibrary.open('libXi.so.6'), display);
  }

  final DynamicLibrary _x11;
  final DynamicLibrary _xi;
  final Pointer<Void> _display;
  late final int _root;
  late final bool _hasPointerQuery;

  late final _queryKeymap = _x11
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Uint8>),
        int Function(Pointer<Void>, Pointer<Uint8>)
      >('XQueryKeymap');
  late final _queryPointer = _xi.lookupFunction<_QueryPointerC, _QueryPointer>(
    'XIQueryPointer',
  );
  late final _free = _x11
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('XFree');

  @override
  bool isDown(HoldTrigger trigger) => switch (trigger) {
    HoldKey(:final linux) => _keyDown(linux + 8),
    HoldButton(:final x11) => _buttonDown(x11),
  };

  bool _keyDown(int code) => using((arena) {
    const length = 32;
    final keys = arena<Uint8>(length);
    _queryKeymap(_display, keys);
    final down = keys[code >> 3] >> (code & 7) & 1 == 1;
    keys.asTypedList(length).fillRange(0, length, 0);
    return down;
  });

  bool _buttonDown(int button) {
    if (!_hasPointerQuery) throw StateError('no XInput 2');
    return using((arena) {
      final windows = arena<UnsignedLong>(2);
      final places = arena<Double>(4);
      final mask = arena<_ButtonMask>();
      // XIModifierState and XIGroupState are four ints each.
      final unused = arena<Int32>(8);
      _queryPointer(
        _display,
        _corePointer,
        _root,
        windows,
        windows + 1,
        places,
        places + 1,
        places + 2,
        places + 3,
        mask,
        unused,
        unused + 4,
      );
      final bits = mask.ref.bits;
      if (bits == nullptr) return false;
      final down =
          mask.ref.length > button >> 3 &&
          bits[button >> 3] >> (button & 7) & 1 == 1;
      _free(bits.cast());
      return down;
    });
  }

  /// X servers always give their first pointer this number.
  static const _corePointer = 2;

  bool _checkInputExtension() => using((arena) {
    // Asking a server without the extension would end the app, so look first.
    final found =
        _x11.lookupFunction<
          Int32 Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Int32>,
            Pointer<Int32>,
            Pointer<Int32>,
          ),
          int Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Int32>,
            Pointer<Int32>,
            Pointer<Int32>,
          )
        >('XQueryExtension')(
          _display,
          'XInputExtension'.toNativeUtf8(allocator: arena),
          arena<Int32>(),
          arena<Int32>(),
          arena<Int32>(),
        );
    if (found == 0) return false;
    final major = arena<Int32>()..value = 2;
    final minor = arena<Int32>()..value = 0;
    final status = _xi
        .lookupFunction<
          Int32 Function(Pointer<Void>, Pointer<Int32>, Pointer<Int32>),
          int Function(Pointer<Void>, Pointer<Int32>, Pointer<Int32>)
        >('XIQueryVersion')(_display, major, minor);
    return status == 0;
  });

  @override
  void close() {
    _x11.lookupFunction<
      Int32 Function(Pointer<Void>),
      int Function(Pointer<Void>)
    >('XCloseDisplay')(_display);
  }
}
