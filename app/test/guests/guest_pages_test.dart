import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/recording_agreement.dart';
import 'package:null9/guests/models.dart';
import 'package:null9/hotkeys/hotkey_choices.dart';
import 'package:null9/hotkeys/hotkeys.dart';
import 'package:null9/invites/invite_links.dart';
import 'package:null9/headset/headset_buttons.dart';
import 'package:null9/headset/headset_choice.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/one_hand.dart';
import 'package:null9/state/priority_speakers.dart';
import 'package:null9/state/settings.dart';

import '../headset/fake_headset.dart';
import '../hotkeys/fake_held_keys_watcher.dart';
import '../hotkeys/fake_hotkey_watcher.dart';
import '../permissions/open_app.dart';
import '../voice_input/fake_watcher.dart';
import 'fake_guest_api.dart';

const _code = 'AAAAAAAAAAAAAAAAAAAAAA';
const _link = 'null9://friends.example.org/guest#$_code';
const _me = FakeGuestApi.guestId;

/// The pages of someone who is a guest, or about to be one.
void main() {
  late OpenApp it;
  setUp(() {
    it = OpenApp();
    it.settings
      ..isTestVersion = true
      ..triesLater = true;
    it.links = InviteLinks(it.settings);
  });

  FakeGuestApi server() => it.guestApi.guests;

  Future<void> openLink(WidgetTester tester, [String link = _link]) async {
    it.links!.open(link);
    await tester.pumpAndSettle();
  }

  void people(Json others, {bool maySpeak = true}) => it.guestLive.push({
    'type': 'people',
    'may_speak': maySpeak,
    'people': {
      ...others,
      _me: {'display_name': 'Lou', 'is_guest': true, 'guest_of': 'ann'},
    },
  });
  const ann = {'display_name': 'Ann', 'picture': null, 'is_guest': false};

  void inCall({bool maySpeak = true}) => it.calls.state.value = CallState(
    phase: CallPhase.inCall,
    maySpeak: maySpeak,
    isMuted: true,
    code: '01234 56789 01234 56789 01234 56789',
    people: const [
      CallPerson(
        id: 'ann:1',
        name: 'Ann',
        isMe: false,
        isMuted: false,
        isEncrypted: true,
        deviceKey: 'key of ann',
      ),
      CallPerson(
        id: '$_me:${FakeGuestApi.sessionId}',
        name: 'Lou',
        isMe: true,
        isMuted: true,
        isEncrypted: true,
        deviceKey: 'mine',
      ),
    ],
  );

  Future<void> toOffer(WidgetTester tester) async {
    await openLink(tester);
    await tapOn(tester, find.text('Go on'));
  }

  Future<void> connected(WidgetTester tester) async {
    await tester.pump();
    it.guestLive.push({
      'type': 'ready',
      'channel_id': 'workshop',
      'user_id': _me,
      'session_id': FakeGuestApi.sessionId,
      'expires_at': server().expiresAt.toUtc().toIso8601String(),
    });
    await tester.pump();
    people({'ann': ann}, maySpeak: server().maySpeak);
    await tester.pumpAndSettle();
    inCall(maySpeak: server().maySpeak);
    await tester.pumpAndSettle();
  }

  Future<void> toCall(WidgetTester tester) async {
    await toOffer(tester);
    await tester.enterText(field('Your name in this call'), 'Lou');
    await tester.pump();
    await tester.ensureVisible(find.text('Join the call'));
    await tester.pump();
    await tester.tap(find.text('Join the call'));
    await connected(tester);
  }

  testDesktop('a link only asks, and shows no more than the address', (
    tester,
  ) async {
    it.isSignedIn = false;
    await it.open(tester);
    await openLink(tester);
    expect(find.text('Join a call as a guest?'), findsOne);
    expect(find.text('friends.example.org'), findsOne);
    expect(it.guestApi.log, isEmpty);
    await tapOn(tester, find.text('Not now'));
    expect(find.text('Join a server'), findsOne);
    expect(it.guestApi.log, isEmpty);
  });

  testDesktop('a guest can watch a terminal of the call', (tester) async {
    await it.open(tester);
    await toCall(tester);
    final watching = it.calls.watching;
    watching.terminalHost
      ..callChannelId = 'workshop'
      ..terminals['ann'] = ['g'];
    people({
      'ann': {
        ...ann,
        'terminals': ['g'],
      },
    });
    watching.terminals.sharesChanged();
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel("Watch Ann's terminal"));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Terminal of Ann'), findsOne);
    expect(watching.terminals.watched.single.userId, 'ann');
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    expect(find.text('Terminal of Ann'), findsNothing);
    watching.terminals.reset();
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testDesktop('without the switch for later features, it does nothing', (
    tester,
  ) async {
    it.settings.triesLater = false;
    it.isSignedIn = false;
    await it.open(tester);
    await openLink(tester);
    expect(find.text('Join a call as a guest?'), findsNothing);
  });

  testDesktop('a pasted link asks too', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await tapOn(tester, find.text('I have an invite'));
    await tester.enterText(
      field('Invite or setup code'),
      ' https://friends.example.org/guest#$_code ',
    );
    await tapOn(tester, find.text('Continue'));
    expect(find.text('Join a call as a guest?'), findsOne);
    expect(it.guestApi.log, isEmpty);
  });

  testDesktop('someone who is signed in can paste one as well', (tester) async {
    await it.open(tester);
    await tapOn(tester, find.byTooltip('Add a server'));
    await tester.enterText(
      field('Invite'),
      'https://friends.example.org/guest#$_code',
    );
    await tapOn(tester, find.text('Use invite'));
    expect(find.text('Join a call as a guest?'), findsOne);
  });

  testDesktop('it says everything before joining, and needs a name', (
    tester,
  ) async {
    it.isSignedIn = false;
    await it.open(tester);
    server().isRecorded = true;
    await toOffer(tester);
    expect(
      find.textContaining('Workshop on nullHybrid', findRichText: true),
      findsOne,
    );
    expect(find.textContaining('Ann invites you'), findsOne);
    expect(find.text('Run by Jo Example, jo@example.org'), findsOne);
    expect(find.textContaining('For people from 16 years on'), findsOne);
    expect(find.text('Someone in the call is recording now'), findsOne);
    expect(isEnabled(tester, 'Join the call'), isFalse);
    server().isRecorded = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Someone in the call is recording now'), findsNothing);
    await tester.enterText(field('Your name in this call'), 'Lou');
    await tester.pump();
    expect(isEnabled(tester, 'Join the call'), isTrue);
  });

  testDesktop('a pass for listening says so', (tester) async {
    it.isSignedIn = false;
    server().maySpeak = false;
    await it.open(tester);
    await toOffer(tester);
    expect(find.text('You hear the call and see what is shared'), findsOne);
    await tester.enterText(field('Your name in this call'), 'Lou');
    await tester.pump();
    await tester.ensureVisible(find.text('Join the call'));
    await tester.pump();
    await tester.tap(find.text('Join the call'));
    await connected(tester);
    expect(find.text('You are here to listen'), findsWidgets);
    expect(find.text('Unmute'), findsNothing);
    expect(find.text('Deafen'), findsOne);
  });

  for (final (problem, title) in const [
    (ApiProblem.passNotValid, "This guest pass doesn't work"),
    (ApiProblem.guestsOff, "This server can't take guests"),
    (ApiProblem.tooFast, 'Too many tries'),
    (ApiProblem.offline, 'friends.example.org does not answer'),
  ]) {
    testDesktop('says "$title"', (tester) async {
      it.isSignedIn = false;
      await it.open(tester);
      server().lookFailure = ApiException(problem, 'No.');
      await toOffer(tester);
      expect(find.text(title), findsOne);
      if (problem == ApiProblem.offline) {
        server().lookFailure = null;
        await tapOn(tester, find.text('Try again'));
        expect(find.text('Join the call'), findsOne);
      } else {
        await tapOn(tester, find.text('Close'));
        expect(find.text('Join a server'), findsOne);
      }
    });
  }

  testDesktop('waits for a member, and goes on by itself', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    server().isSomeoneThere = false;
    await toOffer(tester);
    expect(find.text('Nobody is there yet'), findsOne);
    server().isSomeoneThere = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Join the call'), findsOne);
  });

  testDesktop('a name in use stays in the field', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toOffer(tester);
    server().joinFailure = const ApiException(ApiProblem.nameInUse, 'No.');
    await tester.enterText(field('Your name in this call'), 'Mak0');
    await tester.pump();
    await tapOn(tester, find.text('Join the call'));
    expect(
      find.text('This name is in use here. Choose another one.'),
      findsOne,
    );
    expect(find.text('Mak0'), findsOne);
    await tester.enterText(field('Your name in this call'), 'Lou');
    await tester.pump();
    expect(find.textContaining('This name is in use'), findsNothing);
  });

  testDesktop('no room for more guests', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toOffer(tester);
    server().joinFailure = const ApiException(ApiProblem.tooManyGuests, 'No.');
    await tester.enterText(field('Your name in this call'), 'Lou');
    await tester.pump();
    await tapOn(tester, find.text('Join the call'));
    expect(find.text('The call has no room for more guests'), findsOne);
  });

  testDesktop('the call shows only what a guest can do', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toCall(tester);
    expect(find.text('You are a guest'), findsOne);
    expect(find.textContaining('You see this call'), findsOne);
    expect(find.text('Unmute'), findsOne);
    expect(find.text('Deafen'), findsOne);
    expect(find.text('Leave'), findsOne);
    for (final absent in ['Share', 'Camera', 'More', 'Record this call']) {
      expect(find.text(absent), findsNothing, reason: absent);
    }
    await tapOn(tester, find.text('Unmute'));
    expect(it.calls.state.value.isMuted, isFalse);
  });

  testDesktop('a guest whose host is muted is not told why', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toCall(tester);
    people({'ann': ann}, maySpeak: false);
    await tester.pumpAndSettle();
    inCall(maySpeak: false);
    await tester.pumpAndSettle();
    expect(find.textContaining("You can't speak right now"), findsWidgets);
    expect(find.textContaining('Muted by'), findsNothing);
  });

  testDesktop('leaving uses up the pass, and one page says so', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toCall(tester);
    server().lookFailure = const ApiException(ApiProblem.passNotValid, 'No.');
    await tapOn(tester, find.text('Leave'));
    expect(it.guestApi.log, contains('guest leaves'));
    expect(find.text('You have left the call'), findsOne);
    expect(find.textContaining('Your pass is used up'), findsOne);
    await tapOn(tester, find.text('Close'));
    expect(find.text('Join a server'), findsOne);
  });

  testDesktop('a pass for several people still works after leaving', (
    tester,
  ) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toCall(tester);
    await tapOn(tester, find.text('Leave'));
    expect(find.textContaining('The link still works'), findsOne);
  });

  testDesktop('the end is said 5 minutes and one minute before', (
    tester,
  ) async {
    it.isSignedIn = false;
    server().expiresAt = tester.binding.clock.now().add(
      const Duration(minutes: 7),
    );
    await it.open(tester);
    await toCall(tester);
    expect(find.textContaining('Your pass ends in 5 minutes'), findsNothing);
    await tester.pump(const Duration(minutes: 2, seconds: 1));
    await tester.pump();
    expect(find.textContaining('Your pass ends in 5 minutes'), findsOne);
    await tapOn(tester, find.text('All right'));
    expect(find.textContaining('Your pass ends in 5 minutes'), findsNothing);
    await tester.pump(const Duration(minutes: 4, seconds: 10));
    await tester.pump();
    expect(find.textContaining(RegExp(r'ends in \d+ seconds')), findsOne);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Your pass has ended'), findsOne);
    expect(find.textContaining('This device has deleted its key'), findsOne);
    expect(it.guestStore.saved, isNull);
  });

  testDesktop('says that every member left', (tester) async {
    it.isSignedIn = false;
    await it.open(tester);
    await toCall(tester);
    people(const {});
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.textContaining('Everyone from nullHybrid has left'), findsOne);
    await tapOn(tester, find.text('Leave now'));
    expect(find.text('You have left the call'), findsOne);
  });

  group('for someone with servers of their own', () {
    testDesktop('the call stays in reach on every page', (tester) async {
      await it.open(tester);
      await toCall(tester);
      expect(find.text('You are a guest'), findsOne);
      await tapOn(tester, find.text('nullHybrid').first);
      expect(find.text('You are a guest'), findsNothing);
      expect(find.text('Server settings'), findsOne);
      expect(find.textContaining('Guest in Workshop'), findsOne);
      await tapOn(tester, find.text('Unmute'));
      expect(it.calls.state.value.isMuted, isFalse);
      await tapOn(tester, find.text('Open'));
      expect(find.text('You are a guest'), findsOne);
    });

    testDesktop('joining as a guest leaves their call, after a word', (
      tester,
    ) async {
      await it.open(tester);
      await it.session.joinCall(it.session.channelHere('room')!);
      it.calls.state.value = const CallState(phase: CallPhase.inCall);
      await tester.pumpAndSettle();
      await openLink(tester);
      // Nothing covers a call by itself.
      expect(find.text('Join a call as a guest?'), findsNothing);
      await tapOn(tester, find.text('Look at it'));
      await tapOn(tester, find.text('Go on'));
      expect(
        find.textContaining('You are in Staff room on nullHybrid'),
        findsOne,
      );
      await tester.enterText(field('Your name in this call'), 'Lou');
      await tester.pump();
      expect(it.session.callChannel, isNotNull);
      await tester.ensureVisible(find.text('Leave it and join'));
      await tester.pump();
      await tester.tap(find.text('Leave it and join'));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(it.session.callChannel, isNull);
      await connected(tester);
      expect(find.text('You are a guest'), findsOne);
    });

    /// In a call on their own server.
    Future<void> ownCall(WidgetTester tester) async {
      await it.session.joinCall(it.session.channelHere('room')!);
      it.calls.state.value = const CallState(phase: CallPhase.inCall);
      await tester.pumpAndSettle();
    }

    for (final size in [desktop, phone]) {
      testWidgets('their call stays in reach below a new pass at $size', (
        tester,
      ) async {
        await it.open(tester, size: size);
        await ownCall(tester);
        await openLink(tester);
        await tapOn(tester, find.text('Look at it'));
        expect(find.text('Join a call as a guest?').hitTestable(), findsOne);
        await tester.tap(find.text('Mute').hitTestable());
        await tester.pumpAndSettle();
        expect(it.calls.state.value.isMuted, isTrue);
        expect(find.text('Deafen').hitTestable(), findsOne);
        // Someone starts to record. The sign is there too.
        it.calls.state.value = const CallState(
          phase: CallPhase.inCall,
          recordings: [RecordingSign(id: 'r1', personId: 'tess:1')],
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('recording').hitTestable(), findsWidgets);
        await tester.tap(find.text('Leave').hitTestable());
        await tester.pumpAndSettle();
        expect(it.session.callChannel, isNull);
        expect(find.text('Join a call as a guest?').hitTestable(), findsOne);
      });
    }

    testWidgets('it stays above the keyboard, also with large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: phone);
      await ownCall(tester);
      await openLink(tester);
      await tapOn(tester, find.text('Look at it'));
      await tapOn(tester, find.text('Go on'));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final leave = find.bySemanticsLabel('Leave call').hitTestable();
      expect(tester.getRect(leave).bottom, lessThanOrEqualTo(844 - 300));
      await tester.ensureVisible(field('Your name in this call'));
      await tester.pumpAndSettle();
      expect(field('Your name in this call').hitTestable(), findsOne);
    });

    testDesktop('a guest keeps their call in reach below another pass', (
      tester,
    ) async {
      await it.open(tester);
      await toCall(tester);
      await openLink(tester, 'null9://other.example.org/guest#$_code');
      await tapOn(tester, find.text('Look at it'));
      expect(find.text('Join a call as a guest?').hitTestable(), findsOne);
      expect(find.textContaining('Guest in Workshop'), findsOne);
      await tapOn(tester, find.text('Unmute'));
      expect(it.calls.state.value.isMuted, isFalse);
      await tapOn(tester, find.text('nullHybrid').first);
      expect(find.textContaining('Guest in Workshop'), findsOne);
      expect(find.text('Leave').hitTestable(), findsOne);
    });

    testWidgets('on a phone it stays above the windows of their servers', (
      tester,
    ) async {
      it.api.serverList = [
        serverWith(held: {...all, 'invite_guests'}),
      ];
      await it.open(tester, size: phone);
      await toCall(tester);
      await tapOn(tester, find.text('nullHybrid').first);
      await tapOn(tester, find.text('Invite people'));
      expect(find.byTooltip('Back').hitTestable(), findsOne);
      await tester.tap(find.text('Unmute').hitTestable());
      await tester.pumpAndSettle();
      expect(it.calls.state.value.isMuted, isFalse);
      await tester.tap(find.text('Leave').hitTestable());
      await tester.pumpAndSettle();
      expect(it.guestApi.log, contains('guest leaves'));
    });

    for (final (maySpeak, scale) in [
      for (final maySpeak in [true, false])
        for (final scale in [1.0, 2.0]) (maySpeak, scale),
    ]) {
      testWidgets('the buttons for one thumb work for a guest who '
          '${maySpeak ? 'speaks' : 'only listens'}, with text of $scale', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        it.settings.callThumb = CallThumb.right;
        server().maySpeak = maySpeak;
        await it.open(tester, size: phone);
        await toCall(tester);
        expect(tester.takeException(), isNull);
        final panel = find.byType(OneHandPanel);
        Finder button(String label) => find.descendant(
          of: panel,
          matching: find.byWidgetPredicate(
            (one) =>
                one is CallButton &&
                (one.control.text == label || one.control.label == label),
          ),
        );
        expect(panel, findsOne);
        expect(button('More'), findsNothing);
        expect(button('Unmute'), maySpeak ? findsOne : findsNothing);
        // Large text needs two rows, and leave stands in the upper one.
        final rows = scale > 1 ? lessThan : equals;
        expect(
          tester.getRect(button('Leave')).top,
          rows(tester.getRect(button('Deafen')).top),
        );
        await tapOn(tester, button('Deafen'));
        expect(it.calls.state.value.isDeafened, isTrue);
        await tapOn(tester, button('Leave'));
        expect(it.guestApi.log, contains('guest leaves'));
      });
    }

    testWidgets('on a phone "More" of their call opens above a new pass', (
      tester,
    ) async {
      it.settings.callThumb = CallThumb.right;
      await it.open(tester, size: phone);
      await ownCall(tester);
      await openLink(tester);
      await tapOn(tester, find.text('Look at it'));
      await tapOn(tester, find.text('More').hitTestable());
      expect(find.text('Record this call').hitTestable(), findsOne);
      expect(find.text('Leave').hitTestable(), findsOne);
      // Back closes only that.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Record this call').hitTestable(), findsNothing);
      expect(find.text('Join a call as a guest?').hitTestable(), findsOne);
    });

    testDesktop('the quick switcher leaves the call of the guest in reach', (
      tester,
    ) async {
      final hotkeys = it.hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: FakeWatcher(),
          held: FakeHeldKeysWatcher(),
          hotkeys: FakeHotkeyWatcher(),
        ),
        save: (_) {},
      );
      addTearDown(hotkeys.dispose);
      await it.open(tester);
      await toCall(tester);
      await tapOn(tester, find.text('nullHybrid').first);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Quick switcher'), findsOne);
      await tapOn(tester, find.text('Unmute').hitTestable());
      expect(it.calls.state.value.isMuted, isFalse);
      expect(find.bySemanticsLabel('Quick switcher'), findsOne);
    });

    testDesktop('the key of a counter still counts', (tester) async {
      const more = CounterHotkey('d', CounterStep.more);
      final watcher = FakeHotkeyWatcher();
      final heard = <bool>[];
      it.counted = ({required worked}) => heard.add(worked);
      final hotkeys = it.hotkeys = Hotkeys(
        voice: it.voice,
        watchers: KeyWatchers(
          talk: FakeWatcher(),
          held: FakeHeldKeysWatcher(),
          hotkeys: watcher,
        ),
        save: (_) {},
        choices: const HotkeyChoices().having(more, const Hotkey(HoldKey.f10)),
      );
      addTearDown(hotkeys.dispose);
      await it.open(tester);
      await toCall(tester);
      watcher.press(more.id);
      await tester.pumpAndSettle();
      expect(it.api.log, contains('count d more'));
      expect(heard, [true]);
    });

    testDesktop('the button of a headset belongs to the call of the guest', (
      tester,
    ) async {
      HeadsetChoice(use: HeadsetUse.mute).save(it.settings);
      final system = FakeHeadset();
      final headset = it.headset = HeadsetButtons(
        calls: it.calls,
        system: system,
        settings: it.settings,
        withSign: (action) async => action?.call(),
      );
      addTearDown(headset.dispose);
      await it.open(tester);
      await toCall(tester);
      Future<void> press() async {
        await system.press();
        await tester.pumpAndSettle(HeadsetButtons.oncePer * 2);
      }

      await press();
      expect(it.calls.state.value.isMuted, isFalse);
      await press();
      expect(it.calls.state.value.isMuted, isTrue);
      // A moderator took their voice away.
      inCall(maySpeak: false);
      await press();
      expect(it.calls.state.value.isMuted, isTrue);
      headset.change(const HeadsetChoice(use: HeadsetUse.leave));
      await press();
      expect(it.guestApi.log, contains('guest leaves'));
    });

    testDesktop('the next call can start while the server is still told', (
      tester,
    ) async {
      await it.open(tester);
      await toCall(tester);
      final hold = server().holdLeave = Completer();
      await tapOn(tester, find.text('Leave'));
      await tapOn(tester, find.text('Close'));
      await ownCall(tester);
      expect(it.session.callNotice, isNull);
      expect(it.session.callChannel?.id, 'room');
      final watching = it.calls.watching.server;
      expect(watching, isNotNull);
      hold.complete();
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(it.session.callChannel?.id, 'room');
      expect(it.calls.state.value.phase, CallPhase.inCall);
      expect(it.calls.watching.server, watching);
    });

    testDesktop('nothing of their server gets into the call of a guest', (
      tester,
    ) async {
      await it.open(tester);
      await toCall(tester);
      final ofGuest = it.calls.watching.server;
      final actions = CallActions(
        tester.element(find.text('Leave')),
        it.session,
        it.settings,
        PrioritySpeakers(it.session, it.settings),
      );
      expect(actions.mute, isNull);
      expect(actions.deafen, isNull);
      expect(actions.share, isNull);
      await tapOn(tester, find.text('nullHybrid').first);
      await tapOn(tester, find.text('Streams'));
      expect(isEnabled(tester, 'Start a stream'), isFalse);
      await expectLater(
        it.session.startStream(
          it.session.channelHere('room')!,
          title: '',
          source: ShareSource.obs,
          frameRate: 30,
        ),
        throwsA(isA<CallException>()),
      );
      expect(it.calls.streaming.started, isEmpty);
      // Signing out and in again takes nothing from it either.
      await it.app.signOut();
      await tester.pumpAndSettle();
      expect(it.calls.watching.server, ofGuest);
      expect(it.calls.state.value.phase, CallPhase.inCall);
    });

    testDesktop('a pass that is being used can not be put away', (
      tester,
    ) async {
      await it.open(tester);
      await toOffer(tester);
      await tester.enterText(field('Your name in this call'), 'Lou');
      await tester.pump();
      final hold = server().holdJoin = Completer();
      await tapOn(tester, find.text('Join the call'));
      expect(isEnabled(tester, 'Not now'), isFalse);
      hold.complete();
      await connected(tester);
      expect(find.text('You are a guest'), findsOne);
    });

    testDesktop('a member needs no pass', (tester) async {
      it.api.serverList = [serverWith()];
      it.api.guests.channelName = 'Staff room';
      await it.open(tester);
      await openLink(tester, 'null9://voice.example.org/guest#$_code');
      await tapOn(tester, find.text('Go on'));
      expect(find.text('You are on nullHybrid already'), findsOne);
      await tapOn(tester, find.text('Open Staff room'));
      expect(it.session.channel?.id, 'room');
      expect(find.text('Server settings'), findsOne);
    });

    testDesktop('an end is said on whatever page they are', (tester) async {
      await it.open(tester);
      await toCall(tester);
      await tapOn(tester, find.text('nullHybrid').first);
      it.guestLive.drop(4003);
      await tester.pumpAndSettle();
      expect(find.textContaining('Your pass was ended'), findsOne);
      await tapOn(tester, find.text('Close'));
      expect(find.textContaining('Your pass was ended'), findsNothing);
    });
  });

  group('after a crash', () {
    GuestStay stay(DateTime end) => GuestStay(
      address: GuestLink.read(_link)!.address,
      token: 'guest-token',
      userId: _me,
      sessionId: FakeGuestApi.sessionId,
      channelId: 'workshop',
      expiresAt: end,
      serverName: 'nullHybrid',
      channelName: 'Workshop',
      madeBy: 'Ann',
      name: 'Lou',
    );

    testDesktop('the pass can still be used', (tester) async {
      it.isSignedIn = false;
      it.guestStore.saved = stay(
        tester.binding.clock.now().add(const Duration(hours: 1)),
      ).encode(null);
      await it.open(tester);
      expect(
        find.textContaining('You are still a guest in Workshop'),
        findsOne,
      );
      await tester.tap(find.text('Go back'));
      await connected(tester);
      expect(find.text('You are a guest'), findsOne);
    });

    testDesktop('one that ended is said beside the servers', (tester) async {
      it.guestStore.saved = stay(
        tester.binding.clock.now().subtract(const Duration(hours: 1)),
      ).encode(null);
      await it.open(tester);
      expect(find.textContaining('Your pass has ended'), findsOne);
      expect(find.text('Server settings'), findsOne);
      expect(it.guestStore.saved, isNull);
      await tapOn(tester, find.text('Close'));
      expect(find.textContaining('Your pass has ended'), findsNothing);
    });
  });

  for (final isDark in [true, false]) {
    testWidgets('fits a phone with large text ($isDark)', (tester) async {
      it.isSignedIn = false;
      tester.platformDispatcher.textScaleFactorTestValue = isDark ? 2 : 1;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await it.open(tester, size: phone);
      await toCall(tester);
      expect(tester.takeException(), isNull);
      expect(
        find.textContaining('You are a guest of Ann', findRichText: true),
        findsOne,
      );
      expect(find.text('Leave'), findsOne);
      expect(find.byTooltip('Back'), findsNothing);
      await tapOn(tester, find.text('Leave'));
      expect(find.text('You have left the call'), findsOne);
    });
  }
}
