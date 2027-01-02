import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/events/events_view.dart';
import 'package:null9/events/planned_event.dart';
import 'package:null9/game_votes/game_vote.dart';
import 'package:null9/game_votes/vote_view.dart';
import 'package:null9/game_votes/vote_window.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/message_tile.dart';

import '../fake_null9_api.dart';
import '../permissions/open_app.dart';

const _held = {...all, 'make_events', 'pin_messages'};

/// A Wednesday.
final _now = DateTime(2026, 12, 30, 15);
final _friday = DateTime(2027, 1, 1, 20);
final _saturday = DateTime(2027, 1, 2, 20);
final _end = DateTime(2026, 12, 31, 18);

void main() {
  late OpenApp it;
  var seq = 2000;

  setUp(() {
    it = OpenApp();
    it.api.serverList = [
      serverWith(
        held: _held,
        ownerId: 'mako',
        hasEvents: true,
        hasGameVotes: true,
        hasPins: true,
      ),
    ];
    it.settings
      ..isTestVersion = true
      ..triesNext = true
      ..triesLater = true;
  });

  Message ask({
    List<String> games = const ['Valheim', 'Rust'],
    List<DateTime>? times,
    String by = 'mako',
  }) => it.api.post(
    'netcode',
    '',
    by: by,
    gameVote: NewGameVote(
      games: games,
      times: times ?? [_friday, _saturday],
      channelId: 'room',
      endsAt: _end,
    ),
  );

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    await it.open(tester, size: size);
    it.session.events.now = () => _now;
    await it.session.events.load('s1');
    if (size == phone) await tapOn(tester, find.text('netcode'));
    await tester.pumpAndSettle();
  }

  Future<void> hear(
    WidgetTester tester,
    Message message,
    void Function(FakeGameVote vote) change,
  ) async {
    it.live.event(
      'message_updated',
      ++seq,
      message: it.api.changeGameVote(message.id, change),
    );
    await tester.pumpAndSettle();
  }

  Finder shown(String text) => find.descendant(
    of: find.byType(GameVoteView),
    matching: find.text(text, findRichText: true),
  );
  Finder option(String text) =>
      find.bySemanticsLabel(RegExp('^$text, \\d+ vote'));
  String said(WidgetTester tester, String text) =>
      tester.getSemantics(option(text)).label;
  Future<void> press(WidgetTester tester, String text) =>
      tapOn(tester, shown(text));
  Future<void> openMenu(WidgetTester tester) => tapOn(
    tester,
    find.descendant(
      of: find.byType(MessageTile),
      matching: find.byTooltip('Message options'),
    ),
  );
  List<String> logged(String start) => [
    for (final line in it.api.log)
      if (line.startsWith(start)) line,
  ];

  group('voting', () {
    testDesktop('shows the games, the times and the end', (tester) async {
      ask();
      await open(tester);
      expect(
        shown('Game night vote. Choose all that suit you'),
        findsOneWidget,
      );
      expect(shown('What do we play, and when?'), findsOneWidget);
      expect(said(tester, 'Valheim'), 'Valheim, 0 votes');
      expect(
        said(tester, 'Sat, 2 January, 20:00'),
        'Sat, 2 January, 20:00, 0 votes',
      );
      expect(
        shown('Ends tomorrow, 18:00. Everyone can see who chose what.'),
        findsOneWidget,
      );
      expect(shown('Nobody voted yet'), findsOneWidget);
      expect(find.textContaining('Update Null9'), findsNothing);
    });

    testDesktop('is a text without the switch', (tester) async {
      it.settings.triesLater = false;
      ask();
      await open(tester);
      expect(find.byType(GameVoteView), findsNothing);
      expect(
        find.textContaining('Update Null9', findRichText: true),
        findsOneWidget,
      );
    });

    testDesktop('a known game leaves only the times, as its title', (
      tester,
    ) async {
      ask(games: ['Valheim']);
      await open(tester);
      expect(shown('Valheim'), findsOneWidget);
      expect(option('Valheim'), findsNothing);
      expect(shown('Games'), findsNothing);
      expect(option('Fri, 1 January, 20:00'), findsOneWidget);
    });

    testDesktop('a known time stands below the question', (tester) async {
      ask(times: [_friday]);
      await open(tester);
      expect(shown('What do we play?'), findsOneWidget);
      expect(shown('Fri, 1 January, 20:00'), findsOneWidget);
      expect(option('Fri, 1 January, 20:00'), findsNothing);
      expect(shown('Times'), findsNothing);
    });

    testDesktop('a press chooses, and another takes it back', (tester) async {
      final message = ask();
      it.api.castGameVote(message.id, 'tess', (games: {0}, times: {1}));
      await open(tester);
      it.api.holdVotes = Completer();
      await press(tester, 'Valheim');
      expect(said(tester, 'Valheim'), 'Valheim, 2 votes, your choice');
      expect(shown('2 people voted'), findsOneWidget);
      await press(tester, 'Rust');
      await press(tester, 'Fri, 1 January, 20:00');
      it.api.holdVotes!.complete();
      await tester.pumpAndSettle();
      expect(said(tester, 'Rust'), 'Rust, 1 vote, your choice');
      await press(tester, 'Valheim');
      expect(said(tester, 'Valheim'), 'Valheim, 1 vote');
      expect(logged('game vote '), [
        'game vote ${message.id} games 0 times ',
        'game vote ${message.id} games 0,1 times 0',
        'game vote ${message.id} games 1 times 0',
      ]);
    });

    testDesktop('goes back when the server refuses', (tester) async {
      ask();
      await open(tester);
      it.api.failure = const ApiException(
        ApiProblem.forbidden,
        'This server is read-only now.',
      );
      await press(tester, 'Rust');
      expect(said(tester, 'Rust'), 'Rust, 0 votes');
      expect(find.text('This server is read-only now.'), findsOneWidget);
    });

    testDesktop('a timeout says until when, and nothing can be pressed', (
      tester,
    ) async {
      ask();
      it.api.serverList = [
        serverWith(
          held: _held,
          ownerId: 'mako',
          hasEvents: true,
          hasGameVotes: true,
          timedOutUntil: DateTime(2099, 1, 1, 15, 10),
        ),
      ];
      await open(tester);
      expect(shown('Game night vote'), findsOneWidget);
      expect(
        shown('You can vote again on Thu, 1 January, 15:10.'),
        findsOneWidget,
      );
      await press(tester, 'Rust');
      expect(logged('game vote '), isEmpty);
    });

    testDesktop('someone new reads from when on they can vote', (tester) async {
      ask();
      it.api.serverList = [
        serverWith(
          held: _held,
          ownerId: 'mako',
          hasEvents: true,
          hasGameVotes: true,
          writesAt: DateTime(2099, 1, 1, 15, 10),
        ),
      ];
      await open(tester);
      expect(shown('You can vote on Thu, 1 January, 15:10.'), findsOneWidget);
      await press(tester, 'Rust');
      expect(logged('game vote '), isEmpty);
    });

    testDesktop('shows who chose what', (tester) async {
      final message = ask();
      it.api
        ..castGameVote(message.id, 'tess', (games: {0}, times: {1}))
        ..castGameVote(message.id, 'ann', (games: {0}, times: {}));
      await open(tester);
      await press(tester, '2 people voted');
      expect(find.text('Who chose what'), findsOneWidget);
      expect(find.text('Valheim, 2 votes'), findsOneWidget);
      expect(find.text('Tess, you'), findsOneWidget);
      expect(find.text('Sat, 2 January, 20:00, 1 vote'), findsOneWidget);
    });

    testDesktop('hides invites in names while someone can see the screen', (
      tester,
    ) async {
      ask(games: ['Join voice.example.org#c0de', 'Rust']);
      await open(tester);
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        shares: [
          CallShare(id: '1', name: 'Ann', isMine: true, isEncrypted: true),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('#c0de', findRichText: true), findsNothing);
    });

    testWidgets('fits a phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      ask();
      await open(tester, size: phone);
      expect(shown('What do we play, and when?'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('the menu of the message', () {
    testDesktop('ends the vote, for whoever made it', (tester) async {
      final message = ask(by: 'ann');
      await open(tester);
      await openMenu(tester);
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Save as a short command'), findsNothing);
      await tapOn(tester, find.text('End the vote'));
      expect(find.text('End this vote now?'), findsOneWidget);
      await tapOn(tester, find.text('End it now'));
      expect(logged('end game vote '), ['end game vote ${message.id}']);
      expect(shown('The votes are being counted.'), findsOneWidget);
      await openMenu(tester);
      expect(find.text('End the vote'), findsNothing);
    });

    testDesktop('does not, for others', (tester) async {
      ask();
      await open(tester);
      await openMenu(tester);
      expect(find.text('End the vote'), findsNothing);
    });

    testDesktop('copies the question with everything to choose', (
      tester,
    ) async {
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
      await open(tester);
      await openMenu(tester);
      await tapOn(tester, find.text('Copy text'));
      expect(
        copied,
        'Game night vote: Valheim, Rust\n'
        '- Fri, 1 January, 20:00\n'
        '- Sat, 2 January, 20:00',
      );
    });
  });

  group('the result', () {
    void win(FakeGameVote vote) => vote
      ..state = VoteState.won
      ..game = 0
      ..time = 1
      ..eventId = 'e1';
    PlannedEvent event({bool isCalledOff = false, DateTime? start}) =>
        PlannedEvent(
          id: 'e1',
          channelId: 'room',
          title: 'Valheim',
          startsAt: start ?? _saturday,
          madeBy: 'mako',
          isCalledOff: isCalledOff,
          calledOffBy: isCalledOff ? 'mako' : null,
        );

    testDesktop('is the event, and the person can say that they come', (
      tester,
    ) async {
      final message = ask();
      it.api.castGameVote(message.id, 'tess', (games: {0}, times: {1}));
      it.api.planned = [event()];
      await open(tester);
      await hear(tester, message, win);
      expect(shown('Game night vote. It has ended'), findsOneWidget);
      expect(shown('Valheim'), findsOneWidget);
      expect(shown('Sat, 2 January, 20:00, in'), findsOneWidget);
      expect(shown('Staff room'), findsOneWidget);
      expect(option('Rust'), findsNothing);
      await press(tester, "I'm coming");
      expect(logged('coming '), ['coming e1 true']);
      expect(shown("You're coming"), findsOneWidget);
      await press(tester, 'Show the votes');
      expect(find.text('Who chose what'), findsOneWidget);
    });

    testDesktop('follows the event when that changes', (tester) async {
      final message = ask();
      it.api.planned = [event(start: DateTime(2027, 1, 3, 19))];
      await open(tester);
      await hear(tester, message, win);
      expect(shown('Sun, 3 January, 19:00, in'), findsOneWidget);
      it.api.planned = [event(isCalledOff: true)];
      await it.session.events.load('s1');
      await tester.pumpAndSettle();
      expect(shown('Mako called it off'), findsOneWidget);
      expect(shown("I'm coming"), findsNothing);
    });

    testDesktop('leaves out a hidden channel and its event', (tester) async {
      final message = ask();
      await open(tester);
      await hear(tester, message, (vote) {
        win(vote);
        vote.channelId = vote.eventId = null;
      });
      expect(shown('Valheim'), findsOneWidget);
      expect(shown('Sat, 2 January, 20:00'), findsOneWidget);
      expect(shown("I'm coming"), findsNothing);
      expect(shown('Staff room'), findsNothing);
    });

    for (final (why, reason, game, words) in [
      (
        'nobody voted',
        NoEventReason.noVotes,
        null,
        'Nobody voted, so there is no event.',
      ),
      (
        'nobody decided',
        NoEventReason.tooLate,
        null,
        'Nobody decided the tie in time, so there is no event.',
      ),
      (
        'it was counted too late',
        NoEventReason.tooLate,
        0,
        'Valheim on Sat, 2 January, 20:00 won, but that time had passed when '
            'the votes were counted.',
      ),
      (
        'it could not be planned',
        NoEventReason.cannotPlan,
        0,
        'Valheim on Sat, 2 January, 20:00 won, but the event could not be '
            'planned.',
      ),
    ]) {
      testDesktop('says that there is no event, because $why', (tester) async {
        final message = ask();
        await open(tester);
        await hear(
          tester,
          message,
          (vote) => vote
            ..state = VoteState.noEvent
            ..reason = reason
            ..game = game
            ..time = game == null ? null : 1,
        );
        expect(shown('No game night yet'), findsOneWidget);
        expect(shown(words), findsOneWidget);
      });
    }

    testDesktop('says that nobody chose a time', (tester) async {
      final message = ask();
      it.api.castGameVote(message.id, 'tess', (games: {0}, times: {}));
      await open(tester);
      await hear(
        tester,
        message,
        (vote) => vote
          ..state = VoteState.noEvent
          ..reason = NoEventReason.noVotes,
      );
      expect(
        shown('Nobody chose a time, so there is no event.'),
        findsOneWidget,
      );
      expect(shown('Show the votes'), findsOneWidget);
    });
  });

  group('a tie', () {
    void Function(FakeGameVote) tie(List<int> games, List<int> times) =>
        (vote) => vote
          ..state = VoteState.tie
          ..tie = VoteTie(games: games, times: times, until: _friday);

    Message votedBy(String maker) {
      final message = ask(by: maker);
      it.api
        ..castGameVote(message.id, 'tess', (games: {0, 1}, times: {1, 0}))
        ..castGameVote(message.id, 'vee', (games: {0, 1}, times: {1}));
      return message;
    }

    testDesktop('one press decides it, for whoever made the vote', (
      tester,
    ) async {
      final message = votedBy('ann');
      await open(tester);
      await hear(tester, message, tie([0, 1], [1]));
      expect(shown('You decide'), findsOneWidget);
      expect(shown('Two games have 2 votes. Which one?'), findsOneWidget);
      expect(
        find.textContaining(
          'The time is Sat, 2 January, 20:00. Without a choice by Fri, '
          '1 January, 20:00, there is no event.',
        ),
        findsOneWidget,
      );
      await press(tester, 'Rust');
      expect(logged('decide '), ['decide ${message.id} game 1 time null']);
      expect(shown('Rust'), findsOneWidget);
      expect(shown('You decide'), findsNothing);
    });

    testDesktop('of games and times asks for both', (tester) async {
      final message = votedBy('ann');
      await open(tester);
      await hear(tester, message, tie([0, 1], [0, 1]));
      expect(isEnabled(tester, 'Plan it'), isFalse);
      await press(tester, 'Rust');
      expect(isEnabled(tester, 'Plan it'), isFalse);
      await press(tester, 'Fri, 1 January, 20:00');
      expect(logged('decide '), isEmpty);
      await press(tester, 'Plan it');
      expect(logged('decide '), ['decide ${message.id} game 1 time 0']);
    });

    testDesktop('says why it could not be decided', (tester) async {
      final message = votedBy('ann');
      await open(tester);
      await hear(tester, message, tie([0, 1], [1]));
      it.api.failure = const ApiException(
        ApiProblem.forbidden,
        'You may not plan events.',
      );
      await press(tester, 'Rust');
      expect(find.text('You may not plan events.'), findsOneWidget);
      expect(shown('You decide'), findsOneWidget);
    });

    testDesktop('others read who decides between what', (tester) async {
      final message = votedBy('mako');
      await open(tester);
      await hear(tester, message, tie([0, 1], [1]));
      expect(shown('Mako decides'), findsOneWidget);
      expect(
        shown(
          'Valheim and Rust have 2 votes each. The time is Sat, 2 January, '
          '20:00. Without a choice by Fri, 1 January, 20:00, there is no event.',
        ),
        findsOneWidget,
      );
      expect(shown('Show the votes'), findsOneWidget);
    });
  });

  group('in lists', () {
    testDesktop('a pin names the games, and takes no votes', (tester) async {
      final message = ask();
      it.api.pinned.add((messageId: message.id, by: 'mako'));
      await open(tester);
      await tapOn(tester, find.byTooltip('Kept here'));
      expect(find.byType(GameVoteName), findsOneWidget);
      expect(option('Valheim'), findsOneWidget);
    });
  });

  testDesktop('a notification about the result leads to the vote', (
    tester,
  ) async {
    final message = ask();
    await open(tester);
    await tapOn(tester, find.text('roadmap'));
    expect(find.byType(GameVoteView), findsNothing);
    it.live.push({
      'type': 'game_vote_notice',
      'id': 'n1',
      'server_id': 's1',
      'server_name': 'nullHybrid',
      'message_id': message.id,
      'channel_id': 'netcode',
      'channel_name': 'netcode',
      'kind': 'tie',
      'decide_by': '2099-01-01T12:00:00Z',
    });
    await tester.pumpAndSettle();
    it.notices.click(it.notices.visible.keys.single);
    await tester.pumpAndSettle();
    expect(find.byType(GameVoteView), findsOneWidget);
  });

  // The rest is in the window that makes one.
  group('the window', () {
    Finder inWindow(Finder one) =>
        find.descendant(of: find.byType(VoteWindow), matching: one);
    Future<void> start(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Add something'));
      await tapOn(tester, find.text('Plan a game night'));
    }

    Future<void> write(WidgetTester tester, int at, String game) async {
      await tester.enterText(inWindow(find.byType(EditableText)).at(at), game);
      await tester.pumpAndSettle();
    }

    /// Takes the day and the time that the app offers.
    Future<void> addTime(WidgetTester tester) async {
      await tapOn(tester, find.text('Add a time'));
      await tapOn(tester, find.text('OK'));
      await tapOn(tester, find.text('OK'));
    }

    testDesktop('starts a vote in the channel', (tester) async {
      await open(tester);
      await start(tester);
      expect(isEnabled(tester, 'Start the vote'), isFalse);
      await write(tester, 0, 'Valheim');
      await write(tester, 1, ' Rust ');
      await addTime(tester);
      expect(inWindow(find.text('Tomorrow, 20:00')), findsOneWidget);
      expect(inWindow(find.text('Tomorrow at 18:00')), findsOneWidget);
      await addTime(tester);
      expect(inWindow(find.text('Fri, 1 January, 20:00')), findsOneWidget);
      await tapOn(tester, find.text('Start the vote'));
      expect(find.byType(VoteWindow), findsNothing);
      final sent = it.api.votesOnGames.values.single.asked;
      expect(sent.games, ['Valheim', 'Rust']);
      expect(sent.times, [DateTime(2026, 12, 31, 20), _friday]);
      expect(sent.channelId, 'room');
      expect(sent.endsAt, _end);
      expect(find.byType(GameVoteView), findsOneWidget);
      await start(tester);
      expect(inWindow(find.text('Valheim')), findsNothing);
    });

    testDesktop('keeps what was typed until it is thrown away', (tester) async {
      await open(tester);
      await start(tester);
      await write(tester, 0, 'Valheim');
      await tapOn(tester, inWindow(find.byTooltip('Close')));
      await start(tester);
      expect(inWindow(find.text('Valheim')), findsOneWidget);
      await tapOn(tester, find.text('Cancel'));
      await start(tester);
      expect(inWindow(find.text('Valheim')), findsNothing);
    });

    testDesktop('sends the same vote again under the same number', (
      tester,
    ) async {
      await open(tester);
      await start(tester);
      await write(tester, 0, 'Valheim');
      await write(tester, 1, 'Rust');
      await addTime(tester);
      it.api.losesNextAnswer = true;
      await tapOn(tester, find.text('Start the vote'));
      expect(inWindow(find.textContaining('No answer.')), findsOneWidget);
      await tapOn(tester, find.text('Start the vote'));
      expect(find.byType(VoteWindow), findsNothing);
      expect(it.api.votesOnGames, hasLength(1));
    });

    testDesktop('says when a new time is before the chosen end', (
      tester,
    ) async {
      await open(tester);
      await start(tester);
      await write(tester, 0, 'Valheim');
      await addTime(tester);
      await addTime(tester);
      await tapOn(
        tester,
        inWindow(find.byType(DropdownButtonFormField<DateTime>)),
      );
      await tapOn(tester, find.text('Tomorrow at 19:00').last);
      expect(isEnabled(tester, 'Start the vote'), isTrue);
      // The first time goes, and comes back earlier.
      it.session.gameVoteDraft.times = [
        DateTime(2026, 12, 31, 18, 30),
        _friday,
      ];
      await write(tester, 0, 'Rust');
      expect(
        inWindow(
          find.textContaining(
            'The vote has to end before the first time: tomorrow, 18:30.',
            findRichText: true,
          ),
        ),
        findsOneWidget,
      );
      expect(isEnabled(tester, 'Start the vote'), isFalse);
    });

    testDesktop('takes up to 10 games and removes them', (tester) async {
      await open(tester);
      await start(tester);
      for (var at = 2; at < 10; at++) {
        await tapOn(tester, find.text('Add a game'));
      }
      expect(find.text('Add a game'), findsNothing);
      await tapOn(tester, inWindow(find.byTooltip('Remove game 10')));
      expect(find.text('Add a game'), findsOneWidget);
    });

    testWidgets('has two steps on a phone', (tester) async {
      await open(tester, size: phone);
      await start(tester);
      await write(tester, 0, 'Valheim');
      await write(tester, 1, 'Rust');
      expect(isEnabled(tester, 'Next'), isFalse);
      await addTime(tester);
      expect(find.text('Voice channel'), findsNothing);
      tester.testTextInput.hide();
      await tapOn(tester, find.text('Next'));
      expect(find.text('Voice channel'), findsOneWidget);
      await tapOn(tester, button('Back'));
      expect(inWindow(find.text('Valheim')), findsOneWidget);
      await tapOn(tester, find.text('Next'));
      await tapOn(tester, find.text('Start the vote'));
      expect(it.api.votesOnGames, hasLength(1));
    });

    testWidgets('fits a phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: phone);
      await start(tester);
      expect(find.byType(VoteWindow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('where a vote starts', () {
    Future<void> openPlus(WidgetTester tester) async {
      await open(tester);
      await tapOn(tester, find.byTooltip('Add something'));
    }

    testDesktop('not without the permission to plan events', (tester) async {
      it.api.serverList = [
        serverWith(
          held: all,
          hasEvents: true,
          hasGameVotes: true,
          maxFileBytes: 1000,
        ),
      ];
      await openPlus(tester);
      expect(find.text('Plan a game night'), findsNothing);
    });

    testDesktop('not on an older server', (tester) async {
      it.api.serverList = [
        serverWith(held: _held, hasEvents: true, maxFileBytes: 1000),
      ];
      await openPlus(tester);
      expect(find.text('Plan a game night'), findsNothing);
    });

    testDesktop('in the command line', (tester) async {
      it.settings.interface = commandLineInterface.id;
      await openPlus(tester);
      await tapOn(tester, find.text('Plan a game night'));
      expect(find.byType(VoteWindow), findsOneWidget);
    });

    Future<void> openEvents(WidgetTester tester) => tapOn(
      tester,
      find.descendant(
        of: find.byType(ChannelList),
        matching: find.text('Events'),
      ),
    );

    testDesktop('on an empty page of events, which asks for the channel', (
      tester,
    ) async {
      await open(tester);
      await openEvents(tester);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(EventsView),
          matching: find.text('Start a vote'),
        ),
      );
      expect(find.text('Ask in'), findsOneWidget);
      it.session.gameVoteDraft.times = [_saturday];
      final games = find.descendant(
        of: find.byType(VoteWindow),
        matching: find.byType(EditableText),
      );
      await tester.enterText(games.first, 'Valheim');
      await tester.enterText(games.at(1), 'Rust');
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('netcode').last);
      await tapOn(tester, find.text('roadmap').last);
      await tapOn(tester, find.text('Start the vote'));
      expect(logged('vote in '), hasLength(1));
      expect(logged('vote in ').single, startsWith('vote in roadmap '));
      // It shows the vote.
      expect(find.byType(GameVoteView), findsOneWidget);
    });

    testDesktop('with the button to plan something', (tester) async {
      await open(tester);
      await openEvents(tester);
      await tapOn(tester, find.text('Plan'));
      await tapOn(tester, find.text('A game night…'));
      expect(find.byType(VoteWindow), findsOneWidget);
    });
  });
}
