import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/tournaments/bracket_view.dart';
import 'package:null9/tournaments/match_card.dart';
import 'package:null9/tournaments/models.dart';
import 'package:null9/tournaments/plan_window.dart';
import 'package:null9/tournaments/tournament_parts.dart';
import 'package:null9/tournaments/tournaments_tab.dart';

import '../permissions/open_app.dart';
import 'fake_tournament_api.dart';

const _five = [
  Entrant(userIds: ['ann']),
  Entrant(userIds: ['mako']),
  Entrant(userIds: ['tess']),
  Entrant(userIds: ['vee']),
  Entrant(name: 'Kit'),
];

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [serverWith(hasTournaments: true)];
  });

  /// The server lets Ann do what others may, and nothing more.
  void onlyMember() => it.api.serverList = [
    serverWith(
      ownerId: 'mako',
      held: const {'view_channel', 'send_messages'},
      hasTournaments: true,
    ),
  ];

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(body: TournamentsTab(session: it.session)),
          ),
        );
    await tester.pumpAndSettle();
    it.api.log.clear();
  }

  /// The server says that something about it is different.
  Future<void> changed(WidgetTester tester, [String id = 't1']) async {
    it.live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 101,
      'kind': 'tournament_changed',
      'channel_id': 'netcode',
      'tournament_id': id,
    });
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, {Size size = desktop}) async {
    await open(tester, size: size);
    await tapOn(tester, button('Show'));
  }

  Finder card(String spoken) => find.descendant(
    of: find.byType(MatchCard),
    matching: find.bySemanticsLabel(RegExp(spoken)),
  );
  Finder score(String of) => find.descendant(
    of: find.bySemanticsLabel('Score of $of'),
    matching: find.byType(EditableText),
  );

  group('the list', () {
    testDesktop('has the running ones first, and says what is next', (
      tester,
    ) async {
      it.api.tournaments
        ..put(tournamentWith(_five, results: {0: const MatchResult(winner: 3)}))
        ..put(
          tournamentWith(
            guests(3),
            id: 't2',
            title: 'Table football',
            kind: TournamentKind.everyone,
            results: {0: const MatchResult(winner: null)},
          ),
        )
        ..put(
          tournamentWith(
            guests(2),
            id: 't3',
            title: 'Autumn cup',
            results: {0: const MatchResult(winner: 1)},
          ),
        );
      await open(tester);
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('Finished'), findsOneWidget);
      expect(find.text('Rocket League cup'), findsOneWidget);
      expect(find.text('#netcode  5 play, the loser is out'), findsOneWidget);
      expect(find.text('1 of 4 matches played'), findsNothing);
      expect(find.text('You play Vee now'), findsOneWidget);
      expect(find.text('#netcode  3 play each other'), findsOneWidget);
      expect(find.text('1 of 3 matches played'), findsOneWidget);
      expect(find.text('Guest 2 won'), findsOneWidget);
    });

    testDesktop('is empty with a way to begin, for those who may', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('No tournaments yet'), findsOneWidget);
      expect(button('Plan a tournament'), findsOneWidget);

      it.api.serverList = [
        serverWith(
          ownerId: 'mako',
          held: const {'view_channel'},
          hasTournaments: true,
        ),
      ];
      it.live.event('access_changed', 102);
      await tester.pumpAndSettle();
      expect(button('Plan a tournament'), findsNothing);
      expect(
        find.text('When someone starts a tournament, it shows here.'),
        findsOneWidget,
      );
    });

    testDesktop('can be asked for again', (tester) async {
      await it.open(tester);
      it.api.failure = ApiException.offline;
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  Scaffold(body: TournamentsTab(session: it.session)),
            ),
          );
      await tester.pumpAndSettle();
      expect(find.text('The tournaments could not be loaded.'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, button('Try again'));
      expect(find.text('No tournaments yet'), findsOneWidget);
    });

    testDesktop('is not there with the switch off', (tester) async {
      it.settings.triesLater = false;
      it.api.tournaments.put(tournamentWith(_five));
      await open(tester);
      expect(find.text('Rocket League cup'), findsNothing);
      expect(it.session.channelsForTournaments, isEmpty);
    });
  });

  group('a bracket', () {
    testDesktop('fits its lines for every number', (tester) async {
      it.api.tournaments.put(tournamentWith(guests(2)));
      await show(tester);
      for (var count = fewestEntrants; count <= mostEntrants; count++) {
        it.api.tournaments.change('t1', entrants: guests(count));
        await changed(tester);
        final of = it.api.tournaments.all['t1']!;
        expect(find.byType(MatchCard), findsNWidgets(count - 1));
        expect(
          find.textContaining('skips this round'),
          findsNWidgets(of.skips.length),
          reason: '$count',
        );
        final places = [
          for (final skip in of.skips)
            placeInBracket(0, skip.place, height: 60),
          for (final match in of.matches)
            placeInBracket(match.round, match.place, height: 60),
        ];
        for (final (at, one) in places.indexed) {
          for (final other in places.skip(at + 1)) {
            expect(one.overlaps(other), isFalse, reason: '$count');
          }
        }
      }
    });

    testDesktop('says each match to a screen reader', (tester) async {
      final handle = tester.ensureSemantics();
      it.api.tournaments.put(
        tournamentWith(
          _five,
          results: {0: const MatchResult(winner: 3, scores: (2, 1))},
        ),
      );
      await show(tester);
      expect(
        [
          for (final node in tester.widgetList<MatchCard>(
            find.byType(MatchCard),
          ))
            node.match.number,
        ],
        [0, 1, 2, 3],
      );
      expect(card('Quarterfinal.*Vee won, 2 to 1'), findsOneWidget);
      expect(
        card(r'Semifinal 1 of 2\. Ann against Vee\. Can be played now'),
        findsOneWidget,
      );
      expect(card('Final.*Not yet'), findsOneWidget);
      handle.dispose();
    });

    testDesktop('opens at the own match when it is large', (tester) async {
      final many = [
        for (var at = 0; at < 31; at++) Entrant(name: 'Guest $at'),
        const Entrant(userIds: ['ann']),
      ];
      // The last one plays the first one, at the top. The second to last at the bottom.
      it.api.tournaments.put(
        tournamentWith([...many.take(30), many.last, many[30]]),
      );
      await show(tester);
      final own = find.ancestor(
        of: find.text('Ann (you)'),
        matching: find.byType(MatchCard),
      );
      final place = tester.getRect(own);
      expect(place.top, greaterThan(150));
      expect(place.bottom, lessThan(desktop.height));
    });

    testWidgets('shows one round at a time on a phone', (tester) async {
      it.api.tournaments.put(
        tournamentWith(_five, results: {0: const MatchResult(winner: 3)}),
      );
      await show(tester, size: phone);
      expect(find.text('Semifinals'), findsOneWidget);
      expect(find.byType(MatchCard), findsNWidgets(2));
      expect(find.text('The winner plays in the final'), findsNWidgets(2));
      await tapOn(tester, button('Quarter'));
      expect(find.byType(MatchCard), findsOneWidget);
      expect(find.text('Ann skips this round'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Semifinals'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testDesktop('follows changes, also when it is deleted', (tester) async {
      it.api.tournaments.put(tournamentWith(_five));
      await show(tester);
      it.api.tournaments.change(
        't1',
        results: {0: const MatchResult(winner: 4)},
      );
      await changed(tester);
      expect(find.text('Kit'), findsNWidgets(2));
      it.api.tournaments.all.clear();
      await changed(tester);
      expect(find.text('This tournament is gone.'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back to all tournaments'));
      expect(find.text('No tournaments yet'), findsOneWidget);
    });
  });

  group('a result', () {
    testDesktop('is one press, and the score chooses the winner', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      it.api.tournaments.put(tournamentWith(_five));
      await show(tester);
      await tapOn(tester, card('Tess|Vee.*Can be played now').first);
      expect(isEnabled(tester, 'Enter it'), isFalse);
      await tester.enterText(score('Vee'), '1');
      await tester.enterText(score('Kit'), '3');
      await tester.pump();
      expect(isEnabled(tester, 'Enter it'), isTrue);
      await tapOn(tester, button('Enter it'));
      expect(it.api.log, contains('result 0 of t1 at 0: 4 (1, 3)'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('3'), findsOneWidget);
      handle.dispose();
    });

    testDesktop('needs both scores or none, and the lower one can win', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      it.api.tournaments.put(tournamentWith(guests(2)));
      await show(tester);
      await tapOn(tester, button('Enter the result'));
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Guest 1'),
        ),
      );
      await tester.enterText(score('Guest 1'), '3');
      await tapOn(tester, button('Enter it'));
      expect(find.text('Type both scores, or none.'), findsOneWidget);
      await tester.enterText(score('Guest 2'), '9');
      await tester.pump();
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Guest 1'),
        ),
      );
      await tapOn(tester, button('Enter it'));
      expect(it.api.log, contains('result 0 of t1 at 0: 0 (3, 9)'));
      expect(find.text('Guest 1 won'), findsOneWidget);
      handle.dispose();
    });

    testDesktop('can be corrected or taken back until the next match', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      it.api.tournaments.put(
        tournamentWith(_five, results: {0: const MatchResult(winner: 3)}),
      );
      await show(tester);
      await tapOn(tester, card('Quarterfinal'));
      expect(find.text('Correct: Vee against Kit'), findsOneWidget);
      expect(
        find.text('If Kit won, Kit meets Ann instead of Vee.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Take the result back'));
      expect(it.api.log, contains('result 0 of t1 at 0: none'));

      it.api.tournaments.change(
        't1',
        results: {
          0: const MatchResult(winner: 3),
          1: const MatchResult(winner: 0),
        },
      );
      await changed(tester);
      await tapOn(tester, card('Quarterfinal'));
      expect(find.text('Vee won'), findsOneWidget);
      expect(
        find.textContaining('because Ann against Vee has a result'),
        findsOneWidget,
      );
      expect(button('Save'), findsNothing);
      handle.dispose();
    });

    testDesktop('is only for those who play or run it', (tester) async {
      final handle = tester.ensureSemantics();
      onlyMember();
      it.api.tournaments.put(
        tournamentWith([_five[1], _five[2], _five[0], _five[3]]),
      );
      await show(tester);
      // Ann plays Tess, but players may not enter anything.
      expect(find.text('You play Tess now'), findsOneWidget);
      expect(button('Enter the result'), findsNothing);
      await tapOn(tester, card('Tess against Ann'));
      expect(
        find.text('Not played yet. Mako enters the result.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Close'));

      it.api.tournaments.change('t1', playersReport: true);
      await changed(tester);
      expect(button('Enter the result'), findsOneWidget);
      await tapOn(tester, card('Mako against Vee'));
      expect(button('Enter it'), findsNothing);
      handle.dispose();
    });

    testDesktop('of someone faster is never overwritten', (tester) async {
      onlyMember();
      it.api.tournaments.put(
        tournamentWith([_five[0], _five[3]], playersReport: true),
      );
      await show(tester);
      await tapOn(tester, button('Enter the result'));
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Ann (you)'),
        ),
      );
      // Vee was faster, and the news is not here yet.
      it.api.tournaments.change(
        't1',
        results: {0: const MatchResult(winner: 1, scores: (1, 2))},
        versions: {0: 1},
      );
      await tapOn(tester, button('Enter it'));
      expect(
        find.text(
          'Someone has just entered a result: Vee won, 2 to 1. If that is '
          'wrong, ask Mako to correct it.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(button('Enter it'), findsNothing);
      expect(button('Close'), findsOneWidget);
    });

    testDesktop('that came while the own one was on its way is shown, and not '
        'replaced', (tester) async {
      it.api.tournaments.put(tournamentWith([_five[1], _five[3]]));
      await show(tester);
      await tapOn(tester, button('Enter the result'));
      final fields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(EditableText),
      );
      await tester.enterText(fields.first, '5');
      await tester.enterText(fields.last, '4');
      await tester.pump();
      final onItsWay = it.api.tournaments.hold = Completer<void>();
      await tapOn(tester, button('Enter it'));
      // The news is here before the refusal.
      it.api.tournaments
        ..hold = null
        ..change(
          't1',
          results: {0: const MatchResult(winner: 1, scores: (1, 2))},
          versions: {0: 1},
        );
      await changed(tester);
      onItsWay.complete();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Someone has just entered a result: Vee won'),
        findsOneWidget,
      );
      expect(
        [
          for (final one in fields.evaluate())
            (one.widget as EditableText).controller.text,
        ],
        ['1', '2'],
      );
    });

    testDesktop('shows who is in a team', (tester) async {
      final handle = tester.ensureSemantics();
      onlyMember();
      it.api.tournaments.put(
        tournamentWith(const [
          Entrant(name: 'The Diggers', userIds: ['mako', 'tess']),
          Entrant(),
        ]),
      );
      await show(tester);
      await tapOn(tester, find.byType(MatchCard));
      expect(find.text('Mako and Tess'), findsOneWidget);
      expect(find.text('Someone who left'), findsNWidgets(2));
      handle.dispose();
    });
  });

  group('a table', () {
    testDesktop('has draws, and stands beside the matches', (tester) async {
      final handle = tester.ensureSemantics();
      it.api.tournaments.put(
        tournamentWith(_five.sublist(0, 3), kind: TournamentKind.everyone),
      );
      await show(tester);
      await tapOn(tester, button('Enter the result'));
      await tapOn(tester, find.text('A draw'));
      await tapOn(tester, button('Enter it'));
      expect(find.text('Played, 1 of 3'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Place 1, Mako. 0 won, 1 drawn, 0 lost'),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('shows one part at a time on a phone', (tester) async {
      it.api.tournaments.put(playedOut(TournamentKind.everyone, 32));
      await show(tester, size: phone);
      expect(find.byType(MatchCard), findsNothing);
      await tapOn(tester, button('Played, 496'));
      expect(find.byType(MatchCard), findsWidgets);
      // Only those on screen are drawn.
      expect(tester.widgetList(find.byType(MatchCard)).length, lessThan(30));
      expect(tester.takeException(), isNull);
    });
  });

  group('large text on a narrow phone', () {
    Future<void> showLarge(WidgetTester tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await show(tester, size: const Size(360, 740));
    }

    testWidgets('leaves room for the names in a table', (tester) async {
      it.api.tournaments.put(
        tournamentWith(guests(3), kind: TournamentKind.everyone),
      );
      await showLarge(tester);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.text('Guest 1')).width, greaterThan(150));
    });

    testWidgets('shows both lines of who skips a round', (tester) async {
      it.api.tournaments.put(tournamentWith(guests(3)));
      await showLarge(tester);
      expect(tester.takeException(), isNull);
      final words = find.text('Guest 1 skips this round');
      final card = find.ancestor(of: words, matching: find.byType(Container));
      expect(
        tester.getSize(card.first).height,
        greaterThan(
          tester
              .renderObject<RenderBox>(words)
              .getMaxIntrinsicHeight(tester.getSize(words).width),
        ),
      );
    });
  });

  group('more', () {
    testDesktop('lets a player leave, after a question', (tester) async {
      onlyMember();
      it.api.tournaments.put(tournamentWith(_five));
      await show(tester);
      await tapOn(tester, find.byTooltip('More'));
      expect(find.text('Delete the tournament…'), findsNothing);
      expect(find.text('Players can enter results'), findsNothing);
      await tapOn(tester, find.text('Take me out…'));
      await tapOn(tester, button('Take me out'));
      expect(it.api.log, contains('leave t1'));
      expect(find.text('Someone who left skips this round'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);
    });

    testDesktop('lets whoever runs it change and delete it', (tester) async {
      it.api.tournaments.put(tournamentWith(guests(3), madeBy: 'ann'));
      await show(tester);
      expect(find.textContaining('You run it.'), findsOneWidget);
      await tapOn(tester, find.byTooltip('More'));
      await tapOn(tester, find.text('Players can enter results'));
      expect(it.api.log, contains('let players report in t1: true'));
      await tapOn(tester, find.byTooltip('More'));
      await tapOn(tester, find.text('Delete the tournament…'));
      await tapOn(tester, button('Delete'));
      expect(it.api.log, contains('delete t1'));
      expect(find.text('No tournaments yet'), findsOneWidget);
    });
  });

  group('planning', () {
    Future<void> plan(WidgetTester tester, {Size size = desktop}) async {
      await open(tester, size: size);
      planTournament(
        tester.element(find.byType(TournamentsTab)),
        it.session,
        random: Random(1),
      );
      await tester.pumpAndSettle();
    }

    final name = find.descendant(
      of: find.byType(AlertDialog).last,
      matching: find.byType(EditableText),
    );

    testDesktop('starts a bracket with people and a guest', (tester) async {
      await plan(tester);
      expect(isEnabled(tester, 'Start it'), isFalse);
      expect(
        find.text('Give it a name, and add at least 2 people.'),
        findsOneWidget,
      );
      await tester.enterText(name.first, 'Friday cup');
      await tester.pump();
      expect(find.text('Add at least 2 people first.'), findsOneWidget);

      await tapOn(tester, button('Add'));
      await tapOn(tester, find.text('Mako').last);
      await tapOn(tester, find.text('Tess').last);
      await tester.enterText(name.last, 'Kit');
      await tester.pump();
      await tapOn(tester, find.text('Add "Kit" as a guest'));
      await tapOn(tester, button('Done'));
      expect(find.text('3 people'), findsOneWidget);
      expect(find.text('skips a round'), findsOneWidget);
      expect(
        find.text(
          'With 3, the first in the list skips a round. The first two can '
          'only meet in the final.',
        ),
        findsOneWidget,
      );

      await tapOn(tester, button('Start it'));
      expect(
        it.api.log,
        containsAllInOrder([
          'make knockout "Friday cup" in netcode: (mako), (tess), Kit',
          'let players report in made: true',
        ]),
      );
      expect(
        it.api.posted.last.body,
        'Friday cup has started. It is in Events.',
      );
      // It is open now.
      expect(find.byType(BracketView), findsOneWidget);
    });

    testDesktop('moves someone with the keyboard', (tester) async {
      await plan(tester);
      await tester.enterText(name.first, 'Cup');
      await tapOn(tester, button('Add'));
      for (final who in ['Mako', 'Tess', 'Vee']) {
        await tapOn(tester, find.text(who).last);
      }
      await tapOn(tester, button('Done'));
      await tapOn(tester, find.text('Vee').last);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Take Tess out'));
      await tapOn(tester, button('Start it'));
      expect(
        it.api.log,
        contains('make knockout "Cup" in netcode: (vee), (mako)'),
      );
    });

    testDesktop('makes teams, and nobody is in two', (tester) async {
      await plan(tester);
      await tester.enterText(name.first, 'Cup');
      await tapOn(tester, button('Teams'));
      await tapOn(tester, button('Everyone plays everyone'));
      await tapOn(tester, button('Add a team'));
      await tester.enterText(name.last, 'Diggers');
      await tapOn(tester, find.text('Mako').last);
      await tapOn(tester, button('Add'));
      await tapOn(tester, button('Add a team'));
      expect(
        find.descendant(
          of: find.byType(CheckboxListTile),
          matching: find.text('Mako'),
        ),
        findsNothing,
      );
      await tester.enterText(name.last, 'Miners');
      await tapOn(tester, button('Add'));
      // A team can still get someone who is free.
      await tapOn(tester, find.text('Diggers'));
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(CheckboxListTile),
          matching: find.text('Tess'),
        ),
      );
      await tapOn(tester, button('Save'));
      await tapOn(tester, button('Start it'));
      expect(
        it.api.log,
        contains('make everyone "Cup" in netcode: Diggers (mako tess), Miners'),
      );
    });

    testDesktop('keeps out who can\'t see the channel', (tester) async {
      it.api.viewerIds['netcode'] = {'ann', 'tess'};
      await plan(tester);
      await tapOn(tester, button('Add'));
      expect(find.text('Tess'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Mako'),
        ),
        findsNothing,
      );
    });

    testDesktop('keeps the list when the server refuses', (tester) async {
      await plan(tester);
      await tester.enterText(name.first, 'Cup');
      await tapOn(tester, button('Add'));
      for (final who in ['Mako', 'Tess']) {
        await tapOn(tester, find.text(who).last);
      }
      await tapOn(tester, button('Done'));
      it.api.tournaments.refusal = const ApiException(
        ApiProblem.conflict,
        'This channel is full of tournaments.',
      );
      await tapOn(tester, button('Start it'));
      expect(find.text('This channel is full of tournaments.'), findsOneWidget);
      expect(find.text('2 people'), findsOneWidget);
      expect(isEnabled(tester, 'Start it'), isTrue);
    });

    /// Fills in all that it needs.
    Future<void> fill(WidgetTester tester) async {
      await plan(tester);
      await tester.enterText(name.first, 'Cup');
      await tapOn(tester, button('Add'));
      for (final who in ['Mako', 'Tess']) {
        await tapOn(tester, find.text(who).last);
      }
      await tapOn(tester, button('Done'));
    }

    testDesktop('cuts names off where the server would refuse them', (
      tester,
    ) async {
      await plan(tester);
      await tester.enterText(name.first, 'x' * 101);
      await tapOn(tester, button('Add'));
      await tester.enterText(name.last, 'y' * 41);
      await tester.pump();
      expect(find.text('x' * 100), findsOneWidget);
      expect(find.text('Add "${'y' * 40}" as a guest'), findsOneWidget);
      await tapOn(tester, button('Done'));
      await tapOn(tester, button('Teams'));
      await tapOn(tester, button('Add a team'));
      await tester.enterText(name.last, 'z' * 41);
      await tester.pump();
      expect(find.text('z' * 40), findsOneWidget);
    });

    testDesktop('lets nobody change it while it starts', (tester) async {
      await fill(tester);
      final onItsWay = it.api.tournaments.hold = Completer<void>();
      await tapOn(tester, button('Start it'));
      expect(isEnabled(tester, 'Cancel'), isFalse);
      await tester.tap(button('Add'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Who plays?'), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      onItsWay.complete();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(BracketView), findsOneWidget);
    });

    testDesktop('closes only itself', (tester) async {
      await fill(tester);
      final onItsWay = it.api.tournaments.hold = Completer<void>();
      await tapOn(tester, button('Start it'));
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(TournamentsTab)),
          builder: (_) => const Text('Something else'),
        ),
      );
      await tester.pumpAndSettle();
      onItsWay.complete();
      await tester.pumpAndSettle();
      expect(find.text('Something else'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('opens it on its own server', (tester) async {
      it.api.serverList = [
        ...it.api.serverList,
        const ServerDetails(
          id: 's2',
          name: 'Elsewhere',
          seq: 1,
          ownerId: 'mako',
          permissions: {},
          roles: [],
          groups: [],
          channels: [],
        ),
      ];
      await fill(tester);
      final onItsWay = it.api.tournaments.hold = Completer<void>();
      await tapOn(tester, button('Start it'));
      it.session.selectServer('s2');
      await tester.pumpAndSettle();
      onItsWay.complete();
      await tester.pumpAndSettle();
      expect(it.session.tournaments.openOn('s1'), 'made');
      expect(it.session.tournaments.openOn('s2'), isNull);
    });

    testWidgets('has two steps on a phone', (tester) async {
      await plan(tester, size: phone);
      expect(button('Start it'), findsNothing);
      await tester.enterText(name.first, 'Cup');
      await tester.pump();
      await tapOn(tester, button('Who plays'));
      expect(button('Start it'), findsOneWidget);
      await tapOn(tester, button('Back'));
      expect(find.text('Cup'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
