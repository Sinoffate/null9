// Whether the app learns that nobody can see it, on Windows and on Linux with X11.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:null9/call/call_cameras.dart';
import 'package:null9/stream_windows/window_system.dart';

void main() {
  // As in stream_windows_test.dart.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized()
          .shouldPropagateDevicePointerEvents =
      true;
  const window = MethodChannel('null9/window');
  const frame = MethodChannel('null9/frame');

  // Nothing is drawn while the app is hidden, so this can't wait for a picture.
  Future<bool> isHidden() async {
    await Future<void>.delayed(const Duration(seconds: 2));
    return isOffScreen(WidgetsBinding.instance.lifecycleState);
  }

  Future<void> useTray(bool isOn) =>
      window.invokeMethod('setTray', {'minimizes': isOn, 'closes': isOn});

  testWidgets('the app knows when none of its windows can be seen', (
    tester,
  ) async {
    await tester.pumpWidget(const ColoredBox(color: Color(0xFF204060)));
    final windows = DesktopWindows.forThisSystem()!;
    final found = <String, bool>{'at first': await isHidden()};
    final size = tester.view.physicalSize;
    Future<void> comeBack(String how) async {
      await window.invokeMethod<void>('raise');
      found['$how: back'] = await isHidden();
      // Its own frame leaves more room.
      expect(tester.view.physicalSize.width, size.width, reason: how);
      expect(
        tester.view.physicalSize.height,
        greaterThanOrEqualTo(size.height),
        reason: how,
      );
    }

    for (final ownFrame in [false, true]) {
      await frame.invokeMethod<void>('set', {
        'isOn': ownFrame,
        'height': 32,
        'buttonWidth': 46,
        'border': 0x204060,
      });
      for (final tray in [false, true]) {
        final how =
            '${ownFrame ? 'own frame' : 'usual frame'}, '
            '${tray ? 'tray' : 'no tray'}';
        await useTray(tray);
        await frame.invokeMethod<void>('minimize');
        found['$how: minimized'] = await isHidden();
        await comeBack(how);

        final stream = await windows.open(title: 'A', isFullScreen: false);
        found['$how: with a stream'] = await isHidden();
        await frame.invokeMethod<void>('minimize');
        found['$how: minimized with a stream'] = await isHidden();
        await windows.close(stream);
        found['$how: minimized, stream closed'] = await isHidden();

        // As a screenshot does, which then has to be closed. Not tried on Windows.
        if (defaultTargetPlatform == TargetPlatform.linux) {
          final late = await windows.open(title: 'B', isFullScreen: false);
          found['$how: minimized, then a window'] = await isHidden();
          await windows.close(late);
          found['$how: minimized, that window closed'] = await isHidden();
        }
        await comeBack('$how, after a stream');
      }
    }
    await useTray(false);
    debugPrint(found.entries.map((e) => '${e.key}: ${e.value}').join('\n'));

    expect({
      for (final MapEntry(key: at, value: isHidden) in found.entries)
        if (isHidden != (at.endsWith('minimized') || at.endsWith('closed'))) at,
    }, isEmpty);
  });
}
