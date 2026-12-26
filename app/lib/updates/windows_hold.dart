import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// While this is open, Windows lets no program change, replace or move a file,
/// but any program can read or start it.
///
/// Dart's own file lock will not do: Windows does not start a locked file.
class WindowsHold {
  /// Throws a [FileSystemException] also if someone can still write to [path].
  WindowsHold(String path) : _handle = _open(path);

  static int _open(String path) {
    final createFile = _kernel
        .lookupFunction<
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
        >('CreateFileW');
    final handle = using(
      (arena) => createFile(
        path.toNativeUtf16(allocator: arena),
        _genericRead,
        _shareRead,
        nullptr,
        _openExisting,
        0,
        0,
      ),
    );
    if (handle == _invalid) {
      throw FileSystemException('Windows could not hold the file', path);
    }
    return handle;
  }

  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static const _genericRead = 0x80000000;
  static const _shareRead = 1;
  static const _openExisting = 3;
  static const _invalid = -1;

  final int _handle;

  void close() =>
      _kernel.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'CloseHandle',
      )(_handle);
}
