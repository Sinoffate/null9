import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/permissions/history.dart';
import 'package:null9/permissions/models.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/reports/models.dart';

import 'open_app.dart';

void main() {
  const moderator = {
    'view_channel',
    'send_messages',
    'time_out_members',
    'ban_members',
    'view_bans',
    'undo_bans',
    'handle_reports',
  };
  final now = DateTime.now();
  DateTime ago(int days) => now.subtract(Duration(days: days));

  final timeout = HistoryEvent(
    id: 'e2',
    kind: 'timeout_given',
    createdAt: ago(3),
    actorId: 'mako',
    reason: 'Cool down, please.',
    minutes: 60,
  );
  final report = HistoryEvent(
    id: 'r1',
    kind: 'report',
    createdAt: ago(1),
    report: const HistoryReport(
      code: 'K7QM',
      kind: ReportKind.message,
      reasons: [ReportReason.threats],
      channelId: 'netcode',
      takenBy: 'ann',
    ),
  );
  const names = {
    'mako': LogPerson(id: 'mako', username: 'mako', displayName: 'Mako'),
    'rude': LogPerson(id: 'rude', username: 'rude', displayName: 'Rude One'),
  };

  late OpenApp it;

  /// Ann as a moderator, below Mako and above Tess and Vee.
  void may(Set<String> held, {bool hasHistory = true}) => it.api.serverList = [
    serverWith(
      ownerId: 'zed',
      held: held,
      hasParts: true,
      hasHistory: hasHistory,
    ),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    may(moderator);
    it.api.memberList = [
      for (final member in people)
        if (member.id != 'ann') member,
      const Member(
        id: 'ann',
        username: 'ann',
        displayName: 'Ann',
        roleIds: {'mod'},
      ),
    ];
    it.permissions.past = HistoryPage(
      member: HistoryMember(
        joinedAt: DateTime(2026, 6, 12, 10),
        roleIds: const {'builder'},
        invitedBy: 'mako',
      ),
      events: [report, timeout],
      people: names,
    );
  });

  void has(String text) =>
      expect(find.textContaining(text, findRichText: true), findsWidgets);
  void hasNot(String text) =>
      expect(find.textContaining(text, findRichText: true), findsNothing);
  List<String> asked() => [
    for (final entry in it.api.log)
      if (entry.startsWith('history ')) entry,
  ];

  /// Opens the page of Tess from "People".
  Future<void> openTess(WidgetTester tester, {Size size = desktop}) async {
    await it.openSettings(tester, 'People', size: size);
    await tapOn(tester, find.text('Tess'));
  }

  testDesktop('a press on a person opens their history', (tester) async {
    await openTess(tester);
    expect(asked(), ['history tess null null']);
    has('Only moderators see this page');
    has('@tess');
    has('12 June 2026');
    has('From Mako');
    has('Builder');
    has('Report: Threats or violence');
    has('Message in netcode');
    has('Report K7QM, you have it');
    has('Timed out for 1 hour');
    has('“Cool down, please.”');
    has('by Mako');
    has('You see only what your roles allow.');
  });

  for (final (event, title) in [
    ('timeout_ended', 'Timeout ended early'),
    ('member_kicked', 'Removed from the server'),
    ('member_banned', 'Banned for good'),
    ('member_unbanned', 'Ban undone'),
    ('from_a_newer_server', 'Something that this version'),
  ]) {
    testDesktop('names $event by someone who left', (tester) async {
      it.permissions.past = HistoryPage(
        member: HistoryMember(joinedAt: ago(9)),
        events: [HistoryEvent(id: 'e', kind: event, createdAt: ago(2))],
      );
      await openTess(tester);
      has(title);
      has('by a deleted account');
      // It may be that someone else may see it, so nothing hints at it.
      hasNot('Invite');
    });
  }

  testDesktop('says how long a ban lasts', (tester) async {
    it.permissions.past = HistoryPage(
      events: [
        HistoryEvent(
          id: 'a',
          kind: 'member_banned',
          createdAt: ago(1),
          minutes: 2 * 24 * 60,
          until: now.add(const Duration(days: 1)),
        ),
        // Without a length once the log's entry is gone.
        HistoryEvent(
          id: 'b',
          kind: 'member_banned',
          createdAt: ago(100),
          until: now.add(const Duration(days: 1)),
        ),
      ],
    );
    await openTess(tester);
    has('Banned for 2 days');
    has('Banned until Tomorrow');
  });

  testDesktop('the tabs ask for one kind', (tester) async {
    await openTess(tester);
    it.api.log.clear();
    await tapOn(tester, find.text('Timeouts and bans'));
    expect(asked(), ['history tess actions null']);
    hasNot('K7QM');
    await tapOn(tester, button('Reports').last);
    expect(asked().last, 'history tess reports null');
    hasNot('Timed out for 1 hour');
  });

  testDesktop('has no tab that the roles do not allow', (tester) async {
    may({'view_channel', 'time_out_members'});
    it.permissions.past = HistoryPage(events: [timeout], people: names);
    await openTess(tester);
    expect(find.text('Timeouts'), findsNothing);
    expect(find.text('Timeouts and bans'), findsNothing);
    expect(find.text('Everything'), findsNothing);
    has('Timed out for 1 hour');
    // The same words whether anything is missing or not.
    has('You see only what your roles allow.');
  });

  testDesktop('says so when there is nothing to see', (tester) async {
    it.permissions.past = HistoryPage(member: HistoryMember(joinedAt: ago(9)));
    await openTess(tester);
    has('Nothing here that you can see.');
    has('You see only what your roles allow.');
  });

  testDesktop('shows older events', (tester) async {
    it.permissions.historySize = 1;
    await openTess(tester);
    hasNot('Timed out for 1 hour');
    await tapOn(tester, find.text('Show older'));
    expect(asked().last, 'history tess null r1');
    has('K7QM');
    has('Timed out for 1 hour');
    expect(find.text('Show older'), findsNothing);
  });

  testDesktop('starts again if the last event is gone by then', (tester) async {
    it.permissions.historySize = 1;
    await openTess(tester);
    it.permissions.past = HistoryPage(
      member: it.permissions.past.member,
      events: [timeout],
      people: names,
    );
    await tapOn(tester, find.text('Show older'));
    hasNot('K7QM');
    has('Timed out for 1 hour');
  });

  testDesktop('can try again', (tester) async {
    it.permissions.noHistory = const ApiException(
      ApiProblem.offline,
      'No connection.',
    );
    await openTess(tester);
    has('No connection.');
    it.permissions.noHistory = null;
    await tapOn(tester, find.text('Try again'));
    hasNot('No connection.');
    has('Timed out for 1 hour');
  });

  testDesktop('a history that the server refuses says why', (tester) async {
    it.permissions.noHistory = const ApiException(
      ApiProblem.notFound,
      'There is nothing here.',
    );
    await openTess(tester);
    has("You can't see the history of Tess.");
    hasNot('There is nothing here.');
  });

  testDesktop('"Open" leads to the report', (tester) async {
    it.api.reports.closed = ReportPage(
      reports: [
        for (final (code, reason) in [
          ('AAAA', ReportReason.spam),
          ('K7QM', ReportReason.threats),
        ])
          Report(
            code: code,
            kind: ReportKind.message,
            createdAt: ago(1),
            reasons: [reason],
            userId: 'tess',
            body: 'Words of $code',
            messageId: 'm1',
            closedAt: now,
            closedBy: 'mako',
            outcome: ReportOutcome.acted,
          ),
      ],
      people: names,
    );
    it.permissions.past = HistoryPage(
      events: [
        HistoryEvent(
          id: 'r1',
          kind: 'report',
          createdAt: ago(1),
          report: const HistoryReport(
            code: 'K7QM',
            kind: ReportKind.message,
            reasons: [ReportReason.threats],
            outcome: ReportOutcome.acted,
          ),
        ),
      ],
    );
    await openTess(tester);
    has('Report K7QM, acted on it');
    await tapOn(tester, button('Open'));
    has('Words of K7QM');
    hasNot('Words of AAAA');
  });

  testDesktop('says so when that report is no longer there', (tester) async {
    await openTess(tester);
    await tapOn(tester, button('Open'));
    has('Report K7QM is not in this list any more.');
    await tapOn(tester, find.text('Done'));
    hasNot('K7QM');
  });

  testDesktop('a timeout from here shows at once', (tester) async {
    it.permissions.past = HistoryPage(member: it.permissions.past.member);
    await openTess(tester);
    await tapOn(tester, button('Time out…'));
    it.permissions.past = HistoryPage(events: [timeout], people: names);
    await tapOn(tester, button('Time out').last);
    expect(it.api.log, contains('time out tess for 10: '));
    has('Timed out for 1 hour');
  });

  testDesktop('"Back" returns to the same person', (tester) async {
    await openTess(tester);
    await tapOn(tester, find.byTooltip('Back'));
    expect(field('Find by name'), findsOneWidget);
    it.api.log.clear();
    // The keyboard is where it was.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(asked(), ['history tess null null']);
  });

  testDesktop('nobody opens it for those who rank as high', (tester) async {
    await it.openSettings(tester, 'People');
    await tapOn(tester, find.text('Mako'));
    expect(asked(), isEmpty);
    await tapOn(tester, find.text('Ann (you)'));
    expect(asked(), isEmpty);
  });

  testDesktop('closes once the person ranks as high', (tester) async {
    await openTess(tester);
    it.api.memberList = [
      for (final member in it.api.memberList)
        if (member.id != 'tess') member,
      const Member(
        id: 'tess',
        username: 'tess',
        displayName: 'Tess',
        roleIds: {'lead'},
      ),
    ];
    await it.session.reload();
    await tester.pumpAndSettle();
    hasNot('Timed out for 1 hour');
    has('You may no longer open this.');
  });

  testDesktop('someone who is banned has one too', (tester) async {
    it.permissions
      ..banned = [
        Ban(
          userId: 'rude',
          username: 'rude',
          createdAt: ago(1),
          reason: 'Spam',
          bannedBy: 'mako',
        ),
      ]
      ..past = HistoryPage(
        events: [
          HistoryEvent(
            id: 'b',
            kind: 'member_banned',
            createdAt: ago(1),
            actorId: 'mako',
            reason: 'Spam',
          ),
        ],
        people: names,
      );
    await it.openSettings(tester, 'People');
    await tapOn(tester, find.text('rude'));
    expect(asked(), ['history rude null null']);
    has('Rude One');
    has('Not on nullHybrid. Banned for good');
    expect(find.text('Time out…'), findsNothing);
    await tapOn(tester, button('Undo ban'));
    expect(it.api.log, contains('undo ban rude'));
  });

  group('the menu of a person', () {
    Future<void> openMenu(WidgetTester tester) async {
      await it.openSettings(tester, 'People');
      await tapOn(tester, find.byTooltip('Options for Tess'));
    }

    testDesktop('leads to it', (tester) async {
      await openMenu(tester);
      await tapOn(tester, find.text('History'));
      expect(asked(), ['history tess null null']);
      // Not again in its own menu.
      await tapOn(tester, find.byTooltip('Options for Tess'));
      expect(find.text('Time out'), findsOneWidget);
      expect(find.text('History'), findsNothing);
    });

    testDesktop('has no entry on an older server', (tester) async {
      may(moderator, hasHistory: false);
      await openMenu(tester);
      expect(find.text('History'), findsNothing);
    });

    testDesktop('has no entry before the release', (tester) async {
      it.settings.triesNext = false;
      await openMenu(tester);
      expect(find.text('History'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Tess'));
      expect(asked(), isEmpty);
    });

    testDesktop('has no entry without the permission', (tester) async {
      may({...moderator}..remove('time_out_members'));
      await openMenu(tester);
      expect(find.text('History'), findsNothing);
    });
  });

  testDesktop('a report leads to the history of whom it is about', (
    tester,
  ) async {
    it.api.reports.open = ReportPage(
      reports: [
        Report(
          code: 'K7QM',
          kind: ReportKind.person,
          createdAt: ago(1),
          reasons: const [ReportReason.threats],
          userId: 'tess',
        ),
      ],
    );
    await it.openSettings(tester, 'Reports');
    await tapOn(tester, button('History of Tess'));
    expect(asked(), ['history tess null null']);
  });

  testDesktop('"Manage people" stays marked beside the channels', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, find.text('Moderation'));
    await tapOn(tester, find.text('Manage people'));
    await tapOn(tester, find.text('Tess').last);
    expect(asked(), ['history tess null null']);
    expect(find.text('Manage people'), findsOneWidget);
    await tapOn(tester, find.byTooltip('Back'));
    expect(field('Find by name'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('fits on a phone, text x$scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: phone);
      ServerNavigation.of(tester.element(find.text('nullHybrid').first))(
        const HistoryPlace('tess'),
      );
      await tester.pumpAndSettle();
      has('Timed out for 1 hour');
      await tapOn(tester, find.byTooltip('Back'));
      expect(field('Find by name'), findsOneWidget);
    });
  }

  testDesktop('each event is read as one', (tester) async {
    final semantics = tester.ensureSemantics();
    await openTess(tester);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Timed out for 1 hour, .*, by Mako\n“Cool down, please.”$'),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  });
}
