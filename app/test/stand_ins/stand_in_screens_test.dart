import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/screens/delete_account.dart';
import 'package:null9/screens/menu_parts.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/stand_ins/models.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import 'samples.dart';

const _taken = WayBack(
  serverId: 's1',
  serverName: 'nullHybrid',
  oldOwner: ann,
  newOwner: mako,
  daysLeft: 21,
);
const _took = WayBack(
  serverId: 's1',
  serverName: 'nullHybrid',
  oldOwner: mako,
  newOwner: ann,
  daysLeft: 21,
);
const _refused = ApiException(ApiProblem.offline, 'No connection.');

/// A notice at the top that starts with [title].
Finder _note(String title) =>
    find.byWidgetPredicate((widget) => widget is Note && widget.title == title);

Finder _inNote(String title, String button) =>
    find.descendant(of: _note(title), matching: find.text(button));

void main() {
  late OpenApp it;

  void use({
    List<StandIn> standIns = const [],
    List<WayBack> waysBack = const [],
  }) => it.api.standIns.list = StandInList(
    standIns: standIns,
    waysBack: waysBack,
  );

  /// The server says that [standIns] and [waysBack] are what there is now.
  Future<void> change(
    WidgetTester tester, {
    List<StandIn> standIns = const [],
    List<WayBack> waysBack = const [],
  }) async {
    use(standIns: standIns, waysBack: waysBack);
    it.live.push({'type': 'stand_ins_changed'});
    await tester.pumpAndSettle();
  }

  void belongsTo(String owner, {OwnerChange? change}) => it.api.serverList = [
    serverWith(ownerId: owner, hasStandIns: true, ownerChange: change),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    belongsTo('ann');
  });

  Future<void> openServerPage(WidgetTester tester) =>
      it.openSettings(tester, 'Server');

  Future<void> openTabMenu(WidgetTester tester) async {
    await tester.tap(find.text('nullHybrid').first, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  group('The owner', () {
    testDesktop('reads what it means, then asks a member', (tester) async {
      it.api.twoFactorOn = true;
      it.api.standIns.signedIn = const [
        SignedInDevice(id: 'a', name: 'This computer', isThis: true),
        SignedInDevice(id: 'b', name: 'Old phone', saysHere: false),
        SignedInDevice(id: 'c', name: 'Laptop'),
      ];
      await openServerPage(tester);
      await tapOn(tester, find.text('Pick a stand-in…'));
      expect(isEnabled(tester, 'Ask…'), isFalse);
      expect(
        find.textContaining('will be able to read every channel'),
        findsOneWidget,
      );
      expect(
        find.textContaining("Old phone can't tell yet that you are there"),
        findsOneWidget,
      );
      expect(find.textContaining('Laptop'), findsNothing);

      await tapOn(tester, find.text('Choose a member'));
      await tapOn(tester, find.text('Mako').last);
      await tapOn(tester, find.text('Choose'));
      await tapOn(tester, find.text('90 days'));
      it.api.log.clear();
      await tapOn(tester, find.text('Ask Mako…'));
      await tester.enterText(field('Password'), 'secret');
      await tester.enterText(
        field('Code from your authenticator app'),
        '123456',
      );
      // Enter asks nobody.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(it.api.log, isNot(contains(startsWith('ask mako'))));

      use(
        standIns: [
          standIn(StandInPart.owner, StandInPhase.asked, daysLeft: 14),
        ],
      );
      await tapOn(tester, find.text('Ask Mako'));
      expect(
        it.api.log,
        contains(startsWith('ask mako to stand in after 90 days secret')),
      );
      // Back where it began, with the question in it.
      expect(find.text('Asked today. Can answer for 14 days'), findsOneWidget);
    });

    testDesktop('hears that a second step would help, without one', (
      tester,
    ) async {
      await openServerPage(tester);
      await tapOn(tester, find.text('Pick a stand-in…'));
      await tapOn(tester, find.text('Choose a member'));
      await tapOn(tester, find.text('Mako').last);
      await tapOn(tester, find.text('Choose'));
      await tapOn(tester, find.text('Ask Mako…'));
      expect(find.textContaining('A second step stops that.'), findsOneWidget);
      expect(find.text('Turn on a second step'), findsOneWidget);
    });

    testDesktop('says that they are there, if the server never heard it', (
      tester,
    ) async {
      await openServerPage(tester);
      await tapOn(tester, find.text('Pick a stand-in…'));
      await tapOn(tester, find.text('Choose a member'));
      await tapOn(tester, find.text('Mako').last);
      await tapOn(tester, find.text('Choose'));
      await tapOn(tester, find.text('Ask Mako…'));
      await tester.enterText(field('Password'), 'secret');
      it.api.standIns.refusal = const ApiException(
        ApiProblem.appTooOld,
        'Update.',
      );
      final before = it.api.standIns.timesHere;
      await tapOn(tester, find.text('Ask Mako'));
      expect(it.api.standIns.timesHere, before + 1);
      expect(
        it.api.log.where((line) => line.startsWith('ask mako')),
        hasLength(2),
      );
      expect(find.text('Is it you?'), findsNothing);
    });

    testDesktop('ends it on the page', (tester) async {
      use(standIns: [standIn(StandInPart.owner, StandInPhase.waiting)]);
      await openServerPage(tester);
      expect(
        find.text('Stand-in. Can step in after 60 days without you'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('End it'));
      use();
      await tapOn(tester, find.text('End it'));
      expect(it.api.log, contains('end the stand-in on s1'));
      expect(find.text('Mako is no longer your stand-in'), findsOneWidget);
      expect(find.text('Pick a stand-in…'), findsOneWidget);
    });

    testDesktop('can look again when it did not load', (tester) async {
      it.api.standIns.unreachable = _refused;
      await openServerPage(tester);
      expect(find.text('This could not be loaded'), findsOneWidget);
      it.api.standIns.unreachable = null;
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Pick a stand-in…'), findsOneWidget);
    });

    testDesktop('sees nothing of it without the switch, on an old server or '
        'as someone else', (tester) async {
      it.settings.triesLater = false;
      await openServerPage(tester);
      expect(find.text('If you are away'), findsNothing);

      it = OpenApp();
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      await openServerPage(tester);
      expect(find.text('If you are away'), findsNothing);

      it = OpenApp();
      it.settings
        ..isTestVersion = true
        ..triesLater = true;
      belongsTo('mako');
      await openServerPage(tester);
      expect(find.text('If you are away'), findsNothing);
    });

    testDesktop('can still end it without the switch', (tester) async {
      it.settings.triesLater = false;
      use(standIns: [standIn(StandInPart.owner, StandInPhase.waiting)]);
      await openServerPage(tester);
      expect(find.text('End it'), findsOneWidget);
      expect(find.text('Pick someone else…'), findsNothing);
    });

    testDesktop('hears in time, and that their click stopped it', (
      tester,
    ) async {
      use(
        standIns: [
          standIn(StandInPart.owner, StandInPhase.stepping, daysLeft: 5),
        ],
      );
      await it.open(tester);
      const wanted = 'Mako gets nullHybrid in 5 days.';
      expect(_note(wanted), findsOneWidget);
      expect(tester.widget<Note>(_note(wanted)).action, isNull);

      // It says so as long as the server doesn't know.
      it.api.standIns.unreachable = _refused;
      it.uses.add((isFirst: true));
      await tester.pumpAndSettle();
      expect(find.textContaining('Waits for the connection.'), findsOneWidget);

      it.api.standIns.unreachable = null;
      await tester.pump(const Duration(seconds: 31));
      await tester.pumpAndSettle();
      expect(find.textContaining('Waits for the connection.'), findsNothing);
      await change(
        tester,
        standIns: [
          standIn(
            StandInPart.owner,
            StandInPhase.waiting,
            ended: StandInEnd.ownerIsBack,
            isNews: true,
          ),
        ],
      );
      const back = 'You are back, so nullHybrid stays yours.';
      expect(_note(wanted), findsNothing);
      await tapOn(tester, _inNote(back, 'Got it'));
      expect(it.api.log, contains('saw the stand-in on s1'));
      expect(_note(back), findsNothing);
    });

    testDesktop('is asked after a restored backup', (tester) async {
      use(
        standIns: [
          standIn(StandInPart.owner, StandInPhase.waiting, asksAgain: true),
        ],
      );
      await it.open(tester);
      const title = 'Mako is your stand-in. Is that still right?';
      // Nothing answers it but the two buttons.
      expect(_inNote(title, 'Got it'), findsNothing);
      await tapOn(tester, _inNote(title, 'No, end it'));
      expect(it.api.log, contains('end the stand-in on s1'));
      await tapOn(tester, _inNote(title, 'Yes'));
      expect(it.api.log, contains('saw the stand-in on s1'));
    });
  });

  group('The stand-in', () {
    setUp(() => belongsTo('mako'));

    testDesktop('reads what it means before they say yes', (tester) async {
      it.api.twoFactorOn = true;
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
        ],
      );
      await it.open(tester);
      // No window opens by itself.
      expect(find.text('Be the stand-in for nullHybrid?'), findsNothing);
      await tapOn(tester, find.text('Read more'));
      for (final part in [
        'Mako has chosen 30, 60 or 90 days.',
        'You could then read every channel,',
        "You never get Mako's private messages, password or account",
        'Mako can take it back for 30 days',
        'The machine is not part of it',
      ]) {
        expect(find.textContaining(part), findsOneWidget, reason: part);
      }
      await tester.enterText(field('Password'), 'secret');
      await tester.enterText(
        field('Code from your authenticator app'),
        '123456',
      );
      use(standIns: [standIn(StandInPart.standIn, StandInPhase.waiting)]);
      await tapOn(tester, find.text('Yes, I will'));
      expect(
        it.api.log,
        contains(startsWith('accept standing in on s1 secret')),
      );
      expect(find.text('Stand-in for nullHybrid'), findsOneWidget);
      // Nothing tells how long the owner was away, or when the button comes.
      expect(find.text('Step in…'), findsNothing);
      expect(find.textContaining('days'), findsNothing);
    });

    testDesktop('has to turn on a second step first, and can say no', (
      tester,
    ) async {
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
        ],
      );
      await it.open(tester);
      await tapOn(tester, find.text('Read more'));
      expect(find.text('First turn on a second step'), findsOneWidget);
      expect(find.text('Yes, I will'), findsNothing);
      use();
      await tapOn(tester, find.text('No, thanks'));
      expect(it.api.log, contains('end the stand-in on s1'));
      expect(find.text('Be the stand-in for nullHybrid?'), findsNothing);
      // They know.
      expect(
        _note('You are no longer the stand-in for nullHybrid.'),
        findsNothing,
      );
    });

    testDesktop('finds the question in the menu after "Later"', (tester) async {
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
        ],
      );
      await it.open(tester);
      await tapOn(tester, find.text('Later'));
      expect(find.text('Read more'), findsNothing);
      await openTabMenu(tester);
      await tapOn(tester, find.widgetWithText(MenuRow, 'Stand-in'));
      expect(find.text('Be the stand-in for nullHybrid?'), findsOneWidget);
    });

    testDesktop('steps in, and can call it off', (tester) async {
      it.api.twoFactorOn = true;
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.waiting, canStepIn: true),
        ],
      );
      await it.open(tester);
      await tapOn(tester, _inNote('You can step in for Mako.', 'Look at it'));
      await tapOn(tester, find.text('Step in…'));
      expect(find.text('14 more days begin'), findsOneWidget);
      await tester.enterText(field('Password'), 'secret');
      await tester.enterText(
        field('Code from your authenticator app'),
        '123456',
      );
      it.api.standIns.refusal = const ApiException(ApiProblem.notYet, 'No.');
      await tapOn(tester, find.text('Step in'));
      expect(
        find.textContaining("You can't step in yet. Mako may have been here"),
        findsOneWidget,
      );
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.stepping, daysLeft: 14),
        ],
      );
      await tapOn(tester, find.text('Step in'));
      expect(find.text('You own nullHybrid in 14 days'), findsOneWidget);

      use(standIns: [standIn(StandInPart.standIn, StandInPhase.waiting)]);
      await tapOn(tester, find.text('Call it off'));
      expect(it.api.log, contains('call off stepping in on s1'));
      expect(find.textContaining('You are the stand-in.'), findsOneWidget);
    });

    testDesktop('reads what holds it up', (tester) async {
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.stepping, daysLeft: 1),
        ],
      );
      await it.open(tester);
      await tapOn(
        tester,
        _inNote('You are stepping in for Mako.', 'Look at it'),
      );
      expect(find.text('Your second step is off'), findsOneWidget);
      expect(find.text('You own nullHybrid within a day'), findsOneWidget);
    });

    testDesktop('hears once that it has ended, also after a restart', (
      tester,
    ) async {
      use(standIns: [standIn(StandInPart.standIn, StandInPhase.waiting)]);
      await it.open(tester);
      const title = 'You are no longer the stand-in for nullHybrid.';
      expect(_note(title), findsNothing);
      await change(tester);
      await tapOn(tester, _inNote(title, 'Got it'));
      expect(_note(title), findsNothing);
      await change(tester);
      expect(_note(title), findsNothing);
    });

    testDesktop('sees nothing of a question without the switch', (
      tester,
    ) async {
      it.settings.triesLater = false;
      use(
        standIns: [
          standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
        ],
      );
      await it.open(tester);
      expect(find.byType(Note), findsNothing);
      await openTabMenu(tester);
      expect(find.byType(MenuRow), findsNothing);
    });
  });

  group('After the change', () {
    testDesktop('the old owner takes it back, without any role', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(ownerId: 'mako', held: const {}, hasStandIns: true),
      ];
      it.settings.triesLater = false;
      use(waysBack: [_taken]);
      await it.open(tester);
      const title = 'nullHybrid belongs to Mako now.';
      await tapOn(tester, _inNote(title, 'Later'));
      expect(_note(title), findsNothing);
      // The next day it is there again.
      await change(
        tester,
        waysBack: [
          const WayBack(
            serverId: 's1',
            serverName: 'nullHybrid',
            oldOwner: ann,
            newOwner: mako,
            daysLeft: 20,
          ),
        ],
      );
      expect(_note(title), findsOneWidget);

      await openTabMenu(tester);
      await tapOn(tester, find.text('Take the server back… 20 days left'));
      expect(find.text('What Mako changed stays changed'), findsOneWidget);
      await tester.enterText(field('Password'), 'secret');
      use();
      await tapOn(tester, find.text('Take it back').last);
      expect(it.api.log, contains('take back s1 secret'));
      const done = 'nullHybrid is yours again.';
      await tapOn(tester, _inNote(done, 'Got it'));
      expect(_note(done), findsNothing);
    });

    testDesktop('the new owner reads what they can not do yet', (tester) async {
      use(waysBack: [_took]);
      await openServerPage(tester);
      expect(
        find.textContaining('Mako can take the server back for 21 days more'),
        findsOneWidget,
      );
      expect(find.text('Pick a stand-in…'), findsNothing);
      await tapOn(tester, find.text('Give it back to Mako…'));
      await tester.enterText(field('Password'), 'secret');
      await tapOn(tester, find.text('Give it back'));
      expect(it.api.log, contains('hand s1 to mako with secret'));
    });

    testDesktop('everyone hears of it once', (tester) async {
      const change = OwnerChange(
        oldOwner: mako,
        newOwner: (id: 'tess', username: 'tess', displayName: 'Tess'),
      );
      belongsTo('tess', change: change);
      await it.open(tester);
      const title = 'nullHybrid now belongs to Tess.';
      expect(find.textContaining('Tess took over from Mako'), findsOneWidget);
      await tapOn(tester, _inNote(title, 'Got it'));
      expect(_note(title), findsNothing);
      it.live.push({'type': 'stand_ins_changed'});
      await tester.pumpAndSettle();
      expect(_note(title), findsNothing);
    });
  });

  testDesktop('an administrator reads what to do if it looks wrong', (
    tester,
  ) async {
    belongsTo('tess');
    const tess = (id: 'tess', username: 'tess', displayName: 'Tess');
    StandIn seen(StandInPhase phase, {int? daysLeft, StandInEnd? ended}) =>
        StandIn(
          serverId: 's1',
          serverName: 'nullHybrid',
          owner: tess,
          person: mako,
          part: StandInPart.administrator,
          phase: phase,
          daysLeft: daysLeft,
          ended: ended,
        );
    use(standIns: [seen(StandInPhase.stepping, daysLeft: 14)]);
    await it.open(tester);
    const title = 'Mako is stepping in for Tess.';
    await tapOn(tester, _inNote(title, 'What is this?'));
    expect(find.text('Does it look wrong?'), findsOneWidget);
    await tapOn(tester, find.text('Close'));
    await tapOn(tester, _inNote(title, 'Got it'));
    await change(
      tester,
      standIns: [seen(StandInPhase.waiting, ended: StandInEnd.ownerIsBack)],
    );
    expect(_note('Nobody is stepping in for Tess any more.'), findsOneWidget);
  });

  testDesktop('nobody can remove the old owner for 30 days', (tester) async {
    use(waysBack: [_took]);
    await it.open(tester);
    await tester.tap(find.text('Mako').last, buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    const why =
        "Mako owned this server before, and can't be removed for 21 days.";
    await tester.ensureVisible(find.text(why));
    for (final text in ['Remove from nullHybrid', 'Ban from nullHybrid']) {
      expect(
        tester.widget<MenuRow>(find.widgetWithText(MenuRow, text)).onPressed,
        isNull,
      );
    }
  });

  testDesktop('deleting the account says what happens to the server', (
    tester,
  ) async {
    Future<void> openPage() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: Theme.of(tester.element(find.byType(Scaffold).first)),
          home: Scaffold(
            body: SingleChildScrollView(
              child: DeleteAccount(session: it.session, onCancel: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    use(waysBack: [_took]);
    await it.open(tester);
    await openPage();
    expect(isEnabled(tester, 'Delete server'), isFalse);
    expect(isEnabled(tester, 'Hand over'), isTrue);
    expect(find.textContaining('nullHybrid goes back to Mako'), findsOneWidget);
    // It is in nobody's way.
    expect(isEnabled(tester, 'Delete my account'), isTrue);

    it = OpenApp();
    belongsTo('mako');
    use(waysBack: [_taken]);
    await tester.pumpWidget(const SizedBox());
    await it.open(tester);
    await openPage();
    expect(
      find.text("You can't take nullHybrid back after this"),
      findsOneWidget,
    );
  });

  testDesktop('streamer mode holds all but what the owner has to know', (
    tester,
  ) async {
    StreamerMode.setUse(it.settings, StreamerModeUse.always);
    use(
      standIns: [
        standIn(StandInPart.owner, StandInPhase.waiting, asksAgain: true),
      ],
    );
    await it.open(tester);
    expect(find.byType(Note), findsNothing);
    await change(
      tester,
      standIns: [
        standIn(StandInPart.owner, StandInPhase.stepping, daysLeft: 5),
      ],
    );
    expect(_note('Mako gets nullHybrid in 5 days.'), findsOneWidget);
  });

  testWidgets('a phone shows the window as a page', (tester) async {
    belongsTo('mako');
    it.api.twoFactorOn = true;
    use(
      standIns: [
        standIn(StandInPart.standIn, StandInPhase.asked, daysLeft: 14),
      ],
    );
    await it.open(tester, size: phone);
    await tapOn(tester, find.text('Read more'));
    expect(find.byTooltip('Back'), findsOneWidget);
    expect(find.text('Yes, I will'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
