import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/emoji/emoji_picture.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/polls/poll_view.dart';
import 'package:null9/screens/message_tile.dart';

import 'package:null9/profiles/picture_format.dart';

import '../profiles/drawings.dart';
import '../fake_null9_api.dart';
import '../permissions/open_app.dart';

final _still = writeStill(plain(movingSide, red), side: movingSide);

const _held = {...all, 'pin_messages'};

ServerDetails _server({Set<String> held = _held, bool hasPolls = true}) {
  final server = serverWith(held: held, maxFileBytes: 1000);
  return ServerDetails(
    id: server.id,
    name: server.name,
    seq: server.seq,
    ownerId: 'mako',
    maxFileBytes: server.maxFileBytes,
    permissions: server.permissions,
    roles: server.roles,
    groups: server.groups,
    channels: server.channels,
    hasPins: true,
    hasPolls: hasPolls,
  );
}

const _raid = (
  answers: ['Friday at nine', 'Saturday', 'Sunday'],
  several: false,
  minutes: 24 * 60,
);

void main() {
  late OpenApp opened;
  var seq = 2000;

  setUp(() {
    opened = OpenApp();
    opened.api.serverList = [_server()];
    opened.settings
      ..isTestVersion = true
      ..triesNext = true;
  });

  Message ask({NewPoll poll = _raid, String by = 'tess', String? root}) =>
      opened.api.post(
        'netcode',
        'When do we raid?',
        by: by,
        root: root,
        poll: poll,
      );

  Future<void> hear(WidgetTester tester, Message changed) {
    opened.live.event('message_updated', ++seq, message: changed);
    return tester.pumpAndSettle();
  }

  Finder answer(String text) =>
      find.bySemanticsLabel(RegExp('^$text, \\d+ vote'));
  String said(WidgetTester tester, String text) =>
      tester.getSemantics(answer(text)).label;
  Future<void> press(WidgetTester tester, String text) =>
      tapOn(tester, find.text(text));
  Future<void> openMenu(WidgetTester tester) => tapOn(
    tester,
    find.descendant(
      of: find.byType(MessageTile),
      matching: find.byTooltip('Message options'),
    ),
  );

  group('voting', () {
    testDesktop('the question shows emoji of the server, and hides invites', (
      tester,
    ) async {
      opened.api.putEmoji('raid', _still, by: 'tess');
      opened.api.post(
        'netcode',
        'Who can :raid: at voice.example.org#c0de?',
        by: 'tess',
        poll: (
          answers: ['Me', 'Ask voice.example.org#c0de'],
          several: false,
          minutes: 60,
        ),
      );
      await opened.open(tester);
      expect(
        find.descendant(
          of: find.byType(PollView),
          matching: find.byType(EmojiPicture),
        ),
        findsOneWidget,
      );
      final invite = find.textContaining('#c0de', findRichText: true);
      expect(invite, findsNWidgets(2));
      opened.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        shares: [
          CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      await tester.pumpAndSettle();
      expect(invite, findsNothing);
      expect(answer(r'Ask \(invite hidden\)'), findsOneWidget);
    });

    testDesktop('shows the question, the answers and who sees the votes', (
      tester,
    ) async {
      ask();
      await opened.open(tester);
      expect(find.text('Poll. Choose one'), findsOneWidget);
      expect(find.text('When do we raid?', findRichText: true), findsOneWidget);
      expect(said(tester, 'Sunday'), 'Sunday, 0 votes');
      expect(
        find.textContaining('Everyone can see who chose what.'),
        findsOneWidget,
      );
      expect(find.textContaining('Ends tomorrow, '), findsOneWidget);
      expect(find.text('Nobody voted yet'), findsOneWidget);
      expect(find.textContaining('Update Null9'), findsNothing);
    });

    testDesktop('counts at once, moves a vote and takes it back', (
      tester,
    ) async {
      final message = ask();
      opened.api.castVote(message.id, 'mako', {0});
      await opened.open(tester);
      opened.api.holdVotes = Completer();
      await press(tester, 'Friday at nine');
      expect(
        said(tester, 'Friday at nine'),
        'Friday at nine, 2 votes, your choice',
      );
      expect(find.text('2 people voted'), findsOneWidget);
      opened.api.holdVotes!.complete();
      await tester.pumpAndSettle();
      expect(
        said(tester, 'Friday at nine'),
        'Friday at nine, 2 votes, your choice',
      );

      await press(tester, 'Sunday');
      expect(said(tester, 'Friday at nine'), 'Friday at nine, 1 vote');
      expect(said(tester, 'Sunday'), 'Sunday, 1 vote, your choice');
      await press(tester, 'Sunday');
      expect(said(tester, 'Sunday'), 'Sunday, 0 votes');
      expect(find.text('1 person voted'), findsOneWidget);
      expect(opened.api.log.where((line) => line.startsWith('vote ')), [
        'vote ${message.id} 0',
        'vote ${message.id} 2',
        'vote ${message.id}',
      ]);
    });

    testDesktop('sends only the last of several quick presses', (tester) async {
      final message = ask();
      await opened.open(tester);
      final hold = opened.api.holdVotes = Completer();
      await press(tester, 'Friday at nine');
      await press(tester, 'Saturday');
      await press(tester, 'Sunday');
      expect(said(tester, 'Sunday'), 'Sunday, 1 vote, your choice');
      hold.complete();
      await tester.pumpAndSettle();
      expect(said(tester, 'Sunday'), 'Sunday, 1 vote, your choice');
      expect(said(tester, 'Friday at nine'), 'Friday at nine, 0 votes');
      expect(opened.api.log.where((line) => line.startsWith('vote ')), [
        'vote ${message.id} 0',
        'vote ${message.id} 2',
      ]);
    });

    testDesktop('goes back when the server refuses', (tester) async {
      ask();
      await opened.open(tester);
      opened.api.failure = const ApiException(
        ApiProblem.forbidden,
        "You can't vote during a timeout.",
      );
      await press(tester, 'Sunday');
      expect(said(tester, 'Sunday'), 'Sunday, 0 votes');
      expect(find.text("You can't vote during a timeout."), findsOneWidget);
    });

    testDesktop('lets people choose several where the poll does', (
      tester,
    ) async {
      final message = ask(
        poll: (answers: ['Tea', 'Coffee'], several: true, minutes: 60),
      );
      await opened.open(tester);
      expect(find.text('Poll. Choose one or more'), findsOneWidget);
      await press(tester, 'Tea');
      await press(tester, 'Coffee');
      expect(said(tester, 'Tea'), 'Tea, 1 vote, your choice');
      expect(said(tester, 'Coffee'), 'Coffee, 1 vote, your choice');
      expect(find.text('1 person voted'), findsOneWidget);
      expect(opened.api.log.last, 'vote ${message.id} 0 1');
    });

    testDesktop('shows the votes of others live, and marks nothing unread', (
      tester,
    ) async {
      final message = ask();
      await opened.open(tester);
      await hear(tester, opened.api.castVote(message.id, 'vee', {1}));
      expect(said(tester, 'Saturday'), 'Saturday, 1 vote');
      expect(opened.session.channelHere('netcode')!.unread, 0);
    });

    testDesktop('works with the keyboard', (tester) async {
      ask();
      await opened.open(tester);
      Focus.of(tester.element(find.text('Saturday'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(said(tester, 'Saturday'), 'Saturday, 1 vote, your choice');
    });

    testDesktop('lists who chose what', (tester) async {
      final message = ask();
      opened.api
        ..castVote(message.id, 'mako', {0})
        ..castVote(message.id, 'ann', {0})
        ..castVote(message.id, 'vee', {2});
      await opened.open(tester);
      await tapOn(tester, find.text('3 people voted'));
      Finder inWindow(String text) => find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(text),
      );
      expect(inWindow('Friday at nine, 2 votes'), findsOneWidget);
      expect(inWindow('Mako, you'), findsOneWidget);
      expect(inWindow('Vee'), findsOneWidget);
      expect(inWindow('Saturday, 0 votes'), findsOneWidget);
    });
  });

  group('the end', () {
    testDesktop('names what won, and takes no more votes', (tester) async {
      final message = ask();
      opened.api
        ..castVote(message.id, 'mako', {0})
        ..castVote(message.id, 'vee', {1})
        ..closePoll(message.id, at: DateTime(2025, 12, 28, 14));
      await opened.open(tester);
      expect(find.text('Poll. It has ended'), findsOneWidget);
      expect(find.text('Most votes'), findsNWidgets(2));
      expect(said(tester, 'Saturday'), 'Saturday, 1 vote, most votes');
      expect(find.textContaining('Ended on 28 December 2025.'), findsOneWidget);
      // Nothing looks as if it could be pressed.
      expect(find.byIcon(Icons.circle_outlined), findsNothing);
      expect(find.byIcon(Icons.check_circle_outline), findsNothing);
      await press(tester, 'Sunday');
      expect(opened.api.log.where((line) => line.startsWith('vote ')), isEmpty);
    });

    testDesktop('keeps the tick at what the person chose', (tester) async {
      final message = ask();
      opened.api
        ..castVote(message.id, 'ann', {1})
        ..closePoll(message.id);
      await opened.open(tester);
      expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
      expect(find.byIcon(Icons.circle_outlined), findsNothing);
    });

    testWidgets('leaves room for the answer on a phone', (tester) async {
      final message = ask();
      opened.api
        ..castVote(message.id, 'mako', {0})
        ..closePoll(message.id);
      await opened.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      expect(
        tester.getTopLeft(find.text('Most votes')).dy,
        greaterThanOrEqualTo(
          tester.getBottomLeft(find.text('Friday at nine')).dy,
        ),
      );
    });

    testDesktop('comes by itself when the time is over', (tester) async {
      // Midnight is always in between.
      const day = 24 * 60;
      ask(poll: (answers: ['Tea', 'Coffee'], several: false, minutes: day));
      await opened.open(tester);
      await tester.pump(const Duration(minutes: day + 1));
      await tester.pumpAndSettle();
      expect(find.text('Poll. It has ended'), findsOneWidget);
      expect(find.text('Most votes'), findsNothing);
    });

    testDesktop('can come early for whoever made it, who is asked first', (
      tester,
    ) async {
      final message = ask(by: 'ann');
      await opened.open(tester);
      await openMenu(tester);
      expect(find.text('Edit'), findsNothing);
      await tapOn(tester, find.text('End the poll'));
      expect(opened.api.log, isNot(contains('end poll ${message.id}')));
      await tapOn(tester, find.text('Keep it open'));
      expect(find.text('Poll. Choose one'), findsOneWidget);
      await openMenu(tester);
      await tapOn(tester, find.text('End the poll'));
      await tapOn(tester, find.widgetWithText(FilledButton, 'End it now'));
      expect(opened.api.log, contains('end poll ${message.id}'));
      expect(find.text('Poll. It has ended'), findsOneWidget);
      expect(find.textContaining('Ended today, '), findsOneWidget);
      await openMenu(tester);
      expect(find.text('End the poll'), findsNothing);
    });

    testDesktop('is not up to others', (tester) async {
      ask();
      await opened.open(tester);
      await openMenu(tester);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('End the poll'), findsNothing);
    });
  });

  group('making one', () {
    Finder field(String label) => find.descendant(
      of: find.bySemanticsLabel(label),
      matching: find.byType(EditableText),
    );
    final send = find.widgetWithText(FilledButton, 'Send the poll');
    bool canSend(WidgetTester tester) =>
        tester.widget<FilledButton>(send).onPressed != null;

    Future<void> openWindow(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Add files or a poll'));
      await tapOn(tester, find.text('Make a poll'));
    }

    Future<void> write(WidgetTester tester, String label, String text) async {
      await tester.enterText(field(label), text);
      await tester.pumpAndSettle();
    }

    testDesktop('sends a question with its answers', (tester) async {
      opened.api.memberList = const [
        ...people,
        Member(id: benId, username: 'ben', displayName: 'Ben'),
      ];
      await opened.open(tester);
      await openWindow(tester);
      expect(
        find.textContaining('Everyone who can read this channel sees who'),
        findsOneWidget,
      );
      expect(canSend(tester), isFalse);
      for (final label in ['Your question', 'Answer 1', 'Answer 2']) {
        expect(
          tester.getSemantics(field(label)),
          isSemantics(label: label, isTextField: true),
        );
      }
      await write(tester, 'Your question', 'Tea or coffee, @ben?');
      await write(tester, 'Answer 1', 'Tea');
      expect(canSend(tester), isFalse);
      await write(tester, 'Answer 2', ' Tea ');
      expect(canSend(tester), isFalse);
      expect(find.text('Two answers are the same.'), findsOneWidget);
      await write(tester, 'Answer 2', 'Coffee');
      await tapOn(tester, find.text('People can choose several'));
      await tapOn(tester, find.textContaining('After 1 day, tomorrow at '));
      await tapOn(tester, find.textContaining('After 7 days, on ').last);
      await tapOn(tester, send);

      expect(find.text('Make a poll'), findsNothing);
      final sent = opened.api.posted.single;
      expect(sent.poll!.question, 'Tea or coffee, <@$benId>?');
      expect(
        [for (final one in sent.poll!.answers) one.text],
        ['Tea', 'Coffee'],
      );
      expect(sent.poll!.several, isTrue);
      expect(sent.poll!.endsAt.difference(DateTime.now()).inHours, 167);
      expect(find.byType(PollView), findsOneWidget);
      expect(
        find.text('Tea or coffee, @Ben?', findRichText: true),
        findsOneWidget,
      );
    });

    testDesktop('goes on with Enter, up to ten answers', (tester) async {
      await opened.open(tester);
      await openWindow(tester);
      await write(tester, 'Your question', 'Which?');
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      for (var at = 1; at <= 10; at++) {
        expect(
          tester.widget<EditableText>(field('Answer $at')).focusNode.hasFocus,
          isTrue,
          reason: '$at',
        );
        await write(tester, 'Answer $at', '$at');
        await tester.testTextInput.receiveAction(TextInputAction.next);
        await tester.pumpAndSettle();
      }
      expect(find.bySemanticsLabel('Answer 11'), findsNothing);
      expect(find.text('Add an answer'), findsNothing);
      await tapOn(tester, find.byTooltip('Remove answer 1'));
      expect(
        tester.widget<EditableText>(field('Answer 1')).controller.text,
        '2',
      );
      await tapOn(tester, send);
      expect(opened.api.posted.single.poll!.answers, hasLength(9));
    });

    testDesktop('keeps what was typed until it is sent or thrown away', (
      tester,
    ) async {
      await opened.open(tester);
      await openWindow(tester);
      await write(tester, 'Your question', 'Which?');
      await write(tester, 'Answer 1', 'This');
      await write(tester, 'Answer 2', 'That');
      await tapOn(tester, find.byTooltip('Close'));
      await openWindow(tester);
      expect(find.text('Which?'), findsOneWidget);

      opened.api.failure = const ApiException(
        ApiProblem.offline,
        'The server did not answer.',
      );
      await tapOn(tester, send);
      expect(find.text('The server did not answer.'), findsOneWidget);
      expect(find.text('That'), findsOneWidget);

      opened.api.failure = null;
      await tapOn(tester, find.text('Cancel'));
      await openWindow(tester);
      expect(find.text('Which?'), findsNothing);
      expect(opened.api.posted, isEmpty);
    });

    testDesktop('does not send a poll twice when the answer got lost', (
      tester,
    ) async {
      await opened.open(tester);
      await openWindow(tester);
      await write(tester, 'Your question', 'Which?');
      await write(tester, 'Answer 1', 'This');
      await write(tester, 'Answer 2', 'That');
      opened.api.losesNextAnswer = true;
      await tapOn(tester, send);
      expect(send, findsOneWidget);
      await tapOn(tester, send);
      expect(send, findsNothing);
      expect(opened.api.posted, hasLength(1));
    });

    testWidgets('leaves the buttons of a call in reach on a phone', (
      tester,
    ) async {
      await opened.open(tester, size: phone);
      await opened.session.joinCall(opened.session.channelHere('room')!);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('netcode'));
      await openWindow(tester);
      Finder ofCall(String label) => find.bySemanticsLabel(label).hitTestable();
      expect(ofCall('Mute'), findsOneWidget);
      expect(ofCall('Leave call'), findsOneWidget);

      // Also while someone types.
      tester.view.viewInsets = const FakeViewPadding(bottom: 336);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(ofCall('Mute'), findsOneWidget);
      expect(field('Answer 1').hitTestable(), findsOneWidget);
      await write(tester, 'Your question', 'Tea?');
      await tapOn(tester, ofCall('Leave call'));
      expect(opened.calls.leaveCount, 1);
      expect(find.text('Make a poll'), findsOneWidget);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();

      // The arrow keeps what was typed.
      await tapOn(tester, find.byTooltip('Back').hitTestable());
      expect(find.text('Make a poll'), findsNothing);
      await openWindow(tester);
      expect(find.text('Tea?'), findsOneWidget);
      await write(tester, 'Answer 1', 'Yes');
      await write(tester, 'Answer 2', 'No');
      await tapOn(tester, send);
      expect(opened.api.posted.single.poll!.question, 'Tea?');
    });

    testDesktop('works in a thread', (tester) async {
      final root = opened.api.post('netcode', 'Plans', by: 'tess');
      await opened.open(tester);
      opened.session.openThread(root);
      await tester.pumpAndSettle();
      await tapOn(tester, find.byTooltip('Add files or a poll').last);
      await tapOn(tester, find.text('Make a poll'));
      await write(tester, 'Your question', 'Which?');
      await write(tester, 'Answer 1', 'This');
      await write(tester, 'Answer 2', 'That');
      await tapOn(tester, send);
      expect(opened.api.posted.last.threadRootId, root.id);
      expect(find.byType(PollView), findsOneWidget);
    });

    testWidgets('fills a phone', (tester) async {
      await opened.open(tester, size: phone);
      await tapOn(tester, find.text('netcode'));
      await openWindow(tester);
      expect(tester.getSize(find.byType(Dialog)).width, phone.width);
      await write(tester, 'Your question', 'Which?');
      await write(tester, 'Answer 1', 'This');
      await write(tester, 'Answer 2', 'That');
      await tapOn(tester, send);
      expect(find.byType(PollView), findsOneWidget);
    });
  });

  group('elsewhere', () {
    testDesktop('nothing shows of polls while the switch is off', (
      tester,
    ) async {
      ask(by: 'ann');
      opened.settings.triesNext = false;
      await opened.open(tester);
      expect(find.byType(PollView), findsNothing);
      expect(
        find.textContaining('Update Null9 to vote', findRichText: true),
        findsOneWidget,
      );
      expect(find.byTooltip('Add files'), findsOneWidget);
      await openMenu(tester);
      expect(find.text('End the poll'), findsNothing);
      // The server would refuse it.
      expect(find.text('Edit'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);

      opened.settings.triesNext = true;
      await tester.pumpAndSettle();
      expect(find.byType(PollView), findsOneWidget);
      expect(find.byTooltip('Add files or a poll'), findsOneWidget);
    });

    testDesktop('an older server gets no polls', (tester) async {
      opened.api.serverList = [_server(hasPolls: false)];
      await opened.open(tester);
      expect(find.byTooltip('Add files or a poll'), findsNothing);
      expect(find.byTooltip('Add files'), findsOneWidget);
    });

    testDesktop('someone who may not share files can still make one', (
      tester,
    ) async {
      opened.api.serverList = [
        _server(held: const {'view_channel', 'send_messages'}),
      ];
      await opened.open(tester);
      await tapOn(tester, find.byTooltip('Make a poll'));
      expect(find.text('Send the poll'), findsOneWidget);
    });

    testDesktop('the list of pins has only the question', (tester) async {
      final message = ask();
      opened.api.setPinned(message.id, 'mako', isPinned: true);
      await opened.open(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.byType(PollView), findsOneWidget);
      expect(
        find.text('When do we raid?', findRichText: true),
        findsNWidgets(2),
      );
      expect(
        find.textContaining('Update Null9', findRichText: true),
        findsNothing,
      );
    });

    testDesktop('copies the question and the answers', (tester) async {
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
      ask();
      await opened.open(tester);
      await openMenu(tester);
      await tapOn(tester, find.text('Copy text'));
      expect(
        copied,
        'When do we raid?\n- Friday at nine\n- Saturday\n- Sunday',
      );
    });

    testDesktop('the command line shows and makes them too', (tester) async {
      ask();
      opened.settings.interface = commandLineInterface.id;
      await opened.open(tester);
      expect(find.byType(PollView), findsOneWidget);
      await press(tester, 'Sunday');
      expect(said(tester, 'Sunday'), 'Sunday, 1 vote, your choice');
      await tapOn(tester, find.byTooltip('Add files or a poll'));
      await tapOn(tester, find.text('Make a poll'));
      expect(find.text('Send the poll'), findsOneWidget);
    });
  });
}
