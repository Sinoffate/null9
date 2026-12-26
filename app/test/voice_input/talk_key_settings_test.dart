import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/voice_input/talk_key_settings.dart';

void main() {
  late List<HoldTrigger> chosen;

  Future<void> show(
    WidgetTester tester, {
    KeySystem system = KeySystem.x11,
    HoldTrigger? key,
    StartResult? result,
    VoidCallback? onOpen,
  }) async {
    chosen = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TalkKeySettings(
            chosen: key,
            onChosen: chosen.add,
            system: system,
            lastResult: result,
            onOpenDesktopSettings: onOpen,
          ),
        ),
      ),
    );
  }

  Future<void> listen(WidgetTester tester) async {
    await tester.tap(find.text('Choose a key'));
    await tester.pump();
  }

  testWidgets('takes the next key, and none before or after', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f8);
    await listen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    await tester.sendKeyEvent(LogicalKeyboardKey.f10);
    expect(chosen, [HoldKey.f9]);
  });

  testWidgets('Enter and Space do not press the button', (tester) async {
    await show(tester);
    await listen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(chosen, [HoldKey.space]);
    expect(find.text('Choose a key'), findsOneWidget);
  });

  testWidgets('Esc cancels', (tester) async {
    await show(tester);
    await listen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    expect(chosen, isEmpty);
  });

  testWidgets('takes a side mouse button', (tester) async {
    await show(tester);
    await listen(tester);
    await tester.tap(
      find.byType(OutlinedButton),
      buttons: kBackMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    expect(chosen, [HoldButton.back]);
  });

  testWidgets('Wayland refuses what the desktop can not use', (tester) async {
    await show(tester, system: KeySystem.wayland);
    await listen(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(chosen, isEmpty);
    expect(find.textContaining('can not use Left Ctrl'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.f9);
    expect(chosen, [HoldKey.f9]);
  });

  testWidgets("shows the desktop's own choice of key", (tester) async {
    await show(
      tester,
      system: KeySystem.wayland,
      key: HoldKey.f9,
      result: const Watching(chosenByDesktop: 'Press F10'),
    );
    expect(find.text('Hold to talk: Press F10'), findsOneWidget);
  });

  testWidgets('offers the desktop settings when it has no key', (tester) async {
    var opened = 0;
    await show(
      tester,
      system: KeySystem.wayland,
      key: HoldKey.f9,
      result: const NoKeyChosen(),
      onOpen: () => opened++,
    );
    await tester.tap(find.text("Open the desktop's shortcut settings"));
    expect(opened, 1);
  });

  testWidgets('warns about a key that types', (tester) async {
    await show(tester, key: HoldKey.v);
    expect(find.textContaining('V also types'), findsOneWidget);
  });
}
