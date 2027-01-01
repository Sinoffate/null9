import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/permissions/navigation.dart';
import 'package:null9/setup_check/findings.dart';
import 'package:null9/setup_check/setup_page.dart';
import 'package:null9/setup_check/test_call.dart';
import 'package:null9/two_factor/qr_picture.dart';

import '../permissions/open_app.dart';
import 'fake_test_call.dart';

/// As on Android.
void testPhone(String about, WidgetTesterCallback body) => testWidgets(
  about,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.android),
);

void main() {
  late OpenApp it;
  late FakeTestCall call;
  late List<ServerPlace> opened;
  late List<Uri> links;
  setUp(() {
    it = OpenApp()..api.setupUpload = [for (var i = 0; i < 100; i++) 100000];
    call = FakeTestCall();
    opened = [];
    links = [];
  });

  /// The page in the app, with calls that are not real.
  Future<void> open(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    final theme = Theme.of(tester.element(find.byType(Scaffold).first));
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: ServerNavigation(
            open: opened.add,
            child: SetupPage(
              session: it.session,
              testCall: call,
              askOwnAddress: (_, {required stopped}) async => true,
              openLink: (address) async {
                links.add(address);
                return true;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double topOf(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  testDesktop('Every host gets there from "Health", without the switch', (
    tester,
  ) async {
    await it.openSettings(tester, 'Health');
    // The numbers are still tried out.
    expect(it.api.log, isNot(contains('look at the machine')));
    expect(find.text('Memory'), findsNothing);
    expect(find.text('How people reach it'), findsOneWidget);
    await tapOn(tester, button('Check my setup'));
    expect(find.byType(SetupPage), findsOneWidget);
    expect(button('Start'), findsOneWidget);
    expect(find.textContaining('uses about 10 MB'), findsOneWidget);
    // Nothing is tried before the person starts it.
    expect(it.api.log, isNot(contains('look at the setup')));
    await tapOn(tester, find.byTooltip('Back'));
    expect(find.text('How people reach it'), findsOneWidget);
  });

  testDesktop('Shows each line, and invites people when all is fine', (
    tester,
  ) async {
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(find.text('Everything gets through'), findsOneWidget);
    expect(find.text('Fine'), findsNWidgets(7));
    expect(find.text('The address voice.example.org'), findsOneWidget);
    expect(find.text('Lasts until 12 March'), findsOneWidget);
    await tapOn(tester, button('Invite people'));
    expect(opened.single, isA<InvitesPlace>());
  });

  testDesktop('Says what to forward, and leads to the guide', (tester) async {
    call.results[CallWay.udp] = CallResult.blocked;
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(find.text("Voice doesn't get through on port 7882"), findsOneWidget);
    expect(find.text('Broken'), findsOneWidget);
    await tapOn(tester, button('Open the guide'));
    expect(
      links.single.toString(),
      'https://github.com/Sinoffate/null9/blob/main/docs/self-hosting.md'
      '#what-you-need',
    );
    await tapOn(tester, button('How that works'));
    expect(links, hasLength(2));
    call.results[CallWay.udp] = CallResult.through;
    await tapOn(tester, button('Check again'));
    expect(find.text('Everything gets through'), findsOneWidget);
  });

  testDesktop('Shows all of the text before it copies it', (tester) async {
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
    await open(tester);
    await tapOn(tester, button('Start'));
    await tapOn(tester, button('Copy for help'));
    final shown = tester
        .widget<SelectableText>(find.byType(SelectableText))
        .data!;
    expect(copied, isNull);
    for (final secret in [
      it.session.address.host,
      it.session.account.username,
      it.session.account.displayName,
      it.session.server!.name,
      it.api.setupPlace!.sendToken,
      'calls.example.org',
    ]) {
      // "send" is a word of its own.
      expect(shown, isNot(contains(RegExp('\\b${RegExp.escape(secret)}\\b'))));
    }
    await tapOn(tester, button('Copy it'));
    expect(copied, shown);
    expect(find.text('Copied'), findsOneWidget);
    await tapOn(tester, button('Close'));
    expect(find.byType(SelectableText), findsNothing);
  });

  testDesktop('Asks before it makes a call stutter', (tester) async {
    it.api.setup = (origin: Origin.outside, inCalls: 3);
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(find.text('3 people are in calls'), findsOneWidget);
    await tapOn(tester, button('Leave out the upload'));
    expect(find.text('Left out, as you chose'), findsOneWidget);
    expect(find.text('Everything gets through'), findsOneWidget);
  });

  testDesktop('Can be stopped, and keeps what is done', (tester) async {
    call.hold = Completer();
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(find.text('Checking'), findsOneWidget);
    expect(find.text('Waits'), findsNWidgets(3));
    expect(find.text('Fine'), findsNWidgets(3));
    await tapOn(tester, button('Stop'));
    expect(find.text('You stopped the check'), findsOneWidget);
    expect(find.text('3 of 7 are done. They stay below.'), findsOneWidget);
    expect(find.text('Waits'), findsNothing);
  });

  testDesktop('In the same house, it says how to find out more', (
    tester,
  ) async {
    it.api.setup = (origin: Origin.sameHouse, inCalls: 0);
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(
      find.text('You are in the same house as your server'),
      findsOneWidget,
    );
    expect(find.text('Not known'), findsNWidgets(3));
    expect(find.textContaining('port 7882'), findsNothing);
    await tapOn(tester, button('Show the address as a code'));
    expect(find.byType(QrPicture), findsOneWidget);
  });

  testDesktop('Says what is in the way of the check itself', (tester) async {
    await open(tester);
    it.api.setup = null;
    await tapOn(tester, button('Start'));
    expect(find.text('Update your server first'), findsOneWidget);
    await tapOn(tester, button('Open "Updates"'));
    expect(opened.single, isA<UpdatesPlace>());
  });

  testDesktop('Says when someone else was in the room', (tester) async {
    call.results[CallWay.udp] = CallResult.notPrivate;
    await open(tester);
    await tapOn(tester, button('Start'));
    expect(find.text('The check stopped'), findsOneWidget);
    await tapOn(tester, button('Copy for help'));
    expect(
      find.textContaining('someone else was in the test room'),
      findsOneWidget,
    );
  });

  testDesktop('Tells a screen reader each result once', (tester) async {
    await open(tester);
    tester.takeAnnouncements();
    await tapOn(tester, button('Start'));
    final said = [for (final one in tester.takeAnnouncements()) one.message];
    expect(said.toSet(), hasLength(said.length));
    expect(
      said.first,
      'The address voice.example.org: Fine. Null9 reaches it from outside.',
    );
  });

  testPhone('On a phone, what is broken comes first', (tester) async {
    call.results[CallWay.udp] = CallResult.blocked;
    await open(tester, size: phone);
    await tapOn(tester, button('Start'));
    expect(
      topOf(tester, 'Voice and video, port 7882, UDP'),
      lessThan(topOf(tester, 'The address voice.example.org')),
    );
    // The buttons stay at the bottom.
    expect(
      tester.getBottomLeft(button('Check again')).dy,
      greaterThan(phone.height - 40),
    );
  });

  testPhone('On a phone at home, it asks for mobile data first', (
    tester,
  ) async {
    it.api.setup = (origin: Origin.sameHouse, inCalls: 0);
    await open(tester, size: phone);
    await tapOn(tester, button('Start'));
    expect(find.textContaining('Turn off Wi-Fi'), findsOneWidget);
    expect(call.ways, isEmpty);
    await tapOn(tester, button('Check anyway'));
    expect(call.ways, [CallWay.udp]);
  });
}
