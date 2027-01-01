import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/predictions/prediction_card.dart';
import 'package:null9/predictions/predictions.dart';

import '../fake_null9_api.dart';
import '../pick_ban/shown.dart';
import 'samples.dart';

void main() {
  late FakeNull9Api api;
  late Predictions all;
  late DateTime time;

  setUp(() {
    api = FakeNull9Api();
    time = heardAt;
    all = Predictions(api, now: () => time);
  });
  tearDown(() => all.dispose());

  /// Shows what [json] is now, as it would come from the server.
  Future<void> card(
    WidgetTester tester,
    Json json, {
    String me = 'ann',
    bool mayGuess = true,
    bool isConnected = true,
    bool mayCallOff = false,
    Size size = wide,
    double textScale = 1,
  }) async {
    all
      ..follow({(channelId: 'c1', streamId: null): false})
      ..onNews('c1', read(json, at: time));
    await show(
      tester,
      SingleChildScrollView(
        child: ListenableBuilder(
          listenable: all,
          builder: (context, _) => switch (all.inCall('c1')) {
            null => const Text('Nothing'),
            final prediction => PredictionCard(
              predictions: all,
              prediction: prediction,
              me: me,
              nameOf: nameOf,
              mayGuess: mayGuess,
              isConnected: isConnected,
              mayCallOff: mayCallOff,
            ),
          },
        ),
      ),
      size: size,
      textScale: textScale,
    );
  }

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (var at = 0; at < seconds; at++) {
      time = time.add(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }
  }

  Future<void> press(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pump();
  }

  bool isOn(WidgetTester tester, String text) =>
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text(text),
              matching: find.bySubtype<ButtonStyleButton>(),
            ),
          )
          .onPressed !=
      null;

  testWidgets('a guess takes an answer and points', (tester) async {
    await card(tester, predictionJson());
    expect(find.text('Mako asks'), findsOneWidget);
    expect(find.text('0:42'), findsOneWidget);
    expect(find.text('You have 100 this evening'), findsOneWidget);
    expect(find.text('4 people have guessed'), findsOneWidget);
    expect(isOn(tester, 'Guess'), isFalse);
    await press(tester, '5 to 10 minutes');
    await press(tester, '50');
    await press(tester, 'Guess');
    expect(api.log, ['guess c1 p1 1 50']);
    // Before the server says so itself.
    await tester.pump();
    expect(find.text('50 points'), findsOneWidget);
    expect(find.text('Guess'), findsNothing);
    await pass(tester, 2);
    expect(find.text('0:40'), findsOneWidget);
  });

  testWidgets(
    'says before a guess who will see the name, and who can read it',
    (tester) async {
      await card(tester, predictionJson());
      expect(
        find.textContaining('Everyone who takes part sees your name'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Whoever runs the server can read your guess'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a guess can be changed, also to everything', (tester) async {
    final guessed = predictionJson({
      'points': 75,
      'own': {'answer': 1, 'points': 25},
    });
    await card(tester, guessed);
    expect(find.text('25 points'), findsOneWidget);
    await press(tester, 'Change');
    // What is on the old answer can be used again.
    expect(find.text('You have 100 this evening'), findsOneWidget);
    await press(tester, 'Keep it');
    expect(find.text('25 points'), findsOneWidget);
    await press(tester, 'Change');
    await press(tester, 'Under 5 minutes');
    await press(tester, 'All');
    await press(tester, 'Guess');
    expect(api.log, ['guess c1 p1 0 100']);
  });

  testWidgets('a guess with other points does not become everything', (
    tester,
  ) async {
    await card(
      tester,
      predictionJson({
        'points': 170,
        'own': {'answer': 1, 'points': 30},
      }),
    );
    await press(tester, 'Change');
    expect(find.text('30'), findsOneWidget);
    await press(tester, 'Under 5 minutes');
    await press(tester, 'Guess');
    expect(api.log, ['guess c1 p1 0 30']);
  });

  testWidgets('offers no more points than there are', (tester) async {
    await card(tester, predictionJson({'points': 20}));
    expect(find.text('10'), findsOneWidget);
    expect(find.text('25'), findsNothing);
    await press(tester, 'Under 5 minutes');
    await press(tester, 'Guess');
    expect(api.log, ['guess c1 p1 0 20']);
  });

  testWidgets('someone without points can still guess', (tester) async {
    await card(tester, predictionJson({'points': 0}));
    expect(
      find.text('You have no points left today. You can still guess.'),
      findsOneWidget,
    );
    expect(find.text('Points on it'), findsNothing);
    await press(tester, 'Under 5 minutes');
    await press(tester, 'Guess');
    expect(api.log, ['guess c1 p1 0 0']);
  });

  testWidgets('says that a guess came too late', (tester) async {
    await card(tester, predictionJson());
    await press(tester, 'Under 5 minutes');
    const late = 'It closed a moment before. Your points are still yours.';
    api.failure = const ApiException(ApiProblem.conflict, late);
    await press(tester, 'Guess');
    all.onNews('c1', read(closedJson()));
    await tester.pump();
    expect(find.text(late), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget);
  });

  testWidgets('without the right to write, or a connection, nobody guesses', (
    tester,
  ) async {
    await card(tester, predictionJson(), mayGuess: false);
    expect(
      find.text('You can see how it ends, but not guess.'),
      findsOneWidget,
    );
    expect(find.text('Guess'), findsNothing);
    await card(tester, predictionJson(), isConnected: false);
    await press(tester, 'Under 5 minutes');
    expect(find.text('Reconnecting.'), findsOneWidget);
    expect(isOn(tester, 'Guess'), isFalse);
  });

  testWidgets('whoever asked learns the count, and closes it', (tester) async {
    await card(tester, predictionJson({'guessed': 5}), me: 'mako');
    expect(find.text('You ask'), findsOneWidget);
    expect(
      find.text(
        '5 people have guessed. You see what they chose when it closes.',
      ),
      findsOneWidget,
    );
    expect(find.text('Guess'), findsNothing);
    await press(tester, 'Close it now');
    expect(api.log, ['close c1 p1']);
  });

  testWidgets('whoever asked says what happened, and can undo it', (
    tester,
  ) async {
    await card(tester, closedJson(), me: 'mako');
    expect(isOn(tester, 'This happened'), isFalse);
    await press(tester, '5 to 10 minutes');
    await press(tester, 'This happened');
    expect(find.text('Everyone is told in 10 seconds.'), findsOneWidget);
    await pass(tester, 9);
    expect(find.text('Everyone is told in 1 second.'), findsOneWidget);
    await press(tester, 'Undo');
    await pass(tester, 5);
    expect(api.log, isEmpty);
    await press(tester, 'This happened');
    await pass(tester, 10);
    expect(api.log, ['settle c1 p1 1']);
  });

  testWidgets('everyone else sees the sums, without names', (tester) async {
    await card(
      tester,
      closedJson({
        'points': 75,
        'own': {'answer': 1, 'points': 25},
      }),
    );
    expect(find.text('5 to 10 minutes (you)'), findsOneWidget);
    expect(find.text('100 from 3', findRichText: true), findsOneWidget);
    expect(find.text('Mako says what happened.'), findsOneWidget);
    expect(find.text('Call it off'), findsNothing);
  });

  testWidgets('says how long it waits for someone who is gone', (tester) async {
    await card(tester, closedJson({'away_seconds_left': 582}));
    await pass(tester, 2);
    expect(
      find.text(
        "Mako is gone. If they don't come back within 9:40, everyone gets "
        'their points back.',
      ),
      findsOneWidget,
    );
    expect(find.text('Mako says what happened.'), findsNothing);
  });

  testWidgets('a moderator can call it off', (tester) async {
    await card(tester, predictionJson(), mayCallOff: true);
    await press(tester, 'Call it off');
    expect(api.log, ['call off c1 p1']);
  });

  Json settled({int people = 4}) => closedJson({
    'points': 125,
    'own': {'answer': 1, 'points': 25, 'gets': 50},
    'ended': {
      'why': 'settled',
      'by': 'mako',
      'right': 1,
      'returned': false,
      'best': [
        for (var at = 1; at < people; at++)
          {'user_id': 'person$at', 'gained': 60 - 30 * at},
        {'user_id': 'ann', 'gained': -99},
      ],
    },
  });

  testWidgets('the end has the answer, the points and the list', (
    tester,
  ) async {
    await card(tester, settled());
    expect(find.text('Mako asked'), findsOneWidget);
    expect(
      find.text('You put in 25 and get 50. You have 125 now.'),
      findsOneWidget,
    );
    expect(find.text('Best guesses this evening'), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);
    expect(find.text('-30'), findsOneWidget);
    expect(find.text('Ann (you)'), findsOneWidget);
    await tester.tap(find.byTooltip('Put the prediction away'));
    await tester.pump();
    expect(find.text('Nothing'), findsOneWidget);
  });

  testWidgets('a long list shows the first ten and the person', (tester) async {
    await card(tester, settled(people: 40));
    expect(find.text('Person10'), findsOneWidget);
    expect(find.text('Person11'), findsNothing);
    expect(find.text('Ann (you)'), findsOneWidget);
    expect(find.text('40'), findsOneWidget);
    expect(
      find.text('40 people have guessed here this evening.'),
      findsOneWidget,
    );
  });

  testWidgets('a new one starts without the old choices', (tester) async {
    await card(tester, predictionJson());
    await press(tester, 'Under 5 minutes');
    all.onNews('c1', read(predictionJson({'id': 'p2'})));
    all.onNews(
      'c1',
      read(
        predictionJson({
          'ended': {'why': 'called_off', 'returned': true},
        }),
      ),
    );
    await tester.pump();
    expect(isOn(tester, 'Guess'), isFalse);
  });

  testWidgets('fits on a phone with large text', (tester) async {
    for (final json in [
      predictionJson(),
      closedJson({'away_seconds_left': 500}),
      settled(people: 40),
    ]) {
      for (final me in ['ann', 'mako']) {
        await card(tester, json, me: me, size: narrow, textScale: 2);
        expect(tester.takeException(), isNull);
        // Otherwise the next one would be news about this one.
        await tester.pumpWidget(const SizedBox());
        all
          ..follow({})
          ..follow({(channelId: 'c1', streamId: null): false});
      }
    }
  });

  testWidgets('a screen reader hears what is chosen', (tester) async {
    final handle = tester.ensureSemantics();
    await card(tester, closedJson(), me: 'mako');
    await press(tester, '5 to 10 minutes');
    expect(
      tester.getSemantics(find.bySemanticsLabel('5 to 10 minutes, 100 points')),
      isSemantics(
        isChecked: true,
        hasCheckedState: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('the sign counts down and opens', (tester) async {
    var opened = 0;
    await show(
      tester,
      PredictionSign(
        prediction: read(predictionJson()),
        now: () => time,
        onPressed: () => opened++,
      ),
    );
    await pass(tester, 2);
    await tester.tap(find.text('Prediction 0:40', findRichText: true));
    expect(opened, 1);
  });
}
