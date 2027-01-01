import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/predictions/ask_window.dart';
import 'package:null9/predictions/prediction.dart';

import '../pick_ban/shown.dart';

void main() {
  late List<NewPrediction> asked;
  late String? refusal;

  setUp(() {
    asked = [];
    refusal = null;
  });

  Future<void> window(
    WidgetTester tester, {
    bool isInCall = true,
    String? streamId,
  }) => show(
    tester,
    AskWindow(
      isInCall: isInCall,
      streamId: streamId,
      ask: (one) async {
        asked.add(one);
        return refusal;
      },
    ),
    size: const Size(1280, 1100),
  );

  Future<void> type(WidgetTester tester, List<String> texts) async {
    for (final (at, text) in texts.indexed) {
      await tester.enterText(find.byType(TextField).at(at), text);
    }
    await tester.pump();
  }

  Finder button(String text) => find.widgetWithText(FilledButton, text);
  bool canAsk(WidgetTester tester) =>
      tester.widget<FilledButton>(button('Ask')).onPressed != null;

  testWidgets('sends the question, the answers and when it closes', (
    tester,
  ) async {
    await window(tester);
    expect(find.text('Also for my stream'), findsNothing);
    await type(tester, [' Who wins? ', 'Red', 'Blue']);
    await tester.tap(find.text('Add an answer'));
    await tester.pump();
    await type(tester, ['Who wins?', 'Red', 'Blue', ' ']);
    await tester.tap(find.text('In 2 minutes'));
    await tester.tap(button('Ask'));
    await tester.pump();
    // The empty answer is left out.
    expect(asked.single.toJson(), {
      'question': 'Who wins?',
      'answers': ['Red', 'Blue'],
      'seconds': 120,
    });
  });

  testWidgets('waits for two different answers', (tester) async {
    await window(tester);
    expect(canAsk(tester), isFalse);
    await type(tester, ['Who wins?', 'Red']);
    expect(canAsk(tester), isFalse);
    await type(tester, ['Who wins?', 'Red', 'red ']);
    expect(find.text('Two answers are the same.'), findsOneWidget);
    expect(canAsk(tester), isFalse);
    await type(tester, ['Who wins?', 'Red', 'Blue']);
    expect(canAsk(tester), isTrue);
  });

  testWidgets('a stream is asked too, unless the person says no', (
    tester,
  ) async {
    refusal = 'Another prediction is still going on.';
    await window(tester, streamId: 's1');
    await type(tester, ['Who wins?', 'Red', 'Blue']);
    await tester.tap(find.text('When I say so'));
    await tester.tap(button('Ask'));
    await tester.pump();
    expect(asked.single.streamId, 's1');
    expect(asked.single.seconds, isNull);
    // What was typed is still there.
    expect(find.text(refusal!), findsOneWidget);
    expect(find.text('Who wins?'), findsOneWidget);
    await tester.tap(find.text('Also for my stream'));
    await tester.pump();
    await tester.tap(button('Ask'));
    await tester.pump();
    expect(asked.last.streamId, isNull);
  });

  testWidgets('without a call it is only for the stream', (tester) async {
    await window(tester, isInCall: false, streamId: 's1');
    expect(find.text('Also for my stream'), findsNothing);
    await type(tester, ['Who wins?', 'Red', 'Blue']);
    await tester.tap(button('Ask'));
    await tester.pump();
    expect(asked.single.streamId, 's1');
  });

  testWidgets('says who can read it, and that the person can not guess', (
    tester,
  ) async {
    await window(tester);
    expect(find.textContaining("you can't guess yourself"), findsOneWidget);
    expect(
      find.textContaining('Whoever runs the server can read'),
      findsOneWidget,
    );
  });

  for (final isClosedFirst in [false, true]) {
    testWidgets(
      isClosedFirst
          ? 'closed while it asks, it closes nothing else'
          : 'closes once it is asked',
      (tester) async {
        final answer = Completer<String?>();
        bool? wasAsked;
        await show(
          tester,
          Builder(
            builder: (context) => TextButton(
              onPressed: () async => wasAsked = await showDialog<bool>(
                context: context,
                builder: (_) => AskWindow(
                  isInCall: true,
                  streamId: null,
                  ask: (_) => answer.future,
                ),
              ),
              child: const Text('Open'),
            ),
          ),
          size: const Size(1280, 1100),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await type(tester, ['Who wins?', 'Red', 'Blue']);
        await tester.tap(button('Ask'));
        await tester.pump();
        if (isClosedFirst) {
          tester.state<NavigatorState>(find.byType(Navigator)).pop();
          // It is still on the screen, on its way out.
          await tester.pump();
          expect(find.byType(AskWindow), findsOneWidget);
        }
        answer.complete(null);
        await tester.pumpAndSettle();
        expect(find.byType(AskWindow), findsNothing);
        expect(find.text('Open'), findsOneWidget);
        expect(wasAsked, isClosedFirst ? isNull : isTrue);
      },
    );
  }

  testWidgets('takes up to six answers', (tester) async {
    await window(tester);
    for (var at = 2; at < 6; at++) {
      await tester.ensureVisible(find.text('Add an answer'));
      await tester.tap(find.text('Add an answer'));
      await tester.pump();
    }
    expect(find.text('Add an answer'), findsNothing);
    await tester.tap(find.byTooltip('Remove answer 6'));
    await tester.pump();
    expect(find.text('Add an answer'), findsOneWidget);
  });
}
