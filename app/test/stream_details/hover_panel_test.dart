import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/stream_details/hover_panel.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

void main() {
  final panel = find.text('inside');
  late List<bool> log;

  Future<void> show(
    WidgetTester tester, {
    Alignment at = Alignment.topRight,
    int lines = 1,
    bool isAbove = false,
  }) async {
    log = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: Align(
            alignment: at,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HoverPanel(
                  label: 'Details',
                  icon: Icons.info_outline,
                  onOpen: log.add,
                  isAbove: isAbove,
                  builder: (_) => Column(
                    children: [
                      const Text('inside'),
                      for (var i = 1; i < lines; i++) Text('line $i'),
                    ],
                  ),
                ),
                TextButton(onPressed: () {}, child: const Text('next')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<TestGesture> mouse(WidgetTester tester) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(5, 590));
    return mouse;
  }

  final icon = find.byIcon(Icons.info_outline);

  testWidgets('it is open while the mouse is on the icon or the panel', (
    tester,
  ) async {
    await show(tester);
    final pointer = await mouse(tester);
    expect(panel, findsNothing);
    await pointer.moveTo(tester.getCenter(icon));
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await pointer.moveTo(tester.getCenter(panel));
    await tester.pump(const Duration(seconds: 1));
    expect(panel, findsOneWidget);
    await pointer.moveTo(const Offset(5, 590));
    await tester.pump(const Duration(seconds: 1));
    expect(panel, findsNothing);
    expect(log, [true, false]);
  });

  testWidgets('a click keeps it open, and the next one closes it', (
    tester,
  ) async {
    await show(tester);
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(icon));
    await tester.pumpAndSettle();
    await pointer.down(tester.getCenter(icon));
    await pointer.up();
    await pointer.moveTo(const Offset(5, 590));
    await tester.pump(const Duration(seconds: 1));
    expect(panel, findsOneWidget);
    await pointer.moveTo(tester.getCenter(icon));
    await pointer.down(tester.getCenter(icon));
    await pointer.up();
    await tester.pumpAndSettle();
    // Also while the mouse is still there.
    expect(panel, findsNothing);
  });

  testWidgets('a finger opens it, and closes it anywhere else', (tester) async {
    await show(tester);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.tap(panel);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.tapAt(const Offset(5, 590));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
  });

  testWidgets('the keyboard opens it, and Escape closes only it', (
    tester,
  ) async {
    var escapes = 0;
    final node = FocusNode();
    addTearDown(node.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () => escapes++,
          },
          child: Scaffold(
            body: Column(
              children: [
                HoverPanel(
                  label: 'Details',
                  icon: Icons.info_outline,
                  builder: (_) => const Text('inside'),
                ),
                TextButton(
                  focusNode: node,
                  onPressed: () {},
                  child: const Text('next'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(escapes, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(escapes, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    expect(panel, findsNothing);
  });

  testWidgets('it can leave free what is below, and scrolls', (tester) async {
    await show(tester, at: const Alignment(1, -0.5), lines: 40, isAbove: true);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    final inside = find.ancestor(
      of: panel,
      matching: find.byType(SingleChildScrollView),
    );
    expect(
      tester.getRect(inside).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(HoverPanel)).top),
    );
    expect(tester.getRect(inside).top, greaterThanOrEqualTo(0));
    await tester.ensureVisible(find.text('line 39'));
    await tester.pumpAndSettle();
    expect(find.text('line 39').hitTestable(), findsOneWidget);
  });

  testWidgets('something inside can be used', (tester) async {
    var value = 0.0;
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: Scaffold(
          body: Row(
            children: [
              HoverPanel(
                label: 'Details',
                icon: Icons.info_outline,
                builder: (_) => StatefulBuilder(
                  builder: (_, setState) => Slider(
                    value: value,
                    onChanged: (now) => setState(() => value = now),
                  ),
                ),
              ),
              TextButton(onPressed: () {}, child: const Text('next')),
            ],
          ),
        ),
      ),
    );
    final slider = find.byType(Slider);
    // With the keyboard, before what stands beside the icon.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(slider, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(value, greaterThan(0));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(slider, findsNothing);

    // With a mouse that leaves the panel while it drags.
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(icon));
    await tester.pumpAndSettle();
    await pointer.moveTo(tester.getCenter(slider));
    await pointer.down(tester.getCenter(slider));
    await pointer.moveTo(const Offset(790, 590));
    await tester.pump(const Duration(seconds: 1));
    expect(slider, findsOneWidget);
    expect(value, 1);
    await pointer.up();
  });

  for (final at in [
    Alignment.topLeft,
    Alignment.topRight,
    Alignment.bottomLeft,
    Alignment.bottomRight,
  ]) {
    testWidgets('it stays inside the window from $at', (tester) async {
      tester.view
        ..physicalSize = const Size(320, 400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await show(tester, at: at, lines: 60);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      final box = tester.getRect(
        find.ancestor(of: panel, matching: find.byType(Material)).first,
      );
      expect(
        const Rect.fromLTWH(0, 0, 320, 400).expandToInclude(box),
        const Rect.fromLTWH(0, 0, 320, 400),
      );
      await tester.scrollUntilVisible(
        find.text('line 59'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('it says that it closed when it goes away', (tester) async {
    await show(tester);
    await tester.tap(icon);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    expect(log, [true, false]);
  });

  testWidgets('a screen reader hears the name', (tester) async {
    final handle = tester.ensureSemantics();
    await show(tester);
    expect(find.semantics.byLabel('Details'), findsOne);
    handle.dispose();
  });
}
