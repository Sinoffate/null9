import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/events/event_page.dart';
import 'package:null9/events/plan_window.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/free_times/free_times.dart';
import 'package:null9/free_times/free_view.dart';
import 'package:null9/free_times/free_window.dart';
import 'package:null9/free_times/time_grid.dart';
import 'package:null9/free_times/time_list.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/message_tile.dart';
import 'package:null9/times/moment.dart' show writeMoment;

import '../permissions/open_app.dart';

ServerDetails _server({
  Set<String> held = const {...all, 'make_events'},
  bool hasFreeTimes = true,
}) => serverWith(
  held: held,
  hasEvents: true,
  hasFreeTimes: hasFreeTimes,
  maxFileBytes: 1000,
  hasParts: true,
);

void main() {
  late OpenApp it;

  /// A Wednesday.
  final now = DateTime(2026, 12, 30, 15);

  /// Friday and Saturday, 18:00 to 21:00.
  final days = [
    AskedDay(DateTime(2027, 1, 8, 18), 6),
    AskedDay(DateTime(2027, 1, 9, 18), 6),
  ];

  setUp(() {
    it = OpenApp();
    it.api.serverList = [_server()];
    it.api.viewerIds['netcode'] = {'ann', 'tess', 'mako', 'vee'};
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Message ask({String by = 'vee', String title = 'Raid'}) =>
      it.api.post('netcode', title, by: by, freeTimes: days);

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await it.open(tester, size: size);
    it.session.events.now = () => now;
    it.session.notifyListeners();
    if (size == phone) await tapOn(tester, find.text('netcode'));
    await tester.pumpAndSettle();
  }

  Finder cell(String time, {String day = 'Friday, 8 January'}) =>
      find.bySemanticsLabel(RegExp('^$day, $time, '));
  String said(
    WidgetTester tester,
    String time, {
    String day = 'Friday, 8 January',
  }) => tester.getSemantics(cell(time, day: day)).label.split('$time, ').last;

  Future<void> drag(WidgetTester tester, Finder from, Finder to) async {
    final gesture = await tester.startGesture(
      tester.getCenter(from),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    await gesture.moveTo(tester.getCenter(to));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester) => tapOn(
    tester,
    find.descendant(
      of: find.byType(MessageTile),
      matching: find.byTooltip('Message options'),
    ),
  );

  List<String> answers() => [
    for (final line in it.api.log)
      if (line.startsWith('answer ')) line.split(' ').skip(2).join(' '),
  ];

  group('the message', () {
    testDesktop('says what it is for, when, and who answered', (tester) async {
      final message = ask();
      await open(tester);
      Finder shown(String text) => find.descendant(
        of: find.byType(FreeView),
        matching: find.text(text, findRichText: true),
      );
      expect(shown('When are you free?'), findsOneWidget);
      expect(shown('Raid'), findsOneWidget);
      expect(shown('8 and 9 January, 18:00 to 21:00'), findsOneWidget);
      expect(shown('Nobody answered yet'), findsOneWidget);
      expect(
        shown('Everyone who can see netcode sees who is free when.'),
        findsOneWidget,
      );
      expect(find.textContaining('Update Null9'), findsNothing);

      Future<void> hear(String userId) async {
        it.live.event(
          'message_updated',
          2000 + it.api.freeAnswers.length,
          message: it.api.answerFree(message.id, userId, ['222000', '000000']),
        );
        await tester.pumpAndSettle();
      }

      await hear('tess');
      expect(shown('1 person answered'), findsOneWidget);
      await hear('ann');
      expect(shown('You and 1 other answered'), findsOneWidget);
      expect(shown('Change your times'), findsOneWidget);
      expect(find.textContaining('sees who is free'), findsNothing);
    });

    testDesktop('leads to the event that came from it', (tester) async {
      final message = ask();
      await open(tester);
      final event = await it.api.planEvent(
        's1',
        EventPlan(
          title: 'Raid',
          startsAt: DateTime(2027, 1, 8, 20),
          channelId: 'room',
          fromMessage: message.id,
        ),
        nonce: 'e1',
      );
      await it.session.events.load('s1');
      it.live.event('message_updated', 2000, message: it.api.posted.single);
      await tester.pumpAndSettle();
      expect(find.text('Friday, 8 January, 20:00'), findsOneWidget);
      expect(find.text('Mark your times'), findsNothing);
      await tapOn(tester, find.text('Show the event'));
      expect(
        tester.widget<EventPage>(find.byType(EventPage)).eventId,
        event.id,
      );
    });

    testDesktop('only shows after the last day what is left', (tester) async {
      final message = ask();
      it.api.answerFree(message.id, 'tess', ['222000', '000000']);
      await open(tester);
      it.session.events.now = () => DateTime(2027, 1, 10);
      it.session.events.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Mark your times'), findsNothing);
      await tapOn(tester, find.text('Show everyone'));
      expect(find.text('Your times'), findsNothing);
      expect(find.textContaining('Plan it'), findsNothing);
      await tapOn(tester, find.byTooltip('Close'));

      it.api.deletedAnswers.add(message.id);
      it.live.event(
        'message_updated',
        2000,
        message: it.api.answerFree(message.id, 'tess', null),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('This was for 8 and 9 January. The answers are deleted.'),
        findsOneWidget,
      );
      expect(find.text('Show everyone'), findsNothing);
    });

    testDesktop('is only text while the switch is off', (tester) async {
      ask(by: 'ann');
      it.settings.triesLater = false;
      await open(tester);
      expect(find.byType(FreeView), findsNothing);
      expect(
        find.textContaining('Update Null9 to answer', findRichText: true),
        findsOneWidget,
      );
      expect(find.byTooltip('Add something'), findsNothing);
      await openMenu(tester);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Show as a list'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      it.settings.triesLater = true;
      await tester.pumpAndSettle();
      expect(find.byType(FreeView), findsOneWidget);
    });

    testDesktop('stands among the pins without buttons', (tester) async {
      final message = ask();
      it.api.setPinned(message.id, 'mako', isPinned: true);
      it.api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          ownerId: 'ann',
          permissions: all,
          channels: _server().channels,
          groups: _server().groups,
          roles: roles,
          hasPins: true,
        ),
      ];
      await open(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.byType(FreeName), findsNWidgets(2));
      expect(find.byType(FreeView), findsOneWidget);
    });
  });

  group('asking', () {
    final send = find.text('Ask the channel');

    Future<void> openWindow(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Find a time'));
    }

    Finder day(String text) => find.bySemanticsLabel(text);

    testDesktop('sends the days and hours of this device', (tester) async {
      await open(tester);
      await openWindow(tester);
      expect(
        find.textContaining('Everyone who can see netcode sees who is free'),
        findsOneWidget,
      );
      expect(isEnabled(tester, 'Ask the channel'), isFalse);
      await tester.enterText(
        find.descendant(
          of: find.bySemanticsLabel('What is it for?'),
          matching: find.byType(EditableText),
        ),
        ' Finish the dungeon ',
      );
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Ask the channel'), isFalse);
      // By dragging, one by one, and taken back.
      await drag(tester, day('Tuesday, 5 January'), day('Friday, 8 January'));
      expect(find.text('4 of 14'), findsOneWidget);
      await tapOn(tester, day('Monday, 4 January'));
      await tester.tap(
        day('Wednesday, 6 January'),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('4 of 14'), findsOneWidget);
      await tapOn(tester, send);

      expect(find.text('What is it for?'), findsNothing);
      final asked = it.api.posted.single.freeTimes!;
      expect(asked.title, 'Finish the dungeon');
      expect(
        [for (final one in asked.days) (one.startsAt, one.halfHours)],
        [
          for (final day in [4, 5, 7, 8])
            (DateTime(2027, 1, day, 18).toUtc(), 12),
        ],
      );
      expect(
        find.text('4 days from 4 to 8 January, 18:00 to 24:00'),
        findsOneWidget,
      );
    });

    testDesktop('can go past midnight, and not over today', (tester) async {
      await open(tester);
      it.session.events.now = () => DateTime(2026, 12, 30, 23, 45);
      await openWindow(tester);
      await tester.enterText(
        find.descendant(
          of: find.bySemanticsLabel('What is it for?'),
          matching: find.byType(EditableText),
        ),
        'Raid',
      );
      await tapOn(tester, day('Wednesday, 30 December, today'));
      await tapOn(tester, find.text('24:00'));
      await tester.scrollUntilVisible(
        find.text('23:30').last,
        -50,
        scrollable: find.byType(Scrollable).last,
      );
      await tapOn(tester, find.text('23:30').last);
      expect(find.text('These hours are over today.'), findsOneWidget);
      expect(isEnabled(tester, 'Ask the channel'), isFalse);
      await tapOn(tester, find.text('23:30'));
      await tester.scrollUntilVisible(
        find.text('02:00, the next day'),
        50,
        scrollable: find.byType(Scrollable).last,
      );
      await tapOn(tester, find.text('02:00, the next day').last);
      await tapOn(tester, send);
      expect(it.api.posted.single.freeTimes!.days.single.halfHours, 16);
    });

    testDesktop('keeps what was filled in when the server refuses', (
      tester,
    ) async {
      await open(tester);
      await openWindow(tester);
      await tester.enterText(find.byType(EditableText).last, 'Raid');
      await tapOn(tester, day('Tuesday, 5 January'));
      it.api.failure = const ApiException(ApiProblem.refused, 'Not now.');
      await tapOn(tester, send);
      expect(find.text('Not now.'), findsOneWidget);
      it.api.failure = null;
      await tapOn(tester, find.byTooltip('Close'));
      await openWindow(tester);
      expect(find.text('Raid'), findsOneWidget);
      expect(find.text('1 of 14'), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));
      await openWindow(tester);
      expect(find.text('Raid'), findsNothing);
    });

    testDesktop('is not there on an older server', (tester) async {
      it.api.serverList = [_server(hasFreeTimes: false)];
      await open(tester);
      await tapOn(tester, find.byTooltip('Add something'));
      expect(find.text('Add files'), findsOneWidget);
      expect(find.text('Find a time'), findsNothing);
    });

    testDesktop('works from the command line too', (tester) async {
      it.settings.interface = commandLineInterface.id;
      await open(tester);
      await openWindow(tester);
      expect(send, findsOneWidget);
    });

    testWidgets('fills a phone', (tester) async {
      await open(tester, size: phone);
      await openWindow(tester);
      await tester.enterText(find.byType(EditableText).last, 'Raid');
      await tapOn(tester, day('Tuesday, 5 January'));
      await tapOn(tester, send);
      expect(find.byType(FreeView), findsOneWidget);
    });
  });

  group('marking', () {
    Future<Message> openTimes(
      WidgetTester tester, {
      Size size = desktop,
    }) async {
      final message = ask();
      await open(tester, size: size);
      await tapOn(tester, find.text('Mark your times'));
      return message;
    }

    testDesktop('by dragging, and saves only then', (tester) async {
      await openTimes(tester);
      expect(
        find.text(
          'Everyone who can see netcode sees your answer, with your name.',
        ),
        findsOneWidget,
      );
      expect(said(tester, '18:00'), 'not free');
      await drag(
        tester,
        cell('18:00'),
        cell('19:00', day: 'Saturday, 9 January'),
      );
      expect(said(tester, '19:00'), 'free');
      expect(said(tester, '19:30'), 'not free');
      await tapOn(tester, find.text('If need be'));
      await drag(tester, cell('19:00'), cell('20:30'));
      // What it would mark is there, so it takes that away.
      await drag(tester, cell('20:30'), cell('20:30'));
      expect(answers(), isEmpty);
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['221110 222000']);
      expect(find.byType(FreeWindow), findsOneWidget);
      expect(find.text('Suits most'), findsOneWidget);
    });

    testDesktop('a whole day or hour with one press', (tester) async {
      await openTimes(tester);
      await tapOn(tester, find.bySemanticsLabel('All of Friday, 8 January'));
      await tapOn(tester, find.bySemanticsLabel('20:00 on every day'));
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['222222 000022']);
    });

    testDesktop('with the keyboard', (tester) async {
      await openTimes(tester);
      Focus.of(tester.element(cell('18:00'))).requestFocus();
      await tester.pump();
      Future<void> press(LogicalKeyboardKey key) => tester.sendKeyEvent(key);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.space);
      await press(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowDown);
      await press(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['020000 022000']);
    });

    testDesktop('nothing at all is an answer too', (tester) async {
      await openTimes(tester);
      await tapOn(tester, find.text("I can't on any day"));
      expect(answers(), ['000000 000000']);
      expect(
        find.text('No time to come is marked as free yet.'),
        findsOneWidget,
      );
    });

    testDesktop('joins what was changed on another device', (tester) async {
      final message = await openTimes(tester);
      await drag(tester, cell('18:00'), cell('18:30'));
      // Nothing says so live yet.
      it.api.answerFree(message.id, 'ann', ['000022', '000002']);
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['220000 000000', '220022 000002']);
      expect(it.api.freeAnswers[message.id]!['ann'], ['220022', '000002']);
    });

    testDesktop('stays when it can not be saved, and is tried again', (
      tester,
    ) async {
      await openTimes(tester);
      await drag(tester, cell('18:00'), cell('18:30'));
      it.api.failure = ApiException.offline;
      await tapOn(tester, find.text('Save'));
      expect(
        find.textContaining(
          'Your times are not saved yet.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      // Also while nobody looks.
      await tapOn(tester, find.byTooltip('Close'));
      it.api.failure = null;
      it.api.log.clear();
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(answers(), ['220000 000000']);
      await tapOn(tester, find.text('Mark your times'));
      expect(said(tester, '18:30'), 'free');
    });

    testDesktop('marks wait in the closed window until they are saved', (
      tester,
    ) async {
      await openTimes(tester);
      await drag(tester, cell('18:00'), cell('18:30'));
      await tapOn(tester, find.byTooltip('Close'));
      await tapOn(tester, find.text('Mark your times'));
      expect(said(tester, '18:30'), 'free');
      expect(answers(), isEmpty);
    });

    testDesktop('can be deleted from the menu of the message', (tester) async {
      final message = ask();
      it.api.answerFree(message.id, 'ann', ['222000', '000000']);
      await open(tester);
      await openMenu(tester);
      await tapOn(tester, find.text('Delete your times'));
      expect(answers(), ['null']);
      expect(find.text('Your times are deleted.'), findsOneWidget);
    });

    testDesktop('in a list, with the arrow keys', (tester) async {
      ask();
      await open(tester);
      await openMenu(tester);
      await tapOn(tester, find.text('Show as a list'));
      expect(find.byType(MarkList), findsOneWidget);
      await tapOn(tester, find.bySemanticsLabel('18:00, free').first);
      Focus.of(tester.element(find.bySemanticsLabel('18:30, not free').first))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['210000 000000']);
    });

    testDesktop('the list comes by itself with a screen reader', (
      tester,
    ) async {
      ask();
      await open(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(
            accessibleNavigation: true,
            disableAnimations: true,
          );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Mark your times'));
      expect(find.byType(MarkList), findsOneWidget);
    });

    testWidgets('on a phone by pressing each half hour', (tester) async {
      await openTimes(tester, size: phone);
      expect(find.byType(TimeButtons), findsOneWidget);
      await tapOn(tester, cell('18:30'));
      await tapOn(tester, find.text('All of it').last);
      await tapOn(tester, cell('20:30', day: 'Saturday, 9 January'));
      await tapOn(tester, find.text('Save'));
      expect(answers(), ['020000 222220']);
    });
  });

  group('everyone', () {
    Future<Message> openAll(
      WidgetTester tester, {
      Size size = desktop,
      Set<String>? held,
    }) async {
      if (held != null) it.api.serverList = [_server(held: held)];
      final message = ask();
      it.api
        ..answerFree(message.id, 'ann', ['022220', '220000'])
        ..answerFree(message.id, 'vee', ['222200', '220000'])
        ..answerFree(message.id, 'tess', ['001100', '000000']);
      await open(tester, size: size);
      await tapOn(tester, find.text('Show everyone'));
      return message;
    }

    testDesktop('the best times, who can, and who has not answered', (
      tester,
    ) async {
      await openAll(tester);
      expect(said(tester, '19:00'), '2 free, 1 if need be');
      expect(said(tester, '20:30'), '0 free');
      expect(find.text('Fri 8 January, 18:30 to 20:00'), findsOneWidget);
      expect(find.text('2 free, Tess from 19:00 if need be'), findsOneWidget);
      expect(find.text('Sat 9 January, 18:00 to 19:00'), findsOneWidget);
      expect(find.text('Friday, 18:30 to 20:00'), findsOneWidget);
      expect(
        find.textContaining('if need be, from 19:00', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('No answer yet from Mako'), findsOneWidget);
      expect(find.text('No time suits all 3'), findsOneWidget);
      expect(find.text('Friday from 18:30 suits 2.'), findsOneWidget);

      await tapOn(tester, find.text('Sat 9 January, 18:00 to 19:00'));
      expect(find.text('Saturday, 18:00 to 19:00'), findsOneWidget);
      await drag(tester, cell('20:00'), cell('19:30'));
      expect(find.text('Friday, 19:30 to 20:30'), findsOneWidget);
    });

    testDesktop('changes live, also when someone leaves', (tester) async {
      final message = await openAll(tester);
      it.live.event(
        'message_updated',
        2000,
        message: it.api.answerFree(message.id, 'mako', ['002200', '000000']),
      );
      await tester.pumpAndSettle();
      expect(said(tester, '19:00'), '3 free, 1 if need be');
      expect(find.textContaining('No answer yet'), findsNothing);
      it.api.memberList = [
        for (final one in it.api.memberList)
          if (one.id != 'mako') one,
      ];
      it.live.event('member_left', 2001);
      await tester.pumpAndSettle();
      expect(said(tester, '19:00'), '2 free, 1 if need be');
    });

    testDesktop('copies the time for a message', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      await openAll(tester);
      await tapOn(tester, find.text('Copy the time'));
      expect(copied, writeMoment(DateTime(2027, 1, 8, 18, 30)));
    });

    testDesktop('leads to an event with all of it filled in', (tester) async {
      it.api.viewerIds['room'] = {'ann', 'tess', 'mako'};
      final message = await openAll(tester);
      await tapOn(tester, find.text('Plan it for Friday, 18:30…'));
      Finder inPlan(Finder one) =>
          find.descendant(of: find.byType(PlanWindow), matching: one);
      expect(inPlan(find.text('Raid')), findsOneWidget);
      expect(inPlan(find.text('18:30')), findsOneWidget);
      expect(inPlan(find.text('20:00')), findsOneWidget);
      expect(
        inPlan(find.text('They are coming, because they said they can')),
        findsOneWidget,
      );
      expect(inPlan(find.byTooltip('Ann')), findsOneWidget);
      expect(inPlan(find.byTooltip('Vee')), findsNothing);
      expect(
        inPlan(find.textContaining("1 of those who can don't see Staff room")),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Back'));
      expect(find.byType(FreeWindow), findsOneWidget);
      await tapOn(tester, find.text('Plan it for Friday, 18:30…'));
      await tapOn(tester, find.text('Plan it'));
      expect(find.byType(FreeWindow), findsNothing);
      final made = it.api.planned.single;
      expect(made.startsAt, DateTime(2027, 1, 8, 18, 30));
      expect(made.endsAt, DateTime(2027, 1, 8, 20));
      expect(it.api.eventsFrom[message.id]!.id, made.id);
    });

    testDesktop('says who can plan it to someone who can not', (tester) async {
      await openAll(tester, held: const {'view_channel', 'send_messages'});
      expect(find.textContaining('Plan it'), findsNothing);
      expect(
        find.text(
          'Only people with the permission to plan events can plan it.',
        ),
        findsOneWidget,
      );
      expect(find.text('Copy the time'), findsOneWidget);
    });

    testDesktop('without an answer asks for the first', (tester) async {
      ask();
      await open(tester);
      await tapOn(tester, find.text('Show everyone'));
      expect(find.text('No answers yet'), findsOneWidget);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(FreeWindow),
          matching: find.text('Mark your times'),
        ),
      );
      expect(find.byType(TimeGrid), findsOneWidget);
    });

    testDesktop('says when the answers can not be loaded', (tester) async {
      ask();
      await open(tester);
      it.api.failure = ApiException.offline;
      await tapOn(tester, find.text('Show everyone'));
      expect(
        find.textContaining('could not be loaded', findRichText: true),
        findsOneWidget,
      );
      it.api.failure = null;
      await tapOn(tester, find.text('Try again'));
      expect(find.text('No answers yet'), findsOneWidget);
    });

    testWidgets('on a phone, with all hours behind a press', (tester) async {
      await openAll(tester, size: phone);
      expect(cell('19:00'), findsNothing);
      await tapOn(tester, find.text('Show all days and hours'));
      expect(said(tester, '19:00'), '2 free, 1 if need be');
      await tapOn(tester, cell('18:00'));
      await tapOn(tester, cell('18:30'));
      expect(find.text('Friday, 18:00 to 19:00'), findsOneWidget);
    });

    testWidgets('has room for large text on a phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openAll(tester, size: phone);
      await tapOn(tester, find.text('Show all days and hours'));
      await tapOn(tester, find.text('Your times'));
      expect(tester.takeException(), isNull);
    });
  });
}
