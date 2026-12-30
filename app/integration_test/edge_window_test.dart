import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/ui/edge_window.dart';

/// Checks the real window. Needs no server. On Linux it needs X11 and a window manager.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('The window becomes a bar and goes back', (tester) async {
    await tester.pumpWidget(const SizedBox.expand());
    final view = tester.view;
    Size size() => view.physicalSize / view.devicePixelRatio;
    Future<void> until(bool Function() isSo) async {
      for (var i = 0; i < 50 && !isSo(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    final before = size();
    final monitor = view.display.size / view.display.devicePixelRatio;
    expect(before.width, greaterThan(500));

    // The last one has only a notice beside the bar.
    for (final (isLeft, width, panelHeight) in [
      (false, 104.0, null),
      (true, 52.0, null),
      (true, 504.0, null),
      (true, 504.0, 100.0),
    ]) {
      expect(
        await EdgeWindow.place((
          isLeft: isLeft,
          width: width,
          takesKeys: false,
          barWidth: 104,
          panelHeight: panelHeight,
        )),
        isTrue,
      );
      await until(() => (size().width - width).abs() <= 1);
      expect(size().width, moreOrLessEquals(width, epsilon: 1));
      // All of the monitor but the taskbar.
      expect(size().height, greaterThan(monitor.height * 0.8));
      if (Platform.isWindows && width > 104) {
        bool isOurs(int x, int y) =>
            _isOurs(x * view.devicePixelRatio, y * view.devicePixelRatio);
        expect(isOurs(50, 400), isTrue);
        expect(isOurs(300, 50), isTrue);
        // Below a notice is whatever is behind the window.
        expect(isOurs(300, 400), panelHeight == null);
      }
    }

    await EdgeWindow.end();
    await until(() => size() == before);
    expect(size(), before);
  });
}

/// Whether a press at this place of the screen goes to this app.
bool _isOurs(double x, double y) {
  final user32 = DynamicLibrary.open('user32.dll');
  // A POINT is two numbers of 32 bits, and goes in as one of 64.
  final windowAt = user32
      .lookupFunction<IntPtr Function(Int64), int Function(int)>(
        'WindowFromPoint',
      );
  final processOf = user32
      .lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId');
  final process = calloc<Uint32>();
  try {
    processOf(windowAt(y.round() << 32 | x.round()), process);
    return process.value == pid;
  } finally {
    calloc.free(process);
  }
}
