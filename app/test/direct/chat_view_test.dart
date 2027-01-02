import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/message_body/spoiler_covers.dart';
import 'package:null9/times/moment.dart';

import '../profiles/drawings.dart';
import 'direct_app.dart';

/// Opens the only conversation there is.
Future<(OpenApp, FakeChat)> openChat(
  WidgetTester tester, {
  List<DirectEntry> entries = const [],
  List<DirectPerson> others = const [tess],
  bool isGroup = false,
  DirectState state = DirectState.open,
  DirectHold? hold,
  int unread = 0,
  Size size = desktop,
  void Function(FakeChat chat)? before,
  void Function(OpenApp it)? onApp,
}) async {
  late FakeChat chat;
  final it = await openDirect(
    tester,
    size: size,
    before: onApp,
    chats: (direct) => [
      chat = FakeChat(
        others: others,
        direct: direct,
        isGroup: isGroup,
        name: isGroup ? 'Raid leads' : '',
        runBy: isGroup ? 'ann' : null,
        entries: entries,
        state: state,
        hold: hold,
        unread: unread,
      ),
    ],
  );
  before?.call(chat);
  if (state == DirectState.request) {
    await tapOn(tester, inList('Requests'));
    await tapOn(tester, find.text(isGroup ? 'Raid leads' : others.single.name));
  } else {
    await tapOn(tester, inList(isGroup ? 'Raid leads' : others.single.name));
  }
  it.direct!.log.clear();
  return (it, chat);
}

