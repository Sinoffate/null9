import 'package:flutter_test/flutter_test.dart';
import 'package:null9/direct/direct_messages.dart';

import 'direct_app.dart';

const _code = '4821 0937 5560 7714 2093 8846';
const _here = OwnDevice(
  sessionId: 'here',
  name: 'Computer',
  state: OwnDeviceState.approved,
  isThis: true,
);
const _laptop = OwnDevice(
  sessionId: 'laptop',
  name: 'Laptop',
  state: OwnDeviceState.waiting,
);

void main() {
  testDesktop('a new device asks to be let in', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!.access = DirectAccess.notApproved,
    );
    expect(find.byTooltip('New conversation'), findsNothing);
    await tapOn(tester, inList('Add this device'));
    await tapOn(tester, find.text('Ask my other device'));
    expect(it.direct!.log, ['ask to be approved']);
    expect(find.text('Waiting for your other device'), findsWidgets);

    it.direct!.change(() => it.direct!.codes['here'] = _code);
    await tester.pumpAndSettle();
    expect(find.text('4821'), findsOneWidget);
    expect(isEnabled(tester, 'It is the same'), isFalse);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('It is the same'));
    expect(it.direct!.log.last, 'confirm own here');
    it.direct!.change(() => it.direct!.access = DirectAccess.ready);
    await tester.pumpAndSettle();
    expect(find.text('4821'), findsNothing);
    expect(find.byTooltip('New conversation'), findsOneWidget);
  });

  testDesktop('starting over says what is lost, and asks who it is', (
    tester,
  ) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!.access = DirectAccess.notApproved,
    );
    await tapOn(tester, inList('Add this device'));
    await tapOn(tester, find.text('I have no other device'));
    expect(find.text('Start over without your other device?'), findsOneWidget);
    expect(
      find.textContaining('Your older messages stay behind'),
      findsOneWidget,
    );
    await tester.enterText(field('Password'), 'secret');
    await tapOn(tester, find.text('Start over'));
    expect(it.direct!.log, ['start over with secret']);
  });

  testDesktop('a device in use asks whether the new one is theirs', (
    tester,
  ) async {
    final it = await openDirect(tester);
    it.direct!.change(() => it.direct!.ownDevices = const [_here, _laptop]);
    await tester.pumpAndSettle();
    expect(find.text('Is this new device yours?'), findsOneWidget);
    expect(find.textContaining('“Laptop”'), findsOneWidget);
    await tapOn(tester, find.text('It is mine'));
    expect(it.direct!.log, ['begin approval laptop']);
    it.direct!.change(() => it.direct!.codes['laptop'] = _code);
    await tester.pumpAndSettle();
    expect(find.text('4821'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tapOn(tester, find.text('It is the same'));
    expect(it.direct!.log.last, 'confirm own laptop');
    expect(find.text('4821'), findsNothing);
  });

  testDesktop('a device that is not theirs is signed out', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!.ownDevices = const [_here, _laptop],
    );
    await tapOn(tester, find.text('Not mine'));
    expect(it.direct!.log, ['end laptop']);
    expect(find.textContaining('Change your password'), findsOneWidget);
  });

  testDesktop('the devices that it let in are asked about too', (tester) async {
    const tablet = OwnDevice(
      sessionId: 'tablet',
      name: 'Tablet',
      state: OwnDeviceState.approved,
    );
    final it = await openDirect(
      tester,
      before: (it) => it.direct!
        ..ownDevices = const [_here, _laptop, tablet]
        ..letIn['laptop'] = const [tablet],
    );
    await tapOn(tester, find.text('Not mine'));
    expect(find.textContaining('It let in “Tablet”'), findsOneWidget);
    await tapOn(tester, find.text('End that sign-in too'));
    expect(it.direct!.log, ['end laptop', 'end tablet']);
    expect(find.text('“Tablet” is signed out'), findsOneWidget);
  });

  testDesktop('so is one with another code', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!
        ..ownDevices = const [_here, _laptop]
        ..codes['laptop'] = _code,
    );
    await tapOn(tester, find.text('It is mine'));
    await tapOn(tester, find.text('It is different'));
    expect(it.direct!.log, ['begin approval laptop', 'end laptop']);
    expect(find.textContaining('Change your password'), findsOneWidget);
  });

  testDesktop('the others say when someone started over', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!.ownDevices = const [
        _here,
        OwnDevice(
          sessionId: 'new',
          name: 'Phone',
          state: OwnDeviceState.isNew,
          startedOver: true,
        ),
      ],
    );
    expect(find.text('Someone started over with your account'), findsOneWidget);
    await tapOn(tester, find.text('End that sign-in'));
    expect(it.direct!.log, ['end new']);
  });

  testDesktop('signing out of the last device warns first', (tester) async {
    final it = await openDirect(tester);
    await tapOn(tester, find.byTooltip('You'));
    await tapOn(tester, find.text('Sign out'));
    expect(find.text('This is your last device'), findsOneWidget);
    await tapOn(tester, find.text('Cancel'));
    expect(it.app.session, isNotNull);
    await tapOn(tester, find.byTooltip('You'));
    await tapOn(tester, find.text('Sign out'));
    await tapOn(tester, find.text('Sign out and delete'));
    expect(it.app.session, isNull);
    expect(it.direct!.hasErased, isTrue);
  });

  testDesktop('with another device, the messages stay there', (tester) async {
    final it = await openDirect(
      tester,
      before: (it) => it.direct!.ownDevices = const [
        _here,
        OwnDevice(
          sessionId: 'phone',
          name: 'Phone',
          state: OwnDeviceState.approved,
        ),
      ],
    );
    await tapOn(tester, find.byTooltip('You'));
    await tapOn(tester, find.text('Sign out'));
    expect(find.textContaining('stay on your other devices'), findsOneWidget);
    await tapOn(tester, find.text('Sign out').last);
    expect(it.app.session, isNull);
  });

  group('the settings', () {
    testDesktop('say who may write', (tester) async {
      final it = await openDirect(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Direct messages'));
      expect(find.text('Who may write to you'), findsOneWidget);
      await tapOn(tester, find.text('Nobody new'));
      expect(it.direct!.whoMayWrite, WhoMayWrite.nobodyNew);
    });

    testDesktop('list whom the person blocked', (tester) async {
      final it = await openDirect(tester);
      await it.session.setWhispersBlocked('vee', blocked: true);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Direct messages'));
      expect(find.text('Blocked, 1'), findsOneWidget);
      await tapOn(tester, find.text('Unblock'));
      expect(it.session.whisperChoices!.blocked, isEmpty);
      expect(find.text('Vee'), findsNothing);
    });

    testDesktop('end a device', (tester) async {
      final it = await openDirect(
        tester,
        before: (it) => it.direct!.ownDevices = const [
          _here,
          OwnDevice(
            sessionId: 'phone',
            name: 'Old phone',
            state: OwnDeviceState.approved,
          ),
          OwnDevice(
            sessionId: 'gone',
            name: 'Tablet',
            state: OwnDeviceState.ended,
          ),
        ],
      );
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Direct messages'));
      await tapOn(tester, find.text('End its sign-in'));
      expect(find.text('End the sign-in of “Old phone”?'), findsOneWidget);
      await tapOn(tester, find.text('End it'));
      await tapOn(tester, find.text('Stop trusting'));
      await tapOn(tester, find.text('Stop trusting').last);
      expect(it.direct!.log, ['end phone', 'end gone']);
    });

    testDesktop('leave the page out while the switch is off', (tester) async {
      final it = OpenApp()..direct = FakeDirect();
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      expect(find.text('Direct messages'), findsNothing);
    });
  });
}
