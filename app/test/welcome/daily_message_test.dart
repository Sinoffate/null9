import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/welcome/daily_message.dart';
import 'package:null9/welcome/models.dart';

import '../permissions/open_app.dart';

DailyMessage _message({
  String id = 'd1',
  String heading = 'Game night moves',
  String text = 'Bring snacks.',
  DateTime? endsAt,
  bool isNew = true,
}) => DailyMessage(
  id: id,
  heading: heading,
  text: text,
  authorName: 'Mako',
  createdAt: DateTime.now(),
  endsAt: endsAt,
  isNew: isNew,
);

void main() {
  late OpenApp it;

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api
      ..serverList = [
        serverWith(held: {...all, 'edit_welcome'}),
      ]
      ..welcomeNow = Welcome(message: _message());
  });

  final heading = find.text('Game night moves');
  List<String> asked(String about) => [
    for (final line in it.api.log)
      if (line.startsWith(about)) line,
  ];

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.text('nullHybrid').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  testDesktop('stands above the messages until it is put away', (tester) async {
    await it.open(tester);
    expect(heading, findsOneWidget);
    expect(find.text('Mako, today'), findsOneWidget);
    expect(
      tester.getTopLeft(heading).dy,
      greaterThan(tester.getBottomLeft(find.text('netcode').last).dy),
    );

    await tapOn(tester, find.text('Got it'));
    expect(heading, findsNothing);
    expect(asked('seen'), ['seen d1']);

    // An answer that is older than that does not bring it back, and tells the server again.
    it.live.event('welcome_changed', 101);
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    expect(asked('seen'), hasLength(2));

    // A new one does.
    it.api.welcomeNow = Welcome(message: _message(id: 'd2'));
    it.live.event('welcome_changed', 102);
    await tester.pumpAndSettle();
    expect(heading, findsOneWidget);

    // Another device put it away.
    it.api.welcomeNow = Welcome(message: _message(id: 'd2', isNew: false));
    it.live.push({'type': 'welcome_seen', 'server_id': 's1'});
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
  });

  testDesktop('stays away with the switch off and on an older server', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await it.open(tester);
    expect(heading, findsNothing);
    expect(asked('welcome'), isEmpty);
    await openMenu(tester);
    expect(find.text('Message of the day'), findsNothing);

    it.api.welcomeNow = null;
    it.settings.triesLater = true;
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    await tapOn(tester, find.text('Server settings'));
    expect(find.text('Welcome'), findsNothing);
  });

  testDesktop('waits while there is a call, and the menu says so', (
    tester,
  ) async {
    await it.open(tester);
    await tapOn(tester, find.text('Staff room'));
    expect(it.session.callChannel, isNotNull);
    await tapOn(tester, find.text('netcode'));
    expect(heading, findsNothing);
    await openMenu(tester);
    expect(find.text('New'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await it.session.leaveCall();
    await tester.pumpAndSettle();
    expect(heading, findsOneWidget);
  });

  testDesktop('can be read again from the menu', (tester) async {
    await it.open(tester);
    await openMenu(tester);
    await tapOn(tester, find.text('Message of the day').last);
    expect(find.byType(AlertDialog), findsOneWidget);
    // Reading it there counts too.
    expect(asked('seen'), ['seen d1']);
    await tapOn(tester, find.text('Close'));
    expect(heading, findsNothing);
    await openMenu(tester);
    expect(find.text('Message of the day'), findsOneWidget);
    expect(find.text('New'), findsNothing);
  });

  testDesktop('leaves the buttons of a call in reach', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.text('Staff room'));
    await openMenu(tester);
    await tapOn(tester, find.text('Message of the day').last);
    expect(find.byType(AlertDialog), findsOneWidget);
    await tapOn(tester, button('Leave').hitTestable());
    expect(it.session.callChannel, isNull);
  });

  testDesktop('shows no invite in streamer mode', (tester) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    it.api.welcomeNow = Welcome(
      message: _message(
        heading: 'Join voice.example.org#c0de',
        text: 'Or https://voice.example.org/#c0de',
      ),
    );
    await it.open(tester);
    void expectHidden() {
      expect(find.textContaining('c0de'), findsNothing);
      expect(find.text('Join (invite hidden)'), findsOneWidget);
      expect(find.text('Or (invite hidden)'), findsOneWidget);
    }

    expectHidden();
    await tapOn(tester, find.text('Got it'));
    await openMenu(tester);
    await tapOn(tester, find.text('Message of the day').last);
    expectHidden();
  });

  testDesktop('goes when it ends', (tester) async {
    it.api.welcomeNow = Welcome(
      message: _message(
        endsAt: DateTime.now().add(const Duration(milliseconds: 1500)),
      ),
    );
    await it.open(tester);
    expect(heading, findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 1600)),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(heading, findsNothing);
    await openMenu(tester);
    expect(find.text('Message of the day'), findsNothing);
  });

  testDesktop('opens a long text in its place', (tester) async {
    it.api.welcomeNow = Welcome(
      message: _message(text: List.filled(40, 'One more line').join('\n')),
    );
    await it.open(tester);
    final before = tester.getSize(find.byType(DailyMessageCard)).height;
    await tapOn(tester, find.text('Read all of it'));
    final after = tester.getSize(find.byType(DailyMessageCard)).height;
    expect(after, greaterThan(before));
    expect(after, lessThanOrEqualTo(desktop.height * 0.4));
    expect(find.text('Got it').hitTestable(), findsOneWidget);
  });

  testWidgets('stands above the channels on a phone', (tester) async {
    await it.open(tester, size: phone);
    expect(heading, findsOneWidget);
    expect(
      tester.getTopLeft(heading).dy,
      lessThan(tester.getTopLeft(find.text('netcode')).dy),
    );
    await tapOn(tester, find.byTooltip('Menu of nullHybrid'));
    expect(find.text('Message of the day'), findsNWidgets(2));
    await tester.tapAt(const Offset(5, 800));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Got it'));
    expect(heading, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits on a phone with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await it.open(tester, size: phone);
    expect(tester.takeException(), isNull);
    await tapOn(tester, find.text('Got it'));
    expect(heading, findsNothing);
  });

  group('the settings', () {
    testDesktop('write it, change its last day and take it down', (
      tester,
    ) async {
      it.api.welcomeNow = const Welcome();
      await it.openSettings(tester, 'Welcome');
      expect(isEnabled(tester, 'Save'), isFalse);
      await tapOn(tester, find.byType(Switch));
      await tapOn(tester, button('Save'));
      expect(find.byType(Problem), findsOneWidget);
      await tester.enterText(field('Heading'), ' Hello ');
      await tester.enterText(field('Text'), 'All of you');
      await tester.pump();
      await tapOn(tester, button('Save'));
      expect(asked('write'), ['write Hello, All of you, null']);
      expect(isEnabled(tester, 'Save'), isFalse);

      await tapOn(tester, find.text('No last day'));
      await tapOn(tester, find.text('OK'));
      await tapOn(tester, button('Save'));
      final now = DateTime.now();
      expect(
        asked('write').last,
        'write Hello, All of you, ${DateTime(now.year, now.month, now.day + 1)}',
      );
      expect(isEnabled(tester, 'Save'), isFalse);

      await tapOn(tester, find.byType(Switch));
      await tapOn(tester, button('Save'));
      expect(asked('take'), hasLength(1));
      expect(it.api.welcomeNow!.message, isNull);
    });

    testDesktop('keep what was typed when it was not saved', (tester) async {
      await it.openSettings(tester, 'Welcome');
      await tester.enterText(field('Heading'), 'Hello');
      await tester.pump();
      it.api.failure = ApiException.offline;
      await tapOn(tester, button('Save'));
      expect(find.byType(Problem), findsOneWidget);
      expect(find.text('Hello'), findsOneWidget);
      expect(isEnabled(tester, 'Save'), isTrue);
    });

    testDesktop('are only there for people who may', (tester) async {
      it.api.serverList = [serverWith(hasParts: true)];
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('Welcome'), findsNothing);
    });
  });
}
