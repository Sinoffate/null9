import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/bingo/bingo_play.dart';
import 'package:null9/bingo/panel.dart';

import '../pick_ban/shown.dart';
import 'fake_server.dart';
import 'games.dart';

void main() {
  late FakeBingoServer server;
  late BingoPlay play;

  Future<void> panel(
    WidgetTester tester,
    Map<String, Object?> json, {
    String me = 'ann',
    bool mayPlay = true,
    bool mayEnd = false,
    bool isNew = true,
    bool isConnected = true,
    Size size = wide,
    double textScale = 1,
  }) async {
    server = FakeBingoServer();
    play = BingoPlay(server, me: me, game: read(json))
      ..isConnected = isConnected;
    addTearDown(play.dispose);
    await show(
      tester,
      BingoPanel(
        play: play,
        nameOf: nameOf,
        mayPlay: mayPlay,
        mayEnd: mayEnd,
        isNew: isNew,
        channel: 'Workshop',
      ),
      size: size,
      textScale: textScale,
    );
    await tester.pumpAndSettle();
  }

  Future<void> hear(WidgetTester tester, Map<String, Object?> json) async {
    play.update(read(json));
    await tester.pumpAndSettle();
  }

  Finder button(String text) => find.ancestor(
    of: find.text(text),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  bool isOn(WidgetTester tester, String text) =>
      tester.widget<ButtonStyleButton>(button(text)).onPressed != null;

  const tessCalled = {
    'tess': [8, 9, 10],
  };

  group('being asked', () {
    testWidgets('nobody gets a card without saying yes', (tester) async {
      await panel(tester, gameJson(hasCard: false));
      expect(find.text('Bingo with Mako?'), findsOneWidget);
      expect(
        find.text('Bad horror films, 3 by 3. 12 things to look out for.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(server.asked, isEmpty);
      expect(find.text('Bingo is going on'), findsOneWidget);
      await tester.tap(find.text('Give me a card'));
      expect(server.asked, ['card']);
    });

    testWidgets('someone who comes later can still play', (tester) async {
      await panel(tester, gameJson(hasCard: false, title: ''), isNew: false);
      expect(find.text('Bingo is going on'), findsOneWidget);
      expect(
        find.text('You can still get a card of your own.'),
        findsOneWidget,
      );
      expect(find.text('Not now'), findsNothing);
    });

    testWidgets('beside a stream it says when others see the name', (
      tester,
    ) async {
      await panel(
        tester,
        gameJson(hasCard: false, players: null, streamId: 's', inCall: false),
      );
      expect(
        find.text('Others only see your name if you press “Bingo!”.'),
        findsOneWidget,
      );
    });

    testWidgets('without the permission there is no card', (tester) async {
      await panel(tester, gameJson(hasCard: false), mayPlay: false);
      expect(find.text('You can see who wins, but not play.'), findsOneWidget);
      expect(find.text('Give me a card'), findsNothing);
    });
  });

  group('the card', () {
    testWidgets('a press marks a field, and another takes it back', (
      tester,
    ) async {
      await panel(tester, gameJson(marks: {1: 2}));
      expect(find.text('Mako dealt the cards'), findsOneWidget);
      expect(find.text('6 people play'), findsOneWidget);
      expect(find.text(things[9]), findsNothing);
      await tester.tap(find.text(things[1]));
      await tester.pumpAndSettle();
      expect(server.asked, ['mark 1 1/']);
      expect(find.text('3'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text(things[1]));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check), findsNothing);
    });

    testWidgets('a screen reader hears text, mark and number', (tester) async {
      final semantics = tester.ensureSemantics();
      await panel(tester, gameJson(marked: {1}, marks: {1: 2}));
      expect(
        tester.getSemantics(find.bySemanticsLabel(things[1])),
        isSemantics(
          label: things[1],
          value: '2 marked it',
          hasCheckedState: true,
          isChecked: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('works with the arrow keys and Space', (tester) async {
      await panel(tester, gameJson());
      Focus.of(tester.element(find.text(things[0]))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(play.marked, {4});
    });

    testWidgets('can be a list', (tester) async {
      await panel(tester, gameJson(marked: {0}));
      await tester.tap(find.text('Show as a list'));
      await tester.pumpAndSettle();
      expect(find.text('Row 3'), findsOneWidget);
      await tester.tap(find.text(things[2]));
      await tester.pumpAndSettle();
      expect(play.marked, {0, 2});
      await tester.tap(find.text('Show as a card'));
      await tester.pumpAndSettle();
      expect(find.text('Row 3'), findsNothing);
    });

    testWidgets('is a list by itself with large text', (tester) async {
      await panel(tester, gameJson(), size: narrow, textScale: 2);
      expect(find.text('Row 1'), findsOneWidget);
      expect(find.text('Show as a list'), findsNothing);
    });

    testWidgets('can not be marked without the permission', (tester) async {
      await panel(
        tester,
        gameJson(marked: {0, 1, 2}, hasLine: true),
        mayPlay: false,
      );
      await tester.tap(find.text(things[5]));
      await tester.pumpAndSettle();
      expect(server.asked, isEmpty);
      expect(isOn(tester, 'Bingo!'), isFalse);
    });

    testWidgets('can be marked without a connection', (tester) async {
      await panel(
        tester,
        gameJson(marked: {0, 1, 2}, hasLine: true),
        isConnected: false,
      );
      expect(find.text('Reconnecting. Your marks are kept.'), findsOneWidget);
      await tester.tap(find.text(things[5]));
      await tester.pumpAndSettle();
      expect(play.marked, {0, 1, 2, 5});
      expect(isOn(tester, 'Bingo!'), isFalse);
    });
  });

  group('a line', () {
    testWidgets('can be called once it is full', (tester) async {
      await panel(tester, gameJson(marked: {0, 1}));
      expect(isOn(tester, 'Bingo!'), isFalse);
      await hear(tester, gameJson(marked: {0, 1, 2}, hasLine: true));
      await tester.tap(find.text('Bingo!'));
      expect(server.asked, ['call']);
    });

    testWidgets('of someone else shows, and who judges it', (tester) async {
      await panel(tester, gameJson(called: tessCalled, marks: {10: 5}));
      expect(find.text('Tess has bingo'), findsOneWidget);
      expect(find.text('Popcorn is spilled'), findsOneWidget);
      expect(find.text('5 marked it'), findsOneWidget);
      expect(find.text('Mako says whether it counts.'), findsOneWidget);
      expect(find.text('It counts'), findsNothing);
    });

    testWidgets('that came second waits', (tester) async {
      await panel(
        tester,
        gameJson(
          called: {
            ...tessCalled,
            'dax': [0, 1, 2],
          },
        ),
      );
      expect(
        find.text('Dax called too. That line comes next.'),
        findsOneWidget,
      );
    });

    testWidgets('is judged by whoever dealt', (tester) async {
      await panel(tester, gameJson(called: tessCalled, judge: 'ann'));
      await tester.tap(find.text('It counts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Not yet, go on'));
      expect(server.asked, ['judge tess true', 'judge tess false']);
    });

    testWidgets('that counts has a winner', (tester) async {
      await panel(tester, gameJson(marked: {0, 1}, called: tessCalled));
      await hear(tester, gameJson(marked: {0, 1}, winners: ['tess']));
      expect(find.text('Tess wins'), findsOneWidget);
      expect(find.text('You were one field away.'), findsOneWidget);
      expect(find.text('New cards'), findsNothing);
      await tester.tap(find.text('Go on'));
      await tester.pumpAndSettle();
      expect(find.text('Tess wins'), findsNothing);
    });

    testWidgets('that was judged shows beside the next one', (tester) async {
      const daxCalled = {
        'dax': [0, 1, 2],
      };
      await panel(
        tester,
        gameJson(judge: 'ann', called: {...tessCalled, ...daxCalled}),
      );
      final said = listen(tester);
      await hear(
        tester,
        gameJson(judge: 'ann', called: daxCalled, winners: ['tess']),
      );
      expect(find.text('Tess wins'), findsOneWidget);
      expect(find.text('Dax has bingo'), findsOneWidget);
      // New cards would take away the line that still waits.
      expect(find.text('New cards'), findsNothing);
      expect(said, ['Tess wins. Dax has bingo']);
    });

    testWidgets('that does not count leaves the card', (tester) async {
      await panel(
        tester,
        gameJson(
          called: {
            'ann': [0, 1, 2],
          },
        ),
      );
      expect(find.text('You have bingo'), findsOneWidget);
      await hear(tester, gameJson());
      expect(
        find.text(
          'Mako says that your line does not count. '
          'Your card stays as it is.',
        ),
        findsOneWidget,
      );
    });
  });

  group('without a card', () {
    Future<void> press(WidgetTester tester, String what) async {
      await tester.tap(find.byTooltip('More for bingo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(what));
      await tester.pumpAndSettle();
    }

    testWidgets('a moderator can still end it', (tester) async {
      await panel(tester, gameJson(hasCard: false), mayEnd: true);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      await press(tester, 'End bingo for everyone');
      expect(server.asked, ['close']);
    });

    testWidgets('so can one who may not write in the channel', (tester) async {
      await panel(
        tester,
        gameJson(hasCard: false),
        mayEnd: true,
        mayPlay: false,
      );
      await press(tester, 'End bingo for everyone');
      expect(server.asked, ['close']);
    });

    testWidgets('whoever judges can deal again', (tester) async {
      await panel(tester, gameJson(hasCard: false, judge: 'ann'));
      await press(tester, 'New cards for everyone');
      expect(server.asked, ['deal']);
    });

    testWidgets('others get no menu', (tester) async {
      await panel(tester, gameJson(hasCard: false));
      expect(find.byTooltip('More for bingo'), findsNothing);
    });
  });

  group('whoever judges', () {
    testWidgets('can deal new cards, or end it', (tester) async {
      await panel(
        tester,
        gameJson(called: tessCalled, judge: 'ann'),
        mayEnd: true,
      );
      await hear(tester, gameJson(winners: ['tess'], judge: 'ann'));
      await tester.tap(find.text('New cards'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More for bingo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End bingo for everyone'));
      await tester.pumpAndSettle();
      expect(server.asked, ['deal', 'close']);
    });

    testWidgets('can be replaced once they are gone for a minute', (
      tester,
    ) async {
      await panel(tester, gameJson(kept: 42));
      expect(find.text('Mako is gone'), findsOneWidget);
      expect(
        find.text('In 0:42 someone else can say whether a line counts.'),
        findsOneWidget,
      );
      expect(find.text('I will do it'), findsNothing);
      await hear(tester, gameJson(kept: 0));
      await tester.tap(find.text('I will do it'));
      expect(server.asked, ['become judge']);
    });

    testWidgets('is not replaced by someone who only watches', (tester) async {
      await panel(
        tester,
        gameJson(kept: 0, players: null, streamId: 's', inCall: true),
      );
      expect(find.text('Mako is gone'), findsOneWidget);
      expect(find.text('I will do it'), findsNothing);
    });
  });

  testWidgets('the end says who ended it, or that nobody played', (
    tester,
  ) async {
    await panel(tester, gameJson());
    await hear(tester, gameJson(ended: 'stopped', endedBy: 'mako'));
    expect(find.text('Mako ended bingo'), findsOneWidget);
    expect(find.text(things[0]), findsNothing);
    await hear(tester, gameJson(ended: 'time_up'));
    expect(find.text('Bingo is over'), findsOneWidget);
    expect(find.text('Nobody marked anything for 10 minutes.'), findsOneWidget);
  });

  testWidgets('whoever streamed hears that the viewers are gone', (
    tester,
  ) async {
    final json = gameJson(startedBy: 'ann', judge: 'ann', playing: 9);
    await panel(tester, {...json, 'stream_id': 's', 'in_call': true});
    await hear(tester, json);
    expect(
      find.text(
        'The stream has ended. Its viewers no longer play. '
        '9 people in Workshop still do.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('a screen reader is told what is new', (tester) async {
    await panel(tester, gameJson());
    final said = listen(tester);
    await hear(tester, gameJson(called: tessCalled));
    await hear(tester, gameJson(called: tessCalled, marked: {1}));
    await hear(tester, gameJson(winners: ['tess']));
    expect(said, ['Tess has bingo', 'Tess wins']);
  });

  testWidgets('a screen reader hears each line that is refused', (
    tester,
  ) async {
    const annCalled = {
      'ann': [0, 1, 2],
    };
    await panel(tester, gameJson(called: {...tessCalled, ...annCalled}));
    final said = listen(tester);
    await hear(tester, gameJson(called: annCalled));
    await hear(tester, gameJson());
    expect(said, ['Not yet for Tess. You have bingo', 'Not yet for you']);
  });

  final long = [
    for (var i = 0; i < 25; i++) 'Somebodyverylong number $i comes along',
  ];
  for (final (name, size, scale) in [
    ('a phone', narrow, 1.0),
    ('a phone with large text', narrow, 2.0),
    ('a narrow strip beside a stream', const Size(340, 460), 1.0),
    ('a low window', const Size(900, 360), 1.3),
  ]) {
    for (final fields in [3, 4, 5]) {
      testWidgets('$fields by $fields fits on $name', (tester) async {
        final full = {for (var at = 0; at < fields; at++) at};
        Map<String, Object?> json({Set<int> marked = const {}}) => gameJson(
          size: fields,
          list: long,
          marked: marked,
          judge: 'ann',
          called: marked.isEmpty ? const {} : {'tess': full.toList()},
        );
        await panel(tester, json(), size: size, textScale: scale);
        await hear(tester, json(marked: full));
        expect(find.text('It counts'), findsOneWidget);
      });
    }
  }
}
