import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/run_timer/open_run.dart';
import 'package:null9/run_timer/run_window.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';
import '../stream_windows/fake_windows.dart';
import 'runs.dart';

void main() {
  late Duration now;
  late OpenRun open;
  late FakeWindows system;
  late StreamWindows windows;

  Future<void> window(WidgetTester tester) async {
    now = Duration.zero;
    open = OpenRun(Settings(FakeSettingsStore()), now: () => now)
      ..open(lanternRoad());
    addTearDown(open.dispose);
    system = FakeWindows(tester);
    windows = StreamWindows(system);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        builder: (_, child) =>
            StreamWindowsLayer(windows: windows, child: child!),
        home: const Scaffold(),
      ),
    );
    await windows.open(RunSource(open));
    await tester.pumpAndSettle();
  }

  testWidgets('shows three splits and the time, and nothing over them', (
    tester,
  ) async {
    await window(tester);
    expect(system.log, ['open Null9 run timer']);
    expect(find.text('The harbor'), findsOneWidget);
    open.timer!.startOrSplit();
    for (final time in goodTry.take(2)) {
      now = ms(time);
      open.timer!.startOrSplit();
    }
    await tester.pumpAndSettle();
    expect(find.text('The long bridge').hitTestable(), findsOneWidget);
    expect(find.text('The empty town').hitTestable(), findsOneWidget);
    expect(find.text('The ferry').hitTestable(), findsOneWidget);
    expect(find.text('The harbor').hitTestable(), findsNothing);
    expect(find.text('+1.4'), findsOneWidget);
    expect(find.byType(IconButton), findsNothing);
    expect(find.text('Null9 run timer'), findsNothing);
    final ground = tester.widget<ColoredBox>(find.byKey(RunSource.ground));
    expect(ground.color, const Color(0xFF00B140));
  });

  testWidgets('stays while the run is changed, and goes with the timer', (
    tester,
  ) async {
    await window(tester);
    open.open(lanternRoad().rename('Another one'));
    await tester.pumpAndSettle();
    expect(system.opened, hasLength(1));
    open.close();
    await tester.pumpAndSettle();
    expect(system.opened, isEmpty);
  });

  testWidgets('full screen has no key there', (tester) async {
    await window(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    expect(system.log, hasLength(1));
  });
}