void main() {
  testDesktop('an empty conversation says who can read it', (tester) async {
    await openChat(tester);
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Only Tess and you can read this'), findsOneWidget);
    expect(
      find.textContaining('The server knows who writes to whom'),
      findsOneWidget,
    );
  });

  testDesktop('a time shows as it is here, and can be added', (tester) async {
    final moment = DateTime(2019, 3, 3, 20);
    const shown = '3 March 2019, 8:00 PM';
    final first = wrote(tess, 'At ${writeMoment(moment)}?');
    final (it, chat) = await openChat(
      tester,
      entries: [
        first,
        wrote(null, 'Yes', number: 2, replyTo: first.id),
      ],
    );
    expect(find.textContaining('UTC', findRichText: true), findsWidgets);
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await tester.pumpAndSettle();
    expect(find.text(shown), findsOneWidget);
    expect(find.text('Tess: At $shown?'), findsOneWidget);
    expect(find.textContaining('UTC', findRichText: true), findsNothing);

    await tester.enterText(find.byType(EditableText).last, '/time 18:00');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chat.draft, '${writeMoment(nextAt('18:00', DateTime.now())!)} ');
  });

  testDesktop('a spoiler is covered, and a quote does not tell it', (
    tester,
  ) async {
    final first = wrote(tess, 'It is ||the ghost||');
    final (it, chat) = await openChat(
      tester,
      entries: [
        first,
        wrote(null, 'No way', number: 2, replyTo: first.id),
      ],
    );
    expect(find.byType(SpoilerCover), findsNothing);
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    await tester.pumpAndSettle();
    expect(find.byType(SpoilerCover), findsOneWidget);
    expect(find.text('Tess: It is [Spoiler]'), findsOneWidget);

    await tester.enterText(find.byType(EditableText).last, 'So ');
    await tapOn(tester, find.byTooltip('Add something'));
    await tapOn(tester, find.text('Hide as a spoiler'));
    expect(chat.draft, 'So ||||');
  });

  testDesktop('a group says so too', (tester) async {
    await openChat(tester, isGroup: true, others: [mako, tess]);
    expect(
      find.text('Only the people in this group can read this'),
      findsOneWidget,
    );
  });

  group('before the first direct connection', () {
    Future<(OpenApp, FakeChat)> open(
      WidgetTester tester, {
      List<DirectEntry>? entries,
      bool isGroup = false,
    }) async {
      final opened = await openChat(
        tester,
        isGroup: isGroup,
        entries: entries ?? [wrote(tess, 'Hi')],
      );
      opened.$1.direct!.change(() => opened.$1.direct!.asksToConnect = true);
      await tester.pumpAndSettle();
      return opened;
    }

    final question = find.text('Connect directly to Tess?');

    testDesktop('the app asks, and says what the other one sees', (
      tester,
    ) async {
      final (it, _) = await open(tester);
      expect(question, findsOneWidget);
      expect(
        find.textContaining('Tess will be able to see your internet address'),
        findsOneWidget,
      );
      // Writing goes on beside it, and keeps what was started.
      await tester.enterText(composer('Tess'), 'Half a');
      await tapOn(tester, find.text('Connect directly'));
      expect(it.direct!.connectDirectly, isTrue);
      expect(question, findsNothing);
      expect(find.text('Half a'), findsOneWidget);
    });

    testDesktop('no is an answer too', (tester) async {
      final (it, _) = await open(tester);
      await tapOn(tester, find.text('Always use the server'));
      expect(it.direct!.connectDirectly, isFalse);
      expect(question, findsNothing);
    });

    testDesktop('it does not ask before the other one answered', (
      tester,
    ) async {
      await open(tester, entries: [wrote(null, 'Hello?')]);
      expect(question, findsNothing);
    });

    testDesktop('it does not ask in a group', (tester) async {
      await open(tester, isGroup: true);
      expect(find.textContaining('Connect directly'), findsNothing);
    });
  });

  testDesktop('Enter sends what was written', (tester) async {
    final (it, chat) = await openChat(tester);
    await tester.enterText(composer('Tess'), '  Take mine.  ');
    expect(chat.draft, '  Take mine.  ');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(it.direct!.log, ['send Take mine.']);
    expect(chat.draft, isEmpty);
    expect(find.text('Take mine.', findRichText: true), findsOneWidget);
    expect(find.text('Sending…'), findsOneWidget);
  });

  testDesktop('says that dice only work in channels', (tester) async {
    final (it, _) = await openChat(tester);
    final hint = find.text('Dice only work in channels.');
    await tester.enterText(composer('Tess'), '/roll 2d6');
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
    it.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(hint, findsOneWidget);
    await tester.enterText(composer('Tess'), 'roll 2d6');
    await tester.pumpAndSettle();
    expect(hint, findsNothing);
  });

  testDesktop('the emoji button adds one, and nothing of a server', (
    tester,
  ) async {
    final (_, chat) = await openChat(tester);
    await tapOn(tester, find.byTooltip('Add an emoji'));
    expect(find.text('On every server'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search, or type any emoji'),
      '👍',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(chat.draft, '👍 ');
  });

  testDesktop('a GIF of any server goes at once', (tester) async {
    final (it, chat) = await openChat(
      tester,
      onApp: (it) => it.api
        ..serverList = [
          serverWith(maxFileBytes: 1000000),
          const ServerDetails(id: 'other', name: 'Raiders', seq: 1),
        ]
        ..putGif(
          'Happy dance',
          File('test/files/pictures/moving.gif').readAsBytesSync(),
        ),
    );
    await tester.enterText(composer('Tess'), 'Not done yet');
    await tapOn(tester, find.byTooltip('Add an emoji'));
    await tapOn(tester, find.text('GIFs'));
    await tapOn(tester, find.byType(DropdownButtonFormField<String>));
    await tapOn(tester, find.text('Raiders').last);
    await letPicturesLoad(tester);
    expect(it.api.log, contains('gifs of other'));
    await tester.tap(find.byKey(const ValueKey('g1')));
    await tester.pumpAndSettle();
    expect(chat.outgoing.single.files.single.name, 'Happy dance.gif');
    expect(chat.draft, 'Not done yet');
    // Nothing goes into a channel.
    expect(it.api.log.where((line) => line.startsWith('share')), isEmpty);
  });

  testDesktop('what was started stays while another one is open', (
    tester,
  ) async {
    await openChat(tester);
    await tester.enterText(composer('Tess'), 'Half a');
    await tapOn(tester, find.text('netcode').first);
    await tapOn(tester, inList('Tess'));
    expect(find.text('Half a'), findsOneWidget);
  });

  testDesktop('a message says how far it is', (tester) async {
    final (it, chat) = await openChat(tester);
    chat.change(
      () => chat.outgoing = [
        FakeOutgoing('One', state: OutgoingState.waiting),
        FakeOutgoing('Two', state: OutgoingState.failed),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('Not sent'), findsOneWidget);
    await tapOn(tester, find.text('Try again'));
    expect(it.direct!.log, ['retry Two']);

    chat.change(
      () =>
          chat.outgoing = [FakeOutgoing('Three', state: OutgoingState.refused)],
    );
    await tester.pumpAndSettle();
    expect(find.text('Not sent'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await tapOn(tester, find.text('Delete'));
    expect(chat.outgoing, isEmpty);
  });

  testDesktop('a message can answer another one', (tester) async {
    final (it, _) = await openChat(
      tester,
      entries: [
        wrote(tess, 'Who brings the map?'),
        wrote(null, 'I do.', number: 2, minute: 41, replyTo: 'm1'),
        wrote(null, 'Gone.', number: 3, minute: 42, replyTo: 'm0'),
      ],
    );
    expect(find.text('Tess: Who brings the map?'), findsOneWidget);
    expect(find.text('A message that is not here'), findsOneWidget);
    await chooseFor(tester, 'Who brings the map?', 'Reply');
    expect(find.text('Replying to Tess'), findsOneWidget);
    await tester.enterText(composer('Tess'), 'Me');
    await tapOn(tester, find.byTooltip('Send'));
    expect(it.direct!.log, ['send Me to m1']);
    expect(find.text('Replying to Tess'), findsNothing);
  });

  testDesktop('an answer can be called off', (tester) async {
    final (it, _) = await openChat(tester, entries: [wrote(tess, 'Hello')]);
    await chooseFor(tester, 'Hello', 'Reply');
    await tapOn(tester, find.byTooltip("Don't reply to it"));
    await tester.enterText(composer('Tess'), 'Me');
    await tapOn(tester, find.byTooltip('Send'));
    expect(it.direct!.log, ['send Me']);
  });

  testDesktop('own messages can be changed and deleted', (tester) async {
    final (it, _) = await openChat(
      tester,
      entries: [wrote(null, 'Teh map', isEdited: true)],
    );
    expect(find.text('edited'), findsOneWidget);
    await chooseFor(tester, 'Teh map', 'Edit');
    await tester.enterText(find.byType(TextField).last, 'The map');
    await tapOn(tester, find.text('Save'));
    await chooseFor(tester, 'Teh map', 'Delete');
    expect(
      find.text(
        'It goes away on every device that gets the request. Someone may have '
        'kept a copy.',
      ),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Delete').last);
    expect(it.direct!.log, ['edit m1 The map', 'delete m1']);
  });

  testDesktop("nobody can change what others wrote", (tester) async {
    await openChat(tester, entries: [wrote(tess, 'Hello')]);
    await tapOn(tester, find.byTooltip('Message options'));
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Delete'), findsNothing);
    // Such things are only in channels.
    expect(find.text('Reply in a thread'), findsNothing);
  });

  testDesktop('reactions work as in a channel', (tester) async {
    final (it, _) = await openChat(
      tester,
      entries: [
        wrote(
          tess,
          'Hello',
          reactions: [
            const Reaction(
              emoji: '👍',
              count: 1,
              people: [(id: 'tess', name: 'Tess')],
            ),
          ],
        ),
      ],
    );
    await tapOn(tester, find.text('👍 1'));
    expect(it.direct!.log, ['react m1 👍 true']);
    await chooseFor(tester, 'Hello', 'See who reacted');
    expect(find.text('Reactions'), findsOneWidget);
    expect(find.text('Tess').last, findsOneWidget);
  });

  testDesktop('a message whose clock is far off says so', (tester) async {
    await openChat(tester, entries: [wrote(tess, 'Hello', saidAt: at(9, 5))]);
    expect(find.textContaining('Their clock said'), findsOneWidget);
  });

  testDesktop('lines say what happened', (tester) async {
    DirectNews news(
      int minute,
      DirectNewsKind kind, {
      String? by,
      List<String> about = const [],
      String name = '',
      DateTime? until,
    }) => DirectNews(
      minute,
      at(18, minute),
      kind,
      by: by,
      about: about,
      name: name,
      until: until,
    );
    tester.view.physicalSize = desktop;
    await openChat(
      tester,
      isGroup: true,
      others: [mako, tess],
      size: const Size(1440, 2000),
      entries: [
        news(1, DirectNewsKind.added, by: 'ann', about: ['mako']),
        news(2, DirectNewsKind.added, by: 'tess', about: ['ann', 'mako']),
        news(3, DirectNewsKind.takenOut, by: 'tess', about: ['mako']),
        news(4, DirectNewsKind.left, by: 'mako'),
        news(5, DirectNewsKind.renamed, by: 'tess', name: 'Raid leads'),
        news(6, DirectNewsKind.runsGroup, about: ['tess']),
        news(7, DirectNewsKind.deviceConfirmed, by: 'mako'),
        news(8, DirectNewsKind.startedOver, by: 'mako'),
        news(9, DirectNewsKind.deviceEnded, about: ['tess']),
        news(10, DirectNewsKind.missing, by: 'tess'),
        news(11, DirectNewsKind.unreadable),
        news(12, DirectNewsKind.newerApp),
        news(13, DirectNewsKind.erased),
        news(14, DirectNewsKind.gap, until: at(19, 10)),
      ],
    );
    for (final words in [
      'You added Mako. They read what is written from now on.',
      'Tess added you and Mako. They read what is written from now on.',
      'Tess took Mako out',
      'Mako left',
      'Tess called the group Raid leads',
      'Tess can take people out of the group now',
      'Mako has a new device. Their other device confirmed it.',
      'Mako started over on a new device. None of their devices confirmed it.',
      "The server ended the sign-in of a device of Tess's",
      'A message from Tess may be missing',
      "This message can't be opened on this device",
      'This needs a newer version of Null9',
      'The server erased a message here',
    ]) {
      expect(find.text(words), findsOneWidget, reason: words);
    }
    expect(find.textContaining("can't be read on this device"), findsOneWidget);
    await tapOn(tester, find.text('A message from Tess may be missing'));
    expect(find.textContaining('may have held it back'), findsOneWidget);
  });

  testDesktop('a device without the older messages says so', (tester) async {
    await openChat(
      tester,
      entries: [
        DirectNews(1, at(18, 0), DirectNewsKind.noOlder),
        wrote(tess, 'Hello', number: 2),
      ],
    );
    expect(find.text('Older messages are not here'), findsOneWidget);
  });

  testDesktop('what is on screen is read, and what is hidden is not', (
    tester,
  ) async {
    final (it, chat) = await openChat(
      tester,
      entries: [wrote(tess, 'Hello')],
      unread: 1,
    );
    expect(chat.unread, 0);
    expect(it.session.chatsInView, {chat});
    await tapOn(tester, find.text('netcode').first);
    expect(it.session.chatsInView, isEmpty);
    chat.change(() => chat.unread = 1);
    await tester.pumpAndSettle();
    expect(chat.unread, 1);
  });

  testDesktop('new messages wait while someone reads further up', (
    tester,
  ) async {
    final (_, chat) = await openChat(
      tester,
      entries: [for (var n = 1; n < 40; n++) wrote(tess, 'Line $n', number: n)],
    );
    await tester.drag(
      find.text('Line 39', findRichText: true),
      const Offset(0, 400),
    );
    await tester.pumpAndSettle();
    chat.change(() {
      chat
        ..entries = [...chat.entries, wrote(tess, 'News', number: 40)]
        ..unread = 1;
    });
    await tester.pumpAndSettle();
    expect(chat.unread, 1);
    await tapOn(tester, find.text('New messages'));
    expect(find.text('News', findRichText: true), findsOneWidget);
    expect(chat.unread, 0);
  });

  group('a request', () {
    testDesktop('is covered until the person looks', (tester) async {
      final (it, chat) = await openChat(
        tester,
        others: [vee],
        state: DirectState.request,
        entries: [wrote(vee, 'See https://example.org', minute: 20)],
        unread: 1,
      );
      expect(find.textContaining('example.org'), findsNothing);
      expect(find.textContaining('One message from Vee, '), findsOneWidget);
      expect(
        find.text(
          '@vee, also on nullHybrid. Vee is not told what you do here.',
        ),
        findsOneWidget,
      );
      expect(composer('Vee'), findsNothing);
      // The picture that someone chose could say as much as words.
      await tapOn(tester, find.text('Show it'));
      expect(find.text('See https://example.org'), findsOneWidget);
      expect(chat.state, DirectState.request);
      expect(it.direct!.log, isNot(contains('accept')));

      await tapOn(tester, find.text('Accept'));
      expect(it.direct!.log, contains('accept'));
      expect(composer('Vee'), findsOneWidget);
    });

    testDesktop('can be deleted without a word', (tester) async {
      final (it, _) = await openChat(
        tester,
        others: [vee],
        state: DirectState.request,
        entries: [wrote(vee, 'Hi')],
      );
      await tapOn(tester, find.text('Delete'));
      expect(it.direct!.log, contains('decline'));
      expect(find.text('Vee wants to write to you'), findsNothing);
    });

    testDesktop('can end in a block', (tester) async {
      final (it, _) = await openChat(
        tester,
        others: [vee],
        state: DirectState.request,
        entries: [wrote(vee, 'Hi')],
      );
      await tapOn(tester, find.text('Block'));
      expect(find.text('Block Vee?'), findsOneWidget);
      await tapOn(tester, find.text('Block').last);
      expect(it.session.whisperChoices!.blocked, {'vee'});
      expect(it.direct!.log, contains('decline'));
    });

    testDesktop('of a group names who is in it', (tester) async {
      await openChat(
        tester,
        isGroup: true,
        others: [vee, tess],
        state: DirectState.request,
        entries: [
          DirectNews(
            1,
            at(18, 0),
            DirectNewsKind.added,
            by: 'vee',
            about: ['ann'],
          ),
        ],
      );
      expect(find.text('Vee added you to a group'), findsOneWidget);
      expect(find.textContaining('Tess'), findsWidgets);
    });
  });

  group('someone blocked', () {
    testDesktop('has a line in place of the message box', (tester) async {
      final (it, _) = await openChat(tester);
      await it.session.setWhispersBlocked('tess', blocked: true);
      await tester.pumpAndSettle();
      expect(find.text('You blocked Tess'), findsOneWidget);
      expect(composer('Tess'), findsNothing);
      await tapOn(tester, find.text('Unblock'));
      expect(composer('Tess'), findsOneWidget);
    });

    testDesktop('is folded in a group', (tester) async {
      final (it, _) = await openChat(
        tester,
        isGroup: true,
        others: [mako, tess],
        entries: [
          wrote(tess, 'One'),
          wrote(mako, 'Two', number: 2),
          wrote(tess, 'Three', number: 3),
        ],
      );
      await it.session.setWhispersBlocked('tess', blocked: true);
      await tester.pumpAndSettle();
      expect(find.text('One', findRichText: true), findsNothing);
      expect(find.text('Two', findRichText: true), findsOneWidget);
      expect(find.text('A message from someone you blocked'), findsNWidgets(2));
      await tapOn(tester, find.text('Show').last);
      expect(find.text('One', findRichText: true), findsOneWidget);
      expect(find.text('Three', findRichText: true), findsNothing);
      expect(composer('Raid leads'), findsOneWidget);
    });
  });

  testDesktop('news can share its number with a message', (tester) async {
    await openChat(
      tester,
      entries: [
        DirectNews(2, at(9, 30), DirectNewsKind.gap),
        wrote(tess, 'Hi', number: 2),
      ],
    );
    expect(find.text('Hi', findRichText: true), findsOneWidget);
  });

  testDesktop('one refusal stands for every reason', (tester) async {
    final (_, chat) = await openChat(tester);
    await tester.enterText(composer('Tess'), 'Half a');
    for (final (state, hold) in [
      (DirectState.open, const HoldRefused()),
      (DirectState.closed, null),
    ]) {
      chat.change(
        () => chat
          ..state = state
          ..hold = hold,
      );
      await tester.pumpAndSettle();
      expect(find.text("You can't write to Tess now"), findsOneWidget);
      expect(find.text('People choose who may write to them.'), findsOneWidget);
      expect(composer('Tess'), findsNothing);
    }
    chat.change(
      () => chat
        ..state = DirectState.open
        ..hold = null,
    );
    await tester.pumpAndSettle();
    expect(find.text('Half a'), findsOneWidget);
  });

  testDesktop('three messages are the most before an answer', (tester) async {
    await openChat(tester, hold: const HoldThreeWaiting());
    expect(
      find.text('Tess has three messages from you already'),
      findsOneWidget,
    );
    expect(composer('Tess'), findsNothing);
  });

  testWidgets('a phone shows it on the whole screen', (tester) async {
    await openChat(tester, size: phone, entries: [wrote(tess, 'Hello')]);
    expect(find.text('Hello', findRichText: true), findsOneWidget);
    expect(find.text('Private'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
