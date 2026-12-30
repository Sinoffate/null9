import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:global_keys/global_keys.dart';
import 'package:screenshot/screenshot.dart';

/// What [ScreenCamera] gives.
sealed class Shot {
  const Shot();
}

/// All screens as they were. The person still picks a part.
class ScreensShot extends Shot {
  const ScreensShot(this.screens);

  /// Not empty.
  final List<ScreenPicture> screens;
}

/// A file with what the person picked in the desktop's own window.
class PickedShot extends Shot {
  const PickedShot(this.file);

  final Uint8List file;
}

/// This system has no way to leave Null9's own windows out.
class OwnWindowsStay implements Exception {
  const OwnWindowsStay();
}

/// Takes pictures of the screens.
abstract interface class ScreenCamera {
  /// Null on a phone.
  static ScreenCamera? forThisSystem() => switch (KeySystem.current) {
    KeySystem.windows => const _WindowsCamera(),
    KeySystem.x11 => const _X11Camera(),
    KeySystem.wayland => const _WaylandCamera(),
    KeySystem.none => null,
  };

  /// Whether it can be told to leave Null9's own windows out. Where it can't, the desktop's
  /// own window is where the person picks what is in the picture.
  bool get leavesWindowsOut;

  /// Throws a [NoScreenshot], or [OwnWindowsStay].
  Future<Shot> take({required bool withoutOwnWindows});
}

class _WaylandCamera implements ScreenCamera {
  const _WaylandCamera();

  @override
  bool get leavesWindowsOut => false;

  @override
  Future<Shot> take({required bool withoutOwnWindows}) async =>
      PickedShot(await PortalScreenshot().take());
}

/// The other half is `linux/runner/screenshots.cc`.
class _X11Camera implements ScreenCamera {
  const _X11Camera();

  static const _channel = MethodChannel('null9/screenshots');

  @override
  bool get leavesWindowsOut => true;

  @override
  Future<Shot> take({required bool withoutOwnWindows}) async {
    try {
      final screens = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'take',
        {'withoutOwnWindows': withoutOwnWindows},
      );
      return ScreensShot([
        for (final screen in screens!)
          ScreenPicture(
            left: screen['left']! as int,
            top: screen['top']! as int,
            scale: screen['scale']! as double,
            pixels: Pixels(
              screen['width']! as int,
              screen['height']! as int,
              screen['pixels']! as Uint8List,
            ),
          ),
      ]);
    } on PlatformException catch (error) {
      throw error.code == 'ownWindowsStay'
          ? const OwnWindowsStay()
          : NoScreenshot.failed;
    } on MissingPluginException {
      throw NoScreenshot.failed;
    }
  }
}

/// As in `native/screenshot/screenshot.h`.
final class _Screen extends Struct {
  @Int32()
  external int left;
  @Int32()
  external int top;
  @Int32()
  external int width;
  @Int32()
  external int height;
  @Double()
  external double scale;
  external Pointer<Uint8> pixels;
}

/// The other half is `native/screenshot`.
class _WindowsCamera implements ScreenCamera {
  const _WindowsCamera();

  static const _ownWindowsStay = -2;

  @override
  bool get leavesWindowsOut => true;

  @override
  Future<Shot> take({required bool withoutOwnWindows}) async {
    // A whole path, so that nothing in another folder can take its place.
    final folder = File(Platform.resolvedExecutable).parent.path;
    final path = '$folder\\null9_screenshot.dll';
    final (answer, screens) = await _inBackground(path, withoutOwnWindows);
    if (answer == _ownWindowsStay) throw const OwnWindowsStay();
    if (screens.isEmpty) throw NoScreenshot.failed;
    return ScreensShot(screens);
  }

  /// It waits for the system, and that must not stop the app.
  static Future<(int, List<ScreenPicture>)> _inBackground(
    String path,
    bool withoutOwnWindows,
  ) async {
    try {
      return await Isolate.run(() => _take(path, withoutOwnWindows));
    } on ArgumentError {
      // The library is not there, or has no such function.
      throw NoScreenshot.failed;
    }
  }

  static (int, List<ScreenPicture>) _take(String path, bool withoutOwnWindows) {
    final library = DynamicLibrary.open(path);
    final take = library
        .lookupFunction<
          Int32 Function(Int32, Float, Pointer<Pointer<_Screen>>),
          int Function(int, double, Pointer<Pointer<_Screen>>)
        >('null9_screenshot_take');
    final free = library
        .lookupFunction<
          Void Function(Pointer<_Screen>, Int32),
          void Function(Pointer<_Screen>, int)
        >('null9_screenshot_free');
    final place = calloc<Pointer<_Screen>>();
    try {
      final answer = take(withoutOwnWindows ? 1 : 0, 0, place);
      if (answer <= 0) return (answer, const []);
      try {
        return (
          answer,
          [
            for (var i = 0; i < answer; i++)
              if ((place.value + i).ref case final screen)
                ScreenPicture(
                  left: screen.left,
                  top: screen.top,
                  scale: screen.scale,
                  pixels: Pixels(
                    screen.width,
                    screen.height,
                    Uint8List.fromList(
                      screen.pixels.asTypedList(
                        screen.width * screen.height * 4,
                      ),
                    ),
                  ),
                ),
          ],
        );
      } finally {
        free(place.value, answer);
      }
    } finally {
      calloc.free(place);
    }
  }
}
