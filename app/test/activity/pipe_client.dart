import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Transfer = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  Pointer<Void>,
);
typedef _TransferC = Int32 Function(
  IntPtr,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint32>,
  Pointer<Void>,
);

/// A game's end of a named pipe on Windows, which Dart's own files can't open.
class PipeClient {
  PipeClient._(this._pipe);

  /// Null if there is no such pipe, or nobody is free at its other end.
  static PipeClient? connect(String name) => using((arena) {
    const readAndWrite = 0xC0000000, onlyIfThere = 3, invalid = -1;
    final pipe =
        _kernel32.lookupFunction<
          IntPtr Function(
            Pointer<Utf16>,
            Uint32,
            Uint32,
            Pointer<Void>,
            Uint32,
            Uint32,
            IntPtr,
          ),
          int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
        >('CreateFileW')(
          '\\\\.\\pipe\\$name'.toNativeUtf16(allocator: arena),
          readAndWrite,
          0,
          nullptr,
          onlyIfThere,
          0,
          0,
        );
    return pipe == invalid ? null : PipeClient._(pipe);
  });

  static final _kernel32 = DynamicLibrary.open('kernel32.dll');
  static final _write = _kernel32.lookupFunction<_TransferC, _Transfer>(
    'WriteFile',
  );
  static final _read = _kernel32.lookupFunction<_TransferC, _Transfer>(
    'ReadFile',
  );

  final int _pipe;

  void write(List<int> bytes) => using((arena) {
    final copy = arena<Uint8>(bytes.length)
      ..asTypedList(bytes.length).setAll(0, bytes);
    final done = arena<Uint32>();
    if (_write(_pipe, copy, bytes.length, done, nullptr) == 0) {
      throw StateError('The other end is gone');
    }
  });

  /// What is there. Waits for the first byte, and holds up everything until then.
  Uint8List read() => using((arena) {
    const most = 64 * 1024;
    final bytes = arena<Uint8>(most);
    final done = arena<Uint32>();
    if (_read(_pipe, bytes, most, done, nullptr) == 0) {
      throw StateError('The other end is gone');
    }
    return Uint8List.fromList(bytes.asTypedList(done.value));
  });

  void close() =>
      _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'CloseHandle',
      )(_pipe);
}
