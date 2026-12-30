import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/events/events_view.dart';
import 'package:null9/events/event_clock.dart';
import 'package:null9/events/event_page.dart';
import 'package:null9/events/plan_window.dart';
import 'package:null9/events/event_words.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/permissions/ranks.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;

  /// A Wednesday.
  var now = DateTime(2026, 12, 30, 15);
  setUp(() {
    now = DateTime(2026, 12, 30, 15);
    it = OpenApp()
      ..api.serverList = [serverWith(hasEvents: true)]
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
  });

  PlannedEvent event(
    String id, {
    String title = 'Raid',
    DateTime? start,
    DateTime? end,
    DateTime? oldStart,
    List<String> people = const [],
    bool? reminder,
    bool isCalledOff = false,
    bool mayChange = false,
    String words = '',
  }) => PlannedEvent(
    id: id,
    channelId: 'room',
    title: title,
    startsAt: start ?? DateTime(2026, 12, 30, 21),
    endsAt: end,
    oldStartsAt: oldStart,
    madeBy: 'mako',
    people: people,
    reminder: reminder,
    isCalledOff: isCalledOff,
    calledOffBy: isCalledOff ? 'mako' : null,
    mayChange: mayChange,
    words: words,
  );

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await it.open(tester, size: size);
    it.session.events.now = () => now;
  }

  Finder row(String text) =>
      find.descendant(of: find.byType(ChannelList), matching: find.text(text));

  Future<void> openPage(WidgetTester tester, {Size size = desktop}) async {
    await open(tester, size: size);
    await tapOn(tester, row('Events'));
    it.api.log.clear();
  }

  Finder shown(String text) => find.descendant(
    of: find.byWidgetPredicate((one) => one is EventsView || one is EventPage),
    matching: find.text(text),
  );

  group('events are not there', () {
    testDesktop('without the switch, not even asked for', (tester) async {
      it.settings.triesLater = false;
      await open(tester);
      expect(row('Events'), findsNothing);
      expect(it.api.log, isNot(contains('events s1')));
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(row('Events'), findsOneWidget);
      expect(it.api.log, contains('events s1'));
      await tapOn(tester, row('Events'));
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(find.byType(EventsView), findsNothing);
    });

    testDesktop('in the permissions of a role, without the switch', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(
          hasEvents: true,
          hasParts: true,
          held: {...all, 'make_events'},
        ),
      ];
      it.settings.triesLater = false;
      await open(tester);
      bool isThere() =>
          it.session.permissionRows.any((row) => row.title == 'Plan events');
      expect(isThere(), isFalse);
      it.settings.triesLater = true;
      expect(isThere(), isTrue);
    });

    testDesktop('on an older server', (tester) async {
      it.api.serverList = [serverWith()];
      await open(tester);
      expect(row('Events'), findsNothing);
      expect(it.api.log, isNot(contains('events s1')));
    });
  });

  testDesktop('the list says when the next one starts that they come to', (
    tester,
  ) async {
    it.api.planned = [
      event('e1', start: DateTime(2026, 12, 30, 16)),
      event('e2', reminder: true, isCalledOff: true),
      event('e3', reminder: false),
    ];
    await open(tester);
    await it.session.events.load('s1');
    await tester.pumpAndSettle();
    expect(row('Today, 21:00'), findsOneWidget);
    now = DateTime(2026, 12, 30, 21, 5);
    await tester.pump(const Duration(minutes: 1));
    expect(row('Now'), findsOneWidget);
    now = DateTime(2026, 12, 31, 1);
    await tester.pump(const Duration(minutes: 1));
    expect(row('Now'), findsNothing);
  });

  testDesktop('the page has today and later, with the time and who comes', (
    tester,
  ) async {
    it.api.planned = [
      event(
        'e2',
        title: 'Map night',
        start: DateTime(2027, 1, 2, 16),
        end: DateTime(2027, 1, 2, 18),
      ),
      event('e1', people: ['mako', 'tess', 'vee', 'ann', 'x'], reminder: true),
      event('e3', title: 'Over', start: DateTime(2026, 12, 30, 10)),
      event(
        'e4',
        title: 'Moved',
        start: DateTime(2026, 12, 31, 20),
        oldStart: DateTime(2026, 12, 30, 20),
      ),
      event('e5', title: 'Gone', isCalledOff: true),
    ];
    await openPage(tester);
    expect(shown('Today'), findsOneWidget);
    expect(shown('Later'), findsOneWidget);
    expect(shown('21:00, in 6 hours'), findsOneWidget);
    expect(shown('and 2 more'), findsOneWidget);
    expect(shown('16:00, until 18:00'), findsOneWidget);
    expect(shown('20:00, no longer 30 December, 20:00'), findsOneWidget);
    expect(shown('Nobody has said yes yet'), findsNWidgets(2));
    expect(shown('Mako called it off'), findsOneWidget);
    expect(shown('Over'), findsNothing);
    expect(
      tester.getTopLeft(shown('Raid')).dy,
      lessThan(tester.getTopLeft(shown('Moved')).dy),
    );
    expect(
      tester.getTopLeft(shown('Moved')).dy,
      lessThan(tester.getTopLeft(shown('Map night')).dy),
    );
    // Not for the one that was called off.
    expect(find.text("I'm coming"), findsNWidgets(2));
  });

  testDesktop('an answer is easy to take back', (tester) async {
    it.api.planned = [event('e1')];
    await openPage(tester);
    await tapOn(tester, button("I'm coming"));
    expect(it.api.log, ['coming e1 true']);
    expect(row('Today, 21:00'), findsOneWidget);
    await tapOn(tester, button("You're coming"));
    expect(it.api.log.last, 'coming e1 false');
    expect(button("I'm coming"), findsOneWidget);
  });

  testDesktop('says why an answer did not count', (tester) async {
    it.api.planned = [event('e1')];
    await openPage(tester);
    it.api.failure = const ApiException(ApiProblem.offline, 'It is over.');
    await tapOn(tester, button("I'm coming"));
    expect(find.text('It is over.'), findsWidgets);
    it.api.failure = null;
    await tapOn(tester, button('Try again'));
    expect(button("I'm coming"), findsOneWidget);
    expect(find.textContaining('could not be loaded'), findsNothing);
  });

  testDesktop('whoever is there can be joined while it runs', (tester) async {
    it.api.planned = [event('e1', start: DateTime(2026, 12, 30, 14, 30))];
    await openPage(tester);
    expect(shown('Since 14:30'), findsOneWidget);
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess'],
      'calls': {
        'room': [
          {'user_id': 'tess', 'muted': false},
        ],
      },
    });
    await tester.pumpAndSettle();
    await tapOn(tester, button('Join voice'));
    expect(it.session.callChannel?.id, 'room');
    expect(find.byType(EventsView), findsNothing);
  });

  testDesktop('one event has its words, the reminder and everyone', (
    tester,
  ) async {
    it.api.planned = [
      event(
        'e1',
        words: 'Bring snacks.',
        people: ['mako', 'ann'],
        reminder: true,
      ),
    ];
    await openPage(tester);
    await tapOn(tester, shown('Raid'));
    expect(shown('Today at 21:00, in 6 hours'), findsOneWidget);
    expect(find.text('Bring snacks.'), findsOneWidget);
    expect(shown('2 people are coming'), findsOneWidget);
    expect(shown('Ann (you)'), findsOneWidget);
    expect(shown('Planned by Mako'), findsOneWidget);
    await tapOn(tester, find.text('Remind me 15 minutes before'));
    expect(it.api.log, ['reminder e1 false']);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tapOn(tester, button("You're coming"));
    expect(find.byType(Switch), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(EventsView), findsOneWidget);
  });

  testDesktop('news from the server changes the page', (tester) async {
    it.api.planned = [event('e1')];
    await openPage(tester);
    await tapOn(tester, shown('Raid'));
    it.api.planned = [];
    it.live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 101,
      'kind': 'planned_events_changed',
      'channel_id': 'room',
    });
    await tester.pumpAndSettle();
    expect(find.text('This event is not there any more.'), findsOneWidget);
    // It asks for nothing else.
    expect(it.api.log, ['events s1']);
  });

  testDesktop('whoever leaves the server comes no more', (tester) async {
    it.api.planned = [
      event('e1', people: ['ann', 'vee']),
    ];
    await openPage(tester);
    await tapOn(tester, shown('Raid'));
    expect(find.text(peopleText(2)), findsWidgets);
    it.api.planned = [
      event('e1', people: ['ann']),
    ];
    it.live.push({
      'type': 'event',
      'server_id': 's1',
      'seq': 101,
      'kind': 'member_left',
      'user_id': 'vee',
    });
    await tester.pumpAndSettle();
    expect(find.text(peopleText(2)), findsNothing);
    expect(find.text(peopleText(1)), findsWidgets);
  });

  testDesktop('calling one off asks first', (tester) async {
    it.api.planned = [
      event('e1', people: ['tess', 'ann', 'vee'], mayChange: true),
    ];
    await openPage(tester);
    await tapOn(tester, find.byTooltip('More'));
    await tapOn(tester, find.text('Call it off…'));
    expect(find.textContaining('The 2 others who come'), findsOneWidget);
    expect(it.api.log, isEmpty);
    await tapOn(tester, button('Call it off'));
    expect(it.api.log.first, 'call off e1');
    expect(shown('You called it off'), findsOneWidget);
    expect(find.byTooltip('More'), findsNothing);
  });

  testDesktop('reminders have a switch for all events', (tester) async {
    it.api.notifications = const NotificationSettings(eventReminders: true);
    await open(tester);
    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Notifications').first);
    await tapOn(tester, find.text('Remind me of events'));
    expect(it.api.log, contains('event reminders false'));
    it.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(find.text('Remind me of events'), findsNothing);
  });

  group('planning', () {
    Finder typed(String label) => find.widgetWithText(TextField, label);

    testDesktop('is only for those who may', (tester) async {
      it.api.serverList = [
        serverWith(hasEvents: true, ownerId: 'zed', held: {'view_channel'}),
      ];
      await openPage(tester);
      expect(button('Plan an event'), findsNothing);
      expect(
        find.text('When someone plans a game night, it shows here.'),
        findsOneWidget,
      );
    });

    Future<void> openWindow(WidgetTester tester, {Size size = desktop}) async {
      it.api.serverList = [
        serverWith(hasEvents: true, held: {...all, 'make_events'}),
      ];
      await openPage(tester, size: size);
      await tapOn(tester, button('Plan an event'));
    }

    testDesktop('needs a title and a time to come', (tester) async {
      await openWindow(tester);
      expect(isEnabled(tester, 'Plan it'), isFalse);
      await tester.enterText(typed('What'), ' Valheim ');
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Plan it'), isTrue);
      expect(
        find.textContaining('Only people who can see Staff room'),
        findsOneWidget,
      );
      now = DateTime(2026, 12, 30, 20, 1);
      await tester.pump(const Duration(seconds: 30));
      expect(find.text('This time has passed.'), findsOneWidget);
      expect(isEnabled(tester, 'Plan it'), isFalse);
      now = DateTime(2026, 12, 30, 15);
      await tester.pump(const Duration(seconds: 30));
      await tapOn(tester, button('Plan it'));
      expect(it.api.log, ['plan s1 Valheim in room']);
      final made = it.api.planned.single;
      expect(made.startsAt, DateTime(2026, 12, 30, 20));
      expect(made.endsAt, isNull);
      expect(shown('Valheim'), findsOneWidget);
    });

    testDesktop('keeps what was typed when it does not work', (tester) async {
      await openWindow(tester);
      await tester.enterText(typed('What'), 'Valheim');
      await tapOn(tester, find.text('Add an end'));
      it.api.failure = const ApiException(ApiProblem.offline, 'Offline.');
      await tapOn(tester, button('Plan it'));
      expect(find.text('Offline.'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, button('Plan it'));
      expect(it.api.planned.single.endsAt, DateTime(2026, 12, 30, 22));
    });

    testDesktop('a new start moves the end, and an early end is a day later', (
      tester,
    ) async {
      await openWindow(tester);
      await tester.enterText(typed('What'), 'Valheim');
      await tapOn(tester, find.text('Add an end'));
      Future<void> pick(String label, String day) async {
        await tapOn(tester, find.bySemanticsLabel(RegExp('^$label, ')));
        await tapOn(tester, find.text(day).last);
        await tapOn(tester, find.text('OK'));
      }

      await pick('Day', '31');
      expect(find.text('Tomorrow'), findsNWidgets(2));
      await tapOn(tester, find.bySemanticsLabel(RegExp('^Ends, ')));
      await tapOn(tester, find.byIcon(Icons.keyboard_outlined));
      await tester.enterText(find.byType(TextField).at(2), '01');
      await tapOn(tester, find.text('OK'));
      await tapOn(tester, button('Plan it'));
      final made = it.api.planned.single;
      expect(made.startsAt, DateTime(2026, 12, 31, 20));
      expect(made.endsAt, DateTime(2027, 1, 1, 1));
    });

    testDesktop('changes one that has started', (tester) async {
      it.api.planned = [
        event('e1', start: DateTime(2026, 12, 30, 14), mayChange: true),
      ];
      await openPage(tester);
      await tapOn(tester, find.byTooltip('More'));
      await tapOn(tester, find.text('Change…'));
      await tester.enterText(typed('What'), 'Raid two');
      await tapOn(tester, button('Save'));
      expect(it.api.log, ['change e1 Raid two']);
      expect(shown('Raid two'), findsOneWidget);
    });

    testWidgets('fills the screen of a phone', (tester) async {
      await openWindow(tester, size: phone);
      await tester.enterText(typed('What'), 'Valheim');
      await tapOn(tester, button('Plan it'));
      expect(shown('Valheim'), findsOneWidget);
    });

    testWidgets('leaves the buttons of a call in sight on a phone', (
      tester,
    ) async {
      await openWindow(tester, size: phone);
      Finder inWindow(Finder finder) =>
          find.descendant(of: find.byType(PlanWindow), matching: finder);
      expect(inWindow(find.byType(CallBar)), findsOneWidget);
      await tester.tap(inWindow(find.byTooltip('Back')));
      await tester.pumpAndSettle();
      expect(find.byType(PlanWindow), findsNothing);
      expect(find.byType(EventsView), findsOneWidget);
    });
  });

  test('waits for the next minute, also when the clocks change', () {
    expect(
      untilNextMinute(DateTime(2026, 11, 1, 1, 30, 20, 5)),
      const Duration(seconds: 39, milliseconds: 995),
    );
    // A year has every change of the clocks, where there are any.
    for (var hours = 0; hours < 366 * 24; hours++) {
      final now = DateTime.utc(2026, 1, 1, hours, 30, 20).toLocal();
      expect(untilNextMinute(now), const Duration(seconds: 40));
    }
  });

  testWidgets('goes back step by step on a phone, also in large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    it.api.planned = [
      event(
        'e1',
        title: 'A long name for an evening with everyone',
        people: ['mako', 'tess', 'vee', 'ann'],
        reminder: true,
        mayChange: true,
      ),
    ];
    await openPage(tester, size: phone);
    await tapOn(tester, find.textContaining('A long name'));
    expect(find.byType(EventPage), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(EventsView), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(row('Events'), findsOneWidget);
  });
}
