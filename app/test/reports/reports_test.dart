import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/files/file_list.dart';
import 'package:null9/permissions/models.dart' show LogPerson;
import 'package:null9/permissions/moderation_part.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/reports/models.dart';
import 'package:null9/reports/report_window.dart';
import 'package:null9/screens/account_page.dart';
import 'package:null9/screens/channel_list.dart';

import '../permissions/open_app.dart';

final _at = DateTime.now().subtract(const Duration(minutes: 5));

Report _report({
  String code = 'K7QM',
  ReportKind kind = ReportKind.message,
  bool isHidden = false,
  bool isThere = true,
  String? takenBy,
  List<SharedFile> files = const [],
  List<String> excerpt = const [],
  DateTime? closedAt,
}) => Report(
  code: code,
  kind: kind,
  createdAt: _at,
  reasons: const [ReportReason.threats],
  words: const ['This happened last week too.'],
  userId: 'tess',
  channelId: kind == ReportKind.privateMessage ? null : 'netcode',
  messageId: kind == ReportKind.privateMessage ? null : 'm1',
  body: files.isEmpty && excerpt.isEmpty ? 'Say that again' : '',
  sentAt: _at,
  files: files,
  excerpt: excerpt,
  isThere: isThere,
  isHidden: isHidden,
  takenBy: takenBy,
  closedAt: closedAt,
  closedBy: closedAt == null ? null : 'mako',
  outcome: closedAt == null ? null : ReportOutcome.acted,
  note: closedAt == null ? '' : 'Timed out for a day.',
);

