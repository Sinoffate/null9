import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/ui/edge_window.dart';
import 'package:null9/ui/window_frame.dart';

import '../test/fake_settings_store.dart';

/// Checks the real window. Needs no server. On Linux it needs X11 and a window manager.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('The app draws the frame of its window', (tester) async {
    await tester.pumpWidget(const SizedBox.expand());
    final view = tester.view;
    Size size() => view.physicalSize;
    Future<void> until(bool Function() isSo) async {
      for (var i = 0; i < 50 && !isSo(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    final settings = Settings(FakeSettingsStore());
    final frame = WindowFrame.forThisSystem()!;
    final before = size();
    await frame.follow(settings, borderOf: () => const Color(0xFF3366CC));
    expect(frame.isDrawn, isTrue);
    await until(() => frame.isActive);
    expect(frame.isMaximized, isFalse);
    final windows = Platform.isWindows ? _Windows(view.devicePixelRatio) : null;
    if (windows != null) {
      await until(() => size().height > before.height);
      // It keeps the edges at the sides, which resize it.
      expect(size().width, before.width);
      expect(windows.titleHeight, 0);
      await _checkMouse(windows, frame, until);
    }

    final drawn = size();
    frame.maximize();
    await until(() => frame.isMaximized && size() != drawn);
    expect(frame.isMaximized, isTrue);
    // Nothing of the title bar is outside of the screen.
    if (windows != null) expect(windows.clientTop, 0);
    frame.maximize();
    await until(() => !frame.isMaximized && size() == drawn);
    expect(size(), drawn);

    // The bar at the edge of the screen has no frame, and leaves this one as it was.
    await EdgeWindow.place((
      isLeft: true,
      width: 104,
      takesKeys: true,
      barWidth: 104,
      panelHeight: null,
    ));
    await until(() => (size().width / view.devicePixelRatio - 104).abs() <= 1);
    expect(size().width / view.devicePixelRatio, closeTo(104, 1));
    await EdgeWindow.end();
    await until(() => size() == drawn);
    expect(size(), drawn);

    WindowFrame.setUsesSystemFrame(settings, true);
    await until(() => !frame.isDrawn && (windows == null || size() == before));
    expect(frame.isDrawn, isFalse);
    if (windows != null) {
      expect(size(), before);
      expect(windows.titleHeight, greaterThan(20));
    }
  });
}

/// As a person does it, with the mouse of the system.
Future<void> _checkMouse(
  _Windows windows,
  WindowFrame frame,
  Future<void> Function(bool Function()) until,
) async {
  const caption = 2, maximize = 9, client = 1, top = 12, topLeft = 13;
  final width = windows.width;
  for (final (x, y, part) in [
    (200.0, 16.0, caption),
    (200.0, 1.0, top),
    (1.0, 1.0, topLeft),
    (width - 69, 16.0, maximize),
    // The edge above the buttons is thinner.
    (width - 69, 1.0, top),
    (width - 69, 5.0, maximize),
    // These two are the app's.
    (width - 23, 16.0, client),
    (width - 115, 16.0, client),
    (200.0, 40.0, client),
  ]) {
    expect(windows.partAt(x, y), part, reason: 'at $x, $y');
  }

  final (left, start) = windows.place;
  await windows.press(200, 16);
  await windows.moveTo(230, 26);
  await windows.moveTo(260, 36);
  await windows.release();
  await until(() => windows.place != (left, start));
  final (movedLeft, movedTop) = windows.place;
  expect(movedLeft - left, greaterThan(20));
  expect(movedTop - start, greaterThan(5));

  await windows.moveTo(width - 69, 16);
  await until(() => frame.maximizeButton == ButtonState.hovered);
  expect(frame.maximizeButton, ButtonState.hovered);
  await windows.moveTo(200, 200);
  await until(() => frame.maximizeButton == ButtonState.idle);
  expect(frame.maximizeButton, ButtonState.idle);

  await windows.press(width - 69, 16);
  await windows.release();
  await until(() => frame.isMaximized);
  expect(frame.isMaximized, isTrue);
  expect(windows.partAt(200, 16), caption);
  // Twice on the title bar goes back.
  await windows.pressTwice(200, 16);
  await until(() => !frame.isMaximized);
  expect(frame.isMaximized, isFalse);

  // The menu of the window, by the letters of its lines: Maximize, then Restore.
  for (final (key, isMaximized) in [(0x58, true), (0x52, false)]) {
    await windows.rightClick(200, 16);
    await until(() => windows.hasMenu);
    expect(windows.hasMenu, isTrue);
    await windows.type(key);
    await until(() => frame.isMaximized == isMaximized);
    expect(frame.isMaximized, isMaximized);
    expect(windows.hasMenu, isFalse);
  }
}

