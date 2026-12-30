import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/streaming.dart';
import 'package:null9/interfaces/front_page/paper.dart';
import 'package:null9/screens/account_page.dart';
import 'package:null9/screens/server_dialogs.dart';
import 'package:null9/screens/settings_view.dart';
import 'package:null9/status/person_status.dart';
import 'package:null9/streamer_mode/covered.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';

const _address = 'voice.example.org';

/// Everything on screen, also in text fields.
Finder _onScreen(String text) =>
    find.textContaining(text, findRichText: true, skipOffstage: false);

void main() {
  late OpenApp it;
  setUpAll(() async {
    // The newspaper would load them in the middle of its test.
    for (final font in [mastheadFont, headlineFont, labelFont]) {
      await font.load();
    }
  });
  setUp(() => it = OpenApp());

  Future<void> share(WidgetTester tester, {bool isOn = true}) async {
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      shares: [
        if (isOn)
          const CallShare(
            id: '1',
            name: 'Ann',
            isMine: true,
            isEncrypted: true,
          ),
      ],
    );
    await tester.pumpAndSettle();
  }

  /// Brings what is far down on the account page into being.
  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find
          .descendant(
            of: find.byType(AccountPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> openPage(WidgetTester tester, String title) async {
    await tapOn(tester, find.text('Settings'));
    await tapOn(
      tester,
      find.descendant(
        of: find.byType(SettingsList),
        matching: find.text(title),
      ),
    );
  }

  testDesktop('the account page and menu lose the address and username', (
    tester,
  ) async {
    it.api.host = const HostInfo(
      name: 'Ann',
      contact: 'ann@example.org',
      youngestAge: 16,
    );
    await it.open(tester);
    await openPage(tester, 'Account');
    expect(_onScreen('on $_address'), findsOneWidget);

    await share(tester);
    await tapOn(tester, find.byTooltip('You'));
    expect(_onScreen(_address), findsNothing);
    expect(_onScreen('Streamer mode hides the rest'), findsOneWidget);

    await share(tester, isOn: false);
    expect(_onScreen('on $_address'), findsNWidgets(2));
    await tapOn(tester, find.byTooltip('You'));

    final contact = _onScreen('Contact: ');
    await scrollTo(tester, contact);
    expect(_onScreen('ann@example.org'), findsOneWidget);
    await share(tester);
    expect(_onScreen('ann@example.org'), findsNothing);
    expect(contact, findsOneWidget);
  });

  testDesktop('an invite is covered, and can be copied or shown', (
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
    await it.open(tester);
    await share(tester);
    await tapOn(tester, find.text('Invite people'));
    await tapOn(tester, button('Make invite'));
    expect(_onScreen(_address), findsNothing);
    await tapOn(tester, button('Copy invite'));
    expect(copied, '$_address#c0de');
    await tapOn(tester, find.text('Show anyway'));
    expect(_onScreen('$_address#c0de'), findsOneWidget);

    // The next one, and the next stream, start covered.
    await share(tester, isOn: false);
    await share(tester);
    expect(_onScreen(_address), findsNothing);
  });

  testDesktop('typing an invite shows dots', (tester) async {
    await it.open(tester);
    await share(tester);
    await tapOn(tester, find.byTooltip('Add a server'));
    expect(tester.widget<EditableText>(field('Invite')).obscureText, isTrue);
    await tester.enterText(field('Invite'), 'other.example.net#x');
    await tapOn(tester, button('Use invite'));
    expect(
      find.descendant(
        of: find.byType(ServerAdder),
        matching: find.textContaining('That invite is for another address'),
      ),
      findsOneWidget,
    );
  });

  testDesktop('messages that are already on screen lose their invites', (
    tester,
  ) async {
    it.api.post('netcode', 'Come to $_address#c0de', by: 'mako');
    await it.open(tester);
    expect(_onScreen('$_address#c0de'), findsOneWidget);
    await share(tester);
    expect(_onScreen(_address), findsNothing);
    expect(_onScreen('Come to (invite hidden)'), findsOneWidget);
    await share(tester, isOn: false);
    expect(_onScreen('$_address#c0de'), findsOneWidget);
  });

  testDesktop('so do the headlines of the newspaper', (tester) async {
    it.api.post('netcode', 'Come to $_address#c0de', by: 'mako');
    it.settings.interface = 'front_page';
    await it.open(tester);
    expect(_onScreen('$_address#c0de'), findsWidgets);
    it.calls.streaming.state.value = const StreamState(
      phase: StreamPhase.live,
      channelId: 'room',
    );
    await tester.pumpAndSettle();
    expect(_onScreen(_address), findsNothing);
    expect(_onScreen('(invite hidden)'), findsWidgets);
  });

  testDesktop('the codes of two-factor sign-in are covered', (tester) async {
    it.api.twoFactorOn = true;
    await it.open(tester);
    await share(tester);
    await openPage(tester, 'Account');
    await scrollTo(tester, button('New recovery codes'));
    await tapOn(tester, button('New recovery codes'));
    await tester.enterText(field('Password'), 'a long password');
    final code = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(code.last, '123456');
    await tapOn(tester, button('Make new codes'));
    final covered = find.byType(Covered);
    expect(covered, findsOneWidget);
    expect(find.byType(SelectableText), findsNothing);
    await tapOn(tester, find.text('Show anyway'));
    expect(find.byType(SelectableText), findsOneWidget);
  });

  testDesktop('the sign in the top bar leads to the page', (tester) async {
    await it.open(tester);
    expect(find.byTooltip('Streamer mode is on'), findsNothing);
    await share(tester);
    await tapOn(tester, find.byTooltip('Streamer mode is on'));
    expect(find.text('It is on now.'), findsOneWidget);
    await tapOn(tester, find.text('Never'));
    expect(find.text('It is off now.'), findsOneWidget);
    expect(find.byTooltip('Streamer mode is on'), findsNothing);
    expect(StreamerMode.useIn(it.settings), StreamerModeUse.never);
  });

  testWidgets('the sign fits on a phone', (tester) async {
    await it.open(tester, size: phone);
    await share(tester);
    expect(find.byTooltip('Streamer mode is on').hitTestable(), findsOne);
    expect(tester.takeException(), isNull);
  });

  for (final size in [desktop, phone]) {
    testWidgets('the menu with a status follows it at ${size.width}', (
      tester,
    ) async {
      it.settings
        ..isTestVersion = true
        ..triesNext = true;
      await it.open(tester, size: size);
      await tapOn(tester, find.byTooltip('You'));
      expect(_onScreen('on $_address'), findsOneWidget);
      // The menu stays open meanwhile.
      await share(tester);
      expect(_onScreen(_address), findsNothing);
      expect(_onScreen('Streamer mode hides the rest'), findsOneWidget);
    });
  }

  testDesktop('an invite in a status is hidden', (tester) async {
    it.settings
      ..isTestVersion = true
      ..triesNext = true;
    it.api.memberList = [
      for (final member in people)
        Member(
          id: member.id,
          username: member.username,
          displayName: member.displayName,
          roleIds: member.roleIds,
          status: member.id == 'mako'
              ? const PersonStatus(words: 'Join $_address/#abc')
              : member.status,
        ),
    ];
    await it.open(tester);
    it.presence(['ann', 'mako']);
    await tester.pumpAndSettle();
    expect(_onScreen('Join $_address'), findsOneWidget);
    await share(tester);
    expect(find.text('Join (invite hidden)'), findsOneWidget);
    await tapOn(tester, find.text('Join (invite hidden)'));
    expect(find.text('Join (invite hidden)'), findsNWidgets(2));
    expect(_onScreen(_address), findsNothing);
  });
}
