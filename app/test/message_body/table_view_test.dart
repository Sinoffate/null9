import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/message_body/table_view.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_settings_store.dart';

const _points =
    '| Name | Points |\n'
    '| Mako | 990 |\n'
    '| Tess | 1,280 |\n'
    '| Orrin | 85 |';

String _wide({int rows = 3}) => [
  '| Name |${[for (var day = 1; day <= 11; day++) ' Column $day |'].join()}',
  for (var row = 1; row <= rows; row++)
    '| Player $row |${' some words |' * 11}',
].join('\n');

void main() {
  late Settings settings;
  late List<Uri> opened;
  setUp(() {
    opened = [];
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  Future<void> show(
    WidgetTester tester,
    String text, {
    Size size = const Size(1000, 700),
  }) {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      FileSettings(
        settings: settings,
        child: MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: SelectionArea(
              child: SingleChildScrollView(
                child: MessageBody(
                  text: text,
                  mentionName: (_) => 'Ana',
                  openLink: (address) async {
                    opened.add(address);
                    return true;
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The cells that start a row, from the top to the bottom.
  List<String> names(WidgetTester tester, List<String> all) => [...all]
    ..sort(
      (a, b) => tester
          .getTopLeft(find.text(a))
          .dy
          .compareTo(tester.getTopLeft(find.text(b)).dy),
    );
  const people = ['Mako', 'Tess', 'Orrin'];

  Future<List<String>> copies(WidgetTester tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    return copied;
  }

  final onDesktop = TargetPlatformVariant.only(TargetPlatform.linux);

  testWidgets('a press on a heading sorts, and the third one undoes it', (
    tester,
  ) async {
    await show(tester, _points);
    expect(names(tester, people), people);
    await tester.tap(find.text('Points'));
    await tester.pumpAndSettle();
    expect(names(tester, people), ['Tess', 'Mako', 'Orrin']);
    expect(find.text('Sorted by Points, only for you'), findsOneWidget);
    await tester.tap(find.text('Points'));
    await tester.pumpAndSettle();
    expect(names(tester, people), ['Orrin', 'Mako', 'Tess']);
    await tester.tap(find.text('Points'));
    await tester.pumpAndSettle();
    expect(names(tester, people), people);

    // Words start with A.
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(names(tester, people), ['Mako', 'Orrin', 'Tess']);
    await tester.tap(find.text('As it was sent'));
    await tester.pumpAndSettle();
    expect(names(tester, people), people);
  }, variant: onDesktop);

  testWidgets('stays sorted, and sorts anew, when the message changes', (
    tester,
  ) async {
    await show(tester, _points);
    await tester.tap(find.text('Points'));
    await tester.pumpAndSettle();
    await show(tester, _points.replaceFirst('85', '9,999'));
    await tester.pumpAndSettle();
    expect(names(tester, people), ['Orrin', 'Tess', 'Mako']);
    await show(tester, '| a | b |\n| c | d |');
    await tester.pumpAndSettle();
    expect(find.text('d'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: onDesktop);

  testWidgets('numbers stand at the right', (tester) async {
    await show(tester, _points);
    final rights = {
      for (final number in ['990', '1,280', '85'])
        tester.getTopRight(find.text(number)).dx,
    };
    expect(rights, hasLength(1));
    final lefts = {
      for (final name in people) tester.getTopLeft(find.text(name)).dx,
    };
    expect(lefts, hasLength(1));
  });

  testWidgets('what stands below it moves nothing when it comes', (
    tester,
  ) async {
    await show(tester, '$_points\n\nafter');
    final before = tester.getTopLeft(find.text('after'));
    expect(find.text('Copy as a table').hitTestable(), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('Mako')));
    await tester.pumpAndSettle();
    expect(find.text('Copy as a table').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text('after')), before);
  }, variant: onDesktop);

  testWidgets('works with the keyboard', (tester) async {
    await show(tester, _points);
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('As it was sent'));
    await tester.pumpAndSettle();
    final copied = await copies(tester);
    bool isOn(String text) =>
        primaryFocus!.context!.findAncestorWidgetOfExactType<InkWell>() !=
            null &&
        find
            .descendant(
              of: find.byElementPredicate((e) => e == primaryFocus!.context),
              matching: find.text(text),
            )
            .evaluate()
            .isNotEmpty;
    Future<void> goTo(String text) async {
      for (var tries = 0; tries < 9 && !isOn(text); tries++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(isOn(text), isTrue, reason: text);
    }

    await goTo('Points');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(names(tester, people), ['Tess', 'Mako', 'Orrin']);
    await goTo('Copy as a table');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    // In the order on screen.
    expect(copied, ['Name\tPoints\nTess\t1,280\nMako\t990\nOrrin\t85']);
  }, variant: onDesktop);

  testWidgets('says how many cells got a mark', (tester) async {
    await show(tester, '| a | b |\n| =1+1 | @x |');
    final copied = await copies(tester);
    await tester.tap(find.text('a'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy as a table'));
    await tester.pumpAndSettle();
    expect(copied, ["a\tb\n'=1+1\t'@x"]);
    expect(find.textContaining('2 cells begin like a formula'), findsOneWidget);
  }, variant: onDesktop);

  testWidgets('a wide one scrolls in its own box', (tester) async {
    await show(tester, _wide());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(TableView)).width,
      lessThanOrEqualTo(1000),
    );
    final last = find.text('Column 11');
    expect(tester.getTopLeft(last).dx, greaterThan(1000));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    await tester.sendEventToBinding(
      pointer.hover(tester.getCenter(find.text('Player 1'))),
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 3000)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(last).dx, lessThan(1000));
    expect(tester.getTopLeft(find.text('Name')).dx, isNegative);

    // And back with the keyboard.
    Focus.of(tester.element(last)).requestFocus();
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(last).dx;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(last).dx, closeTo(before + 80, 1));
  }, variant: onDesktop);

  testWidgets('on a phone the first column stays', (tester) async {
    await show(tester, _wide(), size: const Size(390, 800));
    await tester.pumpAndSettle();
    expect(
      find.text('Swipe sideways. The first column stays.'),
      findsOneWidget,
    );
    final name = tester.getTopLeft(find.text('Player 2'));
    final other = tester.getTopLeft(find.text('Column 3')).dx;
    await tester.drag(find.text('Column 1'), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Player 2')), name);
    expect(tester.getTopLeft(find.text('Column 3')).dx, lessThan(other - 100));
    // It can be pressed there, and not what moved below it.
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(find.text('Sorted by Name'), findsOneWidget);
    expect(find.text('Copy as a table'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an edit can change the shape alone', (tester) async {
    await show(tester, '|a|b|\n|c|d|\n|e|f|');
    await show(tester, '|a|b|c|\n|d|e|f|');
    expect(tester.takeException(), isNull);
    expect(find.text('f'), findsOneWidget);
    await show(tester, '|a|b|\n|c|d|\n|e|f|');
    expect(tester.takeException(), isNull);
    expect(find.text('f'), findsOneWidget);
  });

  testWidgets('a long first column wraps on a phone', (tester) async {
    await show(
      tester,
      '| ${'long words ' * 9}| b |\n| c | d |',
      size: const Size(390, 800),
    );
    expect(tester.getTopLeft(find.text('b')).dx, lessThan(390 / 3 + 20));
  });

  testWidgets('links in cells open', (tester) async {
    await show(tester, '| a | b |\n| https://a.example/x | d |');
    await tester.tapOnText(find.textRange.ofSubstring('a.example'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://a.example/x')]);
  });

  Future<String> select(WidgetTester tester, Offset from, Offset to) async {
    // The parts of a message sign up for being selected one frame after the other.
    await tester.pumpAndSettle();
    final copied = await copies(tester);
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(to);
    await gesture.up();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    return copied.single;
  }

  testWidgets('copying all of a message gives its lines', (tester) async {
    const text = 'Look\n\n$_points\n\nend';
    await show(tester, text);
    final copied = await select(
      tester,
      tester.getTopLeft(find.byType(MessageBody)),
      tester.getBottomRight(find.byType(MessageBody)),
    );
    expect(copied, text);
  }, variant: onDesktop);

  testWidgets('copying some cells gives rows, and no formula', (tester) async {
    await show(tester, '| a | b | c |\n| d | | =1+1 |\n| g | h | i |');
    final copied = await select(
      tester,
      tester.getTopLeft(find.text('d')),
      tester.getBottomRight(find.text('h')),
    );
    expect(copied, "d\t\t'=1+1\ng\th\t");
  }, variant: onDesktop);

  testWidgets('tells screen readers the heading of each cell', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, _points);
    expect(find.bySemanticsLabel(RegExp(r'^Points\n1,280$')), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Points')),
      isSemantics(label: 'Points', isButton: true, hasTapAction: true),
    );
    await tester.tap(find.text('Points'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Points')),
      isSemantics(
        label: 'Points',
        value: 'sorted, the highest first',
        isButton: true,
      ),
    );
    semantics.dispose();
  }, variant: onDesktop);

  testWidgets('stays text without the switch', (tester) async {
    settings.triesLater = false;
    await show(tester, _points);
    expect(find.byType(TableView), findsNothing);
    expect(find.text(_points, findRichText: true), findsOneWidget);
    settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(find.byType(TableView), findsOneWidget);
  });

  testWidgets('draws hostile tables without trouble', (tester) async {
    const pieces = [
      '|', '| ', ' |', '|\n', '|\n|', '| a | b |\n', '\\', '> ', '- ', '*', //
      '`', '\n', '---', '=', '\t', '\u202E', '😀', 'a', 'https://a.example ',
    ];
    final random = Random(9);
    String table(String cell, int columns) => List.filled(
      min(51, 8000 ~/ (columns * (cell.length + 2) + 2)),
      '|${' $cell|' * columns}',
    ).join('\n');
    final messages = [
      for (final piece in pieces) piece * (8000 ~/ piece.length),
      for (final columns in [2, 12]) ...[
        table('a', columns),
        table('**a** *b* `c`', columns),
        table('https://a.example', columns),
        table('😀' * 20, columns),
        table('a\u0301' * 30, columns),
      ],
      '| ${'a' * 7900} | b |\n| c | d |',
      '| a | b |\n| ${'a ' * 3900} | d |',
      List.filled(
        140,
        table('a', 2).split('\n').take(4).join('\n'),
      ).join('\n\n'),
      for (var i = 0; i < 40; i++)
        List.generate(
          random.nextInt(900),
          (_) => pieces[random.nextInt(pieces.length)],
        ).join(),
    ];
    var slowest = Duration.zero;
    for (final message in messages) {
      final time = Stopwatch()..start();
      await show(tester, message);
      expect(tester.takeException(), isNull);
      if (time.elapsed > slowest) slowest = time.elapsed;
    }
    // A test build is many times slower than the real app.
    debugPrint('slowest: $slowest');
    expect(slowest, lessThan(const Duration(seconds: 3)));
  });
}
