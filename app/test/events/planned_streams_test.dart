import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/events/event_page.dart';
import 'package:null9/events/events_view.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/live_alerts/live_card.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/streams_view.dart';
import 'package:null9/ui/share_dialog.dart';

import '../permissions/open_app.dart';

const _may = {...all, 'start_streams'};

void main() {
  late OpenApp it;

  /// A Wednesday.
  var now = DateTime(2026, 12, 30, 15);
  setUp(() {
    now = DateTime(2026, 12, 30, 15);
    it = OpenApp()
      ..api.serverList = [
        serverWith(hasEvents: true, hasStreamPlans: true, held: _may),
      ]
      ..api.notifications = const NotificationSettings(eventReminders: true)
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
  });

  PlannedEvent plan(
    String id, {
    String title = 'The last boss',
    String by = 'mako',
    DateTime? start,
    DateTime? oldStart,
    List<String> people = const [],
    bool? reminder,
    bool isCalledOff = false,
    bool? mayChange,
    bool isStream = true,
  }) => PlannedEvent(
    id: id,
    channelId: 'room',
    title: title,
    startsAt: start ?? DateTime(2026, 12, 30, 20, 30),
    oldStartsAt: oldStart,
    madeBy: by,
    people: people,
    reminder: reminder,
    isCalledOff: isCalledOff,
    calledOffBy: isCalledOff ? by : null,
    mayChange: mayChange ?? by == 'ann',
    isStream: isStream,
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
    await tapOn(tester, row('Streams'));
    it.api.log.clear();
  }

  Finder on(String text) =>
      find.descendant(of: find.byType(StreamsView), matching: find.text(text));

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(on(text)).dy;

  group('the page with the streams', () {
    testDesktop('has the plans of two weeks, the next one first', (
      tester,
    ) async {
      it.api.planned = [
        plan('e3', title: 'Too far', start: DateTime(2027, 1, 14, 20)),
        plan(
          'e2',
          title: 'Drawing',
          by: 'tess',
          start: DateTime(2027, 1, 1, 16),
          people: ['vee'],
        ),
        plan('e1', people: ['tess', 'vee', 'x', 'y']),
        plan('e4', title: 'Raid', isStream: false),
      ];
      await openPage(tester);
      expect(on('Planned'), findsOne);
      expect(on('Today, 20:30. Mako, in'), findsOne);
      expect(on('16:00. Tess, in'), findsOne);
      expect(on('and 1 more want to watch'), findsOne);
      expect(on('wants to watch'), findsOne);
      expect(top(tester, 'The last boss'), lessThan(top(tester, 'Drawing')));
      expect(on('Too far'), findsNothing);
      expect(on('Raid'), findsNothing);
      expect(
        top(tester, 'Planned'),
        greaterThan(top(tester, 'Nobody streams right now.')),
      );
    });

    testDesktop('lets a plan go an hour after its start', (tester) async {
      it.api.planned = [plan('e1')];
      await openPage(tester);
      now = DateTime(2026, 12, 30, 21, 29);
      await tester.pump(const Duration(minutes: 1));
      expect(on('The last boss'), findsOne);
      now = DateTime(2026, 12, 30, 21, 30);
      await tester.pump(const Duration(minutes: 1));
      expect(on('The last boss'), findsNothing);
    });

    testDesktop('says a new time, and what was called off', (tester) async {
      it.api.planned = [
        plan('e1', oldStart: DateTime(2026, 12, 30, 19)),
        plan('e2', title: 'Gone', isCalledOff: true),
      ];
      await openPage(tester);
      expect(on('Today, 20:30, no longer 19:00. Mako, in'), findsOne);
      expect(on('Mako called it off'), findsOne);
      expect(button('Remind me'), findsOne);
    });

    testDesktop('has no plans without the switch or on an older server', (
      tester,
    ) async {
      it.api.planned = [plan('e1')];
      it.settings.triesLater = false;
      await openPage(tester);
      expect(on('Planned'), findsNothing);
      expect(button('Plan a stream'), findsNothing);
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(on('Planned'), findsOne);
      it.api.serverList = [serverWith(hasEvents: true, held: _may)];
      it.live.push({'type': 'resync', 'server_id': 's1', 'seq': 200});
      await tester.pumpAndSettle();
      expect(on('Planned'), findsNothing);
      expect(button('Plan a stream'), findsNothing);
    });

    testDesktop('says when nobody has planned one', (tester) async {
      await openPage(tester);
      expect(on('Nobody has planned a stream.'), findsOne);
      expect(button('Plan a stream'), findsOne);
    });

    testDesktop('shows plans to those who may not stream, and no more', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(
          hasEvents: true,
          hasStreamPlans: true,
          hasParts: true,
          ownerId: 'zed',
          held: {'view_channel', 'connect', 'share_screen'},
        ),
      ];
      await openPage(tester);
      expect(on('Planned'), findsNothing);
      it.api.planned = [plan('e1')];
      await it.session.events.load('s1');
      await tester.pumpAndSettle();
      expect(on('Planned'), findsOne);
      expect(button('Remind me'), findsOne);
      expect(button('Plan a stream'), findsNothing);
    });

    testWidgets('fits a phone, also in large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      it.api.planned = [
        plan(
          'e1',
          title: 'A long name for an evening with everyone',
          people: ['tess', 'vee', 'ann'],
          reminder: true,
        ),
        plan('e2', by: 'ann', start: DateTime(2026, 12, 30, 15, 30)),
      ];
      await openPage(tester, size: phone);
      await tester.scrollUntilVisible(
        button('Start it'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(StreamsView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(button('Plan'), findsWidgets);
    });
  });

  group('"Remind me"', () {
    testDesktop('says who sees it, and can be undone', (tester) async {
      it.api.planned = [plan('e1')];
      await openPage(tester);
      await tapOn(tester, button('Remind me'));
      expect(it.api.log, ['coming e1 true']);
      expect(find.textContaining('You will be reminded at 20:15'), findsOne);
      expect(
        find.textContaining('Others see that you want to watch.'),
        findsOne,
      );
      expect(button("You'll be reminded"), findsOne);
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log.last, 'coming e1 false');
      await tapOn(tester, button('Remind me'));
      await tapOn(tester, button("You'll be reminded"));
      expect(it.api.log.last, 'coming e1 false');
      expect(button('Remind me'), findsOne);
    });

    testDesktop('promises no reminder that will not come', (tester) async {
      it.api.planned = [plan('e1', start: DateTime(2026, 12, 30, 15, 10))];
      await openPage(tester);
      await tapOn(tester, button('Remind me'));
      expect(find.textContaining('You will be told when it starts'), findsOne);
      await tapOn(tester, find.text('Undo'));
      it.api.notifications = const NotificationSettings(eventReminders: false);
      it.live.push({'type': 'notifications_changed'});
      await tester.pumpAndSettle();
      await tapOn(tester, button('Remind me'));
      expect(find.textContaining('Your reminders are off'), findsOne);
    });

    testDesktop('turns on again what was turned off elsewhere', (tester) async {
      it.api.planned = [
        plan('e1', people: ['ann'], reminder: false),
      ];
      await openPage(tester);
      await tapOn(tester, button('Remind me'));
      expect(it.api.log, ['reminder e1 true']);
    });

    testDesktop('is not there for one\'s own', (tester) async {
      it.api.planned = [plan('e1', by: 'ann')];
      await openPage(tester);
      expect(button('Remind me'), findsNothing);
      expect(on('Today, 20:30. Ann (you), in'), findsOne);
      expect(on('Nobody has asked to be reminded yet'), findsOne);
    });
  });

  group('planning a stream', () {
    testDesktop('needs a title, and has no end', (tester) async {
      await openPage(tester);
      await tapOn(tester, button('Plan a stream'));
      expect(find.text('Add an end'), findsNothing);
      // It is on the Streams page, and not on a card in a text channel.
      expect(find.text('Tell people in'), findsNothing);
      expect(
        find.textContaining('whoever runs this server can read it'),
        findsOne,
      );
      expect(isEnabled(tester, 'Plan it'), isFalse);
      await tester.enterText(
        find.widgetWithText(TextField, 'What do you want to stream?'),
        'Speedrun',
      );
      await tester.pumpAndSettle();
      await tapOn(tester, button('Plan it'));
      expect(it.api.log, ['plan s1 Speedrun in room as a stream']);
      expect(on('Speedrun'), findsOne);
    });

    testDesktop('stops at five', (tester) async {
      it.api.planned = [
        for (var n = 1; n <= 5; n++) plan('e$n', by: 'ann'),
        plan('e6', by: 'ann', isCalledOff: true),
      ];
      await openPage(tester);
      await tapOn(tester, button('Plan a stream'));
      expect(find.textContaining('You have planned 5 streams'), findsOne);
      await tester.enterText(
        find.widgetWithText(TextField, 'What do you want to stream?'),
        'Speedrun',
      );
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Plan it'), isFalse);
      await tapOn(tester, button('Cancel'));
      // Changing one is no new one.
      await tapOn(tester, find.byTooltip('More').first);
      await tapOn(tester, find.text('Change…'));
      expect(isEnabled(tester, 'Save'), isTrue);
    });

    testDesktop('changes one, and calls it off', (tester) async {
      it.api.planned = [
        plan('e1', by: 'ann', people: ['tess']),
      ];
      await openPage(tester);
      await tapOn(tester, find.byTooltip('More'));
      await tapOn(tester, find.text('Change…'));
      expect(find.text('Change the stream'), findsOne);
      await tester.enterText(
        find.widgetWithText(TextField, 'What do you want to stream?'),
        'Marathon',
      );
      await tapOn(tester, button('Save'));
      expect(it.api.log, ['change e1 Marathon']);
      await tapOn(tester, find.byTooltip('More'));
      await tapOn(tester, find.text('Call it off…'));
      expect(
        find.text('The other person who wants to watch is told.'),
        findsOne,
      );
      await tapOn(tester, button('Call it off'));
      expect(it.api.log, contains('call off e1'));
    });

    testWidgets('fills the screen of a phone', (tester) async {
      await openPage(tester, size: phone);
      await tapOn(tester, button('Plan'));
      await tester.enterText(
        find.widgetWithText(TextField, 'What do you want to stream?'),
        'Speedrun',
      );
      await tapOn(tester, button('Plan it'));
      expect(on('Speedrun'), findsOne);
    });
  });

  group('starting the planned one', () {
    final soon = DateTime(2026, 12, 30, 16);
    const isPlanned = 'This is the stream I planned for 16:00';

    Future<void> start(WidgetTester tester) async {
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Start streaming'));
      await tester.pump(const Duration(seconds: 2));
    }

    SwitchListTile tick(WidgetTester tester) =>
        tester.widget(find.widgetWithText(SwitchListTile, isPlanned));

    testDesktop('is there from an hour before, with the title', (tester) async {
      now = DateTime(2026, 12, 30, 14, 59);
      it.api.planned = [plan('e1', by: 'ann', start: soon)];
      await openPage(tester);
      expect(button('Start it'), findsNothing);
      now = DateTime(2026, 12, 30, 15);
      await tester.pump(const Duration(minutes: 1));
      await tapOn(tester, button('Start it'));
      expect(it.api.log, isEmpty);
      expect(find.byType(ShareDialog), findsOne);
      expect(tick(tester).value, isTrue);
      await start(tester);
      expect(it.api.log.where((one) => one.startsWith('stream ')), [
        'stream The last boss in room',
      ]);
    });

    testDesktop('is asked about when they start one the usual way', (
      tester,
    ) async {
      it.api.planned = [plan('e1', by: 'ann', start: soon)];
      await openPage(tester);
      await tapOn(tester, button('Start a stream'));
      expect(tick(tester).value, isTrue);
      await tapOn(tester, find.text(isPlanned));
      expect(tick(tester).value, isFalse);
      await start(tester);
      expect(it.api.log, contains('stream  in room, not the planned one'));
    });

    testDesktop('is not asked about for others, or at another time', (
      tester,
    ) async {
      it.api.planned = [
        plan('e1', start: soon),
        plan('e2', by: 'ann', start: DateTime(2026, 12, 30, 16, 1)),
        plan('e3', by: 'ann', start: soon, isCalledOff: true),
        plan('e4', by: 'ann', start: soon, isStream: false),
      ];
      await openPage(tester);
      await tapOn(tester, button('Start a stream'));
      expect(find.textContaining('This is the stream I planned'), findsNothing);
      await start(tester);
      expect(it.api.log, contains('stream  in room'));
    });

    testDesktop('is off at first for a share in a call', (tester) async {
      it.api.planned = [plan('e1', by: 'ann', start: soon)];
      await open(tester);
      await it.session.events.load('s1');
      await it.session.joinCall(
        it.session.server!.channels.firstWhere((one) => one.id == 'room'),
      );
      await tester.pumpAndSettle();
      Future<void> share() async {
        await tapOn(tester, find.text('Screen 1'));
        await tapOn(tester, find.text('Share Screen 1'));
        await it.calls.joined!.beginStream!();
      }

      await tapOn(tester, find.text('Share').first);
      expect(tick(tester).value, isFalse);
      await share();
      expect(it.api.log.last, 'stream  in room, not the planned one');
      await it.calls.stopShare();
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Share').first);
      await tapOn(tester, find.text(isPlanned));
      await share();
      expect(it.api.log.last, 'stream  in room');
    });

    testDesktop('is never a share in a call that nobody asked about', (
      tester,
    ) async {
      // This device has not heard of the plan, so the window can't ask.
      await open(tester);
      await it.session.joinCall(
        it.session.server!.channels.firstWhere((one) => one.id == 'room'),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Share').first);
      expect(find.textContaining('This is the stream I planned'), findsNothing);
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Share Screen 1'));
      await it.calls.joined!.beginStream!();
      expect(it.api.log.last, 'stream  in room, not the planned one');
    });
  });

  group('the page with the events', () {
    Finder shown(String text) => find.descendant(
      of: find.byWidgetPredicate(
        (one) => one is EventsView || one is EventPage,
      ),
      matching: find.text(text),
    );

    testDesktop('marks a planned stream, and reminds of it', (tester) async {
      it.api.planned = [
        plan('e1', start: DateTime(2027, 2, 1, 20), people: ['tess', 'vee']),
      ];
      await open(tester);
      await tapOn(tester, row('Events'));
      expect(shown('Stream'), findsOne);
      expect(button("I'm coming"), findsNothing);
      await tapOn(tester, button('Remind me'));
      await tapOn(tester, shown('The last boss'));
      expect(shown('Stream'), findsOne);
      expect(shown('3 people want to watch'), findsOne);
      expect(button("You'll be reminded"), findsOne);
      expect(find.byType(Switch), findsNothing);
    });

    testDesktop('never has people join voice for one', (tester) async {
      it.api.planned = [plan('e1', start: DateTime(2026, 12, 30, 14, 30))];
      await open(tester);
      await tapOn(tester, row('Events'));
      expect(shown('The last boss'), findsOne);
      expect(button('Join voice'), findsNothing);
    });

    testDesktop('plans one too', (tester) async {
      await open(tester);
      await tapOn(tester, row('Events'));
      // This person may plan nothing else.
      await tapOn(tester, button('Plan a stream'));
      expect(find.text('What do you want to stream?'), findsOne);
      await tapOn(tester, button('Cancel'));
      it.api.serverList = [
        serverWith(
          hasEvents: true,
          hasStreamPlans: true,
          held: {..._may, 'make_events'},
        ),
      ];
      it.live.push({'type': 'resync', 'server_id': 's1', 'seq': 200});
      await tester.pumpAndSettle();
      await tapOn(tester, button('Plan'));
      expect(find.text('An event…'), findsOne);
      expect(find.text('A tournament…'), findsNothing);
      await tapOn(tester, find.text('A stream…'));
      expect(find.text('What do you want to stream?'), findsOne);
    });
  });

  group('a click on the notification', () {
    Json notice(String kind, {String? stream}) => {
      'type': 'event_notice',
      'id': 'n $kind',
      'server_id': 's1',
      'server_name': 'nullHybrid',
      'event_id': 'e1',
      'channel_id': 'room',
      'channel_name': 'Staff room',
      'title': 'The last boss',
      'streamer_name': 'Mako',
      'kind': kind,
      'stream_id': ?stream,
      'starts_at': DateTime.now()
          .add(const Duration(minutes: 15))
          .toUtc()
          .toIso8601String(),
      'old_starts_at': null,
    };

    testDesktop('about the reminder shows the plans', (tester) async {
      it.api.planned = [plan('e1')];
      await open(tester);
      it.live.push(notice('reminder'));
      await tester.pumpAndSettle();
      it.notices.click(it.notices.visible.keys.single);
      await tester.pumpAndSettle();
      expect(on('The last boss'), findsOne);
    });

    testDesktop('about the start opens the stream, as the card does', (
      tester,
    ) async {
      await open(tester);
      final stream = Message(
        id: 'live',
        channelId: 'room',
        seq: 105,
        authorId: 'mako',
        authorName: 'Mako',
        body: 'The last boss',
        nonce: 'n',
        createdAt: DateTime.now(),
        isStream: true,
      );
      it.api.posted.add(stream);
      it.live.push(notice('started', stream: 'live'));
      await tester.pumpAndSettle();
      it.notices.click(it.notices.visible.keys.single);
      await tester.pumpAndSettle();
      expect(it.session.thread?.root?.id, 'live');
      expect(it.notices.visible, isEmpty);

      await tapOn(tester, row('Streams'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      it.live.push({...notice('started', stream: 'live'), 'id': 'n2'});
      await tester.pumpAndSettle();
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(LiveCard),
          matching: find.text('Watch'),
        ),
      );
      expect(it.session.thread?.root?.id, 'live');
    });

    testDesktop('about a stream that is gone shows the others', (tester) async {
      await open(tester);
      it.api.posted.add(
        Message(
          id: 'live',
          channelId: 'room',
          seq: 105,
          authorId: 'mako',
          authorName: 'Mako',
          body: '',
          nonce: 'n',
          createdAt: DateTime.now(),
          isStream: true,
        ),
      );
      it.live.push(notice('started', stream: 'live'));
      await tester.pumpAndSettle();
      it.api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
      it.notices.click(it.notices.visible.keys.single);
      await tester.pumpAndSettle();
      expect(find.byType(StreamsView), findsOne);
      it.api.failure = null;
    });
  });
}
