import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/badges/badge_api.dart';
import 'package:null9/badges/offer_notice.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/recording/recording_parts.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/more_below.dart';
import 'package:null9/screens/people_sidebar.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';

import '../permissions/open_app.dart';
import 'fake_badge_api.dart';

void main() {
  late OpenApp it;
  late FakeBadgeApi badges;
  late ServerBadge lost, map;

  void allow({bool giving = true}) => it.api.serverList = [
    serverWith(
      ownerId: 'zed',
      held: {'view_channel', if (giving) 'give_badges'},
    ),
  ];

  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    badges = it.api.badges;
    lost = badges.put('🧭', 'Lost again', isGiven: true);
    map = badges.put('🗺️', 'Map maker');
    allow();
  });

  Finder row(String name) => find.descendant(
    of: find.byType(PeopleSidebar),
    matching: find.text(name),
  );

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(row(name), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
  }

  Future<void> openProfile(WidgetTester tester, [String name = 'Tess']) async {
    await it.open(tester);
    await tapOn(tester, row(name));
  }

  Future<void> hear(WidgetTester tester) async {
    it.live.push({'type': 'badges_changed', 'server_id': 's1'});
    await tester.pumpAndSettle();
  }

  group('a profile', () {
    testDesktop('shows the badges, and one of them after a press', (
      tester,
    ) async {
      badges
        ..putOn('tess', lost)
        ..putOn('tess', map, reason: 'For the map', byName: null, by: null);
      await openProfile(tester);
      expect(find.text('Badges'), findsOneWidget);
      expect(find.text('Lost again'), findsOneWidget);
      expect(find.text('For the exit'), findsNothing);
      await tapOn(tester, find.text('Lost again'));
      expect(find.text('For the exit'), findsOneWidget);
      expect(find.text('From Mako, Dec 24, 2026'), findsOneWidget);
      await tapOn(tester, find.text('Map maker'));
      expect(find.text('For the exit'), findsNothing);
      expect(find.text('For the map'), findsOneWidget);
      expect(find.textContaining('From'), findsNothing);
      // Nobody but the person can do anything about them here.
      expect(button('Hide it'), findsNothing);
      await tapOn(tester, find.text('Map maker').first);
      expect(find.text('For the map'), findsNothing);
    });

    testDesktop('says all of it to a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      badges.putOn('tess', lost);
      await openProfile(tester);
      expect(find.bySemanticsLabel('Badges, 1'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Lost again, For the exit, from Mako'),
        findsOneWidget,
      );
      semantics.dispose();
    });

    testDesktop('has no such part without badges', (tester) async {
      await openProfile(tester);
      expect(find.text('Badges'), findsNothing);
    });

    testDesktop('has no such part on an older server', (tester) async {
      badges.isOld = true;
      await openProfile(tester);
      expect(find.text('Badges'), findsNothing);
      expect(button('Try again'), findsNothing);
    });

    testDesktop('asks for none with the switch off', (tester) async {
      it.settings.triesLater = false;
      badges
        ..putOn('tess', lost)
        ..putOn('ann', map, state: BadgeState.waiting);
      await openProfile(tester);
      expect(find.text('Badges'), findsNothing);
      await hear(tester);
      expect(it.api.log.where((line) => line.contains('badge')), isEmpty);
    });

    testDesktop('follows what changes meanwhile', (tester) async {
      await openProfile(tester);
      badges.putOn('tess', lost);
      it.live.event('member_updated', 101, user: 'tess');
      await tester.pumpAndSettle();
      expect(find.text('Lost again'), findsOneWidget);
    });
  });

  group('the own profile', () {
    testDesktop('hides one and shows it again', (tester) async {
      badges.putOn('ann', lost);
      await openProfile(tester, 'Ann (you)');
      await tapOn(tester, find.text('Lost again'));
      await tapOn(tester, button('Hide it'));
      expect(it.api.log, contains('show b1 false'));
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
      await tapOn(tester, button('Show it'));
      expect(it.api.log, contains('show b1 true'));
      expect(button('Hide it'), findsOneWidget);
    });

    testDesktop('gives one back only after a question', (tester) async {
      badges.putOn('ann', lost);
      await openProfile(tester, 'Ann (you)');
      await tapOn(tester, find.text('Lost again'));
      await tapOn(tester, button('Give it back…'));
      expect(find.text('Give "Lost again" back?'), findsOneWidget);
      expect(
        find.text('It leaves your profile for good. Mako is not told.'),
        findsOneWidget,
      );
      await tapOn(tester, button('Keep it'));
      expect(it.api.log, isNot(contains('refuse b1')));
      await tapOn(tester, button('Give it back…'));
      await tapOn(tester, button('Give it back'));
      expect(it.api.log, contains('refuse b1'));
      expect(find.text('Badges'), findsNothing);
    });

    testDesktop('keeps one that waits for an answer', (tester) async {
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await it.open(tester);
      await tapOn(tester, find.byTooltip('Close this notice'));
      await tapOn(tester, row('Ann (you)'));
      await tapOn(tester, find.text('Lost again'));
      expect(button('No, thanks…'), findsOneWidget);
      expect(button('Hide it'), findsNothing);
      await tapOn(tester, button('Show it'));
      expect(button('Hide it'), findsOneWidget);
    });

    testDesktop('drops a badge that was deleted', (tester) async {
      badges
        ..putOn('ann', lost)
        ..putOn('ann', map);
      await openProfile(tester, 'Ann (you)');
      badges.given['ann']!.removeLast();
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(find.text('Map maker'), findsNothing);
      await tapOn(tester, find.text('Lost again'));
      badges
        ..gone.add('b1')
        ..given.clear();
      await tapOn(tester, button('Hide it'));
      expect(find.text('Badges'), findsNothing);
    });

    testDesktop('drops one that is gone while it asks', (tester) async {
      badges.putOn('ann', lost);
      await openProfile(tester, 'Ann (you)');
      await tapOn(tester, find.text('Lost again'));
      await tapOn(tester, button('Give it back…'));
      badges
        ..gone.add('b1')
        ..given.clear();
      await tapOn(tester, button('Give it back'));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('Badges'), findsNothing);
    });

    testDesktop('keeps hidden ones from viewers in streamer mode', (
      tester,
    ) async {
      badges
        ..putOn('ann', lost)
        ..putOn('ann', map, state: BadgeState.hidden);
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await openProfile(tester, 'Ann (you)');
      expect(find.text('Lost again'), findsOneWidget);
      expect(find.text('Map maker'), findsNothing);
    });

    testDesktop('says why something did not work', (tester) async {
      badges.putOn('ann', lost);
      await openProfile(tester, 'Ann (you)');
      await tapOn(tester, find.text('Lost again'));
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, button('Hide it'));
      expect(find.text('No answer.'), findsOneWidget);
      expect(button('Hide it'), findsOneWidget);
    });
  });

  group('giving one', () {
    testDesktop('needs a badge and what it is for', (tester) async {
      badges.before['tess'] = {'b2'};
      await it.open(tester);
      await openMenu(tester, 'Tess');
      await tapOn(tester, find.text('Give a badge…'));
      expect(find.text('Give Tess a badge'), findsOneWidget);
      expect(find.textContaining('Tess is asked first.'), findsOneWidget);
      expect(find.text('Given before'), findsOneWidget);
      expect(isEnabled(tester, 'Give it'), isFalse);
      await tapOn(tester, find.text('Map maker'));
      await tester.enterText(field('What for'), ' For the exit ');
      await tester.pumpAndSettle();
      expect(isEnabled(tester, 'Give it'), isFalse);
      await tapOn(tester, find.text('Lost again'));
      await tapOn(tester, button('Give it'));
      expect(it.api.log, contains('give b1 to tess: For the exit'));
      expect(find.text('Give Tess a badge'), findsNothing);
    });

    testDesktop('can make a new one, and chooses it', (tester) async {
      await it.open(tester);
      await openMenu(tester, 'Tess');
      await tapOn(tester, find.text('Give a badge…'));
      await tester.enterText(field('What for'), 'Reason');
      await tapOn(tester, find.text('New badge'));
      expect(isEnabled(tester, 'Make it'), isFalse);
      await tapOn(tester, find.byIcon(Icons.expand_more));
      await tapOn(tester, find.byKey(const ValueKey('🎉')));
      await tester.enterText(field('Name'), 'lost again');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Make it'));
      expect(
        find.text('There is already a badge with this name.'),
        findsOneWidget,
      );
      await tester.enterText(field('Name'), 'Party');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Make it'));
      expect(it.api.log, contains('make badge 🎉 Party'));
      await tapOn(tester, button('Give it'));
      expect(it.api.log, contains('give b3 to tess: Reason'));
    });

    testDesktop('works for oneself too', (tester) async {
      await it.open(tester);
      await openMenu(tester, 'Ann (you)');
      await tapOn(tester, find.text('Give a badge…'));
      expect(find.text('Give yourself a badge'), findsOneWidget);
    });

    testDesktop('is only offered with the permission and the switch', (
      tester,
    ) async {
      allow(giving: false);
      await it.open(tester);
      await openMenu(tester, 'Tess');
      expect(find.text('Give a badge…'), findsNothing);
    });

    testDesktop('is not offered with the switch off', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await openMenu(tester, 'Tess');
      expect(find.text('Give a badge…'), findsNothing);
    });
  });

  group('being given one', () {
    final notice = find.text('Look at it');

    Future<void> beGiven(WidgetTester tester) async {
      await it.open(tester);
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await hear(tester);
    }

    testDesktop('shows a notice that opens the question', (tester) async {
      await beGiven(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Mako gave you a badge'), findsOneWidget);
      await tapOn(tester, notice);
      expect(notice, findsNothing);
      expect(
        find.text('It shows on your profile in nullHybrid if you want it.'),
        findsOneWidget,
      );
      expect(find.text('For the exit'), findsOneWidget);
      await tapOn(tester, button('Show it'));
      expect(it.api.log, contains('show b1 true'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('leaves the focus where it is', (tester) async {
      it.api.serverList = [
        serverWith(ownerId: 'zed', held: {'view_channel', 'send_messages'}),
      ];
      await it.open(tester);
      await tapOn(tester, find.byType(EditableText).first);
      final focus = FocusManager.instance.primaryFocus;
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await hear(tester);
      expect(notice, findsOneWidget);
      expect(FocusManager.instance.primaryFocus, focus);
    });

    Future<void> join(WidgetTester tester) async {
      await tapOn(tester, find.text('Staff room'));
      it.calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [
          for (final (id, name) in [('ann', 'Ann'), ('mako', 'Mako')])
            CallPerson(
              id: '$id:1',
              name: name,
              isMe: id == 'ann',
              isMuted: false,
              isEncrypted: true,
            ),
        ],
        notPrivate: null,
      );
      it.calls.showRecordings(const [
        RecordingSign(id: 'm1', personId: 'mako:1'),
      ]);
      await tester.pumpAndSettle();
    }

    for (final size in [desktop, phone]) {
      testDesktop('covers nothing of a call at $size', (tester) async {
        await it.open(tester, size: size);
        await join(tester);
        final call = [
          for (final part in [
            find.byType(CallBar),
            find.descendant(
              of: find.byType(RecordingNotes),
              matching: find.byWidgetPredicate(
                (one) => one is ButtonStyleButton,
              ),
            ),
          ])
            ...part.evaluate(),
        ];
        expect(call.length, greaterThan(1));
        badges.putOn('ann', lost, state: BadgeState.waiting);
        await hear(tester);
        expect(tester.takeException(), isNull);
        final notices = find.byType(OfferNotice);
        final room = tester
            .getRect(notices)
            .intersect(
              tester.getRect(
                find.ancestor(of: notices, matching: find.byType(MoreBelow)),
              ),
            );
        for (final one in call) {
          final part = tester.getRect(find.byElementPredicate((e) => e == one));
          final both = room.intersect(part);
          expect(both.width <= 0 || both.height <= 0, isTrue, reason: '$one');
        }
      });
    }

    testDesktop('puts the buttons below large text on a phone', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: phone);
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await hear(tester);
      expect(tester.takeException(), isNull);
      final text = tester.getRect(find.text('Mako gave you a badge'));
      expect(text.width, greaterThan(250));
      expect(tester.getRect(notice).top, greaterThanOrEqualTo(text.bottom));
      // The font of the tests is about twice as wide as the real one.
      expect(tester.getSize(find.byType(OfferNotice)).height, lessThan(250));
    });

    testDesktop('stays while the pointer is on it', (tester) async {
      await beGiven(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(notice));
      await tester.pump(const Duration(seconds: 20));
      expect(notice, findsOneWidget);
      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 16));
      expect(notice, findsNothing);
    });

    testDesktop('stays while the focus is in it', (tester) async {
      await beGiven(tester);
      Focus.of(tester.element(notice)).requestFocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(notice, findsOneWidget);
      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.pump(const Duration(seconds: 16));
      expect(notice, findsNothing);
    });

    testDesktop('goes away by itself, until the next start', (tester) async {
      await beGiven(tester);
      await tester.pump(const Duration(seconds: 14));
      expect(notice, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(notice, findsNothing);
      await hear(tester);
      expect(notice, findsNothing);
      expect(it.settings.choice<String>('badges.seen'), isNull);
    });

    testDesktop('waits while another window is open', (tester) async {
      await beGiven(tester);
      await tapOn(tester, row('Tess'));
      await tester.pump(const Duration(seconds: 20));
      await tapOn(tester, button('Close'));
      expect(notice, findsOneWidget);
    });

    testDesktop('is closed for good, and makes room for the next', (
      tester,
    ) async {
      badges.putOn(
        'ann',
        map,
        state: BadgeState.waiting,
        by: null,
        byName: null,
      );
      await beGiven(tester);
      expect(find.text('You were given a badge'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close this notice'));
      expect(find.text('Mako gave you a badge'), findsOneWidget);
      expect(it.settings.choice<String>('badges.seen'), 'b2');
      expect(it.api.log, isNot(contains('refuse b2')));
    });

    testDesktop('takes a no after a question', (tester) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      await tapOn(tester, button('No, thanks…'));
      await tapOn(tester, button('Keep it'));
      expect(it.api.log, isNot(contains('refuse b1')));
      await tapOn(tester, button('No, thanks…'));
      await tapOn(tester, button('Refuse it'));
      expect(it.api.log, contains('refuse b1'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('opens from the notification', (tester) async {
      await it.open(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await hear(tester);
      final shown = it.notices.visible.values.single;
      expect(shown.title, 'Mako gave you a badge on nullHybrid');
      expect(shown.body, 'Open Null9 to answer.');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      it.notices.click(shown.id);
      await tester.pumpAndSettle();
      expect(button('Show it'), findsOneWidget);
      expect(it.notices.visible, isEmpty);
    });

    for (final (what, act) in <(String, Future<void> Function(WidgetTester))>[
      (
        'the notice was closed',
        (tester) => tapOn(tester, find.byTooltip('Close this notice')),
      ),
      (
        'it was answered elsewhere',
        (tester) {
          badges.given.clear();
          return hear(tester);
        },
      ),
      (
        'the badge was deleted',
        (tester) {
          badges.given.clear();
          it.live.event('server_updated', 101);
          return tester.pumpAndSettle();
        },
      ),
    ]) {
      testDesktop('takes the notification away once $what', (tester) async {
        await it.open(tester);
        final binding = tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        badges.putOn('ann', lost, state: BadgeState.waiting);
        await hear(tester);
        expect(it.notices.visible, hasLength(1));
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await act(tester);
        expect(it.notices.visible, isEmpty);
      });
    }

    testDesktop('closes once it was answered elsewhere', (tester) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      badges.given.clear();
      await hear(tester);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('closes with a badge that was deleted', (tester) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      badges.given.clear();
      it.live.event('server_updated', 101);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('closes if the badge is gone before the answer', (
      tester,
    ) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      badges.gone.add('b1');
      await tapOn(tester, button('Show it'));
      expect(find.byType(AlertDialog), findsNothing);
    });

    testDesktop('waits until streamer mode is off', (tester) async {
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await beGiven(tester);
      expect(notice, findsNothing);
      StreamerMode.setUse(it.settings, StreamerModeUse.never);
      await tester.pumpAndSettle();
      expect(notice, findsOneWidget);
    });

    testDesktop('closes the open question in streamer mode', (tester) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      await tapOn(tester, button('No, thanks…'));
      expect(find.byType(AlertDialog), findsNWidgets(2));
      StreamerMode.setUse(it.settings, StreamerModeUse.always);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(it.api.log, isNot(contains('refuse b1')));
    });

    testDesktop('stays open with the reason if the answer fails', (
      tester,
    ) async {
      await beGiven(tester);
      await tapOn(tester, notice);
      it.api.failure = const ApiException(ApiProblem.offline, 'No answer.');
      await tapOn(tester, button('Show it'));
      expect(find.text('No answer.'), findsOneWidget);
      expect(button('Show it'), findsOneWidget);
    });
  });

  group('the page in the settings', () {
    setUp(
      () => it.api.serverList = [
        serverWith(held: {...all, 'give_badges'}),
      ],
    );

    Future<void> choose(WidgetTester tester, String badge, String what) async {
      await tapOn(tester, find.byTooltip('Options for $badge'));
      await tapOn(tester, find.text(what));
    }

    testDesktop('lists them, and deletes one after a question', (tester) async {
      await it.openSettings(tester, 'Badges');
      expect(find.text('Given'), findsOneWidget);
      expect(find.text('Not given yet'), findsOneWidget);
      await choose(tester, 'Lost again', 'Delete…');
      expect(find.text('Delete "Lost again"?'), findsOneWidget);
      expect(
        find.text(
          "It leaves the profiles of everyone who has it. This can't be undone.",
        ),
        findsOneWidget,
      );
      await tapOn(tester, button('Delete it'));
      expect(it.api.log, contains('delete badge b1'));
      expect(find.text('Lost again'), findsNothing);
    });

    testDesktop('says who has one, and never why it is not shown', (
      tester,
    ) async {
      badges.holders['b1'] = [
        BadgeHolder('tess', givenAt: DateTime(2026, 12, 24)),
        const BadgeHolder('vee'),
      ];
      await it.openSettings(tester, 'Badges');
      await choose(tester, 'Lost again', 'Who has it…');
      expect(find.text('Not shown'), findsOneWidget);
      await tapOn(tester, button('Take away…').last);
      expect(find.text('Take "Lost again" away from Vee?'), findsOneWidget);
      await tapOn(tester, button('Take it away'));
      expect(it.api.log, contains('take b1 from vee'));
      expect(find.text('Not shown'), findsNothing);
      expect(button('Take away…'), findsOneWidget);
    });

    testDesktop('changes only one that nobody was given', (tester) async {
      await it.openSettings(tester, 'Badges');
      await tapOn(tester, find.byTooltip('Options for Lost again'));
      expect(find.text('Change…'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await choose(tester, 'Map maker', 'Change…');
      await tester.enterText(field('Name'), 'Cartographer');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Save'));
      expect(it.api.log, contains('change badge b2 🗺️ Cartographer'));
    });

    testDesktop('gives one to somebody', (tester) async {
      await it.openSettings(tester, 'Badges');
      await choose(tester, 'Map maker', 'Give it to someone…');
      await tapOn(tester, find.text('Vee').last);
      expect(find.text('Give Vee a badge'), findsOneWidget);
      await tester.enterText(field('What for'), 'Maps');
      await tester.pumpAndSettle();
      await tapOn(tester, button('Give it'));
      expect(it.api.log, contains('give b2 to vee: Maps'));
    });

    testDesktop('says so when there are none', (tester) async {
      badges.made.clear();
      await it.openSettings(tester, 'Badges');
      expect(find.text('No badges yet'), findsOneWidget);
      await tapOn(tester, button('New badge'));
      expect(
        find.textContaining("the name and the emoji can't be changed"),
        findsOneWidget,
      );
    });

    testDesktop('is not there with the switch off', (tester) async {
      it.settings.triesLater = false;
      await it.open(tester);
      await tapOn(tester, find.text('Server settings'));
      expect(find.text('Badges'), findsNothing);
    });
  });

  // Tall enough that no button is cut off at the edge.
  for (final size in const [Size(1440, 3000), Size(390, 3000)]) {
    testWidgets('has readable text and named buttons at $size', (tester) async {
      final semantics = tester.ensureSemantics();
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        expect(tester.takeException(), isNull);
      }

      it.api.serverList = [
        serverWith(held: {...all, 'give_badges'}),
      ];
      badges.holders['b1'] = const [BadgeHolder('vee')];
      await it.openSettings(tester, 'Badges', size: size);
      await check();
      await tapOn(tester, find.byTooltip('Options for Lost again'));
      await tapOn(tester, find.text('Who has it…'));
      await check();
      await tapOn(tester, button('Close'));
      await tapOn(tester, find.byTooltip('Options for Lost again'));
      await tapOn(tester, find.text('Give it to someone…'));
      await tapOn(tester, find.text('Tess').last);
      await check();
      await tapOn(tester, find.text('New badge').last);
      await check();
      await tapOn(tester, button('Cancel').last);
      await tapOn(tester, button('Cancel').last);
      badges.putOn('ann', lost, state: BadgeState.waiting);
      await hear(tester);
      expect(find.text('Mako gave you a badge'), findsOneWidget);
      await check();
      await tapOn(tester, find.text('Look at it'));
      await check();
      semantics.dispose();
    });
  }
}
