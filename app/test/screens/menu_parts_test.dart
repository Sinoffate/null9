import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/channel_list.dart' show ActionMenu;
import 'package:null9/screens/menu_parts.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart' show testDesktop;

void main() {
  final done = <String>[];
  setUp(done.clear);

  MenuAction action(String text, {String? spoken}) =>
      MenuAction(Icons.tag, text, () => done.add(text), spoken: spoken);

  Future<void> open(
    WidgetTester tester, {
    String title = 'netcode',
    List<List<MenuAction>>? actions,
    double textScale = 1,
    Look look = Look.standard,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(look).theme,
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ActionMenu(
              title: title,
              actions:
                  actions ??
                  [
                    [action('Settings'), action('Rename')],
                    const [],
                    [action('Add')],
                  ],
              deleter: action('Delete'),
              builder: (_) => const SizedBox(width: 200, child: Text('row')),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('row'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  test('a line stands only between groups that have entries', () {
    const one = Text('one'), two = Text('two');
    expect(menuGroups(const [[], []]), isEmpty);
    expect(
      menuGroups(const [
        [],
        [one],
        [],
        [two],
        [],
      ]),
      [one, isA<MenuLine>(), two],
    );
  });

  testDesktop('a menu names what it is about, and sets deleting apart', (
    tester,
  ) async {
    await open(tester);
    expect(find.widgetWithText(MenuHeading, 'netcode'), findsOneWidget);
    // Below the name, below the first group and above the last entry.
    expect(find.byType(MenuLine), findsNWidgets(3));
    final palette = Palette.of(Look.standard);
    Color? colourOf(String text) =>
        DefaultTextStyle.of(tester.element(find.text(text))).style.color;
    expect(colourOf('Delete'), palette.danger);
    expect(colourOf('Rename'), palette.text);
  });

  testDesktop('screen readers hear the name once, and entries as buttons', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await open(tester);
    expect(find.bySemanticsLabel('netcode'), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Rename')),
      isSemantics(label: 'Rename', isButton: true, hasTapAction: true),
    );
    handle.dispose();
  });

  testDesktop('an entry closes the menu and works once', (tester) async {
    await open(tester);
    await tester.tap(find.text('Rename'));
    await tester.tap(find.text('Rename'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(done, ['Rename']);
    expect(find.byType(MenuRow), findsNothing);
  });

  testDesktop('the keyboard chooses an entry, and Escape none', (tester) async {
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(done, ['Rename']);
    await tester.tap(find.text('row'), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(MenuRow), findsNothing);
    expect(done, ['Rename']);
  });

  for (final look in Look.readyMade.where(
    (look) => ['Null9 dark', 'Nostalgia'].contains(look.name),
  )) {
    testDesktop('long names and large text fit in ${look.name}', (
      tester,
    ) async {
      final long = 'a name that goes on and on ' * 3;
      await open(
        tester,
        look: look,
        title: long,
        textScale: 2,
        actions: [
          [action('Make a voice channel in $long')],
        ],
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(MenuRow), findsNWidgets(2));
    });
  }

  testWidgets('entries are large enough for a finger', (tester) async {
    await open(tester);
    expect(
      tester.getSize(find.widgetWithText(MenuItemButton, 'Rename')).height,
      greaterThanOrEqualTo(48),
    );
  });
}
