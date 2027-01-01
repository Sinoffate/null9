import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/files/file_settings.dart';
import 'package:null9/files/line_link.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../fake_null9_api.dart';
import '../fake_settings_store.dart';

String _log(int lines) =>
    [for (var line = 1; line <= lines; line++) 'entry $line'].join('\n');

void main() {
  late FakeNull9Api api;
  late Settings settings;
  late List<String> copied;
  setUp(() {
    api = FakeNull9Api();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
    copied = [];
  });

  Future<void> show(
    WidgetTester tester,
    String content, {
    String name = 'game.log',
    int? size,
    Size window = const Size(1000, 700),
  }) async {
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    final bytes = utf8.encode(content);
    api.contents['f1'] = bytes;
    await tester.pumpWidget(
      FileSettings(
        settings: settings,
        child: MaterialApp(
          theme: Palette.of(Look.standard).theme,
          home: Scaffold(
            body: FileList(
              api: api,
              files: [
                SharedFile(id: 'f1', name: name, size: size ?? bytes.length),
              ],
              linkTo: (file, line) => LineLink(
                server: 'voice.example.org',
                messageId: 'm1',
                fileId: file.id,
                line: line,
              ),
            ),
          ),
        ),
      ),
    );
    // Large files are read outside of the test's own clock.
    for (var turn = 0; turn < 20; turn++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.bySemanticsLabel(RegExp('^Show .* of game.log')));
    await tester.pumpAndSettle();
  }

  /// On the page with all of it.
  Finder line(String text) => find.descendant(
    of: find.byType(ListView),
    matching: find.text(text, findRichText: true),
  );

  Color? colorOf(WidgetTester tester, Finder line, String part) {
    Color? color;
    tester.widget<RichText>(line.last).text.visitChildren((span) {
      if ((span as TextSpan).text == part) color = span.style?.color;
      return true;
    });
    return color;
  }

  testWidgets('shows the start of a table as a table', (tester) async {
    await show(
      tester,
      [
        'Name;Points',
        for (var row = 1; row <= 30; row++) 'Player $row;"$row,5"',
      ].join('\r\n'),
      name: 'points.CSV',
    );
    expect(find.text('Name'), findsOneWidget);
    expect(find.text('Player 10'), findsOneWidget);
    expect(find.text('10,5'), findsOneWidget);
    expect(find.text('Player 11'), findsNothing);
    expect(find.text('Show all 31 lines'), findsOneWidget);
  });

  testWidgets('shows a small table without more to open', (tester) async {
    await show(tester, 'a,b\nc,=1+1', name: 'a.csv');
    expect(find.text('c'), findsOneWidget);
    expect(find.text('=1+1'), findsOneWidget);
    expect(find.textContaining('Show'), findsNothing);
  });

  testWidgets('names the hidden signs in a cell', (tester) async {
    await show(tester, 'a,b\nc,=1+\u202E1', name: 'a.csv');
    expect(find.text('=1+[U+202E, turns text]1'), findsOneWidget);
  });

  testWidgets('offers the rest of a long cell', (tester) async {
    await show(tester, 'a,b\nc,${'long ' * 90}', name: 'a.csv');
    expect(find.text('Show whole lines'), findsOneWidget);
  });

  testWidgets('shows lines where a file holds no table', (tester) async {
    await show(tester, 'a,b\nc', name: 'a.csv');
    expect(find.text('a,b'), findsOneWidget);
    await show(tester, 'a,b\nc,d', name: 'a.txt');
    expect(find.text('a,b'), findsOneWidget);
  });

  testWidgets('shows the first ten lines with numbers', (tester) async {
    await show(tester, _log(3000));
    expect(find.text('game.log'), findsOneWidget);
    expect(find.textContaining('3,000 lines, '), findsOneWidget);
    expect(find.text('Show all 3,000 lines'), findsOneWidget);
    expect(find.text('entry 10'), findsOneWidget);
    expect(find.text('10'), findsOneWidget);
    expect(find.text('entry 11'), findsNothing);
    expect(find.byTooltip('Save game.log'), findsOneWidget);
  });

  testWidgets('stays an ordinary file without the switch', (tester) async {
    settings.triesLater = false;
    await show(tester, _log(3));
    expect(find.text('game.log'), findsOneWidget);
    expect(find.text('entry 1'), findsNothing);
    expect(api.log, isEmpty);
  });

  testWidgets('waits for a press where pictures do', (tester) async {
    settings.setChoice('pictures.load', false);
    await show(tester, _log(3));
    expect(api.log, isEmpty);
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(find.text('entry 3'), findsOneWidget);
  });

  testWidgets('says when it could not load, and tries again', (tester) async {
    api.failure = const ApiException(ApiProblem.offline, 'You are offline.');
    await show(tester, _log(3));
    expect(find.textContaining('You are offline.'), findsOneWidget);
    api.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('entry 3'), findsOneWidget);
  });

  testWidgets('is an ordinary file if it holds no text', (tester) async {
    await show(tester, 'MZ\u0000\u0001');
    expect(find.textContaining('This is no text'), findsOneWidget);
    expect(find.byTooltip('Save game.log'), findsOneWidget);
  });

  testWidgets('has no button when everything is shown', (tester) async {
    await show(tester, _log(3));
    expect(find.text('entry 3'), findsOneWidget);
    expect(find.textContaining('Show'), findsNothing);
    await tester.tap(find.byTooltip('Copy game.log'));
    await tester.pump();
    expect(copied, [_log(3)]);
  });

  testWidgets('offers the rest of a long line', (tester) async {
    await show(tester, 'x' * 200);
    expect(find.text('Show whole lines'), findsOneWidget);
  });

  testWidgets('shows text as it is, with marks and without links', (
    tester,
  ) async {
    const typed = '**a** https://a.example <b> and some more \u202Egpj.exe';
    await show(tester, typed);
    final shown = typed.replaceFirst('\u202E', '[U+202E, turns text]');
    expect(find.text(shown), findsOneWidget);
    await open(tester);
    expect(
      colorOf(tester, line(shown), '[U+202E, turns text]'),
      Palette.of(Look.standard).danger,
    );
    final text = tester.widget<RichText>(line(shown).last);
    text.text.visitChildren((span) {
      expect((span as TextSpan).recognizer, isNull);
      return true;
    });
  });

  testWidgets('loads only the start of a large file, and says so', (
    tester,
  ) async {
    await show(tester, _log(200000), size: 5000000);
    expect(api.log, ['read f1']);
    expect(find.textContaining('more than '), findsOneWidget);
    await open(tester);
    expect(find.textContaining('only the first 1.0 MB'), findsOneWidget);
  });

  group('all of it', () {
    testWidgets('finds words, one after the other', (tester) async {
      await show(tester, _log(3000));
      await open(tester);
      expect(line('entry 2999'), findsNothing);
      await tester.enterText(find.byType(TextField), 'ENTRY 299');
      await tester.pumpAndSettle();
      expect(find.text('1 of 11'), findsOneWidget);
      expect(line('entry 299'), findsOneWidget);
      await tester.tap(find.byTooltip('The next one'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 11'), findsOneWidget);
      expect(line('entry 2990'), findsOneWidget);
      await tester.tap(find.byTooltip('The one before'));
      await tester.tap(find.byTooltip('The one before'));
      await tester.pumpAndSettle();
      expect(find.text('11 of 11'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'entry (');
      await tester.pumpAndSettle();
      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('copies a link to a line', (tester) async {
      await show(tester, _log(3000));
      await open(tester);
      await tester.tap(
        find.descendant(of: find.byType(ListView), matching: find.text('4')),
      );
      await tester.pumpAndSettle();
      expect(copied, ['null9://voice.example.org/message/m1/f1#L4']);
      expect(find.text('Link to line 4 copied'), findsOneWidget);
      // For people who use the keyboard.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('Line 5'), findsOneWidget);
      await tester.tap(find.text('Copy a link'));
      await tester.pumpAndSettle();
      expect(copied.last, endsWith('#L5'));
      expect(find.text('Link to line 5 copied'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('a press on a number offers what a phone can do with it', (
      tester,
    ) async {
      await show(tester, _log(3000), window: const Size(390, 844));
      await open(tester);
      Future<void> press(String what) async {
        await tester.tap(line('4'));
        await tester.pumpAndSettle();
        expect(find.text('Line 4'), findsOneWidget);
        await tester.tap(find.text(what));
        await tester.pumpAndSettle();
        expect(find.text('Line 4'), findsNothing);
      }

      await press('Copy a link to this line');
      expect(copied, ['null9://voice.example.org/message/m1/f1#L4']);
      expect(find.text('The link to line 4 is copied.'), findsOneWidget);
      await press('Copy this line');
      expect(copied.last, 'entry 4');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('goes from line to line, and to a number', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler(
        SystemChannels.accessibility,
        (message) async {
          final event = message! as Map;
          if (event['type'] == 'announce') {
            said.add((event['data'] as Map)['message'] as String);
          }
          return null;
        },
      );
      await show(tester, _log(3000));
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(said, [
        'line 1, entry 1',
        'line 2, entry 2',
        'line 3, entry 3',
        'line 2, entry 2',
      ]);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyG);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '1204');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(line('entry 1204'), findsOneWidget);
      expect(find.text('Line 1,204'), findsOneWidget);
      // The keys go on from there, without a press first.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(find.text('Line 1,205'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('long lines go to the side, and their numbers stay', (
      tester,
    ) async {
      await show(tester, '${'x' * 1500} needle\n${_log(30)}');
      await open(tester);
      final number = line('1');
      final before = tester.getTopLeft(number);
      await tester.enterText(find.byType(TextField), 'needle');
      await tester.pumpAndSettle();
      final across = tester
          .widget<SingleChildScrollView>(
            find.ancestor(
              of: find.byType(ListView),
              matching: find.byType(SingleChildScrollView),
            ),
          )
          .controller!;
      expect(across.offset, greaterThan(1000));
      expect(tester.getTopLeft(number), before);

      // Broken, the same line takes several rows, and nothing is to the side.
      await tester.tap(find.byTooltip('Break long lines'));
      await tester.pumpAndSettle();
      expect(across.position.maxScrollExtent, 0);
      expect(line('entry 1').hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(line('entry 1')).dy,
        greaterThan(tester.getTopLeft(line('1').first).dy + 100),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('copies the text', (tester) async {
      await show(tester, 'a\r\n\u001Bb${'c' * 99}');
      await open(tester);
      await tester.tap(find.byTooltip('Copy game.log').last);
      await tester.pumpAndSettle();
      expect(copied, ['a\nb${'c' * 99}']);
    });

    testWidgets('breaks a long line, and stays there when the window changes', (
      tester,
    ) async {
      await show(tester, 'start ${'x' * 5000} needle\n${_log(2000)}');
      await open(tester);
      await tester.tap(find.byTooltip('Break long lines'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'entry 1500');
      await tester.pumpAndSettle();
      expect(line('entry 1500'), findsOneWidget);
      tester.view.physicalSize = const Size(400, 700);
      await tester.pumpAndSettle();
      expect(line('entry 1500'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'needle');
      await tester.pumpAndSettle();
      expect(find.textContaining('needle', findRichText: true), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('scrolls with the keyboard', (tester) async {
      await show(tester, _log(3000));
      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(line('entry 1'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(line('entry 1'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('has room for large letters on a phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, _log(3000), window: const Size(390, 844));
      await open(tester);
      await tester.enterText(find.byType(TextField), 'entry 2');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(line('entry 2'), findsOneWidget);
    });

    testWidgets('builds only what is on screen of 1 MB', (tester) async {
      final random = Random(1);
      final content = StringBuffer();
      while (content.length < 990000) {
        content.writeln(
          '2026-12-31 é ${random.nextInt(1 << 30)} ${'w' * random.nextInt(200)}',
        );
      }
      await show(tester, '$content');
      await open(tester);
      await tester.enterText(find.byType(TextField), 'w');
      await tester.pumpAndSettle();
      expect(find.text('1 of 10,000+'), findsOneWidget);
      expect(
        tester
            .widgetList(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(RichText),
              ),
            )
            .length,
        allOf(greaterThan(20), lessThan(200)),
      );
    });
  });
}
