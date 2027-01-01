import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/events/event_post.dart';
import 'package:null9/events/plan_window.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/timeline_view.dart';

import '../permissions/open_app.dart';

void main() {
  late OpenApp it;
  final now = DateTime(2026, 12, 30, 15);
  setUp(() {
    it = OpenApp()
      ..api.serverList = [
        serverWith(hasEvents: true, held: {...all, 'make_events'}),
      ]
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
  });

  PlannedEvent event(
    String id,
    int seq, {
    String title = 'Raid',
    String channel = 'netcode',
    DateTime? start,
    String madeBy = 'mako',
    bool mayRemove = false,
    bool isCalledOff = false,
  }) => PlannedEvent(
    id: id,
    channelId: 'room',
    title: title,
    startsAt: start ?? DateTime(2026, 12, 30, 21),
    madeBy: madeBy,
    isCalledOff: isCalledOff,
    post: EventPlacing(channelId: channel, seq: seq, mayRemove: mayRemove),
  );

  Message message(int seq, [String author = 'tess']) => Message(
    id: 'm$seq',
    channelId: 'netcode',
    seq: seq,
    authorId: author,
    authorName: author,
    nonce: 'n$seq',
    body: 'message $seq',
    createdAt: DateTime(2026, 12, 30, 12, seq % 60),
  );

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await it.open(tester, size: size);
    it.session.events.now = () => now;
  }

  /// As after a live update.
  Future<void> plan(WidgetTester tester, List<PlannedEvent> events) async {
    it.api.planned = events;
    await it.session.events.load('s1');
    await tester.pumpAndSettle();
  }

  Finder shown(String text) => find.descendant(
    of: find.byType(TimelineView),
    matching: find.textContaining(text),
  );
  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(shown(text)).dy;
  int unread(String channel) => it.session.channelHere(channel)!.unread;

  testDesktop('stands at its place between the messages', (tester) async {
    it.api
      ..posted.addAll([message(10), message(20)])
      ..planned = [
        event('a', 5, title: 'Before'),
        event('b', 15, title: 'Between'),
        event('c', 25, title: 'After'),
        event('d', 15, title: 'Elsewhere', channel: 'roadmap'),
        event('e', 16, title: 'Over', start: DateTime(2026, 12, 30, 9)),
      ];
    await open(tester);
    await plan(tester, it.api.planned);
    final order = ['Before', 'message 10', 'Between', 'message 20', 'After'];
    final places = [for (final text in order) top(tester, text)];
    expect(places, [...places]..sort());
    expect(shown('Elsewhere'), findsNothing);
    expect(shown('Over'), findsNothing);
    // Without the switch it is not there.
    it.settings.triesLater = false;
    await tester.pumpAndSettle();
    expect(find.byType(EventPost), findsNothing);
  });

  testDesktop('fills an empty channel, and goes with the event', (
    tester,
  ) async {
    await open(tester);
    expect(find.byType(EventPost), findsNothing);
    await plan(tester, [event('a', 101)]);
    expect(shown('Raid'), findsOneWidget);
    expect(shown('Today at 21:00'), findsOneWidget);
    // The only new thing here, and it is in sight.
    expect(it.api.log, contains('read netcode 101'));
    expect(unread('netcode'), 0);
    await plan(tester, [event('a', 101, isCalledOff: true)]);
    expect(shown('It was called off'), findsOneWidget);
    await plan(tester, const []);
    expect(find.byType(EventPost), findsNothing);
  });

  testDesktop('makes a channel unread until that is opened', (tester) async {
    await open(tester);
    await plan(tester, [
      event('a', 101, channel: 'roadmap'),
      event('b', 102, channel: 'roadmap', madeBy: 'ann'),
      event('c', 103, channel: 'roadmap', isCalledOff: true),
    ]);
    expect(unread('roadmap'), 1);
    // A new title changes nothing of that, and losing sight of it does.
    await plan(tester, [event('a', 101, channel: 'roadmap', title: 'New')]);
    expect(unread('roadmap'), 1);
    await plan(tester, const []);
    expect(unread('roadmap'), 0);
    await plan(tester, [event('a', 101, channel: 'roadmap')]);
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('roadmap'),
      ),
    );
    expect(shown('Raid'), findsOneWidget);
    expect(unread('roadmap'), 0);
    expect(it.api.log, contains('read roadmap 101'));
    // Also after loading the server again.
    it.session.events.miss('s1');
    await plan(tester, it.api.planned);
    expect(unread('roadmap'), 0);
  });

  testDesktop('waits while someone reads further up', (tester) async {
    it.api.posted.addAll([
      for (var seq = 1; seq < 40; seq++) message(seq, 'p$seq'),
    ]);
    await open(tester);
    await plan(tester, [event('a', 50, title: 'Old')]);
    final list = find.descendant(
      of: find.byType(TimelineView),
      matching: find.byType(CustomScrollView),
    );
    await tester.drag(list, const Offset(0, 300));
    await tester.pumpAndSettle();
    it.api.log.clear();
    await plan(tester, [
      event('a', 50, title: 'Old'),
      event('b', 101, title: 'New raid'),
    ]);
    expect(shown('New raid'), findsNothing);
    expect(unread('netcode'), 1);
    await tapOn(tester, find.text('New messages'));
    expect(shown('New raid'), findsOneWidget);
    expect(unread('netcode'), 0);
  });

  testDesktop('answers, and is taken away by whoever may', (tester) async {
    await open(tester);
    await plan(tester, [event('a', 101)]);
    expect(find.byTooltip('More'), findsNothing);
    await tapOn(tester, find.text("I'm coming"));
    expect(shown('Remind me 15 minutes before'), findsOneWidget);
    await plan(tester, [event('a', 101, mayRemove: true)]);
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(EventPost),
        matching: find.byTooltip('More'),
      ),
    );
    expect(find.text('Change…'), findsNothing);
    await tapOn(tester, find.text('Take it out of this channel'));
    expect(it.api.log, contains('remove post a'));
  });

  group('telling people', () {
    Future<void> pick(WidgetTester tester, String from, String to) async {
      Finder inWindow(String text) => find.descendant(
        of: find.byType(PlanWindow),
        matching: find.text(text),
      );
      await tapOn(tester, inWindow(from).last);
      await tapOn(tester, find.text(to).last);
    }

    testDesktop('is a choice of channels to write in', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('Events').first);
      await tapOn(tester, button('Plan an event'));
      await tester.enterText(find.widgetWithText(TextField, 'What'), 'Raid');
      expect(find.text('Tell people in'), findsOneWidget);
      await pick(tester, 'Nobody', 'roadmap');
      await tapOn(tester, button('Plan it'));
      expect(it.api.log, contains('plan s1 Raid in room, told in roadmap'));
    });

    testDesktop('is left alone by other changes', (tester) async {
      await open(tester);
      PlannedEvent own() => PlannedEvent(
        id: 'a',
        channelId: 'room',
        title: 'Raid',
        startsAt: DateTime(2026, 12, 30, 21),
        mayChange: true,
        post: const EventPlacing(channelId: 'netcode', seq: 101),
      );
      Future<void> change() async {
        await plan(tester, [own()]);
        await tapOn(tester, find.byTooltip('More').last);
        await tapOn(tester, find.text('Change…'));
      }

      await change();
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('change a Raid'));
      await change();
      await pick(tester, 'netcode', 'Nobody');
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('change a Raid, told in null'));
    });
  });

  testWidgets('fits a phone, also with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: phone);
    await plan(tester, [event('a', 101, title: 'A long name of a game' * 3)]);
    await tapOn(tester, find.text('netcode').first);
    expect(find.byType(EventPost), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
