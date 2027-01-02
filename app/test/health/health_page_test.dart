import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show OutlinedButton;
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/health/health_chart.dart';
import 'package:null9/health/machine_health.dart';

import '../permissions/open_app.dart';
import 'health_samples.dart';

/// As read now, with [changes] to the sample.
MachineHealth _now([Json changes = const {}]) => MachineHealth.fromJson({
  ...healthJson(),
  'at': DateTime.now().toUtc().toIso8601String(),
  ...changes,
});

/// Six days in which the disk for files loses 0.4 GB a day.
List<HealthRow> _week() => [
  for (var i = 6 * 144; i >= 0; i--)
    HealthRow(
      at: DateTime.now().subtract(Duration(minutes: 10 * i)),
      filesFree: 14 * gb + (i / 144 * 0.4 * gb).round(),
      databaseFree: 61 * gb,
      memoryFree: 9 << 30,
      sent: i == 10 ? 2500000 : 125000,
      people: i == 10 ? 8 : 1,
    ),
];

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api
      ..health = _now()
      ..healthRows = _week();
  });

  testDesktop('is only for people who run the server, behind the switch', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, find.text('Server settings'));
    expect(find.text('Health'), findsOneWidget);

    final other = OpenApp();
    other.settings.isTestVersion = true;
    await other.open(tester);
    await tapOn(tester, find.text('Server settings'));
    expect(find.text('Updates'), findsOneWidget);
    expect(find.text('Health'), findsNothing);

    final member = OpenApp();
    member.settings
      ..isTestVersion = true
      ..triesLater = true;
    member.api.account = const Account(
      id: 'ann',
      username: 'ann',
      displayName: 'Ann',
    );
    await member.open(tester);
    await tapOn(tester, find.text('Server settings'));
    expect(find.text('Health'), findsNothing);
  });

  testDesktop('shows how each part of the machine does', (tester) async {
    await it.openSettings(tester, 'Health');
    for (final text in [
      'Looked just now',
      '14 GB free',
      'Of 100 GB. 14% is left',
      '61 GB free',
      'Of 120 GB, on its own disk',
      '9 GB free',
      'Of 16 GB',
      '12% busy',
      '6 Mbit/s',
      'Of 40 that your line can send',
      '7 people',
      '2 streams',
      'Watch',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    // With three about the backups.
    expect(find.text('Fine'), findsNWidgets(7));
    expect(
      find.textContaining(
        'The disk for files has 14% left. At this pace it is full in about '
        '5 weeks. Clearing old large files helps',
        findRichText: true,
      ),
      findsOneWidget,
    );
  });

  testDesktop('says that news of games is off, and how to turn it on', (
    tester,
  ) async {
    it.api.serverList = [serverWith(hasGameNews: true)];
    it.api.gameNews.isOn = false;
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
    await it.openSettings(tester, 'Health');
    expect(find.text("Your server doesn't contact Steam"), findsOneWidget);
    expect(
      find.textContaining('api.steampowered.com', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('NULL9_GAME_NEWS=on'), findsOneWidget);
    await tapOn(tester, find.widgetWithText(OutlinedButton, 'Copy'));
    expect(copied, 'NULL9_GAME_NEWS=on');
  });

  testDesktop('says what the server asks Steam once it is on', (tester) async {
    it.api.serverList = [
      // Hosts see this without managing the server.
      serverWith(held: {'view_channel'}, hasGameNews: true),
    ];
    await it.openSettings(tester, 'Health');
    expect(find.text('Your server asks Steam'), findsOneWidget);
    expect(find.textContaining('NULL9_GAME_NEWS=off'), findsOneWidget);
    expect(find.text('NULL9_GAME_NEWS=on'), findsNothing);
  });

  testDesktop('says nothing of it on an older server', (tester) async {
    await it.openSettings(tester, 'Health');
    expect(find.text('News of games'), findsNothing);
  });

  testDesktop('names what is almost full, and what helps', (tester) async {
    it.api.health = _now({
      'files': {'used': 96 * gb, 'free': 4 * gb, 'state': 'act'},
      'memory': {'used': 15 << 30, 'free': 1 << 29, 'state': 'act'},
      'warnings': [
        warningJson(level: 'act'),
        warningJson(about: 'memory', id: 'w2', level: 'act'),
        warningJson(about: 'upload', id: 'w3'),
      ],
    });
    await it.openSettings(tester, 'Health');
    for (final text in [
      'The disk for files is almost full. 4% is left. Soon nobody can send',
      'Memory is short. 512 MB of 16 GB are free. Close other programs',
      'Your line is almost full. It sends 6 of 40 Mbit/s',
    ]) {
      expect(
        find.textContaining(text, findRichText: true),
        findsOneWidget,
        reason: text,
      );
    }
    expect(find.text('Act now'), findsNWidgets(2));
  });

  testDesktop('shows how the nightly backups do', (tester) async {
    final last = DateTime.now().subtract(const Duration(hours: 9));
    it.api.health = _now({
      'backups': backupsJson({
        'last': last.toUtc().toIso8601String(),
        'last_test': '2020-06-01T12:00:00Z',
        'test_problem': 'restore',
        'copy': null,
        'lost_files': 2,
      }),
      'warnings': [warningJson(about: 'backup_test', level: 'act')],
    });
    await it.openSettings(tester, 'Health');
    expect(find.text('Backups'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^\w{3} \d+:\d\d')), findsOneWidget);
    expect(find.text('Jun 1, 2020'), findsOneWidget);
    expect(find.text('Act now'), findsOneWidget);
    expect(
      find.text('A broken disk takes the backups with it'),
      findsOneWidget,
    );
    for (final text in [
      'did not pass its test. It could not be restored.',
      'The server lost 2 shared files.',
    ]) {
      expect(find.textContaining(text, findRichText: true), findsOneWidget);
    }
    expect(find.textContaining('for up to 4 weeks'), findsOneWidget);
  });

  testDesktop('tells how to turn backups on, if the server can', (
    tester,
  ) async {
    it.api.health = _now({'backups': null});
    await it.openSettings(tester, 'Health');
    expect(
      find.textContaining('Nightly backups are off.', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Second folder'), findsNothing);

    // Before this, servers said nothing about it.
    it.api.health = MachineHealth.fromJson(healthJson()..remove('backups'));
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(find.text('Backups'), findsNothing);
  });

  testDesktop('says what it can not know', (tester) async {
    it.api.health = _now({
      'database': {'used': 588 * gb, 'free': 412 * gb, 'state': 'fine'},
      'files': {'used': 588 * gb, 'free': 412 * gb, 'state': 'fine'},
      'same_disk': true,
      'processor': null,
      'network': {'sent': 750000, 'received': 1, 'most': null, 'state': 'fine'},
      'calls': {'people': 1, 'streams': 1},
      'warnings': <Object>[],
    });
    await it.openSettings(tester, 'Health');
    expect(find.text('Files and database'), findsOneWidget);
    expect(find.text('412 GB free'), findsOneWidget);
    expect(find.text('Database'), findsNothing);
    expect(find.text('Not known'), findsOneWidget);
    expect(find.text('To be warned, set NULL9_UPLOAD_MBPS'), findsOneWidget);
    expect(find.text('1 person'), findsOneWidget);
    expect(find.text('1 stream'), findsOneWidget);
    // The disk, the memory and the backups. The line has no word without its limit.
    expect(find.text('Fine'), findsNWidgets(5));
  });

  testDesktop('waits for the first look, and looks again by itself', (
    tester,
  ) async {
    await it.open(tester);
    it.api.failure = const ApiException(ApiProblem.notReady, 'Try again.');
    await tapOn(tester, find.text('Server settings'));
    await tapOn(tester, find.text('Health').first);
    expect(find.text('Looking for the first time'), findsOneWidget);
    expect(find.text('Try again.'), findsNothing);

    it.api.failure = null;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(find.text('Looking for the first time'), findsNothing);
    expect(find.text('7 people'), findsOneWidget);

    it.api.health = _now({
      'calls': {'people': 9, 'streams': 0},
    });
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(find.text('9 people'), findsOneWidget);
    // The numbers stay while the server is away.
    it.api.failure = ApiException.offline;
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(find.text('9 people'), findsOneWidget);
    expect(find.text(ApiException.offline.message), findsOneWidget);
  });

  testDesktop('closes for someone who may not host any more', (tester) async {
    await it.openSettings(tester, 'Health');
    it.api.failure = const ApiException(ApiProblem.forbidden, 'No.');
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    await tester.pump();
    expect(
      find.textContaining('only for hosts', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('14 GB free'), findsNothing);
  });

  testDesktop('opens from a notification', (tester) async {
    await it.open(tester);
    it.live.push({
      'type': 'health',
      'warnings': [warningJson()],
    });
    await tester.pumpAndSettle();
    it.notices.click(it.notices.visible.keys.single);
    await tester.pumpAndSettle();
    expect(find.text('14 GB free'), findsOneWidget);
  });

  testDesktop('explains a server that is too old', (tester) async {
    it.api.health = null;
    await it.openSettings(tester, 'Health');
    expect(find.textContaining('Update it to see that here'), findsOneWidget);
    expect(find.text('The last 7 days'), findsNothing);
  });

  testDesktop('shows the last 7 days, also as a table', (tester) async {
    await it.openSettings(tester, 'Health');
    expect(find.byType(HealthChart), findsNWidgets(4));
    expect(
      tester
          .widgetList<HealthChart>(find.byType(HealthChart))
          .map((chart) => chart.warnsAt),
      [15, null, null, null],
    );
    expect(
      find.bySemanticsLabel(
        RegExp('^Upload, .*now 1, between 1 and 20 Mbit/s'),
      ),
      findsOneWidget,
    );

    // Pointing at the end of a chart says what it was then.
    final chart = find.byType(HealthChart).last;
    await tester.ensureVisible(chart);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getBottomRight(chart) - const Offset(16, 50));
    await tester.pump();
    expect(find.textContaining(RegExp(r':\d\d.*, 1$')), findsOneWidget);
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(find.textContaining(RegExp(r':\d\d.*, 1$')), findsNothing);

    await tapOn(tester, find.text('Show as a table'));
    expect(find.byType(HealthChart), findsNothing);
    expect(find.text('20 Mbit/s'), findsWidgets);
    expect(find.text('Free for database'), findsOneWidget);
    await tapOn(tester, find.text('Show as charts'));
    expect(find.byType(HealthChart), findsNWidgets(4));
  });

  testDesktop('has no charts before there is anything to draw', (tester) async {
    it.api.healthRows = const [];
    await it.openSettings(tester, 'Health');
    expect(find.byType(HealthChart), findsNothing);
    expect(find.textContaining('first of these numbers'), findsOneWidget);
  });

  testWidgets('has a page of its own for the charts on a phone', (
    tester,
  ) async {
    await it.openSettings(tester, 'Health', size: phone);
    expect(find.byType(HealthChart), findsNothing);
    await tapOn(tester, find.text('The last 7 days'));
    expect(find.byType(HealthChart), findsNWidgets(4));
    expect(find.text('The last 7 days'), findsOneWidget);
    expect(find.text('14 GB free'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('14 GB free'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Updates'), findsOneWidget);
  });
}
