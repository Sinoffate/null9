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
import 'package:null9/files/shown_text.dart';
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
    await tester.tap(find.bySemanticsLabel(RegExp('^Open ')));
    await tester.pumpAndSettle();
  }

  /// On the page with all of it.
  Finder line(String text) => find.descendant(
    of: find.byType(ListView),
    matching: find.text(text, findRichText: true),
  );

  testWidgets('shows the first ten lines with numbers', (tester) async {
    await show(tester, _log(3000));
    expect(find.text('game.log'), findsOneWidget);
    expect(find.textContaining('3,000 lines'), findsOneWidget);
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
    expect(find.textContaining('can\'t be shown as text'), findsOneWidget);
    expect(find.byTooltip('Save game.log'), findsOneWidget);
  });

  testWidgets('shows text as it is, with marks and without links', (
    tester,
  ) async {
    const typed = '**a** https://a.example <b> \u202Egpj.exe';
    await show(tester, typed);
    final shown = typed.replaceFirst('\u202E', hiddenSign);
    expect(find.text(shown), findsOneWidget);
    await open(tester);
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
      expect(find.text('Not found'), findsOneWidget);
    });

    testWidgets('copies a link to a line', (tester) async {
      await show(tester, _log(3000));
      await open(tester);
      await tester.tap(
        find.descendant(of: find.byType(ListView), matching: find.text('4')),
      );
      await tester.pumpAndSettle();
      expect(copied, ['null9://voice.example.org/message/m1/f1#L4']);
      expect(find.text('The link to line 4 is copied.'), findsOneWidget);
      // For people who use the keyboard.
      await tester.tap(find.byTooltip('Copy a link to line 4'));
      expect(copied, hasLength(2));
    });

    testWidgets('copies the text', (tester) async {
      await show(tester, 'a\r\n\u001Bb');
      await open(tester);
      await tester.tap(find.byTooltip('Copy'));
      await tester.pumpAndSettle();
      expect(copied, ['a\nb']);
    });

    testWidgets('breaks a long line, and stays there when the window changes', (
      tester,
    ) async {
      await show(tester, 'start ${'x' * 5000} needle\n${_log(2000)}');
      await open(tester);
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
        find.descendant(of: find.byType(ListView), matching: find.byType(Row)),
        findsAtLeast(10),
      );
      expect(
        tester
            .widgetList(
              find.descendant(
                of: find.byType(ListView),
                matching: find.byType(Row),
              ),
            )
            .length,
        lessThan(100),
      );
    });
  });
}
