import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/card_reader.dart';
import 'package:null9/direct/direct_messages.dart';
import 'package:null9/two_factor/models.dart';

import '../fake_card_reader.dart';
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

  testDesktop('a smart card signs for starting over', (tester) async {
    final before = CardReader.here;
    final reader = FakeCardReader();
    CardReader.here = reader;
    addTearDown(() => CardReader.here = before);
    final it = await openDirect(
      tester,
      before: (it) {
        it.direct!.access = DirectAccess.notApproved;
        it.api
          ..knowsCards = true
          ..cards.add(
            SecurityKey(id: 'c1', name: 'Work', addedAt: DateTime(2026)),
          );
      },
    );
    await tapOn(tester, inList('Add this device'));
    await tapOn(tester, find.text('I have no other device'));
    it.direct!.problem = ApiException(
      ApiProblem.codeNeeded,
      'Update Null9.',
      secondStep: SecondStep(
        hasApp: false,
        card: CardChallenge(
          id: 'c',
          host: 'voice.example.org',
          accountId: '00000000-0000-0000-0000-000000000001',
          challenge: 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8',
          keys: {FakeCardReader.hashOf(0): 'c1'},
        ),
      ),
    );
    await tester.enterText(field('Password'), 'secret');
    await tester.tap(find.text('Start over'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(reader.asked.single.$1.purpose, CardPurpose.startOver);
    it.direct!.problem = null;
    reader.sign();
    await tester.pumpAndSettle();
    expect(it.direct!.log, hasLength(2));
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

  group('older messages', () {
    const phone = OwnDevice(
      sessionId: 'phone',
      name: 'Phone',
      state: OwnDeviceState.approved,
    );
    DirectCopy copy(DirectCopyState state, {double? part, int messages = 0}) =>
        DirectCopy(
          sessionId: 'phone',
          name: 'Phone',
          state: state,
          part: part,
          messages: messages,
          problem: state == DirectCopyState.failed ? 'It was damaged.' : '',
        );

    Future<OpenApp> openWith(WidgetTester tester, DirectCopy copy) =>
        openDirect(
          tester,
          before: (it) => it.direct!
            ..ownDevices = const [_here, phone]
            ..copies = [copy],
        );

    testDesktop('are copied only when the person says so', (tester) async {
      final it = await openWith(tester, copy(DirectCopyState.offered));
      expect(find.text('Copy your messages to “Phone”?'), findsOneWidget);
      expect(it.direct!.log, isEmpty);
      await tapOn(tester, find.text('Copy them'));
      expect(it.direct!.log, ['copy to phone']);
      await tapOn(tester, find.text('Not now'));
      expect(it.direct!.log.last, 'close copy phone');
      expect(find.text('Copy them'), findsNothing);
    });

    testDesktop('say how far they are', (tester) async {
      final it = await openWith(
        tester,
        copy(DirectCopyState.sending, part: 0.25),
      );
      double? shown() => tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value;
      expect(shown(), 0.25);
      it.direct!.change(
        () => it.direct!.copies = [copy(DirectCopyState.receiving, part: 0.5)],
      );
      await tester.pumpAndSettle();
      expect(find.text('Loading your older messages'), findsOneWidget);
      expect(shown(), 0.5);
      it.direct!.change(
        () =>
            it.direct!.copies = [copy(DirectCopyState.received, messages: 248)],
      );
      await tester.pumpAndSettle();
      expect(find.text('248 messages came from “Phone”.'), findsOneWidget);
    });

    testDesktop('bring their files if the person wants that', (tester) async {
      final it = await openWith(tester, copy(DirectCopyState.offered));
      it.direct!.files = (files: 12, size: 340 * 1000 * 1000);
      await tapOn(tester, find.text('Copy them'));
      expect(
        find.textContaining('12 files on this device, 340 MB in all'),
        findsOneWidget,
      );
      expect(it.direct!.log, isEmpty);
      // Anywhere else means neither.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(it.direct!.log, isEmpty);
      await tapOn(tester, find.text('Copy them'));
      await tapOn(tester, find.text('Only messages'));
      expect(it.direct!.log, ['copy to phone']);
      await tapOn(tester, find.text('Copy them'));
      await tapOn(tester, find.text('Messages and files'));
      expect(it.direct!.log.last, 'copy to phone with files');
    });

    testDesktop('say how far their files are', (tester) async {
      DirectCopy files({bool isWaiting = false}) => DirectCopy(
        sessionId: 'phone',
        name: 'Phone',
        state: DirectCopyState.sendingFiles,
        part: 0.25,
        files: 12,
        filesDone: 3,
        isWaiting: isWaiting,
      );
      final it = await openWith(tester, files());
      expect(find.text('Copying your files to “Phone”'), findsOneWidget);
      expect(find.text('3 of 12 files'), findsOneWidget);
      it.direct!.change(() => it.direct!.copies = [files(isWaiting: true)]);
      await tester.pumpAndSettle();
      expect(find.textContaining('Open Null9 on “Phone”'), findsOneWidget);
      await tapOn(tester, find.text('Stop'));
      expect(it.direct!.log, ['close copy phone']);

      Future<void> shows(DirectCopy copy, String text) async {
        it.direct!.change(() => it.direct!.copies = [copy]);
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
      }

      DirectCopy came(int messages, int files, {String problem = ''}) =>
          DirectCopy(
            sessionId: 'phone',
            name: 'Phone',
            state: problem.isEmpty
                ? DirectCopyState.received
                : DirectCopyState.filesFailed,
            messages: messages,
            files: files,
            problem: problem,
          );
      await shows(came(248, 1), '248 messages and one file came from “Phone”.');
      await shows(came(0, 12), '12 files came from “Phone”.');
      await shows(
        came(0, 0, problem: 'The disk is full.'),
        'Some of your files could not be copied',
      );
    });

    testDesktop('say so when they did not come', (tester) async {
      final it = await openWith(tester, copy(DirectCopyState.failed));
      expect(
        find.text('It was damaged. Nothing on this device changed.'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('OK'));
      expect(it.direct!.log, ['close copy phone']);
    });

    testDesktop('can be copied from the settings later', (tester) async {
      final it = await openDirect(
        tester,
        chats: (direct) => [
          FakeChat(others: const [tess], direct: direct),
        ],
        before: (it) => it.direct!.ownDevices = const [_here, phone, _laptop],
      );
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Direct messages').last);
      // Not to the one that still waits.
      expect(find.text('Copy your messages to it'), findsOneWidget);
      await tapOn(tester, find.text('Copy your messages to it'));
      expect(it.direct!.log, ['copy to phone']);
    });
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

    testDesktop('turn direct connections on and off', (tester) async {
      final it = await openDirect(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Direct messages'));
      expect(find.textContaining('see your internet address'), findsOneWidget);
      await tapOn(tester, find.text('Connect directly'));
      expect(it.direct!.connectDirectly, isTrue);
      await tapOn(tester, find.text('Connect directly'));
      expect(it.direct!.connectDirectly, isFalse);
      it.direct!.change(() => it.direct!.connectDirectly = null);
      await tester.pumpAndSettle();
      expect(find.text('Connect directly'), findsNothing);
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
