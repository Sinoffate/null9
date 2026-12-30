import 'dart:ffi';

import 'package:dbus/dbus.dart';
import 'package:ffi/ffi.dart';

final class _LastInput extends Struct {
  @Uint32()
  external int size;
  @Uint32()
  external int time;
}

/// How long ago the last input came on Windows. Game controllers do not count there.
Duration? readWindowsIdle() => using((arena) {
  final info = arena<_LastInput>()..ref.size = sizeOf<_LastInput>();
  final found = DynamicLibrary.open('user32.dll')
      .lookupFunction<
        Int32 Function(Pointer<_LastInput>),
        int Function(Pointer<_LastInput>)
      >('GetLastInputInfo')(info);
  if (found == 0) return null;
  final now = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(), int Function()>('GetTickCount')();
  return windowsIdle(now: now, last: info.ref.time);
});

/// Both are milliseconds in 32 bits, which start again at 0 after 49 days.
Duration windowsIdle({required int now, required int last}) {
  final passed = (now - last) & 0xffffffff;
  // The input can be newer than the clock was.
  return passed > 0x7fffffff ? Duration.zero : Duration(milliseconds: passed);
}

final class _ScreenSaver extends Struct {
  @UnsignedLong()
  external int window;
  @Int32()
  external int state;
  @Int32()
  external int kind;
  @UnsignedLong()
  external int sinceOrUntil;
  @UnsignedLong()
  external int idle;
  @UnsignedLong()
  external int eventMask;
}

typedef _FreeC = Int32 Function(Pointer<Void>);
typedef _Free = int Function(Pointer<Void>);

/// How long ago the last input came on an X11 desktop.
Duration? readX11Idle() {
  final x11 = DynamicLibrary.open('libX11.so.6');
  final xss = DynamicLibrary.open('libXss.so.1');
  final display = x11
      .lookupFunction<
        Pointer<Void> Function(Pointer<Utf8>),
        Pointer<Void> Function(Pointer<Utf8>)
      >('XOpenDisplay')(nullptr);
  if (display == nullptr) return null;
  try {
    return using((arena) {
      final hasIt = xss
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Int32>, Pointer<Int32>),
            int Function(Pointer<Void>, Pointer<Int32>, Pointer<Int32>)
          >('XScreenSaverQueryExtension');
      if (hasIt(display, arena<Int32>(), arena<Int32>()) == 0) return null;
      final root = x11
          .lookupFunction<
            UnsignedLong Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('XDefaultRootWindow')(display);
      final info = arena<_ScreenSaver>();
      final found = xss
          .lookupFunction<
            Int32 Function(Pointer<Void>, UnsignedLong, Pointer<_ScreenSaver>),
            int Function(Pointer<Void>, int, Pointer<_ScreenSaver>)
          >('XScreenSaverQueryInfo')(display, root, info);
      return found == 0 ? null : Duration(milliseconds: info.ref.idle);
    });
  } finally {
    x11.lookupFunction<_FreeC, _Free>('XCloseDisplay')(display);
  }
}

/// How long ago the last input came on a Wayland desktop. Only GNOME answers that. KDE
/// offers a question for it, but always answers 0 on Wayland.
Future<Duration?> desktopIdle(DBusClient Function() connect) async {
  DBusClient? client;
  try {
    client = connect();
    final answer = await client
        .callMethod(
          destination: 'org.gnome.Mutter.IdleMonitor',
          path: DBusObjectPath('/org/gnome/Mutter/IdleMonitor/Core'),
          interface: 'org.gnome.Mutter.IdleMonitor',
          name: 'GetIdletime',
          replySignature: DBusSignature('t'),
          noAutoStart: true,
        )
        .timeout(const Duration(seconds: 1));
    return Duration(milliseconds: answer.values.single.asUint64());
  } on Object {
    return null;
  } finally {
    try {
      await client?.close();
    } on Object {
      // It never connected.
    }
  }
}
