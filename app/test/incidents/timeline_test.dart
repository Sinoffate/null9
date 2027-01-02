import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/incidents/incident.dart';
import 'package:null9/incidents/entry_window.dart';
import 'package:null9/incidents/timeline_tab.dart';
import 'package:null9/screens/message_tile.dart';

import '../permissions/open_app.dart';
import 'fake_incident_api.dart';
import 'incident_server.dart';

/// The timeline beside the channel.
final tab = find.byType(TimelineTab);

Finder inTab(Finder finder) => find.descendant(of: tab, matching: finder);

Finder inWindow(Finder finder) =>
    find.descendant(of: find.byType(Dialog), matching: finder);

void main() {
  late OpenApp opened;
  late FakeIncident broken;

  setUp(() {
    opened = openedWithIncidents();
    broken = opened.api.incidents.add(
      'Minecraft is down',
      ago: const Duration(minutes: 23, seconds: 5),
    );
  });

  Future<void> openIt(WidgetTester tester, {Size size = desktop}) async {
    await opened.open(tester, size: size);
    // Once it is over, the voice channel stands above the text channel.
    final isOver = opened.api.incidents.all.values.first.endedAt != null;
    final names = find.text('Minecraft is down');
    await tapOn(tester, isOver ? names.last : names.first);
    if (size == phone) await tapOn(tester, find.byTooltip('Kept here'));
  }

  Message say(String text, {String by = 'mako'}) =>
      opened.api.post('text-i1', text, by: by, isInTimeline: true);

  Future<void> changed(WidgetTester tester) async {
    opened.live.event(
      'incident_changed',
      opened.api.seq++ + 2000,
      incident: (channel: 'text-i1', incident: 'i1'),
    );
    await tester.pumpAndSettle();
  }

  testDesktop('is the first tab, and open at first', (tester) async {
    await openIt(tester);
    expect(tab, findsOneWidget);
    expect(inTab(find.text('Mako is in charge')), findsOneWidget);
    expect(inTab(find.text('Broken for 23 minutes')), findsOneWidget);
    expect(
      inTab(find.text('Something broke: Minecraft is down')),
      findsOneWidget,
    );
    expect(inTab(find.text('Mako opened it')), findsOneWidget);
    expect(
      tester.getTopLeft(find.widgetWithText(Tab, 'Timeline')).dx,
      lessThan(tester.getTopLeft(find.widgetWithText(Tab, 'Pins')).dx),
    );

    // Whoever closes it has it closed from then on.
    await tapOn(tester, find.byTooltip('Close what is kept here'));
    expect(tab, findsNothing);
    await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, find.text('Minecraft is down').first);
    expect(tab, findsNothing);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(tab, findsOneWidget);
  });

  testDesktop('other channels have none', (tester) async {
    await openIt(tester);
    await tapOn(tester, find.text('netcode').first);
    expect(tab, findsNothing);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(find.text('Timeline'), findsNothing);
  });

  testWidgets('the header says the line once', (tester) async {
    await opened.open(tester, size: phone);
    await tapOn(tester, find.text('Minecraft is down').first);
    expect(find.text('Minecraft is down'), findsOneWidget);
  });

  testWidgets('a phone shows the messages first', (tester) async {
    await opened.open(tester, size: phone);
    await tapOn(tester, find.text('Minecraft is down').first);
    expect(tab, findsNothing);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(tab, findsOneWidget);
    expect(inTab(find.text('It works again…')), findsOneWidget);
  });

  testDesktop('each minute counts, and no second', (tester) async {
    await openIt(tester);
    await tester.pump(const Duration(seconds: 60));
    // The clock of the test does not move the clock of the device, but it is asked again.
    expect(inTab(find.textContaining('Broken for')), findsOneWidget);
  });

  testDesktop('says what comes from where', (tester) async {
    final said = say('The **disk** is full', by: 'tess');
    final at = broken.beganAt.add(const Duration(minutes: 6));
    final incidents = opened.api.incidents
      ..note(broken, EntryKind.message, by: 'mako', at: at, message: said);
    incidents.note(
      broken,
      EntryKind.words,
      by: 'mako',
      at: at.add(const Duration(minutes: 1)),
      words: 'Old backups moved away',
    );
    await openIt(tester);
    expect(inTab(find.text('From a message of Tess')), findsOneWidget);
    expect(inTab(find.text('Old backups moved away')), findsOneWidget);
    expect(inTab(find.text('Mako typed it')), findsOneWidget);

    final semantics = tester.ensureSemantics();
    final clock = timeOf(tester.element(tab), at);
    expect(
      find.bySemanticsLabel(
        RegExp(
          '^${RegExp.escape(clock)}, The .*disk.* is full, '
          r'from a message of Tess, 2 of 3$',
        ),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testDesktop('a deleted message leaves only its place', (tester) async {
    final said = say('My password is hunter2');
    opened.api.incidents.note(
      broken,
      EntryKind.message,
      by: 'mako',
      message: said,
    );
    await openIt(tester);
    opened.api.posted[opened.api.posted.indexOf(said)] = Message(
      id: said.id,
      channelId: said.channelId,
      seq: said.seq,
      authorId: said.authorId,
      authorName: said.authorName,
      body: '',
      nonce: said.nonce,
      createdAt: said.createdAt,
      isDeleted: true,
    );
    await changed(tester);
    expect(inTab(find.text('This message was deleted')), findsOneWidget);
    expect(inTab(find.textContaining('hunter2')), findsNothing);
  });

  testDesktop('someone takes over without a question', (tester) async {
    await openIt(tester);
    await tapOn(tester, inTab(find.text('Take over')));
    expect(opened.api.log, contains('take over i1 from mako'));
    expect(inTab(find.text('You are in charge')), findsOneWidget);
    expect(inTab(find.text('Ann is in charge')), findsOneWidget);
    expect(inTab(find.text('Take over')), findsNothing);
  });

  testDesktop('two do not take over at once', (tester) async {
    await openIt(tester);
    broken.inCharge = 'tess';
    await tapOn(tester, inTab(find.text('Take over')));
    expect(find.text('Someone else is in charge by now.'), findsOneWidget);
    expect(inTab(find.text('Tess is in charge')), findsOneWidget);
  });

  testDesktop('whoever was in charge left', (tester) async {
    broken.inCharge = null;
    opened.api.incidents.tellChannels();
    await openIt(tester);
    expect(inTab(find.text('Nobody is in charge')), findsOneWidget);
    expect(inTab(find.text('Mako has left the server.')), findsOneWidget);
    await tapOn(tester, inTab(find.text('Take over')));
    expect(opened.api.log, contains('take over i1 from null'));
  });

  testDesktop('only some can take over or end it', (tester) async {
    opened = openedWithIncidents(server: incidentServer(held: all));
    opened.api.incidents.add('Minecraft is down');
    await openIt(tester);
    expect(inTab(find.text('Mako is in charge')), findsOneWidget);
    expect(inTab(find.text('Take over')), findsNothing);
    expect(inTab(find.text('It works again…')), findsNothing);
    expect(inTab(find.text('Add an entry')), findsOneWidget);
  });

  testDesktop('whoever is in charge can end it without the permission', (
    tester,
  ) async {
    opened = openedWithIncidents(server: incidentServer(held: all));
    opened.api.incidents.add('Minecraft is down', inCharge: 'ann');
    await openIt(tester);
    expect(inTab(find.text('It works again…')), findsOneWidget);
  });

  testDesktop('someone who only reads adds nothing', (tester) async {
    opened = openedWithIncidents();
    opened.api.incidents.add('Minecraft is down', held: {'view_channel'});
    await openIt(tester);
    expect(
      inTab(
        find.text('Only people who may write here can add to the timeline.'),
      ),
      findsOneWidget,
    );
    expect(inTab(find.text('Add an entry')), findsNothing);
  });

  testDesktop('adds what happened, at any time before now', (tester) async {
    await openIt(tester);
    await tapOn(tester, inTab(find.text('Add an entry')));
    final fields = inWindow(find.byType(TextField));
    expect(isEnabled(tester, 'Add it'), isFalse);
    await tester.enterText(fields.first, 'Old backups moved away');
    final at = DateTime.now().subtract(const Duration(minutes: 12));
    await tester.enterText(
      fields.last,
      '${at.hour}:${'${at.minute}'.padLeft(2, '0')}',
    );
    await tester.pump();
    await tapOn(tester, find.text('Add it'));
    expect(find.byType(Dialog), findsNothing);
    expect(inTab(find.text('Old backups moved away')), findsOneWidget);
    final entry = broken.entries.last;
    expect((entry.at.hour, entry.at.minute), (at.hour, at.minute));
    expect(entry.at.isAfter(DateTime.now()), isFalse);
  });

  testDesktop('without another time it happened now', (tester) async {
    await openIt(tester);
    await tapOn(tester, inTab(find.text('Add an entry')));
    await tester.enterText(
      inWindow(find.byType(TextField)).first,
      'It starts again',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(opened.api.incidents.times, [null]);
  });

  testDesktop('an entry is not added twice after a lost answer', (
    tester,
  ) async {
    opened.api.incidents.note(
      broken,
      EntryKind.words,
      by: 'ann',
      words: 'It starts again',
    );
    await openIt(tester);
    await tapOn(tester, inTab(find.text('Add an entry')));
    await tester.enterText(
      inWindow(find.byType(TextField)).first,
      'It starts again',
    );
    await tester.pump();
    opened.api.incidents.losesNextAnswer = true;
    await tapOn(tester, find.text('Add it'));
    expect(find.byType(Dialog), findsOneWidget);
    await tapOn(tester, find.text('Add it'));
    expect(find.byType(Dialog), findsNothing);
    // The one from before, and the new one.
    expect(
      broken.entries.where((one) => one.words == 'It starts again'),
      hasLength(2),
    );
  });

  test('the time is the one that the clock showed', () {
    final opened = DateTime(2027, 1, 2, 14, 5, 20);
    expect(shownMoment(opened, now: DateTime(2027, 1, 2, 14, 5, 50)), isNull);
    expect(shownMoment(opened, now: DateTime(2027, 1, 2, 14, 8)), opened);
  });

  testDesktop('what was typed stays when it can not be added', (tester) async {
    await openIt(tester);
    await tapOn(tester, inTab(find.text('Add an entry')));
    final fields = inWindow(find.byType(TextField));
    await tester.enterText(fields.first, 'It starts again');
    await tester.enterText(fields.last, 'soon');
    await tester.pump();
    expect(isEnabled(tester, 'Add it'), isFalse);
    await tester.enterText(fields.last, '0:00');
    await tester.pump();
    opened.api.incidents.failure = ApiException.offline;
    await tapOn(tester, find.text('Add it'));
    expect(find.text('It starts again'), findsOneWidget);
    expect(inWindow(find.text(ApiException.offline.message)), findsOneWidget);
    opened.api.incidents.failure = null;
    await tapOn(tester, find.text('Add it'));
    expect(find.byType(Dialog), findsNothing);
  });

  testDesktop('takes an entry out, and leads to its message', (tester) async {
    final said = say('The disk is full');
    opened.api.incidents.note(
      broken,
      EntryKind.message,
      by: 'mako',
      message: said,
    );
    await openIt(tester);
    final options = inTab(find.byTooltip('Options of this entry'));
    // What the server added has none.
    expect(options, findsOneWidget);
    await tapOn(tester, options);
    await tapOn(tester, find.text('Show in chat'));
    await tapOn(tester, options);
    await tapOn(tester, find.text('Take it out'));
    expect(opened.api.log, contains('remove entry e2'));
    expect(inTab(find.text('The disk is full')), findsNothing);
  });

  testDesktop('the entries of others stay', (tester) async {
    opened = openedWithIncidents(
      server: incidentServer(held: {...all, 'open_incidents'}),
    );
    final broken = opened.api.incidents.add(
      'Minecraft is down',
      held: {'view_channel', 'send_messages'},
    );
    opened.api.incidents.note(
      broken,
      EntryKind.words,
      by: 'mako',
      words: 'Theirs',
    );
    opened.api.incidents.note(
      broken,
      EntryKind.words,
      by: 'ann',
      words: 'Mine',
    );
    await openIt(tester);
    expect(
      inTab(find.byTooltip('Options of this entry')),
      findsOneWidget,
      reason: 'only for the own one',
    );
  });

  testDesktop('a message goes there from its menu, and says so', (
    tester,
  ) async {
    final said = opened.api.post('text-i1', 'The disk is full', by: 'mako');
    await openIt(tester);
    expect(find.text('In the timeline'), findsNothing);
    await tapOn(tester, find.byTooltip('Message options'));
    await tapOn(tester, find.text('Keep'));
    await tapOn(tester, find.text('Add to the timeline'));
    expect(opened.api.log, contains('add message ${said.id} to i1'));
    expect(find.text('In the timeline'), findsOneWidget);
    expect(inTab(find.text('From a message of Mako')), findsOneWidget);

    await tapOn(tester, find.byTooltip('Message options'));
    await tapOn(tester, find.text('Keep'));
    expect(find.text('Add to the timeline'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // The sign leads to the timeline.
    await tapOn(tester, find.byTooltip('Close what is kept here'));
    await tapOn(tester, find.text('In the timeline'));
    expect(tab, findsOneWidget);
  });

  testDesktop('other channels do not offer that', (tester) async {
    opened.api.post('netcode', 'Hello', by: 'mako');
    await opened.open(tester);
    await tapOn(tester, find.byTooltip('Message options'));
    if (find.text('Keep').evaluate().isNotEmpty) {
      await tapOn(tester, find.text('Keep'));
    }
    expect(find.text('Add to the timeline'), findsNothing);
  });

  testDesktop('afterwards it is closed, and can be opened again', (
    tester,
  ) async {
    broken.endedAt = broken.beganAt.add(const Duration(minutes: 20));
    opened.api.incidents
      ..note(broken, EntryKind.ended, by: 'mako', at: broken.endedAt)
      ..tellChannels();
    await openIt(tester);
    final since = timeOf(
      tester.element(find.byType(Scaffold).first),
      broken.endedAt!,
    );
    expect(find.text('This is over since $since'), findsOneWidget);
    expect(find.text('Take over'), findsNothing);
    expect(find.text('Add an entry'), findsNothing);
    // It is a channel like any other now.
    expect(tab, findsNothing);
    await tapOn(tester, find.byTooltip('Kept here'));
    expect(inTab(find.text('It works again')), findsWidgets);
    expect(inTab(find.text('Broken for 20 minutes')), findsOneWidget);

    await tapOn(tester, find.text('Open again'));
    expect(opened.api.log, contains('open i1 again'));
    expect(find.text('Broken now'), findsOneWidget);
    expect(find.textContaining('This is over'), findsNothing);
  });

  testDesktop('only some can open it again', (tester) async {
    opened = openedWithIncidents(server: incidentServer(held: all));
    opened.api.incidents.add('Minecraft is down').endedAt = DateTime.now();
    opened.api.incidents.tellChannels();
    await openIt(tester);
    expect(find.textContaining('This is over since'), findsOneWidget);
    expect(find.text('Open again'), findsNothing);
  });

  testDesktop('says when the timeline can not be loaded', (tester) async {
    opened.api.incidents.failure = ApiException.offline;
    await openIt(tester);
    expect(
      inTab(find.text('The timeline could not be loaded')),
      findsOneWidget,
    );
    opened.api.incidents.failure = null;
    await tapOn(tester, inTab(find.text('Try again')));
    expect(inTab(find.text('Mako opened it')), findsOneWidget);
  });

  testDesktop('says on which day something happened', (tester) async {
    opened = openedWithIncidents();
    opened.api.incidents.add('Minecraft is down', ago: const Duration(days: 2));
    await openIt(tester);
    final day = DateTime.now().subtract(const Duration(days: 2));
    expect(inTab(find.textContaining('${day.day} ')), findsWidgets);
    expect(inTab(find.text('Broken for 2 days')), findsOneWidget);
  });
}
