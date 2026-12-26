import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/message_body/message_body.dart';
import 'package:null9/message_body/message_colors.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

const _ana = '0190f3c2-7b1e-7a10-8c55-3f2d9a7b6c01';

void main() {
  late List<Uri> opened;
  late bool openWorks;
  setUp(() {
    opened = [];
    openWorks = true;
  });

  Future<void> show(WidgetTester tester, String text) => tester.pumpWidget(
    MaterialApp(
      theme: Palette.of(Look.standard).theme,
      home: Scaffold(
        body: SelectionArea(
          child: SingleChildScrollView(
            child: MessageBody(
              text: text,
              mentionName: (id) => id == _ana ? 'Ana' : 'Someone',
              openLink: (address) async {
                opened.add(address);
                return openWorks;
              },
            ),
          ),
        ),
      ),
    ),
  );

  testWidgets('shows a mention by name', (tester) async {
    await show(tester, 'hi <@$_ana>');
    expect(find.text('hi @Ana', findRichText: true), findsOneWidget);
  });

  testWidgets('opens a plain address when it is clicked', (tester) async {
    await show(tester, 'https://a.example/x');
    expect(opened, isEmpty);
    await tester.tapOnText(find.textRange.ofSubstring('a.example'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://a.example/x')]);
  });

  testWidgets('shows where a labelled link goes and asks first', (
    tester,
  ) async {
    await show(tester, '[bank.example](https://evil.example/x)');
    expect(find.textContaining('evil.example'), findsOneWidget);

    await tester.tapOnText(find.textRange.ofSubstring('bank.example'));
    await tester.pumpAndSettle();
    expect(find.text('Open evil.example?'), findsOneWidget);
    expect(find.text('https://evil.example/x'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);

    await tester.tapOnText(find.textRange.ofSubstring('evil.example'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in browser'));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://evil.example/x')]);
  });

  testWidgets('says so when no browser opens', (tester) async {
    openWorks = false;
    await show(tester, 'https://a.example');
    await tester.tapOnText(find.textRange.ofSubstring('a.example'));
    await tester.pump();
    expect(find.text('Could not open a browser.'), findsOneWidget);
  });

  testWidgets('opens links by keyboard, in order', (tester) async {
    await show(
      tester,
      'https://a.example\n\nhttps://b.example https://c.example',
    );
    // The selection area around the message takes the first tab.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }
    expect(opened.map((uri) => uri.host), [
      'a.example',
      'b.example',
      'c.example',
    ]);
  });

  testWidgets('keeps showing which link has focus after an edit', (
    tester,
  ) async {
    bool highlighted() {
      var found = false;
      final text = tester.widget<Text>(find.textContaining('.example'));
      text.textSpan!.visitChildren((span) {
        found |= span.style?.backgroundColor != null;
        return true;
      });
      return found;
    }

    await show(tester, 'https://a.example');
    expect(highlighted(), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(highlighted(), isTrue);
    await show(tester, 'https://b.example');
    expect(highlighted(), isTrue);
  });

  testWidgets('tells screen readers about links', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester, 'see https://a.example');
    expect(
      find.semantics.byPredicate(
        (node) =>
            node.label.contains('a.example') &&
            node.flagsCollection.isLink &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      ),
      findsOne,
    );
    semantics.dispose();
  });

  Future<String?> copied(WidgetTester tester) async {
    String? text;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          text = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    return text;
  }

  testWidgets('copies a whole message as typed', (tester) async {
    await show(
      tester,
      '**a** <@$_ana>\n\n- [b](https://b.example)\n\n```py\nx\n```',
    );
    final gesture = await tester.startGesture(
      tester.getTopLeft(find.byType(MessageBody)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(tester.getBottomRight(find.byType(MessageBody)));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      await copied(tester),
      '**a** @Ana\n\n- [b](https://b.example)\n\n```py\nx\n```',
    );
  });

  testWidgets('copies part of a message with its line breaks', (tester) async {
    await show(tester, 'one\n\ntwo https://a.example\n\nthree');
    final gesture = await tester.startGesture(
      tester.getTopLeft(find.byType(MessageBody)),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(
      tester.getBottomRight(find.textContaining('two')) - const Offset(1, 1),
    );
    await gesture.up();
    await tester.pumpAndSettle();
    expect(await copied(tester), 'one\ntwo https://a.example');
  });

  testWidgets('draws hostile messages without trouble', (tester) async {
    const pieces = [
      '*', '**', '_', '`', '```', '\n', '\n\n', '> ', '- ', '1. ', '[', ']', //
      '(', ')', '](https://a.example)', 'https://a.example/', '<@$_ana>', '\\',
      ' ', 'a', '😀', '\u202E', '\u0301', 'ש', '![', '<', '&', '"', '~~~', '\t',
    ];
    final random = Random(9);
    final messages = [
      for (final piece in pieces) piece * (8000 ~/ piece.length),
      for (final piece in pieces) 'a$piece' * (8000 ~/ (piece.length + 1)),
      for (final piece in pieces) '$piece a ' * (8000 ~/ (piece.length + 3)),
      for (var i = 0; i < 126; i++) '${'  ' * i}- a\n',
      List.generate(120, (i) => '${'  ' * (i ~/ 2)}- a').join('\n'),
      for (var i = 0; i < 60; i++)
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
    expect(slowest, lessThan(const Duration(seconds: 3)));
  });

  test('keeps code colours readable on any background', () {
    for (var grey = 0; grey < 256; grey += 5) {
      final background = Color.fromARGB(255, grey, grey, grey);
      final color = readableOn(background, const Color(0xFFA5D279));
      expect(contrast(background, color), greaterThanOrEqualTo(4.5));
    }
  });
}
