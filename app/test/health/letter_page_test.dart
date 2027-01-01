import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/files/file_saver.dart';
import 'package:null9/health/letter.dart';
import 'package:null9/health/letter_page.dart';
import 'package:null9/health/machine_health.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import 'health_samples.dart';

/// Keeps the page in a folder of its own.
class _Saver implements FileSaver {
  _Saver(this.file);

  final File file;
  bool isFull = false;

  @override
  Future<bool> save(String name, Future<void> Function(File) download) async {
    if (isFull) throw const FileSystemException('Full');
    await download(file);
    return true;
  }
}

Letter _letter({MachineHealth? health, List<String> servers = const []}) =>
    Letter(
      address: 'voice.example.org',
      servers: servers,
      day: DateTime(2027, 1, 2),
      health: health,
    );

void main() {
  test('fills in what Null9 knows, and leaves gaps for the rest', () {
    final page = _letter(servers: ['nullHybrid', 'Friday raids']).toHtml();
    expect(
      page,
      contains(
        'This is about Null9 at voice.example.org, with nullHybrid and Friday '
        'raids. Printed on 2 January 2027.',
      ),
    );
    for (final (command, _) in Letter.steps) {
      expect(page, contains('<code>$command</code>'));
    }
    expect(page, contains('Write no password here.'));
  });

  test('takes no markup from the name of a server, and loads nothing', () {
    final page = _letter(
      servers: ['<script>alert(1)</script>', '"><img src=x>'],
    ).toHtml();
    expect(page, isNot(contains('<script')));
    expect(page, isNot(contains('<img')));
    expect(page, contains("content=\"default-src 'none'"));
    expect(page, isNot(contains('http://')));
    expect(page, isNot(contains('https://')));
  });

  test('says what it knows about the backups, and nothing otherwise', () {
    expect(_letter().backups, isNull);
    MachineHealth read(Object? backups) =>
        MachineHealth.fromJson({...healthJson(), 'backups': backups});
    expect(_letter(health: read(null)).backups, 'None are made by Null9.');
    final known = {
      'last': '2027-01-01T12:00:00Z',
      'problem': null,
      'last_test': null,
      'test_problem': null,
      'copy': null,
      'lost_files': 0,
    };
    expect(
      _letter(health: read(known)).backups,
      'Every night, on this machine. The last good one is from 1 January 2027.',
    );
    expect(
      _letter(health: read({...known, 'last': null})).backups,
      'Every night, on this machine. None has worked yet.',
    );
  });

  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.health = MachineHealth.fromJson(healthJson());
  });

  testDesktop('is found at the end of "Health"', (tester) async {
    await it.openSettings(tester, 'Health');
    await tapOn(tester, find.text('Look at the page'));
    expect(find.byType(LetterPage), findsOneWidget);
    expect(find.textContaining('at voice.example.org'), findsWidgets);
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('Look at the page'), findsOneWidget);
  });

  testDesktop('saves the page, and says when it could not', (tester) async {
    final folder = Directory.systemTemp.createTempSync('letter');
    addTearDown(() => folder.deleteSync(recursive: true));
    final saver = _Saver(File('${folder.path}/page.html'))..isFull = true;
    await it.open(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: Theme.of(tester.element(find.byType(Scaffold).first)),
        home: Scaffold(
          body: SingleChildScrollView(
            child: LetterPage(session: it.session, saver: saver),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Save the page to print…'));
    expect(
      find.text('The page could not be saved. Pick another folder.'),
      findsOneWidget,
    );
    saver.isFull = false;
    await tester.runAsync(() async {
      await tester.tap(find.text('Save it again…'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('Saved. Open it in your browser'), findsOne);
    expect(saver.file.readAsStringSync(), contains('<h1>'));
  });

  testDesktop('hides the address in streamer mode', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    await it.openSettings(tester, 'Health');
    await tapOn(tester, find.text('Look at the page'));
    expect(find.textContaining('voice.example.org'), findsNothing);
    expect(find.text('Show anyway'), findsOneWidget);
  });
}
