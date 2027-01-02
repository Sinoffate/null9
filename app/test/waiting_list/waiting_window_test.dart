import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/notification_settings.dart';
import 'package:null9/screens/sign_row.dart';
import 'package:null9/teams/split_window.dart';
import 'package:null9/waiting_list/waiting_parts.dart';
import 'package:null9/waiting_list/waiting_window.dart';

import '../permissions/open_app.dart';
import 'fake_waiting_list_api.dart';

const _held = {
  'view_channel',
  'send_messages',
  'connect',
  'speak',
  'move_members',
};

void main() {
  late OpenApp it;

  void serve({Set<String> may = _held, bool isNew = true}) =>
      it.api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          ownerId: 'tess',
          hasPermissionParts: true,
          hasWaitingList: isNew,
          roles: roles,
          permissions: may,
          channels: [
            Channel(
              id: 'workshop',
              name: 'Workshop',
              kind: ChannelKind.voice,
              permissions: may,
            ),
            Channel(
              id: 'netcode',
              name: 'netcode',
              kind: ChannelKind.text,
              permissions: may,
            ),
          ],
        ),
      ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.api.grant = CallGrant(
      url: it.api.grant.url,
      token: it.api.grant.token,
      hasTeams: true,
    );
    serve();
  });

  Future<void> presence(WidgetTester tester, List<String> inCall) async {
    it.live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': <String>[],
      'calls': {
        'workshop': {
          for (final id in inCall) id: {'muted': false},
        },
      },
    });
    await tester.pumpAndSettle();
  }

  Future<void> join(
    WidgetTester tester, {
    Json? list,
    List<String> inCall = const ['ann', 'tess', 'mako', 'vee'],
    Size size = desktop,
  }) async {
    if (list != null) it.api.waitingLists.lists['workshop'] = list;
    await it.open(tester, size: size);
    await it.session.joinCall(it.session.server!.channels.first);
    it.session.showCall();
    it.calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        for (final id in inCall)
          CallPerson(
            id: '$id:1',
            name: id,
            isMe: id == 'ann',
            isMuted: false,
            isEncrypted: true,
          ),
      ],
    );
    await presence(tester, inCall);
    // A phone begins with the list of channels.
    if (size == phone) await tapOn(tester, find.text('Workshop').first);
    it.api.log.clear();
  }

  Future<void> hear(WidgetTester tester, Json? list) async {
    it.live.push(waitingNews(list));
    await tester.pumpAndSettle();
  }

  final window = find.byType(WaitingWindow);
  final sign = find.byType(WaitingSign);
  final panel = find.byType(WaitingPanel);
  Finder inside(Finder place, String text) =>
      find.descendant(of: place, matching: find.textContaining(text));

  Future<void> openList(WidgetTester tester) => tapOn(tester, sign);

  List<String> sent() => [
    for (final one in it.api.log)
      if (one.startsWith('waiting')) one,
  ];

  final full = waitingJson(
    playing: ['tess 3', 'ann 1'],
    waiting: ['mako', 'vee-'],
    next: ['mako'],
    seats: 2,
    last: ('round_over', 'tess'),
  );

  group('Without the list', () {
    Future<void> expectNone(WidgetTester tester) async {
      await join(tester, list: full);
      expect(sign, findsNothing);
      expect(panel, findsNothing);
      await tapOn(tester, button('Activities'));
      await tapOn(tester, find.text('Split into teams'));
      expect(find.byType(SplitWindow), findsOneWidget);
      expect(find.text('Waiting list'), findsNothing);
    }

    testDesktop('an older server has only the teams', (tester) async {
      serve(isNew: false);
      await expectNone(tester);
    });
  });

  testDesktop('someone who is alone can start one from "Activities"', (
    tester,
  ) async {
    await join(tester, inCall: ['ann']);
    await tapOn(tester, button('Activities'));
    await tapOn(tester, find.text('Split into teams'));
    expect(
      find.textContaining('Teams need at least two people.'),
      findsOneWidget,
    );
    await tapOn(tester, find.text('Waiting list'));
    await tapOn(tester, find.byTooltip('Fewer can play'));
    await tapOn(tester, find.byTooltip('More change'));
    await tapOn(tester, button('Start a list'));
    expect(sent(), ['waiting start workshop 4 2']);
    await hear(tester, waitingJson(playing: ['ann'], seats: 4, change: 2));
    expect(
      inside(window, 'Nobody waits. Everyone on the list plays.'),
      findsOneWidget,
    );
    expect(inside(sign, 'Nobody waits'), findsOneWidget);
  });

  testDesktop('no more change than can play', (tester) async {
    await join(tester);
    await tapOn(tester, button('Activities'));
    await tapOn(tester, find.text('Split into teams'));
    await tapOn(tester, find.text('Waiting list'));
    await tapOn(tester, find.byTooltip('More change'));
    for (var n = 0; n < 4; n++) {
      await tapOn(tester, find.byTooltip('Fewer can play'));
    }
    await tapOn(tester, button('Start a list'));
    expect(sent(), ['waiting start workshop 1 1']);
  });

  testDesktop('the sign opens the list, which says what happens next', (
    tester,
  ) async {
    await join(tester, list: full);
    expect(inside(sign, 'Next in:'), findsOneWidget);
    expect(inside(sign, 'Mako'), findsOneWidget);
    expect(tester.widget<CallSign>(find.byType(CallSign)).isLoud, isFalse);
    await openList(tester);
    for (final text in [
      '3 rounds in a row',
      '1 round',
      'Goes out next',
      'Comes in next',
      'Not now. Keeps this place',
      'Tess goes to the end of the line, and Mako comes in.',
      'Tess pressed "Round over"',
      'Everyone who can see Workshop can read this list.',
    ]) {
      expect(inside(window, text), findsOneWidget, reason: text);
    }
    await tapOn(tester, button('Round over'));
    expect(sent(), ['waiting round over workshop step-1']);
    // The buttons of the call can still be pressed beside it.
    expect(button('Leave').hitTestable(), findsOneWidget);
  });

  testDesktop('the sign stands out only for whoever comes in next', (
    tester,
  ) async {
    await join(
      tester,
      list: waitingJson(
        playing: ['tess'],
        waiting: ['ann'],
        next: ['ann'],
        seats: 1,
      ),
    );
    expect(inside(sign, 'Next in: you'), findsOneWidget);
    expect(tester.widget<CallSign>(find.byType(CallSign)).isLoud, isTrue);
  });

  testDesktop('a few presses on a number are one change', (tester) async {
    await join(tester, list: full);
    await openList(tester);
    await tapOn(tester, find.byTooltip('More can play'));
    await tapOn(tester, find.byTooltip('More can play'));
    expect(
      find.descendant(of: window, matching: find.text('4')),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(sent(), ['waiting resize workshop step-1 4 1']);
  });

  testDesktop('a number that was just changed is sent when the window closes', (
    tester,
  ) async {
    await join(tester, list: full);
    await openList(tester);
    await tester.tap(find.byTooltip('More can play'));
    await tester.pump();
    await tester.tap(find.byTooltip('Close').last);
    await tester.pumpAndSettle();
    expect(window, findsNothing);
    expect(sent(), ['waiting resize workshop step-1 3 1']);
  });

  testDesktop('the last step can be taken back', (tester) async {
    await join(tester, list: full);
    await openList(tester);
    await tapOn(tester, button('Take it back'));
    expect(sent(), ['waiting take back workshop step-1']);
  });

  testDesktop('a round that did not end says so, and can be tried again', (
    tester,
  ) async {
    await join(tester, list: full);
    await openList(tester);
    it.api.waitingLists.failure = ApiException.offline;
    await tapOn(tester, button('Round over'));
    expect(
      inside(window, 'The round did not end. Nothing changed.'),
      findsOneWidget,
    );
    it.api.waitingLists.failure = null;
    await tapOn(tester, button('Try again'));
    expect(inside(window, 'The round did not end'), findsNothing);
    expect(sent(), hasLength(2));
  });

  testDesktop('whoever does not answer can be replaced', (tester) async {
    await join(
      tester,
      list: waitingJson(
        playing: ['ann 1', 'tess?'],
        waiting: ['vee'],
        next: ['vee'],
        seats: 2,
      ),
    );
    await openList(tester);
    expect(inside(window, 'Has not answered yet'), findsOneWidget);
    await tapOn(tester, button('Take Vee instead'));
    expect(sent(), ['waiting replace workshop tess step-1']);
  });

  testDesktop('someone who left the call keeps their place', (tester) async {
    await join(
      tester,
      list: waitingJson(playing: ['ann'], waiting: ['mako'], seats: 1),
      inCall: ['ann', 'tess'],
    );
    await openList(tester);
    expect(inside(window, 'Not in the call'), findsOneWidget);
    expect(
      inside(window, 'Nobody can come in now, so nobody changes.'),
      findsOneWidget,
    );
  });

  testDesktop('sitting out ends with "I\'m back"', (tester) async {
    await join(
      tester,
      list: waitingJson(playing: ['tess'], waiting: ['ann-'], seats: 1),
    );
    await openList(tester);
    expect(
      inside(window, 'You sit out. Your place is number 1.'),
      findsOneWidget,
    );
    await tapOn(tester, button("I'm back"));
    expect(sent(), ['waiting sit out workshop false']);
  });

  testDesktop('someone who is not on the list reads it, and can join', (
    tester,
  ) async {
    await join(tester, list: waitingJson(playing: ['tess', 'mako']));
    await openList(tester);
    expect(button('Round over'), findsNothing);
    expect(button('Take it back'), findsNothing);
    await tapOn(tester, button('Put me on it'));
    expect(sent(), ['waiting join workshop']);
  });

  testDesktop('without the permission to write it can only be read', (
    tester,
  ) async {
    serve(may: const {'view_channel', 'connect', 'speak'});
    await join(tester, list: waitingJson(playing: ['tess', 'mako']));
    expect(panel, findsNothing);
    await openList(tester);
    expect(
      inside(window, 'You can read the list, but not join it.'),
      findsOneWidget,
    );
    expect(button('Put me on it'), findsNothing);
    expect(button('End the list'), findsNothing);
  });

  testDesktop('ending the list asks first', (tester) async {
    await join(tester, list: full);
    await openList(tester);
    await tapOn(tester, button('End the list'));
    expect(find.text('End the list for everyone?'), findsOneWidget);
    expect(
      find.text('2 play and 2 wait. The order is deleted. The call goes on.'),
      findsOneWidget,
    );
    expect(sent(), isEmpty);
    await tapOn(tester, button('End it'));
    expect(sent(), ['waiting end workshop']);
    await hear(tester, null);
    expect(sign, findsNothing);
    expect(button('Start a list'), findsOneWidget);
  });

  testDesktop('splitting the call says what becomes of the list', (
    tester,
  ) async {
    await join(tester, list: full);
    await openList(tester);
    await tapOn(tester, find.text('Teams'));
    expect(
      find.textContaining('The waiting list stays in Workshop.'),
      findsOneWidget,
    );
  });

  group('The panel of the call', () {
    testDesktop('asks the others whether they join', (tester) async {
      await join(tester);
      await hear(tester, waitingJson(playing: ['tess']));
      expect(inside(panel, 'Tess started a waiting list'), findsOneWidget);
      await tapOn(tester, button('Join'));
      expect(sent(), ['waiting join workshop']);
      await tapOn(tester, button('No, thanks'));
      expect(panel, findsNothing);
      expect(sent(), hasLength(1));
    });

    testDesktop('asks whoever came in, also on another page', (tester) async {
      await join(
        tester,
        list: waitingJson(playing: ['tess'], waiting: ['ann'], seats: 1),
      );
      await tapOn(tester, find.text('netcode').first);
      await hear(
        tester,
        waitingJson(
          playing: ['ann?'],
          waiting: ['tess'],
          seats: 1,
          step: 'step-2',
          last: ('round_over', 'tess'),
        ),
      );
      expect(inside(panel, 'You play now'), findsOneWidget);
      expect(inside(panel, 'Tess went out.'), findsOneWidget);
      // Nobody is moved or unmuted.
      expect(it.session.callChannel!.id, 'workshop');
      await tapOn(tester, button("I'm in"));
      await tapOn(tester, button('Not now'));
      expect(sent(), ['waiting in workshop', 'waiting sit out workshop true']);
    });

    testDesktop('says what just happened, for 10 seconds', (tester) async {
      await join(tester, list: full);
      await hear(
        tester,
        waitingJson(
          playing: ['ann 2', 'mako?'],
          waiting: ['vee-', 'tess'],
          seats: 2,
          step: 'step-2',
          last: ('round_over', 'tess'),
        ),
      );
      expect(
        inside(panel, 'Tess ended the round. Mako plays, and Tess waits.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Take it back'));
      expect(sent(), ['waiting take back workshop step-2']);
      await tester.pump(const Duration(seconds: 11));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
    });
  });

  testWidgets('a phone has all of it, with the buttons of the call below', (
    tester,
  ) async {
    await join(tester, list: full, size: phone);
    await openList(tester);
    expect(button('Round over').hitTestable(), findsOneWidget);
    expect(find.text('Leave').hitTestable(), findsOneWidget);
    expect(find.byTooltip('More can play'), findsOneWidget);
    await tapOn(tester, button('Round over'));
    expect(sent(), ['waiting round over workshop step-1']);
    // The panel of the call is in sight, so the page does not ask it too.
    await hear(
      tester,
      waitingJson(playing: ['tess', 'ann?'], seats: 2, step: 'step-2'),
    );
    expect(inside(panel, 'You play now').hitTestable(), findsOneWidget);
    expect(button("I'm in").hitTestable(), findsOneWidget);
  });

  for (final size in [phone, desktop]) {
    testDesktop('large text runs over no edge at ${size.width}', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await join(
        tester,
        list: waitingJson(
          playing: ['tess 3', 'mako?', 'ann'],
          waiting: ['vee'],
          next: ['vee'],
          seats: 3,
          last: ('round_over', 'tess'),
        ),
        size: size,
      );
      await openList(tester);
      expect(window, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testDesktop('someone outside of the call can read the list', (tester) async {
    it.api.waitingLists.lists['workshop'] = full;
    await it.open(tester);
    await tester.tap(find.text('Workshop').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('Open without joining'));
    final outside = find.byType(OutsideList);
    expect(inside(outside, 'Play now: Tess and you'), findsOneWidget);
    expect(inside(outside, 'Wait: Mako and Vee'), findsOneWidget);
    expect(inside(outside, 'Join Workshop to get a place.'), findsOneWidget);
    await hear(tester, null);
    expect(inside(outside, 'Play now'), findsNothing);
  });

  group('/round', () {
    Future<void> type(WidgetTester tester, String line) async {
      await tester.enterText(find.byType(EditableText).last, line);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    setUp(() => it.settings.interface = 'command_line');

    testDesktop('ends the round', (tester) async {
      await join(tester, list: full);
      await type(tester, '/round');
      expect(sent(), ['waiting round over workshop step-1']);
      expect(find.textContaining('You ended the round.'), findsOneWidget);
    });

    testDesktop('says so where there is no list', (tester) async {
      await join(tester);
      await type(tester, '/round');
      expect(
        find.textContaining('This call has no waiting list.'),
        findsOneWidget,
      );
      expect(sent(), isEmpty);
    });
  });

  group('With something else in front', () {
    Future<void> comeIn(WidgetTester tester) async {
      await join(
        tester,
        list: waitingJson(playing: ['tess'], waiting: ['ann'], seats: 1),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      await hear(
        tester,
        waitingJson(
          playing: ['ann?'],
          waiting: ['tess'],
          seats: 1,
          step: 'step-2',
          last: ('round_over', 'tess'),
        ),
      );
    }

    testDesktop('a notification asks it', (tester) async {
      await comeIn(tester);
      final notice = it.notices.visible.values.single;
      expect(notice.title, 'You play now');
      expect(notice.body, 'In Workshop. Tess went out.');
      // A locked phone names nobody.
      expect(notice.lockedTitle, 'You play now');
      expect(notice.lockedBody, 'In Workshop');
      expect(
        [for (final one in notice.actions) one.label],
        ["I'm in", 'Not now'],
      );
      it.notices.press(notice.id, 'not_now');
      await tester.pumpAndSettle();
      expect(sent(), ['waiting sit out workshop true']);
      expect(it.notices.visible, isEmpty);
    });

    testDesktop('an answer that did not arrive is asked for again', (
      tester,
    ) async {
      await comeIn(tester);
      it.api.waitingLists.failure = ApiException.offline;
      it.notices.press(it.notices.visible.keys.single, 'in');
      await tester.pumpAndSettle();
      expect(
        it.notices.visible.values.single.title,
        'That did not work. Try again',
      );
    });

    testDesktop('the notification goes with the turn', (tester) async {
      await comeIn(tester);
      expect(it.notices.visible, hasLength(1));
      await hear(tester, null);
      expect(it.notices.visible, isEmpty);
    });

    testDesktop('do not disturb holds it back', (tester) async {
      it.api.notifications = const NotificationSettings(doNotDisturb: true);
      await comeIn(tester);
      expect(it.notices.visible, isEmpty);
      expect(it.session.waiting.turn, isNotNull);
    });
  });
}
