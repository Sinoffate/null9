import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/quotes/models.dart';
import 'package:null9/quotes/quotes_view.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

const _member = {'view_channel', 'send_messages'};

void main() {
  late OpenApp it;

  void server({
    Set<String> held = all,
    QuoteSummary? quotes = const QuoteSummary(hasAny: true),
    DateTime? timedOutUntil,
  }) => it.api.serverList = [
    serverWith(
      held: held,
      ownerId: held == all ? 'ann' : 'mako',
      quotes: quotes,
      timedOutUntil: timedOutUntil,
    ),
  ];

  setUp(() {
    it = OpenApp()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    server();
  });

  Quote quote(
    String id, {
    String by = 'tess',
    String? body,
    DateTime? at,
    String? message,
    String savedBy = 'mako',
    bool isNew = false,
  }) => Quote(
    id: id,
    serverId: 's1',
    messageId: message,
    channelId: message == null ? null : 'netcode',
    userId: by,
    userName: people.firstWhere((one) => one.id == by).displayName,
    body: body ?? 'Words of $id',
    saidAt: at ?? DateTime.now(),
    savedBy: savedBy,
    savedByName: people.firstWhere((one) => one.id == savedBy).displayName,
    isNew: isNew,
  );

  Future<void> openBook(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Memories'));
    it.api.log.clear();
  }

  Finder inBook(Finder what) =>
      find.descendant(of: find.byType(QuotesView), matching: what);

  Future<void> openMenu(WidgetTester tester, {int at = 0}) async {
    await tester.tap(find.byTooltip('Quote options').at(at));
    await tester.pumpAndSettle();
  }

  Future<void> openKeep(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Message options').last);
    await tester.pumpAndSettle();
    if (find.text('Keep').evaluate().isEmpty) return;
    await tester.tap(find.text('Keep'));
    await tester.pumpAndSettle();
  }

  group('the tab', () {
    testDesktop('is only there with the switch, on a server with a book', (
      tester,
    ) async {
      await it.open(tester);
      expect(find.text('Memories'), findsOneWidget);
      it.settings.triesLater = false;
      await tester.pumpAndSettle();
      expect(find.text('Memories'), findsNothing);
    });

    testDesktop('is not there on an older server', (tester) async {
      server(quotes: null);
      await it.open(tester);
      expect(find.text('Memories'), findsNothing);
    });

    testDesktop('is not there while empty for someone who may not write', (
      tester,
    ) async {
      server(held: {'view_channel'}, quotes: const QuoteSummary());
      await it.open(tester);
      expect(find.text('Memories'), findsNothing);
    });
  });

  group('the book', () {
    testDesktop('says who said it, when, and where it is from', (tester) async {
      final now = DateTime.now();
      it.api.quoteList = [
        quote('a', body: 'It looked like a wall!', message: 'm1'),
        quote(
          'b',
          by: 'ann',
          body: 'If it compiles, we ship.',
          at: DateTime(now.year - 1, 11, 15),
        ),
      ];
      await openBook(tester);
      expect(find.textContaining('“It looked like a wall!”'), findsOneWidget);
      expect(inBook(find.text('Tess')), findsOneWidget);
      expect(find.text('Today. From netcode'), findsOneWidget);
      expect(inBook(find.text('Ann (you)')), findsOneWidget);
      expect(
        find.text('15 November ${now.year - 1}. Typed by Mako'),
        findsOneWidget,
      );
    });

    testDesktop('loads older ones while scrolling', (tester) async {
      it.api
        ..quotePage = 20
        ..quoteList = [for (var i = 0; i < 160; i++) quote('$i')];
      await openBook(tester);
      expect(it.session.quoteBook.hasMore('s1'), isTrue);
      final list = inBook(find.byType(CustomScrollView));
      for (var i = 0; i < 20; i++) {
        await tester.drag(list, const Offset(0, -900));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining('Words of 159'), findsOneWidget);
      expect(it.session.quoteBook.hasMore('s1'), isFalse);
    });

    testDesktop('is empty, and says how to fill it', (tester) async {
      await openBook(tester);
      expect(find.text('No quotes yet'), findsOneWidget);
      expect(button('Add a quote'), findsOneWidget);
      expect(button('Random one'), findsNothing);
    });

    testDesktop('says when it does not load, and tries again', (tester) async {
      await it.open(tester);
      it.api.failure = const ApiException(
        ApiProblem.offline,
        'The server did not answer.',
      );
      await tapOn(tester, find.text('Memories'));
      expect(find.text('The quotes could not be loaded'), findsOneWidget);
      it.api
        ..failure = null
        ..quoteList = [quote('a')];
      await tapOn(tester, button('Try again'));
      expect(find.textContaining('Words of a'), findsOneWidget);
    });

    testDesktop('follows what others do', (tester) async {
      await openBook(tester);
      it.api.quoteList = [quote('a')];
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(find.textContaining('Words of a'), findsOneWidget);

      final message = it.api.post(
        'netcode',
        'It looked like a wall!',
        by: 'tess',
      );
      it.api.quoteList = [quote('b', message: message.id), ...it.api.quoteList];
      it.live.event(
        'message_updated',
        102,
        message: it.api.markQuote(message.id, 'b'),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Words of b'), findsOneWidget);
      it.api.quoteList = [quote('a')];
      it.live.event(
        'message_updated',
        103,
        message: it.api.markQuote(message.id, null),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Words of b'), findsNothing);
    });

    testWidgets('fits a phone, also with large text', (tester) async {
      it.api.quoteList = [quote('a', message: 'm1'), quote('b')];
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openBook(tester, size: phone);
      expect(find.textContaining('Words of a'), findsOneWidget);
      await tapOn(tester, button('Add a quote'));
      expect(find.text('What was said'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close'));
      await tapOn(tester, button('Random one'));
      expect(find.text('A random quote'), findsOneWidget);
    });
  });

  group('the menu of a quote', () {
    testDesktop('lets the person quoted take it out for good', (tester) async {
      it.api.quoteList = [quote('a', by: 'ann', message: 'm1')];
      await openBook(tester);
      await openMenu(tester);
      expect(find.text('Remove from the book'), findsNothing);
      await tapOn(tester, find.text('Take it out for good…'));
      await tapOn(tester, button('Keep it'));
      expect(it.api.log, isEmpty);
      await openMenu(tester);
      await tapOn(tester, find.text('Take it out for good…'));
      await tapOn(tester, button('Take it out'));
      expect(it.api.log.first, 'remove quote a');
      expect(find.textContaining('Words of a'), findsNothing);
    });

    testDesktop('lets whoever saved it remove it', (tester) async {
      server(held: _member);
      it.api.quoteList = [quote('a', savedBy: 'ann'), quote('b')];
      await openBook(tester);
      await openMenu(tester, at: 1);
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Show message'), findsNothing);
      expect(find.text('Remove from the book'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await openMenu(tester);
      await tapOn(tester, find.text('Remove from the book'));
      expect(it.api.log.first, 'remove quote a');
    });

    testDesktop('lets a moderator remove it', (tester) async {
      it.api.quoteList = [quote('a')];
      await openBook(tester);
      await openMenu(tester);
      expect(find.text('Remove from the book'), findsOneWidget);
    });

    testDesktop('shows the message', (tester) async {
      final message = it.api.post(
        'netcode',
        'It looked like a wall!',
        by: 'tess',
      );
      it.api.quoteList = [quote('a', message: message.id)];
      await openBook(tester);
      await openMenu(tester);
      await tapOn(tester, find.text('Show message'));
      expect(find.byType(TimelineView), findsOneWidget);
    });
  });

  group('a random one', () {
    testDesktop('is another one each time', (tester) async {
      it.api.quoteList = [quote('a'), quote('b')];
      await openBook(tester);
      await tapOn(tester, button('Random one'));
      final window = find.byType(AlertDialog);
      Finder shows(String words) =>
          find.descendant(of: window, matching: find.textContaining(words));
      expect(shows('Words of a'), findsOneWidget);
      await tapOn(tester, button('Another one'));
      expect(shows('Words of b'), findsOneWidget);
      expect(it.api.log, ['random quote', 'random quote a']);
      // It was typed, so there is no message.
      expect(button('Show message'), findsNothing);
    });

    testDesktop('needs two of them', (tester) async {
      it.api.quoteList = [quote('a')];
      await openBook(tester);
      expect(button('Random one'), findsNothing);
      expect(button('Add a quote'), findsOneWidget);
    });
  });

  group('typing one', () {
    Future<void> type(WidgetTester tester, String label, String text) async {
      await tester.enterText(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(TextField),
            )
            .at(label == 'What was said' ? 0 : 1),
        text,
      );
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester) async {
      it.api.quoteList = [quote('a')];
      await openBook(tester);
      await tapOn(tester, button('Add a quote'));
    }

    testDesktop('asks the person first, and can be taken back', (tester) async {
      await open(tester);
      await type(tester, 'What was said', 'I am not lost.');
      expect(isEnabled(tester, 'Add it'), isFalse);
      await type(tester, 'Who said it', 'te');
      await tapOn(tester, find.widgetWithText(ListTile, 'Tess'));
      expect(
        find.text(
          'Tess is asked first. If they say yes, every member of nullHybrid '
          'can read it.',
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Add it'));
      expect(it.api.log.first, 'type quote of tess: I am not lost. now');
      expect(
        find.text('Tess is asked first. It is in the book once they say yes.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log, contains(startsWith('remove quote question')));
    });

    testDesktop("shows one's own words at once", (tester) async {
      await open(tester);
      await type(tester, 'What was said', 'Oops');
      await type(tester, 'Who said it', 'ann');
      await tapOn(tester, find.widgetWithText(ListTile, 'Ann (you)'));
      expect(
        find.text('Every member of nullHybrid can read it.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Add it'));
      expect(find.textContaining('“Oops”'), findsOneWidget);
      expect(find.text('It is in the quote book now.'), findsOneWidget);
    });

    testDesktop('takes a day that is over', (tester) async {
      await open(tester);
      await type(tester, 'What was said', 'Oops');
      await type(tester, 'Who said it', 'ann');
      await tapOn(tester, find.widgetWithText(ListTile, 'Ann (you)'));
      await tapOn(tester, find.text('Today').last);
      final now = DateTime.now();
      await tapOn(tester, find.byTooltip('Previous month'));
      await tapOn(tester, find.text('9'));
      await tapOn(tester, find.text('OK'));
      await tapOn(tester, button('Add it'));
      final day = DateTime(now.year, now.month - 1, 9, 12);
      expect(it.api.log.first, 'type quote of ann: Oops $day');
    });

    testDesktop('names only those who can be asked', (tester) async {
      it.api.memberList = [
        for (final one in people)
          one.id == 'vee'
              ? Member(
                  id: one.id,
                  username: one.username,
                  displayName: one.displayName,
                  isQuotable: false,
                )
              : one,
      ];
      await open(tester);
      for (final name in ['Vee', 'Rob']) {
        await type(tester, 'Who said it', name);
        expect(find.byType(ListTile), findsNothing);
        expect(
          find.textContaining('Nobody here is called $name'),
          findsOneWidget,
        );
      }
    });

    testDesktop('keeps what was typed after a problem, and when closed', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'What was said', 'Oops');
      await type(tester, 'Who said it', 'te');
      await tapOn(tester, find.widgetWithText(ListTile, 'Tess'));
      it.api.failure = const ApiException(
        ApiProblem.conflict,
        'You can ask this person again tomorrow.',
      );
      await tapOn(tester, button('Add it'));
      expect(
        find.text('Not added. You can ask Tess again tomorrow.'),
        findsOneWidget,
      );
      it.api.failure = null;
      await tapOn(tester, find.byTooltip('Close'));
      await tapOn(tester, button('Add a quote'));
      expect(find.text('Oops'), findsOneWidget);
      expect(find.text('Tess'), findsWidgets);
      await tapOn(tester, button('Cancel'));
      await tapOn(tester, button('Add a quote'));
      expect(find.text('Oops'), findsNothing);
    });

    testDesktop('counts up to 300 characters', (tester) async {
      await open(tester);
      await type(tester, 'Who said it', 'ann');
      await tapOn(tester, find.widgetWithText(ListTile, 'Ann (you)'));
      await type(tester, 'What was said', '🔥' * 300);
      expect(isEnabled(tester, 'Add it'), isTrue);
      await type(tester, 'What was said', '🔥' * 301);
      expect(isEnabled(tester, 'Add it'), isFalse);
      expect(find.textContaining('301 of 300'), findsOneWidget);
    });

    testDesktop('is not offered in a timeout', (tester) async {
      server(
        held: _member,
        timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
      );
      it.api.quoteList = [quote('a')];
      await openBook(tester);
      expect(find.textContaining('Words of a'), findsOneWidget);
      expect(button('Add a quote'), findsNothing);
    });
  });

  group('saving a message', () {
    testDesktop('says that the person is told, and can be undone', (
      tester,
    ) async {
      final message = it.api.post(
        'netcode',
        'It looked like a wall!',
        by: 'tess',
      );
      await it.open(tester);
      await openKeep(tester);
      await tapOn(tester, find.text('Save as a quote'));
      expect(it.api.log.last, 'save quote ${message.id}');
      expect(
        find.text('It is in the quote book now. Tess is told.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Undo'));
      expect(it.api.log, contains(startsWith('remove quote q')));
    });

    testDesktop('shows it in the book afterwards', (tester) async {
      final message = it.api.post('netcode', 'Far down', by: 'tess');
      it.api
        ..quotePage = 20
        ..markQuote(message.id, 'far')
        ..quoteList = [
          for (var i = 0; i < 70; i++) quote('$i'),
          quote('far', body: 'Far down', message: message.id),
        ];
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Save as a quote'), findsNothing);
      await tapOn(tester, find.text('Show in the quote book'));
      expect(find.textContaining('“Far down”').hitTestable(), findsOneWidget);
    });

    for (final (about, change) in <(String, void Function())>[
      ('a long message', () => it.api.post('netcode', 'é' * 301, by: 'tess')),
      (
        'one that was taken out for good',
        () => it.api.markQuote(
          it.api.post('netcode', 'No', by: 'tess').id,
          null,
          isQuotable: false,
        ),
      ),
      (
        'someone who does not want to be quoted',
        () {
          it.api
            ..memberList = const [
              Member(id: 'ann', username: 'ann', displayName: 'Ann'),
              Member(
                id: 'tess',
                username: 'tess',
                displayName: 'Tess',
                isQuotable: false,
              ),
            ]
            ..post('netcode', 'No', by: 'tess');
        },
      ),
      (
        'someone in a timeout',
        () {
          server(
            held: _member,
            timedOutUntil: DateTime.now().add(const Duration(hours: 1)),
          );
          it.api.post('netcode', 'No', by: 'tess');
        },
      ),
    ]) {
      testDesktop('is not offered for $about', (tester) async {
        change();
        await it.open(tester);
        await openKeep(tester);
        expect(find.text('Copy text'), findsOneWidget);
        expect(find.text('Save as a quote'), findsNothing);
      });
    }

    testDesktop('works for exactly 300 characters', (tester) async {
      it.api.post('netcode', 'é' * 300, by: 'tess');
      await it.open(tester);
      await openKeep(tester);
      expect(find.text('Save as a quote'), findsOneWidget);
    });
  });

  group('being told', () {
    void isQuoted() {
      it.api.quoteList = [
        quote('a', by: 'ann', body: 'Oops', message: 'm1', isNew: true),
      ];
      server(quotes: const QuoteSummary(newOnes: 1, hasAny: true));
    }

    void isAsked() {
      it.api.questionList = const [
        QuoteQuestion(id: 'w1', askedByName: 'Vee', body: 'I am not lost.'),
      ];
      server(quotes: const QuoteSummary(questions: 1));
    }

    testDesktop('is said once, and is over after "Fine"', (tester) async {
      isQuoted();
      await it.open(tester);
      expect(find.text('Mako saved something you said'), findsOneWidget);
      expect(
        find.text('People who can see netcode can read it.'),
        findsOneWidget,
      );
      expect(find.text('Oops'), findsOneWidget);
      await tapOn(tester, button('Fine'));
      expect(it.api.log.last, 'saw quotes');
      // The server may still say so for a moment.
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(find.text('Mako saved something you said'), findsNothing);
    });

    testDesktop('lets the person take it out', (tester) async {
      isQuoted();
      await it.open(tester);
      await tapOn(tester, button('Take it out'));
      expect(find.text('Take it out for good?'), findsOneWidget);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: button('Take it out'),
        ),
      );
      expect(it.api.log, contains('remove quote a'));
      expect(find.text('Mako saved something you said'), findsNothing);
    });

    for (final (answer, sent) in [
      ('Yes, add it', 'answer w1 yes'),
      ('No, thanks', 'answer w1 no'),
    ]) {
      testDesktop('asks first about a typed one: $answer', (tester) async {
        isAsked();
        await it.open(tester);
        expect(find.text('Vee wants to quote you'), findsOneWidget);
        expect(
          find.text('If you say yes, every member of nullHybrid can read it.'),
          findsOneWidget,
        );
        expect(find.text('I am not lost.'), findsOneWidget);
        await tapOn(tester, button(answer));
        expect(it.api.log, contains(sent));
        expect(find.text('Vee wants to quote you'), findsNothing);
      });
    }

    testDesktop('stays after a problem', (tester) async {
      isAsked();
      await it.open(tester);
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, button('Yes, add it'));
      expect(find.text('No answer.'), findsOneWidget);
      expect(find.text('Vee wants to quote you'), findsOneWidget);
    });

    testDesktop('arrives live, and goes when it is taken back', (tester) async {
      await it.open(tester);
      isAsked();
      it.live.push({
        'type': 'quote_question',
        'server_id': 's1',
        'question_id': 'w1',
      });
      await tester.pumpAndSettle();
      expect(find.text('Vee wants to quote you'), findsOneWidget);
      it.api.questionList = [];
      server();
      it.live.push({'type': 'quotes_changed', 'server_id': 's1'});
      await tester.pumpAndSettle();
      expect(find.text('Vee wants to quote you'), findsNothing);
    });

    testDesktop('waits while others may see the screen', (tester) async {
      isAsked();
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await it.open(tester);
      expect(find.text('Vee wants to quote you'), findsNothing);
    });

    testDesktop('is a notification without the words', (tester) async {
      await it.open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      isAsked();
      it.live.push({
        'type': 'quote_question',
        'server_id': 's1',
        'question_id': 'w1',
      });
      await tester.pumpAndSettle();
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'Vee wants to quote you');
      expect(notice.body, 'On nullHybrid. Open Null9 to answer.');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      await tapOn(tester, button('No, thanks'));
      expect(it.notices.visible, isEmpty);
    });
  });

  testDesktop('"Others may quote me" is in the profile', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Settings'));
    await tapOn(tester, find.text('Account').first);
    final choice = find.widgetWithText(SwitchListTile, 'Others may quote me');
    await tester.ensureVisible(choice);
    expect(tester.widget<SwitchListTile>(choice).value, isTrue);
    expect(
      find.textContaining('what others typed about you is deleted'),
      findsOneWidget,
    );
    server(quotes: const QuoteSummary(othersMayQuoteMe: false));
    await tapOn(tester, choice);
    expect(it.api.log, contains('quotable s1 false'));
    expect(tester.widget<SwitchListTile>(choice).value, isFalse);
    expect(
      find.textContaining('This also took out what others typed.'),
      findsOneWidget,
    );
  });

  testDesktop('a screen reader hears the words first', (tester) async {
    final semantics = tester.ensureSemantics();
    it.api.quoteList = [quote('a', message: 'm1')];
    await openBook(tester);
    final labels = <String>[];
    void read(SemanticsNode node) {
      if (node.label.isNotEmpty) labels.add(node.label);
      node
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
          .forEach(read);
    }

    read(
      tester.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
          tester.getSemantics(inBook(find.byType(CustomScrollView))),
    );
    final all = labels.join('\n');
    expect(all.indexOf('Words of a'), greaterThanOrEqualTo(0));
    expect(all.indexOf('Words of a'), lessThan(all.indexOf('Today. From')));
    semantics.dispose();
  });
}
