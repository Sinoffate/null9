import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/reports/models.dart';
import 'package:null9/reports/report_window.dart';
import 'package:null9/screens/channel_list.dart';

import '../direct/direct_app.dart';

void main() {
  final said = [
    wrote(tess, 'hey, you there?'),
    wrote(null, 'Who is this?', number: 2, minute: 41),
    wrote(tess, 'I know which school you go to', number: 3, minute: 42),
    wrote(tess, 'answer me', number: 4, minute: 43),
  ];

  Future<OpenApp> open(
    WidgetTester tester, {
    List<DirectEntry>? entries,
    List<DirectPerson> others = const [tess],
    DirectState state = DirectState.open,
    Size size = desktop,
    void Function(OpenApp it)? before,
  }) async {
    final it = await openDirect(
      tester,
      size: size,
      before: before,
      chats: (direct) => [
        FakeChat(
          others: others,
          direct: direct,
          isGroup: others.length > 1,
          name: others.length > 1 ? 'Raid leads' : '',
          entries: entries ?? said,
          state: state,
        ),
      ],
    );
    it.api.log.clear();
    return it;
  }

  /// Opens the window about the message with [id], as its menu does.
  Future<OpenApp> report(
    WidgetTester tester, {
    String? id,
    List<DirectEntry>? entries,
    List<DirectPerson> others = const [tess],
    Size size = desktop,
    void Function(OpenApp it)? before,
  }) async {
    final it = await open(
      tester,
      entries: entries,
      others: others,
      size: size,
      before: before,
    );
    final chat = it.direct!.chats.single;
    showReportWindow(
      tester.element(find.byType(ChannelList)),
      it.session,
      ReportedPrivate(
        chat,
        tess,
        message: chat.entries
            .whereType<DirectMessage>()
            .where((message) => message.id == id)
            .firstOrNull,
      ),
    );
    await tester.pumpAndSettle();
    return it;
  }

  void has(String text) =>
      expect(find.textContaining(text, findRichText: true), findsWidgets);
  void hasNot(String text) =>
      expect(find.textContaining(text, findRichText: true), findsNothing);
  List<String> sentBy(OpenApp it) => [
    for (final line in it.api.log)
      if (line.startsWith('report {')) line,
  ];

  testDesktop('does not open a spoiler, and says that it is sent', (
    tester,
  ) async {
    await report(
      tester,
      id: 'm1',
      entries: [wrote(tess, 'It is ||the ghost||')],
      before: (it) => it.settings
        ..isTestVersion = true
        ..triesLater = true,
    );
    final window = find.byType(AlertDialog);
    Finder inWindow(String text) =>
        find.descendant(of: window, matching: find.textContaining(text));
    expect(inWindow('It is [Spoiler]'), findsOneWidget);
    expect(inWindow('the ghost'), findsNothing);
    expect(
      inWindow('What is hidden as a spoiler is sent too.'),
      findsOneWidget,
    );
  });

  testDesktop('sends only what the person chose', (tester) async {
    final it = await open(tester);
    await tapOn(tester, inList('Tess'));
    await chooseFor(tester, 'I know which school you go to', 'Report…');
    expect(find.text('Report Tess'), findsOneWidget);
    final window = find.byType(AlertDialog);
    expect(
      find.descendant(of: window, matching: find.text('Who is this?')),
      findsNothing,
    );
    expect(button('Send report with 1 message'), findsOneWidget);
    await tapOn(
      tester,
      find.descendant(of: window, matching: find.text('answer me')),
    );
    has('Moderators of nullHybrid will read the 2 messages you chose, and');
    has('the moderators will know that it was you.');
    has("The server can't check private messages");
    hasNot("don't see who sent it");
    await tapOn(tester, find.text('Threats or violence'));
    await tapOn(tester, button('Send report with 2 messages'));
    expect(sentBy(it), [
      'report {user_id: tess, from_private_messages: true, '
          'excerpt: [I know which school you go to, answer me], '
          'reason: threats}',
    ]);
    expect(find.text('Report sent'), findsOneWidget);
  });

  testDesktop('is not there for own messages', (tester) async {
    await open(tester);
    await tapOn(tester, inList('Tess'));
    final own = find.ancestor(
      of: find.text('Who is this?', findRichText: true),
      matching: find.byWidgetPredicate(
        (widget) => widget.runtimeType.toString() == 'MessageFrame',
      ),
    );
    await tapOn(
      tester,
      find.descendant(of: own, matching: find.byTooltip('Message options')),
    );
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.text('Report…'), findsNothing);
  });

  testDesktop('a request can be reported too', (tester) async {
    await open(tester, state: DirectState.request);
    await tapOn(tester, inList('Requests'));
    await tapOn(tester, find.text('Tess'));
    await tapOn(tester, find.text('Show them'));
    await chooseFor(tester, 'answer me', 'Report…');
    expect(find.text('Report Tess'), findsOneWidget);
  });

  testDesktop('the most serious reasons never send a message', (tester) async {
    final it = await report(tester, id: 'm3');
    await tapOn(tester, find.text('Harm to a child'));
    has('No message is sent for this reason, only what you describe.');
    // Each on a line of its own.
    for (final advice in [
      "Don't delete the conversation, because the authorities may need it.",
      "Don't warn or confront the person. That can put the child at more risk.",
      'If a child is in danger right now, contact your local emergency number.',
    ]) {
      expect(find.text(advice), findsOneWidget);
    }
    hasNot('the image');
    expect(find.byType(CheckboxListTile), findsNothing);
    expect(isEnabled(tester, 'Send report'), isFalse);
    await tester.enterText(field('What happened?'), 'Asked where I live');
    await tester.pumpAndSettle();
    await tapOn(tester, button('Send report'));
    expect(sentBy(it), [
      'report {user_id: tess, from_private_messages: true, '
          'reason: harm_to_child, words: Asked where I live}',
    ]);
  });

  for (final reason in ['Harm to a child', ReportReason.intimateImage.title]) {
    testWidgets('on a phone, the advice is in sight for $reason', (
      tester,
    ) async {
      await report(tester, id: 'm3', size: phone);
      await tapOn(tester, find.text(reason));
      for (final text in [
        'No message is sent',
        "Don't delete the conv",
        'Describe what happened',
      ]) {
        expect(find.textContaining(text).hitTestable(), findsOneWidget);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testDesktop('needs words when nothing is chosen', (tester) async {
    await report(tester);
    await tapOn(tester, find.text('Spam or scam'));
    expect(isEnabled(tester, 'Send report'), isFalse);
    await tester.enterText(field('What happened?'), 'Sells things');
    await tester.pumpAndSettle();
    has('Moderators of nullHybrid will read your words, and nothing else');
    hasNot("The server can't check");
    expect(isEnabled(tester, 'Send report'), isTrue);
  });

  testDesktop('in a group, says that it was one of them', (tester) async {
    await report(tester, id: 'm3', others: const [tess, mako]);
    has('nothing else from this group.');
    has('the moderators will know that it was one of you.');
  });

  testDesktop('about an owner, says that only the host reads it', (
    tester,
  ) async {
    await report(
      tester,
      id: 'm3',
      before: (it) => it.api.reports.whoReads = ReportReaders.host,
    );
    has('whoever runs this server');
    has('They read the message you chose');
    has('Tess owns this server.');
  });

  testDesktop('offers the nearest first, and at most what fits', (
    tester,
  ) async {
    await report(
      tester,
      entries: [
        for (var i = 1; i <= 30; i++)
          wrote(tess, 'Text $i', number: i, minute: i),
      ],
      id: 'm12',
      size: const Size(1200, 2600),
    );
    final choices = find.byType(CheckboxListTile);
    expect(choices, findsNWidgets(8));
    expect(find.widgetWithText(CheckboxListTile, 'Text 17'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, 'Text 18'), findsNothing);
    await tapOn(tester, find.text('Show older ones'));
    expect(choices, findsNWidgets(17));
  });

  testDesktop('refuses more text than the server takes', (tester) async {
    final it = await report(
      tester,
      id: 'm1',
      entries: [wrote(tess, 'a' * (NewReport.mostCharacters + 1))],
    );
    await tapOn(tester, find.text('Spam or scam'));
    has('That is too much text for one report.');
    await tester.tap(button('Send report with 1 message'), warnIfMissed: false);
    expect(sentBy(it), isEmpty);
  });

  testDesktop('asks which server when they share several', (tester) async {
    final it = await report(
      tester,
      id: 'm3',
      before: (it) => it.api.serverList = [
        serverWith(),
        const ServerDetails(
          id: 's2',
          name: 'Lan party',
          seq: 1,
          ownerId: 'mako',
          permissions: {},
          roles: [],
          groups: [],
          channels: [],
        ),
      ],
    );
    await tapOn(tester, find.text('Spam or scam'));
    expect(isEnabled(tester, 'Send report with 1 message'), isFalse);
    hasNot('will know that it was you');
    Future<void> choose(String server) async {
      await tapOn(tester, find.byType(DropdownButtonFormField<String>));
      await tapOn(tester, find.text(server).last);
    }

    await choose('nullHybrid');
    has('Moderators of nullHybrid will read');
    it.api.reports.whoReads = ReportReaders.above;
    await choose('Lan party');
    has('the people who rank above Tess will know that it was you.');
    it.api.reports.whoReads = ReportReaders.host;
    await choose('nullHybrid');
    has('Tess owns this server.');
    it.api.reports.whoReads = ReportReaders.moderators;
    await choose('Lan party');
    has('Moderators of Lan party will read');
    expect(isEnabled(tester, 'Send report with 1 message'), isTrue);
    expect(it.api.log.where((line) => line == 'readers of tess'), hasLength(4));
  });

  for (final (size, where) in [(desktop, 'a desktop'), (phone, 'a phone')]) {
    testWidgets('without a shared server, offers what else helps, on $where', (
      tester,
    ) async {
      await report(
        tester,
        id: 'm3',
        size: size,
        before: (it) => it.api.memberList = [
          for (final member in people)
            if (member.id != 'tess') member,
        ],
      );
      has('You and Tess are on no server together');
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.text('Spam or scam'), findsNothing);
      expect(find.textContaining('Send report'), findsNothing);
      expect(button('Copy'), findsOneWidget);
      hasNot('report.cybertip.org');
      hasNot('You must be at least');
      hasNot('account removed');
      has('Is a child in danger, or was an intimate image shared?');
      final help = button('Where to get help');
      expect(
        tester.getTopLeft(help).dy,
        lessThan(tester.getTopLeft(button('Block Tess')).dy),
      );
      await tapOn(tester, help);
      has('report.cybertip.org');
      has('stopncii.org');
      await tapOn(tester, button('Block Tess'));
      has("Tess can't write to you");
      await tapOn(tester, button('Block'));
      has('Tess is blocked.');
    });
  }

  testDesktop('offers to block them afterwards', (tester) async {
    await report(tester, id: 'm3');
    await tapOn(tester, find.text('Spam or scam'));
    await tapOn(tester, button('Send report with 1 message'));
    await tapOn(tester, button('Block Tess'));
    has("Tess can't write to you");
  });

  // The letters of the tests are wider than the real ones.
  Future<void> loadFont(WidgetTester tester) => tester.runAsync(() async {
    final font = await File('fonts/AtkinsonHyperlegibleNext.ttf').readAsBytes();
    await (FontLoader(
      'Atkinson Hyperlegible Next',
    )..addFont(Future.value(ByteData.sublistView(font)))).load();
  });

  for (final (size, scale) in [
    (phone, 1.0),
    (phone, 2.0),
    (const Size(900, 480), 1.0),
  ]) {
    testWidgets('says who will know before the button, $size, text x$scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await loadFont(tester);
      await report(tester, id: 'm3', size: size);
      await tapOn(tester, find.text('Spam or scam'));
      final send = button('Send report with 1 message');
      await tester.ensureVisible(send);
      await tester.pumpAndSettle();
      final told = find.textContaining(
        'the moderators will know that it was you.',
        findRichText: true,
      );
      // In sight at the same time as the button, and above it.
      expect(told.hitTestable(), findsOneWidget);
      expect(
        tester.getTopLeft(send).dy,
        greaterThan(tester.getBottomLeft(told).dy),
      );
    });
  }
}
