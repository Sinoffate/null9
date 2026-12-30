import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/activity/activity_page.dart';
import 'package:null9/activity/activity_text.dart';
import 'package:null9/activity/game_activity.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';

import '../permissions/open_app.dart';
import 'fake_games.dart';

void main() {
  late OpenApp it;
  late FakeGames computer;
  setUp(() {
    it = OpenApp();
    computer = FakeGames();
  });

  int minutesAgo(int minutes) =>
      DateTime.now()
          .subtract(Duration(minutes: minutes, seconds: 5))
          .millisecondsSinceEpoch ~/
      1000;

  Finder inList(String text) => find.descendant(
    of: find.byType(PeopleSidebar),
    matching: find.text(text),
  );

  for (final isRoomy in [true, false]) {
    testDesktop('shows what someone plays, ${isRoomy ? 'roomy' : 'tight'}', (
      tester,
    ) async {
      it.settings.look = Look.standard.copyWith(
        spacing: isRoomy ? Spacing.roomy : Spacing.compact,
      );
      await it.open(tester);
      it.presence(
        ['ann', 'mako'],
        activities: {
          'mako': {
            'name': 'Hollow Hills',
            'details': 'Ranked',
            'state': 'In the lobby',
            'party': [2, 4],
            'since': minutesAgo(42),
          },
        },
      );
      await tester.pumpAndSettle();
      expect(inList('Playing Hollow Hills'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tapOn(tester, inList('Mako'));
      for (final line in [
        'Ranked',
        'In the lobby, 2 of 4 in the party',
        'For 42 minutes',
      ]) {
        expect(find.text(line), findsOneWidget);
      }

      it.presence(['ann', 'mako']);
      await tester.pumpAndSettle();
      expect(find.text('Playing Hollow Hills'), findsNothing);
    });
  }

  List<Object?> told() => [
    for (final message in it.live.socket.sent)
      if (message case {'type': 'activity', 'activity': final activity})
        activity is Map ? activity['name'] : null,
  ];

  testDesktop('is turned on in the settings, game by game', (tester) async {
    computer.programs = {5: '/games/hills/hills'};
    it.games = computer.sharing(it.settings);
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    await tapOn(tester, find.text('Activity'));
    expect(find.text('Pick the games to show'), findsNothing);
    expect(computer.looks, 0);

    await tapOn(tester, find.text('Show others which game you play'));
    expect(find.text('Nothing'), findsOneWidget);
    expect(find.text('Tiny Trains'), findsOneWidget);
    expect(told(), isEmpty);

    await tapOn(tester, find.text('Hollow Hills'));
    expect(find.text('Playing Hollow Hills'), findsOneWidget);
    expect(told(), ['Hollow Hills']);

    await tapOn(tester, find.text('Hollow Hills'));
    expect(find.text('Nothing'), findsOneWidget);
    expect(told(), ['Hollow Hills', null]);

    final all = find.widgetWithText(SwitchListTile, 'All games');
    bool isAllOn() => tester.widget<SwitchListTile>(all).value;
    await tapOn(tester, find.text('Tiny Trains'));
    expect(find.textContaining('1 of 2 are on.'), findsOneWidget);
    expect(isAllOn(), isFalse);
    await tapOn(tester, all);
    expect(find.textContaining('2 of 2 are on.'), findsOneWidget);
    expect(isAllOn(), isTrue);
    expect(find.text('Playing Hollow Hills'), findsOneWidget);
    await tapOn(tester, all);
    expect(find.textContaining('0 of 2 are on.'), findsOneWidget);
    expect(find.text('Nothing'), findsOneWidget);

    await tapOn(tester, find.text('Show what the game says too'));
    expect(computer.door.say, isNull);
    await tapOn(tester, find.text('Show others which game you play'));
    expect(find.text('Pick the games to show'), findsNothing);
  });

  testDesktop('takes a game that the person picks', (tester) async {
    it.games = computer.sharing(it.settings)..isOn = true;
    await it.open(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: Palette.of(Look.standard).theme,
        home: ActivityPage(
          games: it.games!,
          pickProgram: () async => r'D:\Old\emulator.EXE',
        ),
      ),
    );
    await tapOn(tester, find.text('Add a game'));
    expect(find.text('emulator'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Old Game');
    await tapOn(tester, find.text('Add'));
    expect(it.games!.added.single.program, r'D:\Old\emulator.EXE');
    await tapOn(tester, find.byTooltip('Remove Old Game'));
    expect(find.text('Old Game'), findsNothing);
  });

  testWidgets('has no page on a phone', (tester) async {
    await it.open(tester, size: phone);
    await tapOn(tester, find.byTooltip('Null9 settings'));
    expect(find.text('Account'), findsOneWidget);
    expect(find.text('Activity'), findsNothing);
  });

  test('says how long', () {
    final start = DateTime(2026);
    final activity = GameActivity(name: 'a', since: start);
    String after(int minutes) =>
        playedFor(activity, now: start.add(Duration(minutes: minutes)));
    expect([-5, 0, 1, 59, 60, 61, 125].map(after), [
      'Just started',
      'Just started',
      'For 1 minute',
      'For 59 minutes',
      'For 1 hour',
      'For 1 hour and 1 minute',
      'For 2 hours and 5 minutes',
    ]);
  });
}