void main() {
  const handler = {
    'view_channel',
    'send_messages',
    'handle_reports',
    'manage_messages',
    'kick_members',
    'ban_members',
    'time_out_members',
  };
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: handler, hasParts: true),
    ];
  });

  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    it.api.log.clear();
  }

  Future<void> openTools(WidgetTester tester) =>
      tapOn(tester, find.text('Moderation'));

  /// Opens the window, as a menu does.
  Future<void> report(WidgetTester tester, ReportSubject subject) async {
    await open(tester);
    showReportWindow(
      tester.element(find.byType(ChannelList)),
      it.session,
      subject,
    );
    await tester.pumpAndSettle();
  }

  Message message({List<SharedFile> files = const [], String body = 'Hey'}) =>
      Message(
        id: 'm1',
        channelId: 'netcode',
        authorId: 'tess',
        authorName: 'Tess',
        body: body,
        seq: 1,
        nonce: 'n1',
        createdAt: _at,
        files: files,
      );

  void has(String text) =>
      expect(find.textContaining(text, findRichText: true), findsWidgets);
  void hasNot(String text) =>
      expect(find.textContaining(text, findRichText: true), findsNothing);

  group('the window', () {
    testDesktop('waits for a reason and says who reads it', (tester) async {
      await report(tester, ReportedMessage(message()));
      expect(find.text('Report this message'), findsOneWidget);
      expect(isEnabled(tester, 'Send report'), isFalse);
      has('Moderators of nullHybrid read this and your words.');
      has('Tess is not told.');
      await tapOn(tester, find.text('Spam or scam'));
      await tester.enterText(
        field("Anything to add? You don't have to"),
        ' Again ',
      );
      await tapOn(tester, button('Send report'));
      expect(
        it.api.log,
        contains('report {message_id: m1, reason: spam, words: Again}'),
      );
      expect(find.text('Report sent'), findsOneWidget);
      has('K7QM');
      await tapOn(tester, find.text('Block pokes and whispers from Tess'));
      expect(it.session.whisperChoices!.blocked, contains('tess'));
      hasNot('Block pokes');
    });

    testDesktop('does not open a spoiler, and says that others read it', (
      tester,
    ) async {
      it.settings.triesLater = true;
      await report(
        tester,
        ReportedMessage(message(body: 'It is ||the ghost||')),
      );
      has('It is [Spoiler]');
      hasNot('the ghost');
      has('They also read what is hidden as a spoiler.');
    });

    testDesktop('names those above someone who handles reports', (
      tester,
    ) async {
      it.api.reports.whoReads = ReportReaders.above;
      await report(tester, const ReportedPerson('tess'));
      has('People who rank above Tess read this');
    });

    testDesktop('needs words for something else', (tester) async {
      await report(tester, ReportedMessage(message()));
      await tapOn(tester, find.text('Something else'));
      expect(isEnabled(tester, 'Send report'), isFalse);
      await tester.enterText(field('What happened?'), 'It is odd');
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Send report'), isTrue);
    });

    testDesktop('needs words for what was said in a call', (tester) async {
      await open(tester);
      final room = it.session.server!.channels.singleWhere(
        (channel) => channel.id == 'room',
      );
      showReportWindow(
        tester.element(find.byType(ChannelList)),
        it.session,
        ReportedPerson('tess', call: room),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Threats or violence'));
      expect(isEnabled(tester, 'Send report'), isTrue);
      await tapOn(tester, find.text('It was said in Staff room'));
      expect(isEnabled(tester, 'Send report'), isFalse);
      has('Nothing said in a call is recorded');
      await tester.enterText(field('What happened?'), 'Threats');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Send report'));
      expect(
        it.api.log,
        contains(
          'report {user_id: tess, channel_id: room, reason: threats, words: Threats}',
        ),
      );
    });

    testDesktop('sends harm to a child only to the host, and says so', (
      tester,
    ) async {
      it.api.host = const HostInfo(name: 'Juno', contact: 'juno@x.example');
      const file = SharedFile(id: 'f1', name: 'a.png', size: 10);
      final opened = <Uri>[];
      await open(tester);
      showReportWindow(
        tester.element(find.byType(ChannelList)),
        it.session,
        ReportedFile(message(files: const [file], body: ''), file),
        openLink: (address) async {
          opened.add(address);
          return true;
        },
      );
      await tester.pumpAndSettle();
      expect(find.byType(FileList), findsNothing);
      has("Don't save it or send it to anyone.");
      await tapOn(tester, find.text('Harm to a child'));
      has('Tell the police or a hotline too');
      has('whoever runs this server');
      has('who will see that you sent it');
      has('It can take days until someone reads this.');
      has('Juno, juno@x.example');
      hasNot("They don't see who sent it");
      // The other reasons make room for it.
      expect(find.text('Spam or scam'), findsNothing);
      await tapOn(tester, find.text('report.cybertip.org'));
      expect(opened, [Uri.parse('https://report.cybertip.org')]);
      await tapOn(tester, button('Change'));
      expect(find.text('Spam or scam'), findsOneWidget);
      await tapOn(tester, find.text('Intimate image shared without consent'));
      has('stopncii.org');
      await tapOn(tester, button('Send report'));
      expect(
        it.api.log,
        contains('report {file_id: f1, reason: intimate_image}'),
      );
    });

    for (final (size, scale) in [
      (phone, 1.0),
      (phone, 2.0),
      (const Size(900, 480), 1.0),
    ]) {
      testWidgets('says who reads it before the button, $size, text x$scale', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(tester, size: size);
        showReportWindow(
          tester.element(find.byType(ChannelList)),
          it.session,
          ReportedMessage(message()),
        );
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Harm to a child'));
        final reader = find.textContaining(
          'It can take days until someone reads this.',
          findRichText: true,
        );
        expect(
          tester.getTopLeft(button('Send report')).dy,
          greaterThan(tester.getBottomLeft(reader.first).dy),
        );
        await tapOn(tester, button('Send report'));
        expect(find.text('Report sent'), findsOneWidget);
        // Where else to turn stays in sight.
        has('Tell the police or a hotline too');
      });
    }

    testWidgets('leaves the buttons of a call in reach on a small phone', (
      tester,
    ) async {
      await open(tester, size: const Size(320, 568));
      final channel = it.session.server!.channels.firstWhere(
        (channel) => channel.kind == ChannelKind.voice,
      );
      await it.session.joinCall(channel);
      it.calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [
          CallPerson(
            id: 'ann',
            name: 'Ann',
            isMe: true,
            isMuted: false,
            isEncrypted: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      showReportWindow(
        tester.element(find.byType(ChannelList)),
        it.session,
        ReportedPerson('tess', call: channel),
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Spam or scam'));
      const words = 'Shouted';
      await tester.enterText(
        field("Anything to add? You don't have to"),
        words,
      );
      await tester.pumpAndSettle();
      final window = find.byType(Dialog);
      for (final what in [
        Icons.mic_none,
        Icons.headset_outlined,
        Icons.logout,
      ]) {
        expect(
          find
              .descendant(of: window, matching: find.byIcon(what))
              .hitTestable(),
          findsOneWidget,
          reason: '$what',
        );
      }
      await tester.tap(
        find.descendant(of: window, matching: find.byIcon(Icons.mic_none)),
      );
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isTrue);
      expect(find.text(words), findsOneWidget);
    });

    testDesktop('stays open until the report is sent', (tester) async {
      await report(tester, ReportedMessage(message()));
      await tapOn(tester, find.text('Spam or scam'));
      final hold = it.api.reports.holdSending = Completer<void>();
      await tapOn(tester, button('Send report'));
      expect(isEnabled(tester, 'Cancel'), isFalse);
      await tester.tapAt(const Offset(5, 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Report this message'), findsOneWidget);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text('Report sent'), findsOneWidget);
      has('K7QM');
    });

    testDesktop('warns about a report about the owner', (tester) async {
      it.api
        ..host = HostInfo.nothing
        ..reports.whoReads = ReportReaders.host;
      await report(tester, const ReportedPerson('mako'));
      await tapOn(tester, find.text('Spam or scam'));
      has('On many servers, the owner also runs it.');
      has("This server doesn't say who runs it.");
      expect(isEnabled(tester, 'Send report'), isTrue);
    });

    testDesktop('sends nothing until it is known who reads it', (tester) async {
      it.api.reports.unknown = const ApiException(
        ApiProblem.notFound,
        'There is nothing here.',
      );
      await report(tester, const ReportedPerson('tess'));
      await tapOn(tester, find.text('Spam or scam'));
      has("This server can't take this report.");
      expect(isEnabled(tester, 'Send report'), isFalse);
      it.api.reports.unknown = null;
      await tapOn(tester, button('Try again'));
      expect(isEnabled(tester, 'Send report'), isTrue);
    });

    testDesktop('says that something was reported before', (tester) async {
      it.api.reports.answer = SentReport(
        code: 'T9RA',
        kind: ReportKind.message,
        createdAt: _at,
        progress: ReportProgress.taken,
        isNew: false,
      );
      await report(tester, ReportedMessage(message()));
      await tapOn(tester, find.text('Spam or scam'));
      await tapOn(tester, button('Send report'));
      expect(find.text('You already reported this'), findsOneWidget);
      has('Someone is looking at it.');
    });

    testDesktop('stays open with the host after too many', (tester) async {
      it.api.host = const HostInfo(contact: 'juno@x.example');
      it.api.reports.refusal = const ApiException(
        ApiProblem.tooFast,
        'Too many.',
      );
      await report(tester, ReportedMessage(message()));
      await tapOn(tester, find.text('Spam or scam'));
      await tapOn(tester, button('Send report'));
      has('Too many. If it is urgent, contact whoever runs this server.');
      has('juno@x.example');
      expect(isEnabled(tester, 'Send report'), isTrue);
    });
  });

  group('"Report…"', () {
    Future<void> messageMenu(WidgetTester tester, Message message) async {
      it.api.posted.add(message);
      await open(tester);
      await tapOn(tester, find.byTooltip('Message options').first);
    }

    testDesktop('is in the menu of a message', (tester) async {
      await messageMenu(tester, message());
      await tapOn(tester, find.text('Report…'));
      expect(find.text('Report this message'), findsOneWidget);
    });

    testDesktop('is not there for one\'s own', (tester) async {
      await messageMenu(
        tester,
        Message(
          id: 'm1',
          channelId: 'netcode',
          authorId: 'ann',
          authorName: 'Ann',
          body: 'Hey',
          seq: 1,
          nonce: 'n1',
          createdAt: _at,
        ),
      );
      expect(find.text('Copy text'), findsOneWidget);
      expect(find.text('Report…'), findsNothing);
    });

    testDesktop('offers each file of a message', (tester) async {
      await messageMenu(
        tester,
        message(
          files: const [SharedFile(id: 'f1', name: 'notes.txt', size: 10)],
        ),
      );
      await tapOn(tester, find.text('Report'));
      await tapOn(tester, find.text('notes.txt').last);
      expect(find.text('Report this file'), findsOneWidget);
    });

    testDesktop('waits for the next release', (tester) async {
      it.settings.triesNext = false;
      await messageMenu(tester, message());
      expect(find.text('Report…'), findsNothing);
      expect(find.text('Moderation'), findsNothing);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('Reports'), findsNothing);
      expect(it.api.log, isNot(contains('open reports')));
    });
  });

  group('"Moderation"', () {
    testDesktop('has the tools that this person may open', (tester) async {
      it.api.reports.open = ReportPage(reports: [_report()], newOnes: 2);
      await open(tester);
      await openTools(tester);
      expect(find.text('Reports'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ModerationPart),
          matching: find.text('Manage people'),
        ),
        findsOneWidget,
      );
      expect(find.text('Log'), findsNothing);
      expect(find.text('Server settings'), findsOneWidget);
      expect(find.widgetWithText(CountBadge, '2'), findsOneWidget);
      await tapOn(tester, find.text('Reports'));
      // The channels stay beside it.
      expect(find.byType(ChannelList), findsOneWidget);
      expect(find.text("You don't see who sent a report."), findsOneWidget);
    });

    testDesktop('is closed at first, but shows its number', (tester) async {
      it.api.reports.open = const ReportPage(newOnes: 2);
      await open(tester);
      expect(find.text('Reports'), findsNothing);
      expect(find.widgetWithText(CountBadge, '2'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Moderation, 2 new reports'),
        findsOneWidget,
      );
      expect(find.text('Server settings'), findsOneWidget);
      await openTools(tester);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('Server settings'), findsOneWidget);
      expect(it.settings.choice<bool>('moderation_open_s1'), isTrue);
      await openTools(tester);
      expect(find.text('Reports'), findsNothing);
      expect(it.settings.choice<bool>('moderation_open_s1'), isNull);
    });

    testDesktop('is not there for invites alone', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'mako', held: {'view_channel', 'create_invites'}),
      ];
      await open(tester);
      expect(find.text('Moderation'), findsNothing);
      expect(find.text('Server settings'), findsOneWidget);
    });

    testDesktop('leads to the other settings', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'ann', held: {...all, 'handle_reports'}),
      ];
      await open(tester);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('nullHybrid settings'), findsOneWidget);
      expect(find.byType(ChannelList), findsNothing);
      await tapOn(tester, find.text('Reports'));
      expect(find.text("You don't see who sent a report."), findsOneWidget);
      expect(find.byType(ChannelList), findsNothing);
    });

    testWidgets('leads back to the channels on a phone', (tester) async {
      it.api.reports.open = ReportPage(reports: [_report()], newOnes: 1);
      await open(tester, size: phone);
      await openTools(tester);
      await tapOn(tester, find.text('Reports'));
      expect(find.byType(ChannelList), findsNothing);
      await tapOn(tester, find.text('Message from Tess in netcode'));
      expect(find.text('Take it'), findsOneWidget);
      await tapOn(tester, find.text('All reports'));
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.byType(ChannelList), findsOneWidget);
    });

    testDesktop('goes with the permission', (tester) async {
      await open(tester);
      expect(it.session.mayOpen(const ReportsPlace()), isTrue);
      it.api.serverList = [
        serverWith(ownerId: 'mako', held: {'view_channel'}, seq: 101),
      ];
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(find.text('Moderation'), findsNothing);
    });
  });

  group('the page', () {
    Future<void> openPage(WidgetTester tester, Report report) async {
      it.api.reports.open = ReportPage(
        reports: [report],
        newOnes: 1,
        people: const {
          'tess': LogPerson(id: 'tess', username: 'tess', displayName: 'Tess'),
          'mako': LogPerson(id: 'mako', username: 'mako', displayName: 'Mako'),
        },
      );
      await open(tester);
      await openTools(tester);
      await tapOn(tester, find.text('Reports'));
      it.api.log.clear();
    }

    testDesktop('shows the copy and takes the report', (tester) async {
      await openPage(tester, _report());
      expect(find.text('Say that again'), findsOneWidget);
      expect(find.text('This happened last week too.'), findsOneWidget);
      has('Reports about you, or about people who rank above you');
      it.api.reports.open = ReportPage(reports: [_report(takenBy: 'ann')]);
      await tapOn(tester, button('Take it'));
      expect(it.api.log, ['take K7QM', 'open reports']);
      expect(find.text('You have it'), findsOneWidget);
      expect(find.byType(CountBadge), findsNothing);
      await tapOn(tester, button('Let it go'));
      expect(it.api.log, contains('let go K7QM'));
    });

    testDesktop('hides a message, and asks what becomes of it', (tester) async {
      await openPage(tester, _report());
      it.api.reports.open = ReportPage(
        reports: [_report(isHidden: true, isThere: false)],
      );
      await tapOn(tester, button('Hide'));
      expect(it.api.log, contains('hide K7QM'));
      has('The message is hidden now.');
      await tapOn(tester, button('Close report…'));
      expect(isEnabled(tester, 'Close report'), isFalse);
      await tapOn(tester, find.text('Acted on it'));
      expect(isEnabled(tester, 'Close report'), isFalse);
      await tapOn(tester, find.text('Delete it for everyone'));
      await tester.enterText(field('Note for other moderators'), 'Done');
      it.api.reports.open = const ReportPage();
      await tapOn(tester, button('Close report'));
      expect(it.api.log, contains('close K7QM acted "Done" deletes true'));
      expect(find.text('No open reports.'), findsOneWidget);
    });

    testDesktop('keeps a reported picture covered', (tester) async {
      await openPage(
        tester,
        _report(
          kind: ReportKind.file,
          files: const [SharedFile(id: 'f1', name: 'a.png', size: 10)],
        ),
      );
      expect(find.byType(FileList), findsNothing);
      await tapOn(tester, button('Show it to me'));
      expect(find.byType(FileList), findsOneWidget);
    });

    testDesktop('shows private messages as a claim', (tester) async {
      await openPage(
        tester,
        _report(kind: ReportKind.privateMessage, excerpt: const ['answer me']),
      );
      has("The server can't check that Tess wrote this.");
      expect(find.text('“answer me”'), findsOneWidget);
      expect(find.text('Hide'), findsNothing);
    });

    testDesktop('passes one on after a question', (tester) async {
      await openPage(tester, _report());
      await tapOn(tester, button('Pass on…'));
      expect(isEnabled(tester, 'Pass it on'), isFalse);
      has("you can't get it back");
      await tapOn(tester, find.text('Harm to a child'));
      await tapOn(tester, button('Pass it on'));
      expect(it.api.log, contains('pass on K7QM harm_to_child'));
    });

    testDesktop('loads again when someone else was faster', (tester) async {
      await openPage(tester, _report());
      it.api.reports.refusal = const ApiException(
        ApiProblem.conflict,
        'That report is closed.',
      );
      it.api.reports.open = const ReportPage();
      await tapOn(tester, button('Take it'));
      expect(find.text('That report is closed.'), findsOneWidget);
      expect(find.text('No open reports.'), findsOneWidget);
    });

    testDesktop('follows new ones', (tester) async {
      await openPage(tester, _report());
      it.api.reports.open = ReportPage(
        reports: [
          _report(code: 'P3XD', takenBy: 'mako'),
          _report(),
        ],
        newOnes: 3,
      );
      it.live.push({
        'type': 'reports_changed',
        'server_id': 's1',
        'is_new': true,
      });
      await tester.pumpAndSettle();
      has('Report P3XD');
      expect(find.text('Mako has it'), findsOneWidget);
      expect(find.widgetWithText(CountBadge, '3'), findsOneWidget);
    });

    testDesktop('lists closed ones and opens them again', (tester) async {
      it.api.reports.closed = ReportPage(reports: [_report(closedAt: _at)]);
      await openPage(tester, _report());
      await tapOn(tester, find.text('Done'));
      expect(find.text('Timed out for a day.'), findsOneWidget);
      has('Closed by Mako');
      has('deleted 90 days after');
      await tapOn(tester, button('Open it again'));
      expect(it.api.log, contains('reopen K7QM'));
    });

    testDesktop('leaves out what this person may not do', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'mako', held: {'view_channel', 'handle_reports'}),
      ];
      await openPage(tester, _report());
      expect(find.text('Hide'), findsNothing);
      expect(find.text('Time out…'), findsNothing);
      expect(find.text('Choose…'), findsNothing);
      expect(find.text('Close report…'), findsOneWidget);
    });
  });

  testDesktop('the owner always reads that the host has to look', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(held: {...all, 'handle_reports'}),
    ];
    await open(tester);
    await tapOn(tester, find.text('Server settings'));
    has('Whoever runs this server should look for reports regularly.');
  });

  testDesktop('"Reports you sent" says how far they are', (tester) async {
    it.api.reports.mine = [
      SentReport(
        code: 'K7QM',
        kind: ReportKind.message,
        channelId: 'netcode',
        createdAt: _at,
      ),
    ];
    await open(tester);
    await tapOn(tester, find.text('Settings'));
    final button = find.text('Reports you sent');
    await tester.scrollUntilVisible(
      button,
      200,
      scrollable: find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapOn(tester, button);
    expect(find.text('Message in netcode'), findsOneWidget);
    expect(find.text('Sent. Nobody has looked at it yet.'), findsOneWidget);
    has("Null9 doesn't say what was decided about someone else.");
    it.api.reports.mine = [
      SentReport(
        code: 'K7QM',
        kind: ReportKind.message,
        createdAt: _at,
        progress: ReportProgress.done,
      ),
    ];
    it.live.push({'type': 'report_handled', 'server_id': 's1'});
    await tester.pumpAndSettle();
    expect(find.text('It was looked at. Thank you.'), findsOneWidget);
    expect(find.text('Your report was looked at.'), findsOneWidget);
    await tapOn(tester, find.text('Back to your account'));
    expect(find.text('Your profile'), findsOneWidget);
  });
}
