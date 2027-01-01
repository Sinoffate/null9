import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/pick_ban/board.dart';
import 'package:null9/pick_ban/pick_ban.dart';

import 'games.dart';
import 'shown.dart';

void main() {
  late List<String> done;
  late String? refusal;

  setUp(() {
    done = [];
    refusal = null;
  });

  Future<void> board(
    WidgetTester tester,
    PickBan game, {
    String me = 'ann',
    bool mayPlay = true,
    bool isConnected = true,
    Size size = wide,
    double textScale = 1,
  }) => show(
    tester,
    PickBanBoard(
      game: game,
      me: me,
      nameOf: nameOf,
      mayPlay: mayPlay,
      isConnected: isConnected,
      onLook: (step, name) => done.add('look $step $name'),
      onChoose: (step, name) async {
        done.add('choose $step $name');
        return refusal;
      },
      onDecide: () async {
        done.add('decide');
        return refusal;
      },
      onPost: () => done.add('post'),
      onAgain: () => done.add('again'),
      onClose: () => done.add('close'),
    ),
    size: size,
    textScale: textScale,
  );

  Finder button(String text) => find.ancestor(
    of: find.text(text),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  bool isOn(WidgetTester tester, String text) =>
      tester.widget<ButtonStyleButton>(button(text)).onPressed != null;

  /// What a screen reader was told.
  List<String> listen(WidgetTester tester) {
    final said = <String>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        if (message case {
          'type': 'announce',
          'data': {'message': final String words},
        }) {
          said.add(words);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    return said;
  }

  testWidgets('a press only chooses, and the button settles it', (
    tester,
  ) async {
    await board(tester, gameWith());
    expect(find.text('Your turn. Pick a map'), findsOneWidget);
    expect(isOn(tester, 'Pick'), isFalse);
    await tester.tap(find.text('Cold Storage'));
    await tester.pump();
    expect(done, ['look 3 2']);
    await tester.tap(find.text('Pick Cold Storage'));
    await tester.pump();
    expect(done, ['look 3 2', 'choose 3 2']);
  });

  testWidgets('what is gone can not be chosen', (tester) async {
    await board(tester, gameWith());
    expect(find.text('Banned by Team 1'), findsOneWidget);
    expect(find.text('Map 1, picked by Team 1'), findsOneWidget);
    await tester.tap(find.text('Banned by Team 1'));
    await tester.pump();
    expect(done, isEmpty);
  });

  testWidgets('the other team, and who watches, can not choose', (
    tester,
  ) async {
    for (final me in ['mako', 'orrin', 'kit']) {
      await board(tester, gameWith(), me: me);
      await tester.tap(find.text('Cold Storage'));
      await tester.pump();
      expect(find.textContaining('Pick Cold'), findsNothing);
    }
    await board(tester, gameWith(), mayPlay: false);
    expect(find.text('You can watch, but not choose.'), findsOneWidget);
    await tester.tap(find.text('Cold Storage'));
    expect(done, isEmpty);
  });

  testWidgets('the time goes on until the server says something else', (
    tester,
  ) async {
    await board(tester, gameWith());
    expect(find.text('0:18'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('0:16'), findsOneWidget);
    await board(tester, gameWith(chosen: const [3, 6, 1, 2], secondsLeft: 30));
    expect(find.text('0:30'), findsOneWidget);
    expect(find.text('Team 1 bans a map'), findsOneWidget);
  });

  testWidgets('a choice that came too late says so', (tester) async {
    refusal = 'That one is gone.';
    await board(tester, gameWith());
    await tester.tap(find.text('Cold Storage'));
    await tester.pump();
    await tester.tap(find.text('Pick Cold Storage'));
    await tester.pump();
    expect(find.text('That one is gone.'), findsOneWidget);
    await tester.tap(find.text('Monastery'));
    await tester.pump();
    expect(find.text('That one is gone.'), findsNothing);
  });

  testWidgets('says what chance took', (tester) async {
    await board(tester, gameWith(byChance: const {2}));
    expect(
      find.text('Time was up. The server picked Glassworks by chance.'),
      findsOneWidget,
    );
  });

  testWidgets('a teammate takes over, once the minute is over', (tester) async {
    await board(tester, gameWith(waits: 1, freeIn: 1), me: 'orrin');
    expect(find.text('Ann is gone'), findsOneWidget);
    expect(isOn(tester, 'I will decide'), isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.tap(find.text('I will decide'));
    expect(done, ['decide']);
    await board(tester, gameWith(waits: 1, freeIn: 1), me: 'mako');
    expect(find.text('I will decide'), findsNothing);
  });

  testWidgets('without a connection nothing can be settled', (tester) async {
    await board(tester, gameWith(looksAt: 2), isConnected: false);
    expect(find.text('Reconnecting. 0:18 left for your team.'), findsOneWidget);
    expect(isOn(tester, 'Pick Cold Storage'), isFalse);
  });

  testWidgets('the end has the maps, and posts them only on a press', (
    tester,
  ) async {
    await board(tester, finished);
    expect(find.text('These are your maps'), findsOneWidget);
    expect(find.text('Team 2 picked it'), findsOneWidget);
    expect(find.text('The last one'), findsOneWidget);
    expect(done, isEmpty);
    await tester.tap(find.text('Post in a channel…'));
    await tester.tap(find.text('Again'));
    await tester.tap(find.text('Close'));
    expect(done, ['post', 'again', 'close']);
  });

  testWidgets('one that was stopped can only be closed', (tester) async {
    await board(tester, gameWith(ended: 'stopped', endedBy: 'mako'));
    expect(find.text('Mako ended pick and ban'), findsOneWidget);
    expect(find.text('Post in a channel…'), findsNothing);
  });

  testWidgets('a screen reader hears the turns, the choices and the time', (
    tester,
  ) async {
    final said = listen(tester);
    await board(tester, gameWith(chosen: const [3, 6], secondsLeft: 30));
    expect(said, isEmpty);
    await board(tester, gameWith(secondsLeft: 12));
    expect(said, [
      'Team 1 picked Glassworks. Your turn. Pick a map, 12 seconds',
    ]);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(said.skip(1), ['10 seconds left']);
  });

  testWidgets('a name says to a screen reader what became of it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await board(tester, gameWith(looksAt: 2));
    expect(
      tester.getSemantics(find.bySemanticsLabel(RegExp('^Cold Storage'))),
      isSemantics(isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(find.bySemanticsLabel('Viaduct\nBanned by Team 1'), findsOneWidget);
    handle.dispose();
  });

  for (final (name, size, scale) in [
    ('a phone', narrow, 1.0),
    ('a phone with large text', narrow, 2.0),
    ('a low window', const Size(900, 360), 1.0),
  ]) {
    testWidgets('fits on $name', (tester) async {
      for (final game in [
        gameWith(chosen: const [], startsIn: 4),
        gameWith(looksAt: 2),
        gameWith(freeIn: 20, waits: 20),
        finished,
      ]) {
        for (final me in ['ann', 'orrin']) {
          await board(tester, game, me: me, size: size, textScale: scale);
          await tester.pump();
        }
      }
    });
  }

  testWidgets('two hundred names and steps work too', (tester) async {
    final json = gameJson(chosen: const [], looksAt: 199)
      ..['names'] = [for (var i = 0; i < 200; i++) 'Map number $i']
      ..['steps'] = [
        for (var i = 0; i < 199; i++)
          {
            'what': 'ban',
            'team': i % 2,
            'name': i < 151 ? i : null,
            'by': 'ann',
          },
      ]
      ..['current'] = 151;
    await board(tester, PickBan.fromJson(json)!);
    await tester.pumpAndSettle();
    expect(find.text('Ban Map number 199'), findsOneWidget);
    // The step that is next is in sight.
    expect(
      tester.getRect(find.bySemanticsLabel(RegExp('^Step 152'))).left,
      inInclusiveRange(0, wide.width),
    );
  });
}
