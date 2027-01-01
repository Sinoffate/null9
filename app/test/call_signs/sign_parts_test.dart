import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call_signs/sign_parts.dart';
import 'package:null9/interfaces/command_line_interface.dart';
import 'package:null9/profiles/person_picture.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/one_hand.dart';
import 'package:null9/state/settings.dart';

import '../fake_null9_api.dart';
import '../interfaces/command_line_test.dart' show run;
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';

void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp()
      ..watcher = FakeWatcher()
      ..settings.isTestVersion = true
      ..settings.triesLater = true;
    it.api.grant = CallGrant(
      url: 'wss://calls.example',
      token: FakeNull9Api.callToken('ann:1'),
      hasSigns: true,
    );
  });

  Future<void> tell(WidgetTester tester, Map<String, Json> people) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', ...people.keys],
      'calls': {
        'room': {'ann': <String, Object>{}, ...people},
      },
    });
    await tester.pumpAndSettle();
  }

  /// Goes into the call with Tess and Mako, and opens its page.
  Future<void> join(WidgetTester tester, {Size size = desktop}) async {
    await it.open(tester, size: size);
    await tapOn(tester, find.text('Staff room'));
    CallPerson someone(String id, String name) => CallPerson(
      id: '$id:1',
      name: name,
      isMe: false,
      isMuted: false,
      isEncrypted: true,
    );
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        const CallPerson(
          id: 'ann:1',
          name: 'Ann',
          isMe: true,
          isMuted: false,
          isEncrypted: true,
        ),
        someone('tess', 'Tess'),
        someone('mako', 'Mako'),
      ],
      notPrivate: null,
    );
    await tell(tester, {'tess': {}, 'mako': {}});
    it.api.log.clear();
  }

  Finder inList(Finder what) =>
      find.descendant(of: find.byType(ChannelList), matching: what);

  testDesktop('Nothing shows on a server that knows none of it', (
    tester,
  ) async {
    it.api.grant = CallGrant(
      url: 'wss://calls.example',
      token: FakeNull9Api.callToken('ann:1'),
    );
    await join(tester);
    expect(find.text('Raise hand'), findsNothing);
    expect(find.text('Be right back'), findsNothing);
    await tapOn(tester, find.text('More'));
    expect(find.text('Raise hand'), findsNothing);
    expect(find.text('Be right back'), findsNothing);
  });

  testDesktop('Nothing shows without the switch for what comes later', (
    tester,
  ) async {
    it.settings.triesLater = false;
    await join(tester);
    await tell(tester, {
      'tess': {'raised_hand': 1},
      'mako': {'break_minutes': 3, 'self_muted': true},
    });
    expect(find.text('Raise hand'), findsNothing);
    expect(find.byType(HandSign), findsNothing);
    expect(find.byType(BreakSign), findsNothing);
    expect(find.text('1 hand up'), findsNothing);
    expect(it.handSounds, 0);
  });

  testDesktop('A hand goes up and down with the button of the call', (
    tester,
  ) async {
    await join(tester);
    await tapOn(tester, button('Raise hand'));
    expect(it.api.log, ['hand room true']);
    expect(find.text('Your hand is up'), findsOneWidget);
    await tell(tester, {
      'ann': {'raised_hand': 2},
      'tess': {'raised_hand': 1},
      'mako': {},
    });
    expect(find.text('Your hand is up, 2nd'), findsOneWidget);
    expect(find.text('2 hands up'), findsOneWidget);
    expect(inList(find.byType(HandSign)), findsNWidgets(2));
    expect(it.handSounds, 1);
    await tapOn(tester, button('Lower my hand'));
    expect(it.api.log.last, 'hand room false');
    expect(find.text('1 hand up'), findsOneWidget);
  });

  testDesktop('Hands have their names while another server is on screen', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(),
      const ServerDetails(id: 's2', name: 'Friday raids', seq: 7),
    ];
    it.api.membersOn['s2'] = const [];
    await join(tester);
    await tell(tester, {
      'tess': {'raised_hand': 1},
    });
    final session = it.session;
    final channel = session.callChannel!;
    session.selectServer('s2');
    await tester.pumpAndSettle();
    unawaited(
      Navigator.of(tester.element(find.byType(ChannelList))).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: HandsUp(session: session, channel: channel),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('1 hand up'));
    expect(
      find.descendant(
        of: find.byType(MenuAnchor),
        matching: find.byWidgetPredicate(
          (one) => one is PersonPicture && one.name == 'Tess',
        ),
      ),
      findsNWidgets(2),
      reason: 'on the button and in the list',
    );
    expect(find.text('Tess'), findsOne);
  });

  testDesktop('"More" has both first, on every page', (tester) async {
    await join(tester);
    await tapOn(tester, find.text('netcode'));
    await tapOn(tester, find.text('More'));
    final entries = tester
        .widgetList<MenuItemButton>(find.byType(MenuItemButton))
        .map((entry) => (entry.child! as Text).data)
        .take(2);
    expect(entries, ['Raise hand', 'Be right back']);
    await tapOn(tester, find.text('Raise hand'));
    expect(it.api.log, ['hand room true']);
  });

  testDesktop('The list lowers hands for those who may', (tester) async {
    await join(tester);
    await tell(tester, {
      'mako': {'raised_hand': 1},
      'tess': {'raised_hand': 2},
    });
    await tapOn(tester, find.text('2 hands up'));
    await tapOn(tester, find.byTooltip("Lower Mako's hand"));
    expect(it.api.log, ['lower room mako']);
  });

  testDesktop('The list lowers no hands without the permission', (
    tester,
  ) async {
    it.api.serverList = [
      serverWith(ownerId: 'mako', held: {'view_channel', 'connect', 'speak'}),
    ];
    await join(tester);
    await tell(tester, {
      'mako': {'raised_hand': 1},
    });
    await tapOn(tester, find.text('1 hand up'));
    expect(find.byTooltip("Lower Mako's hand"), findsNothing);
  });

  testDesktop('A break mutes, and "I\'m back" leaves it so', (tester) async {
    await join(tester);
    await tapOn(tester, button('Be right back'));
    expect(it.calls.state.value.isMuted, true);
    expect(it.api.log, ['break room true']);
    // In the call panel, and below their name.
    expect(find.text('Back soon'), findsNWidgets(2));
    await tell(tester, {
      'ann': {'break_minutes': 65, 'self_muted': true},
      'tess': {},
    });
    expect(find.text('Back soon, gone 1 h 5 min'), findsNWidgets(2));
    expect(inList(find.text('1 h 5 min')), findsOneWidget);
    await tapOn(tester, button("I'm back").last);
    expect(it.api.log.last, 'break room false');
    expect(it.calls.state.value.isMuted, true);
    expect(find.text('You are still muted'), findsOneWidget);
    await tapOn(tester, find.text('Unmute'));
    expect(find.text('You are still muted'), findsNothing);
  });

  testDesktop('Asks once about a screen that is still shared', (tester) async {
    await join(tester);
    final before = it.calls.state.value;
    it.calls.state.value = CallState(
      phase: before.phase,
      people: before.people,
      shares: const [
        CallShare(id: 'x', name: 'Ann', isMine: true, isEncrypted: true),
      ],
      notPrivate: null,
    );
    await tester.pumpAndSettle();
    await tapOn(tester, button('Be right back'));
    expect(find.text('You are still sharing'), findsOneWidget);
    await tapOn(tester, button('Go on'));
    expect(find.text('You are still sharing'), findsNothing);
    expect(it.calls.stopShareCount, 0);
  });

  testDesktop('What did not work can be tried again', (tester) async {
    await join(tester);
    it.api.failure = ApiException.offline;
    await tapOn(tester, button('Raise hand'));
    expect(find.text('Your hand did not go up'), findsOneWidget);
    it.api.failure = null;
    await tapOn(tester, button('Try again'));
    expect(find.text('Your hand did not go up'), findsNothing);
    expect(find.text('Your hand is up'), findsOneWidget);
  });

  testDesktop('The command line has a command for each', (tester) async {
    it.settings.interface = commandLineInterface.id;
    await it.open(tester);
    await run(tester, '/join staff');
    await run(tester, '/hand');
    expect(it.api.log.last, 'hand room true');
    await run(tester, '/brb');
    expect(it.api.log.last, 'break room true');
    expect(it.calls.state.value.isMuted, true);
    await run(tester, '/brb');
    expect(it.api.log.last, 'break room false');
    expect(it.calls.state.value.isMuted, true);
  });

  testDesktop('A narrow list keeps every sign, and cuts the name', (
    tester,
  ) async {
    await join(tester);
    await tell(tester, {
      'tess': {
        'raised_hand': 12,
        'break_minutes': 12,
        'muted': true,
        'self_muted': true,
        'deafened': true,
      },
    });
    expect(tester.takeException(), isNull);
    expect(inList(find.byType(HandSign)), findsOneWidget);
    expect(inList(find.byType(BreakSign)), findsOneWidget);
    expect(inList(find.text('12 min')), findsNothing);
    expect(tester.getSize(inList(find.text('Tess'))).width, greaterThan(20));
    expect(
      find.bySemanticsLabel(RegExp('hand up, 12th, back soon, gone 12 min')),
      findsOneWidget,
    );
  });

  testWidgets('The panel for one thumb has both under "More"', (tester) async {
    it.settings.callThumb = CallThumb.right;
    await join(tester, size: phone);
    await tapOn(tester, find.byTooltip('Back'));
    Finder inPanel(Finder what) =>
        find.descendant(of: find.byType(OneHandPanel), matching: what);
    await tapOn(tester, inPanel(find.text('More')));
    Finder entry(String text) =>
        find.descendant(of: find.byType(MoreSheet), matching: find.text(text));
    expect(entry('Be right back'), findsOne);
    await tapOn(tester, entry('Raise hand'));
    expect(it.api.log, contains('hand room true'));
    expect(inPanel(find.text('Your hand is up')), findsOne);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('A phone has both on the page of the call', (tester) async {
    await join(tester, size: phone);
    expect(tester.takeException(), isNull);
    await tapOn(tester, button('Raise hand'));
    expect(it.api.log, ['hand room true']);
    await tapOn(tester, button('Back soon'));
    expect(it.calls.state.value.isMuted, true);
    await tell(tester, {
      'tess': {'raised_hand': 1},
    });
    await tapOn(tester, find.text('1 hand up'));
    await tapOn(tester, find.byTooltip("Lower Tess's hand"));
    expect(it.api.log.last, 'lower room tess');
    expect(tester.takeException(), isNull);
  });
}
