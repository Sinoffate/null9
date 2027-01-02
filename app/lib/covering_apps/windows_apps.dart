import 'dart:ffi';

import 'package:ffi/ffi.dart';

import '../activity/windows_system.dart';
import '../call/covering_app.dart';

final _user32 = DynamicLibrary.open('user32.dll');

final _nextWindow = _user32
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Pointer<Utf16>, Pointer<Utf16>),
      int Function(int, int, Pointer<Utf16>, Pointer<Utf16>)
    >('FindWindowExW');
final _isVisible = _user32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'IsWindowVisible',
    );
final _related = _user32
    .lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>(
      'GetWindow',
    );
final _titleLength = _user32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'GetWindowTextLengthW',
    );
final _processOf = _user32
    .lookupFunction<
      Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)
    >('GetWindowThreadProcessId');
final _attributeOf = DynamicLibrary.open('dwmapi.dll')
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Uint32>, Uint32),
      int Function(int, int, Pointer<Uint32>, int)
    >('DwmGetWindowAttribute');

/// The apps with an open window that someone could know, the one in front first. It reads no
/// title, and nothing that a window shows. Slow enough to run outside the main isolate.
List<CoveringApp> openWindowsApps() {
  final programs = windowsPrograms();
  final apps = <String, CoveringApp>{};
  for (final window in _windowsIn(0)) {
    if (!_isOnTaskbar(window)) continue;
    if (programs[_programOf(window, programs)] case final path?) {
      final app = windowsApp(path);
      if (app != null) apps[app.file.toLowerCase()] ??= app;
    }
  }
  return [...apps.values];
}

/// The name of the file of the program that [window] belongs to. Null if it is gone, or if
/// Windows does not say.
String? fileOfWindow(int window) {
  final programs = windowsPrograms();
  final path = programs[_programOf(window, programs)];
  return path == null ? null : _fileOf(path);
}

/// The program at [path], with the name that it has for people. Null for one that can't be on
/// the list.
CoveringApp? windowsApp(String path) {
  final file = _fileOf(path);
  if (!CoveringApp.isFile(file)) return null;
  final told = CoveringApp.shorten(_descriptionOf(path) ?? '');
  final plain = file.toLowerCase().endsWith('.exe')
      ? file.substring(0, file.length - 4)
      : file;
  return CoveringApp(
    file: file,
    name: told.isEmpty ? CoveringApp.shorten(plain) : told,
  );
}

String _fileOf(String path) => path.substring(path.lastIndexOf(r'\') + 1);

/// The windows right inside of [parent], or all of the desktop with 0.
List<int> _windowsIn(int parent) {
  // One can go away meanwhile, and another can take its place in the order.
  const most = 20000;
  final windows = <int>{};
  var last = 0;
  while (windows.length < most) {
    last = _nextWindow(parent, last, nullptr, nullptr);
    if (last == 0 || !windows.add(last)) break;
  }
  return [...windows];
}

bool _isOnTaskbar(int window) => using((arena) {
  const owner = 4;
  if (_isVisible(window) == 0 ||
      _related(window, owner) != 0 ||
      _titleLength(window) == 0) {
    return false;
  }
  // Apps from Microsoft's store that only wait have a window that nobody sees.
  const cloaked = 14;
  final why = arena<Uint32>();
  return _attributeOf(window, cloaked, why, sizeOf<Uint32>()) != 0 ||
      why.value == 0;
});

int _programOf(int window, Map<int, String> programs) {
  final own = _processIdOf(window);
  // Apps from the store show their window inside one of this program.
  if (_fileOf(programs[own] ?? '').toLowerCase() !=
      'applicationframehost.exe') {
    return own;
  }
  return _windowsIn(window)
      .map(_processIdOf)
      .firstWhere((id) => id != own, orElse: () => own);
}

int _processIdOf(int window) => using((arena) {
  final id = arena<Uint32>();
  _processOf(window, id);
  return id.value;
});

/// What the program at [path] calls itself, in its own language. Null if it does not say.
String? _descriptionOf(String path) => using((arena) {
  final version = DynamicLibrary.open('version.dll');
  final sizeOfInfo = version
      .lookupFunction<
        Uint32 Function(Pointer<Utf16>, Pointer<Uint32>),
        int Function(Pointer<Utf16>, Pointer<Uint32>)
      >('GetFileVersionInfoSizeW');
  final read = version
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Uint32, Uint32, Pointer<Void>),
        int Function(Pointer<Utf16>, int, int, Pointer<Void>)
      >('GetFileVersionInfoW');
  final find = version
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Pointer<Utf16>,
          Pointer<Pointer<Void>>,
          Pointer<Uint32>,
        ),
        int Function(
          Pointer<Void>,
          Pointer<Utf16>,
          Pointer<Pointer<Void>>,
          Pointer<Uint32>,
        )
      >('VerQueryValueW');

  final file = path.toNativeUtf16(allocator: arena);
  final size = sizeOfInfo(file, arena<Uint32>());
  if (size == 0) return null;
  final info = arena<Uint8>(size).cast<Void>();
  if (read(file, 0, size, info) == 0) return null;

  final found = arena<Pointer<Void>>();
  final length = arena<Uint32>();
  bool has(String place) =>
      find(info, place.toNativeUtf16(allocator: arena), found, length) != 0 &&
      length.value > 0;

  // A language and a set of letters, which are part of the place of each text.
  if (!has(r'\VarFileInfo\Translation') || length.value < 4) return null;
  final [language, letters] = found.value.cast<Uint16>().asTypedList(2);
  String hex(int number) => number.toRadixString(16).padLeft(4, '0');
  final place = '${hex(language)}${hex(letters)}';
  if (!has('\\StringFileInfo\\$place\\FileDescription')) return null;
  // The length counts the zero at the end, if there is one.
  final text = found.value.cast<Uint16>().asTypedList(length.value);
  return String.fromCharCodes(text.takeWhile((letter) => letter != 0));
});