/// What Windows says about the window, in pixels of a monitor without scaling from its top
/// left.
class _Windows {
  _Windows(this._scale);

  final double _scale;

  static final _user32 = DynamicLibrary.open('user32.dll');
  static final _find = _user32
      .lookupFunction<
        IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)
      >('FindWindowW');
  static final _windowRect = _user32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Int32>),
        int Function(int, Pointer<Int32>)
      >('GetWindowRect');
  static final _toScreen = _user32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Int32>),
        int Function(int, Pointer<Int32>)
      >('ClientToScreen');
  static final _clientRect = _user32
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Int32>),
        int Function(int, Pointer<Int32>)
      >('GetClientRect');
  static final _send = _user32
      .lookupFunction<
        IntPtr Function(IntPtr, Uint32, IntPtr, IntPtr),
        int Function(int, int, int, int)
      >('SendMessageW');
  static final _setCursor = _user32
      .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
        'SetCursorPos',
      );
  static final _mouse = _user32
      .lookupFunction<
        Void Function(Uint32, Uint32, Uint32, Uint32, IntPtr),
        void Function(int, int, int, int, int)
      >('mouse_event');
  static final _key = _user32
      .lookupFunction<
        Void Function(Uint8, Uint8, Uint32, IntPtr),
        void Function(int, int, int, int)
      >('keybd_event');
  static final _isVisible = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'IsWindowVisible',
      );

  late final int _window = _named('FLUTTER_RUNNER_WIN32_WINDOW');

  static int _named(String kind) {
    final name = kind.toNativeUtf16();
    try {
      return _find(name, nullptr);
    } finally {
      calloc.free(name);
    }
  }

  /// Whether a menu of Windows is open.
  bool get hasMenu {
    final menu = _named('#32768');
    return menu != 0 && _isVisible(menu) != 0;
  }

  List<int> _numbers(int Function(int, Pointer<Int32>) read) {
    final numbers = calloc<Int32>(4);
    try {
      read(_window, numbers);
      return [for (var i = 0; i < 4; i++) numbers[i]];
    } finally {
      calloc.free(numbers);
    }
  }

  (int, int) get place {
    final [left, top, ...] = _numbers(_windowRect);
    return (left, top);
  }

  /// Where the app begins on the screen.
  (int, int) get _client {
    final [left, top, ...] = _numbers(_toScreen);
    return (left, top);
  }

  int get clientTop => _client.$2;

  /// How much the system has above the app.
  int get titleHeight => clientTop - place.$2;

  double get width => _numbers(_clientRect)[2] / _scale;

  (int, int) _onScreen(double x, double y) {
    final (left, top) = _client;
    return (left + (x * _scale).round(), top + (y * _scale).round());
  }

  /// As in WM_NCHITTEST.
  int partAt(double x, double y) {
    final (left, top) = _onScreen(x, y);
    return _send(_window, 0x84, 0, (top & 0xFFFF) << 16 | (left & 0xFFFF));
  }

  static Future<void> _rest() =>
      Future<void>.delayed(const Duration(milliseconds: 60));

  Future<void> moveTo(double x, double y) async {
    final (left, top) = _onScreen(x, y);
    _setCursor(left, top);
    // Windows tells the window under the mouse only of a move.
    _mouse(0x1, 0, 0, 0, 0);
    await _rest();
  }

  Future<void> press(double x, double y) async {
    await moveTo(x, y);
    _mouse(0x2, 0, 0, 0, 0);
    await _rest();
  }

  Future<void> release() async {
    _mouse(0x4, 0, 0, 0, 0);
    await _rest();
  }

  /// All at once, because Windows keeps this thread for a moment after a press on a title
  /// bar, and the second one would come too late.
  Future<void> pressTwice(double x, double y) async {
    await moveTo(x, y);
    for (final what in [0x2, 0x4, 0x2, 0x4]) {
      _mouse(what, 0, 0, 0, 0);
    }
    await _rest();
  }

  Future<void> rightClick(double x, double y) async {
    await moveTo(x, y);
    _mouse(0x8, 0, 0, 0, 0);
    _mouse(0x10, 0, 0, 0, 0);
    await _rest();
  }

  Future<void> type(int key) async {
    _key(key, 0, 0, 0);
    _key(key, 0, 0x2, 0);
    await _rest();
  }
}
