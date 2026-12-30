import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/tournaments/bracket_view.dart';
import 'package:null9/tournaments/models.dart';

import '../permissions/open_app.dart';
import 'fake_tournament_api.dart';

/// Tournaments in the whole app.
void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.serverList = [
      serverWith(
        hasTournaments: true,
        hasEvents: true,
        held: {...all, 'make_events'},
      ),
    ];
    it.api.tournaments.put(
      tournamentWith(const [
        Entrant(userIds: ['ann']),
        Entrant(userIds: ['mako']),
        Entrant(userIds: ['tess']),
        Entrant(userIds: ['vee']),
      ]),
    );
  });

  Future<void> ready(WidgetTester tester, {int number = 0}) async {
    it.live.push({
      'type': 'match_ready',
      'channel_id': 'netcode',
      'tournament_id': 't1',
      'number': number,
    });
    await tester.pumpAndSettle();
  }

  void lookAway(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.resumed,
      AppLifecycleState.inactive,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    addTearDown(
      () => tester.binding.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      ),
    );
  }

  testDesktop('stand behind a tab of the page Events', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Events'));
    expect(find.text('Rocket League cup'), findsNothing);
    expect(find.text('Times are in your time zone'), findsOneWidget);
    await tapOn(tester, find.text('Tournaments'));
    expect(find.text('Times are in your time zone'), findsNothing);
    expect(find.text('Rocket League cup'), findsOneWidget);
    await tapOn(tester, button('Plan'));
    expect(find.text('An event…'), findsOneWidget);
    await tapOn(tester, find.text('A tournament…'));
    expect(find.text('Plan a tournament'), findsOneWidget);
    await tapOn(tester, button('Cancel'));
    await tapOn(tester, button('Show'));
    expect(find.byType(BracketView), findsOneWidget);
  });

  testDesktop('say in the channel where to find a new one', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Events'));
    await tapOn(tester, button('Plan'));
    await tapOn(tester, find.text('A tournament…'));
    await tester.enterText(find.byType(EditableText).first, 'Friday cup');
    await tester.pump();
    await tapOn(tester, button('Add'));
    await tapOn(tester, find.text('Mako').last);
    await tapOn(tester, find.text('Tess').last);
    await tapOn(tester, button('Done'));
    await tapOn(tester, button('Start it'));
    expect(
      it.api.posted.last.body,
      'Friday cup has started. It is in Events, under Tournaments.',
    );
    expect(find.byType(BracketView), findsOneWidget);
  });

  testDesktop('need no tab on a server without events', (tester) async {
    it.api.serverList = [serverWith(hasTournaments: true)];
    await it.open(tester);
    await tapOn(tester, find.text('Events'));
    expect(find.text('Tournaments'), findsNothing);
    expect(find.text('Rocket League cup'), findsOneWidget);
    expect(button('Plan a tournament'), findsOneWidget);
  });

  testDesktop('are nowhere on a server without them, or with the switch off', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(hasEvents: true, held: {...all, 'make_events'}),
    ];
    await it.open(tester);
    await tapOn(tester, find.text('Events'));
    expect(find.text('Tournaments'), findsNothing);
    expect(button('Plan an event'), findsOneWidget);
    it.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(find.text('Events'), findsNothing);
    expect(it.api.log.where((line) => line.contains('tournament')), isEmpty);
  });

  testWidgets('close one by one with the back button of a phone', (
    tester,
  ) async {
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('Events'));
    await tapOn(tester, find.text('Tournaments'));
    await tapOn(tester, button('Show'));
    expect(find.byType(RoundsView), findsOneWidget);
    expect(find.text('Tournaments'), findsNothing);
    expect(button('Plan'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(RoundsView), findsNothing);
    expect(find.text('Rocket League cup'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final size in [desktop, phone]) {
    testWidgets('has scores as high as the names, ${size.width} wide', (
      tester,
    ) async {
      await it.open(tester, size: size);
      it.session.tournaments.open(it.session.serverId!, 't1');
      await tapOn(tester, find.text('Events'));
      await tapOn(tester, button('Enter the result').first);
      final window = find.byType(AlertDialog);
      final boxes = find.descendant(
        of: window,
        matching: find.byType(TextField),
      );
      final names = find.descendant(of: window, matching: find.byType(InkWell));
      expect(
        tester.getSize(boxes.first).height,
        tester.getSize(names.first).height,
      );
    });
  }

  group('a match that can be played', () {
    final note = find.text(
      'You play Vee now. Semifinal 1 of 2, Rocket League cup.',
    );

    for (final (where, size) in [('window', desktop), ('phone', phone)]) {
      testWidgets('leaves the buttons of a call free, on a $where', (
        tester,
      ) async {
        await it.open(tester, size: size);
        await tapOn(tester, find.text('Staff room'));
        final buttons = [
          for (final name in ['Mute', 'Deafen', 'Leave'])
            find.bySemanticsLabel(RegExp('^$name')),
        ];
        for (final one in buttons) {
          expect(one, findsWidgets);
        }
        await ready(tester);
        expect(note, findsOneWidget);
        for (final one in buttons) {
          expect(one.hitTestable(), findsWidgets);
        }
        await tapOn(tester, button('Later'));
        expect(note, findsNothing);
      });
    }

    testDesktop('goes away by itself', (tester) async {
      await it.open(tester);
      await ready(tester);
      await tester.pump(const Duration(seconds: 31));
      expect(note, findsNothing);
    });

    testDesktop('shows, and opens its tournament', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await it.open(tester);
      await ready(tester);
      expect(note, findsOneWidget);
      expect(it.notices.visible, isEmpty);
      await tapOn(tester, button('Show'));
      expect(find.byType(BracketView), findsOneWidget);
      expect(note, findsNothing);

      // It is on the page now.
      await ready(tester);
      expect(note, findsNothing);
    });

    testDesktop('stays away in "Do not disturb"', (tester) async {
      await it.open(tester);
      await it.api.setDoNotDisturb(true);
      it.live.push({'type': 'notifications_changed'});
      await tester.pumpAndSettle();
      await ready(tester);
      expect(note, findsNothing);
    });

    testDesktop('waits until nobody else sees the screen', (tester) async {
      await it.open(tester);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      await ready(tester);
      expect(note, findsNothing);
      StreamerMode.setUse(it.settings, StreamerModeUse.never);
      await tester.pumpAndSettle();
      expect(note, findsOneWidget);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testDesktop('is not told after streamer mode if it is over by then', (
      tester,
    ) async {
      await it.open(tester);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      await ready(tester);
      final now = it.api.tournaments.all['t1']!;
      it.api.tournaments.put(
        tournamentWith(
          now.entrants,
          results: {0: const MatchResult(winner: 0)},
        ),
      );
      StreamerMode.setUse(it.settings, StreamerModeUse.never);
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testDesktop('goes with the channel', (tester) async {
      await it.open(tester);
      await ready(tester);
      expect(note, findsOneWidget);
      it.api.serverList = [];
      it.live.push({'type': 'removed', 'server_id': 's1'});
      await tester.pumpAndSettle();
      expect(note, findsNothing);
    });

    testDesktop('is a notification for someone in another app', (tester) async {
      await it.open(tester);
      lookAway(tester);
      await ready(tester);
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'You play Vee now');
      expect(notice.body, 'Semifinal 1 of 2, Rocket League cup');
      expect(notice.lockedTitle, 'News about a tournament');
    });

    testDesktop('is not told once it was played', (tester) async {
      it.api.tournaments.change(
        't1',
        results: {0: const MatchResult(winner: 0)},
      );
      await it.open(tester);
      await ready(tester);
      expect(note, findsNothing);
    });
  });
}
