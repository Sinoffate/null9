import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/activity/activity_page.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/call_places.dart';
import 'package:null9/stats/models.dart';
import 'package:null9/stats/stats_view.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../activity/fake_games.dart';
import '../permissions/open_app.dart';

const _december = GroupStats(
  month: '2026-12',
  months: ['2026-12', '2026-10'],
  ownMinutes: 1890,
  hours: 170,
  games: [
    PlayedGame(name: 'Hollow Hills', hours: 60),
    PlayedGame(name: 'Tiny Trains', hours: 0),
  ],
  calls: [
    LongCall(
      channelId: 'room',
      month: '2026-12',
      minutes: 372,
      people: ['ann', 'mako', 'tess'],
    ),
  ],
);
const _october = GroupStats(
  month: '2026-10',
  months: ['2026-12', '2026-10'],
  ownMinutes: 40,
  hours: 20,
  calls: [
    LongCall(
      channelId: 'room',
      month: '2026-12',
      minutes: 372,
      people: ['ann', 'mako', 'tess'],
    ),
  ],
);

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    it.api
      ..serverList = [serverWith(hasStats: true)]
      ..hasJoinedStats = true
      ..statsList = [_december, _october];
  });

  Future<void> openStats(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Memories'));
    if (find.text('Stats').evaluate().isNotEmpty) {
      await tapOn(tester, find.text('Stats'));
    }
  }

  Future<void> chooseInMenu(WidgetTester tester, String what) async {
    await tapOn(tester, find.byTooltip('Stats options'));
    await tapOn(tester, find.text(what));
  }

  group('the tab', () {
    testDesktop('is only there with the switch', (tester) async {
      await it.open(tester);
      expect(find.text('Memories'), findsOneWidget);
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(find.text('Memories'), findsNothing);
    });

    testDesktop('is not there on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      await it.open(tester);
      expect(find.text('Memories'), findsNothing);
      expect(it.api.log.where((one) => one.startsWith('stats')), isEmpty);
    });
  });

  group('before joining', () {
    setUp(() => it.api.hasJoinedStats = false);

    testDesktop('says what is counted, and shows no numbers', (tester) async {
      await openStats(tester);
      expect(find.text('See what your group did together'), findsOneWidget);
      for (final words in [
        'One total for each month.',
        'It stays if you leave.',
        'ten longest calls of each voice channel',
        'others could work out roughly how much is yours',
        'Whoever runs the server could look at all of it.',
        'when you leave the stats or the server',
      ]) {
        expect(find.textContaining(words), findsOneWidget, reason: words);
      }
      expect(find.byTooltip('Stats options'), findsNothing);
      expect(find.text('Most played'), findsNothing);
    });

    testDesktop('joins with the number of what it says', (tester) async {
      await openStats(tester);
      await tapOn(tester, button('Join in'));
      expect(it.api.log, contains('join stats s1 1'));
      expect(find.text('December 2026'), findsWidgets);
      expect(find.text('170'), findsOneWidget);
    });

    testDesktop('says why it did not work', (tester) async {
      await openStats(tester);
      it.api.failure = const ApiException(
        ApiProblem.conflict,
        'What the stats count has changed.',
      );
      await tapOn(tester, button('Join in'));
      expect(find.text('What the stats count has changed.'), findsOneWidget);
      expect(isEnabled(tester, 'Join in'), isTrue);
    });
  });

  group('a month', () {
    testDesktop('shows the hours, the games and the longest calls', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await openStats(tester);
      expect(find.text('170'), findsOneWidget);
      expect(find.text('31'), findsOneWidget);
      expect(find.text('60 h'), findsOneWidget);
      expect(find.text('under 10 h'), findsOneWidget);
      expect(find.text('6 h 12 min'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Hollow Hills, about 60 hours'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Tiny Trains, under 10 hours'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testDesktop('names those in a call after a press', (tester) async {
      await openStats(tester);
      await tapOn(tester, find.text('6 h 12 min'));
      final window = find.byType(CallWindow);
      for (final words in ['Ann (you)', 'Mako', 'Tess']) {
        expect(
          find.descendant(of: window, matching: find.text(words)),
          findsOneWidget,
        );
      }
      expect(find.text('December 2026, in Staff room'), findsOneWidget);
    });

    testDesktop('leads to the others that have numbers', (tester) async {
      await openStats(tester);
      IconButton arrow(String tip) => tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(tip),
          matching: find.byType(IconButton),
        ),
      );
      expect(arrow('Next month').onPressed, isNull);
      await tapOn(tester, find.byTooltip('Previous month'));
      expect(it.api.log.last, 'stats s1 2026-10');
      expect(find.text('October 2026'), findsOneWidget);
      expect(find.text('40'), findsOneWidget);
      expect(find.text('minutes'), findsOneWidget);
      expect(find.text('6 h 12 min'), findsOneWidget);
      expect(arrow('Previous month').onPressed, isNull);
      await tapOn(tester, find.byTooltip('Next month'));
      expect(find.text('170'), findsOneWidget);
    });

    testDesktop('never stands over the numbers of another one', (tester) async {
      await openStats(tester);
      final hold = it.api.holdStats = Completer();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      expect(find.text('October 2026'), findsOneWidget);
      expect(find.text('170'), findsNothing);
      // Back before the answer, which then comes too late.
      it.api.holdStats = null;
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('December 2026'), findsWidgets);
      expect(find.text('170'), findsOneWidget);
    });

    testDesktop('has too few people, but shows their own hours', (
      tester,
    ) async {
      it.api.statsList = const [
        GroupStats(month: '2026-12', months: ['2026-12'], ownMinutes: 61),
      ];
      await openStats(tester);
      expect(find.text('Not enough people yet'), findsOneWidget);
      expect(find.text('hour'), findsOneWidget);
      expect(
        find.text(
          'A game shows here once three people have played it in a month.',
        ),
        findsOneWidget,
      );
    });

    testDesktop('has nothing at the start', (tester) async {
      it.api.statsList = const [
        GroupStats(month: '2026-12', months: ['2026-12']),
      ];
      await openStats(tester);
      expect(find.text('Nothing to count yet'), findsOneWidget);
      expect(find.text('Most played'), findsNothing);
    });

    testDesktop('has nothing while others have', (tester) async {
      it.api.statsList = const [
        GroupStats(month: '2026-12', months: ['2026-12', '2026-10']),
        _october,
      ];
      await openStats(tester);
      expect(find.text('Nothing to show for December 2026'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Previous month'));
      expect(find.text('40'), findsOneWidget);
    });

    testDesktop('can be tried again', (tester) async {
      await it.open(tester);
      it.api.failure = const ApiException(
        ApiProblem.offline,
        'Check your connection.',
      );
      await tapOn(tester, find.text('Memories'));
      await tester.pumpAndSettle();
      if (find.text('Stats').evaluate().isNotEmpty) {
        await tapOn(tester, find.text('Stats'));
      }
      expect(find.text('The stats could not be loaded'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, button('Try again'));
      expect(find.text('170'), findsOneWidget);
    });

    testDesktop('is loaded again each time it opens', (tester) async {
      await openStats(tester);
      await tapOn(tester, find.text('netcode').first);
      it.api.log.clear();
      await tapOn(tester, find.text('Memories'));
      expect(it.api.log, contains('stats s1'));
    });
  });

  testDesktop('hides the own hours in streamer mode', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await openStats(tester);
    expect(find.text('170'), findsOneWidget);
    expect(find.text('31'), findsNothing);
    await tapOn(tester, button('Show anyway'));
    expect(find.text('31'), findsOneWidget);
  });

  group('games that are not counted', () {
    testDesktop('lead to the setting', (tester) async {
      it.games = FakeGames().sharing(it.settings);
      await openStats(tester);
      expect(
        find.text('Games on this computer are not counted.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Change this…'));
      expect(find.byType(ActivityPage), findsOneWidget);
    });

    testDesktop('are not mentioned once one is picked', (tester) async {
      it.games = FakeGames().sharing(it.settings)
        ..isOn = true
        ..setPicked(hills, isPicked: true);
      await openStats(tester);
      expect(
        find.text('Games on this computer are not counted.'),
        findsNothing,
      );
    });
  });

  group('leaving', () {
    testDesktop('asks first, and leads back to the start', (tester) async {
      await openStats(tester);
      await chooseInMenu(tester, 'Leave the stats…');
      await tapOn(tester, button('Stay'));
      expect(it.api.log, isNot(contains('leave stats s1')));
      await chooseInMenu(tester, 'Leave the stats…');
      await tapOn(tester, button('Leave and delete'));
      expect(it.api.log, contains('leave stats s1'));
      expect(button('Join in'), findsOneWidget);
      expect(find.text('170'), findsNothing);
    });

    testDesktop('says when it did not work', (tester) async {
      await openStats(tester);
      await chooseInMenu(tester, 'Leave the stats…');
      it.api.failure = const ApiException(
        ApiProblem.offline,
        'Check your connection.',
      );
      await tapOn(tester, button('Leave and delete'));
      expect(find.text('Check your connection.'), findsOneWidget);
      expect(find.text('170'), findsOneWidget);
    });
  });

  testWidgets('windows leave the buttons of the call in reach on a phone', (
    tester,
  ) async {
    await it.open(tester, size: phone);
    await it.session.joinCall(it.session.channelHere('room')!);
    it.calls.state.value = const CallState(phase: CallPhase.inCall);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Memories'));
    Future<void> check(Finder close) async {
      expect(find.byType(CallWindow), findsOneWidget);
      for (final label in ['Mute', 'Leave']) {
        expect(
          find
              .descendant(of: find.byType(CallBar), matching: find.text(label))
              .hitTestable(),
          findsOneWidget,
          reason: label,
        );
      }
      await tapOn(tester, close);
      expect(find.byType(CallWindow), findsNothing);
    }

    await chooseInMenu(tester, 'What is counted');
    await check(find.byTooltip('Back').last);
    await chooseInMenu(tester, 'Leave the stats…');
    await check(button('Stay'));
    await tapOn(tester, find.text('6 h 12 min'));
    await check(find.byTooltip('Back').last);
  });

  testDesktop('hides an invite in the name of a game in streamer mode', (
    tester,
  ) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    it.api.statsList = const [
      GroupStats(
        month: '2026-12',
        months: ['2026-12'],
        hours: 20,
        games: [PlayedGame(name: 'Come to voice.example.org', hours: 20)],
      ),
    ];
    await openStats(tester);
    expect(find.textContaining('voice.example.org'), findsNothing);
    expect(find.text('Come to (address hidden)'), findsOneWidget);
  });

  testDesktop('says again what is counted', (tester) async {
    await openStats(tester);
    await chooseInMenu(tester, 'What is counted');
    expect(find.text('Your hours in calls'), findsOneWidget);
    expect(button('Join in'), findsNothing);
  });

  group('the switch in the settings', () {
    final choice = find.widgetWithText(SwitchListTile, 'Count me in the stats');
    bool isOn(WidgetTester tester) =>
        tester.widget<SwitchListTile>(choice).value;

    Future<void> openAccount(WidgetTester tester) async {
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text('Account').first);
      await tester.ensureVisible(choice);
    }

    testDesktop('shows what is counted before it turns on', (tester) async {
      it.api.hasJoinedStats = false;
      await openAccount(tester);
      expect(isOn(tester), isFalse);
      await tapOn(tester, choice);
      expect(find.text('Your hours in calls'), findsOneWidget);
      await tapOn(tester, button('Not now'));
      expect(isOn(tester), isFalse);
      expect(it.api.log, isNot(contains('join stats s1 1')));
      await tapOn(tester, choice);
      await tapOn(tester, button('Join in'));
      expect(it.api.log, contains('join stats s1 1'));
      expect(find.byType(CallWindow), findsNothing);
      expect(isOn(tester), isTrue);
    });

    testDesktop('works for a server whose details come later', (tester) async {
      it.api.serverList = [serverWith()];
      await it.open(tester);
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text('Account').first);
      expect(choice, findsNothing);
      it.api.serverList = [serverWith(hasStats: true)];
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      await tester.ensureVisible(choice);
      expect(isOn(tester), isTrue);
      expect(tester.widget<SwitchListTile>(choice).onChanged, isNotNull);
    });

    testDesktop('asks again after a reconnect', (tester) async {
      await it.open(tester);
      it.api.failure = const ApiException(
        ApiProblem.offline,
        'Check your connection.',
      );
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text('Account').first);
      await tester.ensureVisible(choice);
      expect(tester.widget<SwitchListTile>(choice).onChanged, isNull);
      it.api.failure = null;
      it.live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(isOn(tester), isTrue);
    });

    testDesktop('asks before it turns off', (tester) async {
      await openAccount(tester);
      expect(isOn(tester), isTrue);
      await tapOn(tester, choice);
      await tapOn(tester, button('Leave and delete'));
      expect(it.api.log, contains('leave stats s1'));
      expect(isOn(tester), isFalse);
    });
  });

  for (final hasJoined in [true, false]) {
    testWidgets(
      'fits a phone with large text ${hasJoined ? 'after' : 'before'} joining',
      (tester) async {
        it.api.hasJoinedStats = hasJoined;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await openStats(tester, size: phone);
        final page = find.byType(StatsView);
        expect(page, findsOneWidget);
        await tester.fling(page, const Offset(0, -3000), 9000);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (!hasJoined) expect(button('Join in').hitTestable(), findsOneWidget);
      },
    );
  }
}
