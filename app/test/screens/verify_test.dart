import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_key_link.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/trust_sign.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/known_devices.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/updates/update_checks.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_secret_store.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';

const _code =
    '10000 20000 30000 40000 50000 60000 70000 80000 90000 11000 12000 13000';
const _next =
    '10001 20001 30001 40001 50001 60001 70001 80001 90001 11001 12001 13001';

void _testDesktop(String about, WidgetTesterCallback body) => testWidgets(
  about,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.linux),
);

void main() {
  final server = ServerAddress.parse('voice.example.org');
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late FakeSecretStore list;
  late KnownDevices known;
  late FakeSessionStore store;
  late AppModel app;

  KnownDevices knownDevices() => KnownDevices(
    list,
    now: () => DateTime(2026, 12, 3),
    shapesOf: (name) => {name.toLowerCase().replaceAll('_', '.')},
  );

  setUp(() {
    api = FakeNull9Api()
      ..memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'tess', username: 'tess.l', displayName: 'Tess'),
        Member(id: 'vee', username: 'vee', displayName: 'Vee'),
        Member(id: 'dax', username: 'dax', displayName: 'Dax'),
        Member(id: 'orrin', username: 'orrin', displayName: 'Orrin'),
      ];
    live = FakeLive();
    calls = FakeCallService()
      ..personCodes.addAll({'tess:1': _code, 'vee:1': _code, 'orrin:1': _code});
    list = FakeSecretStore();
    store = FakeSessionStore();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1440, 900),
    bool isSignedIn = true,
  }) async {
    // A ring that turns would never let the test go on.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (isSignedIn) {
      store.saved = SavedSession(server, 'token', api.account);
    }
    final settings = Settings(FakeSettingsStore());
    // Made here, because its futures only go on in the zone of the test.
    known = knownDevices();
    app = AppModel(
      store: store,
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      knownDevices: known,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    if (isSignedIn) {
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
    }
    addTearDown(app.dispose);
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Finder words(String text) => find.textContaining(text, findRichText: true);
  bool isOn(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).enabled;
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  CallPerson device(String id, String name, {String? key}) => CallPerson(
    id: id,
    name: name,
    isMe: false,
    isMuted: false,
    isEncrypted: true,
    deviceKey: key ?? 'key of $id',
  );
  final tess = device('tess:1', 'Tess');
  final vee = device('vee:1', 'Vee');
  final orrin = device('orrin:1', 'Orrin');

  void show(List<CallPerson> others, {String code = '1'}) =>
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [FakeCallService.me, ...others],
        code: code,
        notPrivate: null,
      );
  Future<void> join(WidgetTester tester, List<CallPerson> others) async {
    await tapOn(tester, find.text('Workshop').first);
    show(others);
    await tester.pumpAndSettle();
  }

  Future<void> verified(String id, String name, String key) =>
      known.verify(userId: id, deviceKey: key, name: name, username: id);

  /// Opens the window that compares a code with [tess].
  Future<void> openTess(WidgetTester tester) async {
    await tapOn(tester, find.text('Encrypted'));
    await tapOn(tester, button('Compare codes'));
  }

  group('the window behind the sign', () {
    _testDesktop('has everyone in words, and asks for nothing', (tester) async {
      await open(tester);
      await known.saw({('orrin', 'an older key')});
      await verified('vee', 'Vee', 'key of vee:1');
      await join(tester, [tess, vee, orrin]);
      // A normal call has one sign, and nothing to do.
      expect(find.text('Check who is here'), findsNothing);
      expect(find.byTooltip('Close this message'), findsNothing);
      expect(words('compared'), findsNothing);
      await tapOn(tester, find.text('Encrypted'));
      expect(find.text('This call is encrypted'), findsOneWidget);
      final inWindow = find.descendant(
        of: find.byType(Dialog),
        matching: find.text('Verified'),
      );
      expect(inWindow, findsOneWidget);
      expect(find.text('Code not compared'), findsOneWidget);
      expect(find.text('On a new device. Code not compared'), findsOneWidget);
      expect(button('Compare codes'), findsNWidgets(2));
      expect(words('Optional:'), findsOneWidget);
    });

    _testDesktop('explains whose sound it waits for', (tester) async {
      CallPerson silent(CallPerson one) => CallPerson(
        id: one.id,
        name: one.name,
        isMe: one.isMe,
        isMuted: false,
        isEncrypted: false,
        isSilent: true,
        deviceKey: one.deviceKey,
      );
      await open(tester);
      await join(tester, [silent(tess), vee]);
      await tapOn(tester, find.text('Waiting for sound'));
      expect(
        words(
          "No sound has come yet from Tess, so Null9 can't check it. It does "
          'so as soon as they talk.',
        ),
        findsOneWidget,
      );
      expect(words('Your microphone gives no sound, so'), findsNothing);

      show([silent(tess), silent(device('tess:2', 'Tess')), silent(vee)]);
      await tester.pumpAndSettle();
      expect(words('No sound has come yet from 2 people'), findsOneWidget);

      calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [silent(FakeCallService.me), tess],
        code: '1',
        notPrivate: null,
      );
      await tester.pumpAndSettle();
      expect(words('No sound has come yet'), findsNothing);
      expect(
        words('Your microphone gives no sound, so there is nothing to check'),
        findsOneWidget,
      );

      show([tess]);
      await tester.pumpAndSettle();
      expect(find.text('This call is encrypted'), findsOneWidget);
      expect(words('no sound'), findsNothing);
    });

    _testDesktop('has those who are still connecting', (tester) async {
      await open(tester);
      await join(tester, [
        tess,
        const CallPerson(
          id: 'dax:1',
          name: 'Dax',
          isMe: false,
          isMuted: true,
          isEncrypted: false,
        ),
      ]);
      await tapOn(tester, find.text('Encrypted'));
      expect(find.text('Connecting'), findsOneWidget);
    });

    _testDesktop('opens from a warning too', (tester) async {
      await open(tester);
      await verified('vee', 'Vee', 'an older key');
      await join(tester, [tess, vee]);
      expect(find.text('Encrypted'), findsOneWidget);
      expect(find.text('Check who is here'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(words('not the device of'), findsNothing);
      expect(find.text('Check who is here'), findsOneWidget);
      await tapOn(tester, find.text('Check who is here'));
      expect(find.text('This call is encrypted'), findsOneWidget);
      final warned = tester.getTopLeft(find.text('Vee').last).dy;
      expect(warned, lessThan(tester.getTopLeft(find.text('Tess').last).dy));
    });

    _testDesktop('says when nobody else is here', (tester) async {
      await open(tester);
      await join(tester, []);
      await tapOn(tester, find.text('Encrypted'));
      expect(find.text('Nobody else is here.'), findsOneWidget);
      expect(words('Optional:'), findsNothing);
    });
  });

  _testDesktop('the list of channels shows who stands out', (tester) async {
    await open(tester);
    await verified('vee', 'Vee', 'key of vee:1');
    await join(tester, [tess, vee]);
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'vee', 'dax'],
      'calls': {
        'workshop': {
          for (final id in ['ann', 'tess', 'vee', 'dax'])
            id: {
              'sharing_screen': false,
              'muted': false,
              'being_removed': false,
            },
        },
      },
    });
    await tester.pumpAndSettle();
    // Nothing was found, and no code was compared.
    expect(find.bySemanticsLabel('Tess, in Workshop'), findsOneWidget);
    expect(find.bySemanticsLabel('Vee, in Workshop, Verified'), findsOneWidget);
    // The server lists them, but they are not in the encryption.
    expect(
      find.bySemanticsLabel('Dax, in Workshop, Connecting'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Ann, in Workshop'), findsOneWidget);
    expect(find.byTooltip('Verified'), findsOneWidget);
    calls.state.value = const CallState();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Vee, in Workshop'), findsOneWidget);
  });

  _testDesktop('the list of channels shows blocked sound without keys too', (
    tester,
  ) async {
    await open(tester);
    await join(tester, [tess]);
    live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', 'tess', 'dax'],
      'calls': {
        'workshop': {
          for (final id in ['ann', 'tess', 'dax'])
            id: {
              'sharing_screen': false,
              'muted': false,
              'being_removed': false,
            },
        },
      },
    });
    // Dax sends sound, but is not in the encryption, so nobody may hear it.
    calls.state.value = CallState(
      phase: CallPhase.inCall,
      code: calls.state.value.code,
      notPrivate: null,
      overdue: const {'dax:1'},
      people: [
        ...calls.state.value.people,
        const CallPerson(
          id: 'dax:1',
          name: 'Dax',
          isMe: false,
          isMuted: false,
          isEncrypted: false,
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(
      find.bySemanticsLabel('Dax, in Workshop, $soundBlocked'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Tess, in Workshop'), findsOneWidget);
  });

  group('comparing a code', () {
    _testDesktop('verifies exactly what was shown', (tester) async {
      await open(tester);
      await join(tester, [tess]);
      await openTess(tester);
      expect(find.text('Compare codes with Tess'), findsOneWidget);
      expect(find.text('Username tess.l'), findsOneWidget);
      for (final group in _code.split(' ')) {
        expect(find.text(group), findsOneWidget);
      }
      expect(find.bySemanticsLabel('1 1 0 0 0'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tapOn(tester, button('Codes match'));
      expect(words("This device of Tess's is verified."), findsOneWidget);
      final saved = known.verified.single;
      expect(saved.userId, 'tess');
      expect(saved.deviceKey, 'key of tess:1');
      // Enter closes it, because the focus is there.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(words("This device of Tess's"), findsNothing);
      expect(app.session!.codeChecks.hasWarning, isFalse);
    });

    _testDesktop('takes no answer in the first moment', (tester) async {
      await open(tester);
      await join(tester, [tess]);
      await tapOn(tester, find.text('Encrypted'));
      await tester.tap(button('Compare codes'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(isOn(tester, 'Codes match'), isFalse);
      await tester.pump(const Duration(milliseconds: 600));
      expect(isOn(tester, 'Codes match'), isTrue);
    });

    final changes = <String, (void Function(), String)>{
      'someone joins': (
        () {
          calls.personCodes['tess:1'] = _next;
          show([tess, vee], code: '2');
        },
        'Someone joined, so the old code',
      ),
      'the hourly change': (
        () {
          calls.personCodes['tess:1'] = _next;
          show([tess], code: '2');
        },
        'Something changed, so the old code',
      ),
      'a new name': (
        () => show([device('tess:1', 'Tessa')]),
        'The server now calls this person Tessa, so',
      ),
      'another key': (
        () => show([device('tess:1', 'Tess', key: 'other')]),
        'Something changed, so',
      ),
    };
    for (final MapEntry(key: what, value: (change, reason))
        in changes.entries) {
      _testDesktop('starts again after $what', (tester) async {
        await open(tester);
        await join(tester, [tess]);
        await openTess(tester);
        await tester.pump(const Duration(seconds: 1));
        change();
        // At once, without waiting for anything.
        await tester.pump();
        expect(find.text('Start again with a new code'), findsOneWidget);
        expect(words(reason), findsOneWidget);
        expect(find.text('10000'), findsNothing);
        expect(find.text('10001'), findsNothing);
        expect(find.text('Codes match'), findsNothing);
        expect(find.text('Codes differ'), findsNothing);
        await tapOn(tester, button('Show the new code'));
        expect(find.text('Start again with a new code'), findsNothing);
        await tester.pump(const Duration(seconds: 1));
        await tapOn(tester, button('Codes match'));
        expect(known.verified, hasLength(1));
      });
    }

    _testDesktop('starts again when a username changes', (tester) async {
      await open(tester);
      await join(tester, [tess]);
      await openTess(tester);
      api.memberList = const [
        Member(id: 'ann', username: 'ann', displayName: 'Ann'),
        Member(id: 'tess', username: 'tess2', displayName: 'Tess'),
      ];
      live.event('member_updated', 101);
      await tester.pumpAndSettle();
      expect(words('the username tess2, so'), findsOneWidget);
      expect(find.text('10000'), findsNothing);
    });

    _testDesktop('waits while there is no code', (tester) async {
      await open(tester);
      await join(tester, [tess]);
      await openTess(tester);
      calls.personCodes.clear();
      show([tess], code: '2');
      await tester.pumpAndSettle();
      expect(isOn(tester, 'Show the new code'), isFalse);
      calls.personCodes['tess:1'] = _next;
      show([tess], code: '3');
      await tester.pumpAndSettle();
      expect(isOn(tester, 'Show the new code'), isTrue);
    });

    _testDesktop('ends when they leave', (tester) async {
      await open(tester);
      await join(tester, [tess, vee]);
      await tapOn(tester, find.text('Encrypted'));
      await tapOn(tester, button('Compare codes').first);
      show([vee], code: '2');
      await tester.pumpAndSettle();
      expect(words('Tess left the call. Nothing was saved.'), findsOneWidget);
      // Someone else with that name is not them.
      show([tess, vee], code: '3');
      await tester.pumpAndSettle();
      expect(words('Tess left the call.'), findsOneWidget);
      await tapOn(tester, button('Close'));
      expect(known.verified, isEmpty);
    });

    _testDesktop('that differs saves nothing', (tester) async {
      await open(tester);
      await join(tester, [tess]);
      await openTess(tester);
      await tapOn(tester, button('Codes differ'));
      expect(find.text('The codes differ'), findsOneWidget);
      expect(words('Tess was not verified.'), findsOneWidget);
      show([tess, vee], code: '2');
      await tester.pumpAndSettle();
      expect(find.text('The codes differ'), findsOneWidget);
      await tapOn(tester, button('Compare once more'));
      expect(find.text('10000'), findsOneWidget);
      expect(known.verified, isEmpty);
    });

    _testDesktop('is not possible without a code', (tester) async {
      calls.personCodes.clear();
      await open(tester);
      await join(tester, [tess]);
      await tapOn(tester, find.text('Encrypted'));
      expect(find.text('Not possible right now'), findsOneWidget);
      expect(isOn(tester, 'Compare codes'), isFalse);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('fits a phone with text at $scale', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final handle = tester.ensureSemantics();
        await open(tester, size: const Size(390, 844));
        await verified('vee', 'Vee', 'an older key');
        await join(tester, [tess, vee]);
        await tester.ensureVisible(find.text('Check who is here'));
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Check who is here'));
        expect(tester.takeException(), isNull);
        // The call goes on below.
        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Leave'),
          ),
          findsOneWidget,
        );
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await tester.ensureVisible(button('Compare codes'));
        await tester.pumpAndSettle();
        await tapOn(tester, button('Compare codes'));
        expect(tester.takeException(), isNull);
        await tester.pump(const Duration(seconds: 1));
        await tester.scrollUntilVisible(
          button('Codes match'),
          100,
          // The one of the window, and not that of the call below it.
          scrollable: find
              .descendant(
                of: find.byType(ListView),
                matching: find.byType(Scrollable),
              )
              .last,
        );
        await tester.ensureVisible(button('Codes match'));
        await tester.pumpAndSettle();
        await tapOn(tester, button('Codes match'));
        expect(tester.takeException(), isNull);
        expect(known.verified.map((one) => one.userId), ['vee', 'tess']);
        handle.dispose();
      });
    }
  });

  group('a warning', () {
    _testDesktop('shows the most serious one, and how many more', (
      tester,
    ) async {
      await open(tester);
      await verified('dax', 'Dax', 'key of tess:1');
      await verified('vee', 'Vee', 'an older key');
      await join(tester, [orrin, vee, tess]);
      expect(
        words('Tess is using a device that you verified as Dax.'),
        findsOneWidget,
      );
      expect(words('not the device of'), findsNothing);
      await tapOn(tester, button('and 1 more'));
      expect(find.text('This device was verified as Dax'), findsWidgets);
      expect(find.text('Not the device you verified'), findsWidgets);
      await tapOn(tester, find.byTooltip('Close'));
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(words('not the device of'), findsOneWidget);
      expect(find.text('and 1 more'), findsNothing);
    });

    _testDesktop('about a wrong person can only be explained', (tester) async {
      await open(tester);
      await verified('dax', 'Dax', 'key of tess:1');
      await join(tester, [tess]);
      await tapOn(tester, button('Look closer'));
      expect(find.text('Is this Tess?'), findsOneWidget);
      expect(words('Ask Dax some other way.'), findsOneWidget);
      expect(button('Compare codes'), findsNothing);
    });

    _testDesktop('about another device leads on', (tester) async {
      await open(tester);
      await verified('vee', 'Vee', 'an older key');
      await join(tester, [vee]);
      await tapOn(tester, button('Look closer'));
      expect(words('You verified Vee on 3 December, on another'), findsOne);
      await tapOn(tester, button('Compare codes'));
      expect(find.text('Is this Vee?'), findsNothing);
      expect(find.text('Compare codes with Vee'), findsOneWidget);
      await tapOn(tester, button('Cancel'));
      await tapOn(tester, button('Look closer'));
      await tapOn(tester, button('Open verified people'));
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Verified on 3 December 2026'), findsOneWidget);
    });

    _testDesktop('about a name names both accounts', (tester) async {
      await open(tester);
      await verified('tess.l', 'Tess L', 'some key');
      await join(tester, [tess]);
      expect(words('This may not be Tess L.'), findsOneWidget);
      await tapOn(tester, button('Look closer'));
      expect(
        words('with the username tess.l. This is tess.l, another account.'),
        findsOneWidget,
      );
    });

    _testDesktop('about a removed device says who removed it', (tester) async {
      await open(tester);
      await verified('orrin', 'Orrin', 'key of orrin:1');
      await known.remove(known.verified.single);
      await join(tester, [orrin]);
      expect(words('Orrin is using a device that you removed.'), findsOne);
      await tapOn(tester, button('Look closer'));
      expect(words('You removed this device from'), findsOneWidget);
      show([]);
      await tester.pumpAndSettle();
      expect(find.text('Orrin left the call.'), findsOneWidget);
    });

    _testDesktop('about a removed device ends when codes match', (
      tester,
    ) async {
      await open(tester);
      await verified('orrin', 'Orrin', 'key of orrin:1');
      await known.remove(known.verified.single);
      await join(tester, [orrin]);
      await tapOn(tester, button('Look closer'));
      await tapOn(tester, button('Compare codes'));
      await tester.pump(const Duration(seconds: 1));
      await tapOn(tester, button('Codes match'));
      await tapOn(tester, button('Done'));
      expect(app.session!.codeChecks.hasWarning, isFalse);
      expect(words('a device that you removed'), findsNothing);
      // Also for the next start of the app.
      final later = knownDevices();
      await later.open(server, api.account);
      expect(later.trustOf('orrin', 'key of orrin:1'), DeviceTrust.verified);
    });

    _testDesktop('never comes for a new device of someone else', (
      tester,
    ) async {
      await open(tester);
      await known.saw({('orrin', 'an older key')});
      await join(tester, [orrin]);
      expect(find.text('Orrin is on a new device'), findsOneWidget);
      expect(find.text('Check who is here'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text('Orrin is on a new device'), findsNothing);
    });
  });

  group('verified people', () {
    Future<void> openPage(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Verified people').first);
    }

    _testDesktop('are listed with each device', (tester) async {
      await open(tester);
      await verified('vee', 'Vee', 'v1');
      await verified('vee', 'Vee', 'v2');
      await verified('orrin', 'Orry', 'o1');
      await openPage(tester);
      expect(find.text('Verified on 3 December 2026'), findsNWidgets(3));
      expect(find.text('Username vee'), findsOneWidget);
      expect(find.text('Username orrin. Now called Orrin'), findsOneWidget);
      await tapOn(tester, button('Remove').last);
      expect(find.text("Remove Vee's device?"), findsOneWidget);
      expect(words("Vee's other device stays verified."), findsOneWidget);
      await tapOn(tester, button('Cancel'));
      expect(known.verified, hasLength(3));
      await tapOn(tester, button('Remove').last);
      await tapOn(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: button('Remove'),
        ),
      );
      expect(known.verified.map((one) => one.deviceKey), ['v1', 'o1']);
    });

    _testDesktop('can all be removed, or the page says why not', (
      tester,
    ) async {
      await open(tester);
      await verified('vee', 'Vee', 'v1');
      await openPage(tester);
      Future<void> removeAll() async {
        await tapOn(tester, button('Remove everyone'));
        expect(words('no warning comes for them'), findsOneWidget);
        await tapOn(tester, button('Remove everyone').last);
      }

      list.isBroken = true;
      await removeAll();
      expect(words('could not be erased'), findsOneWidget);
      expect(find.text('Username vee'), findsOneWidget);
      list.isBroken = false;
      await removeAll();
      expect(words('Nobody yet.'), findsOneWidget);
    });

    _testDesktop('are not said to be nobody when unreadable', (tester) async {
      list
        ..wasSaved = true
        ..isBroken = true;
      await open(tester);
      await openPage(tester);
      expect(words("can't be read from the system's key"), findsWidgets);
      expect(words('Nobody yet'), findsNothing);
    });

    testWidgets('fit a phone with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: const Size(390, 844));
      await verified('vee', 'Vee', 'v1');
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tester.ensureVisible(find.text('Verified people'));
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Verified people'));
      expect(find.text('Username vee'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('a list from another account', () {
    /// Leaves a list of [name] on this device.
    Future<void> leave(String name, {bool isVerified = true}) async {
      final before = knownDevices();
      await before.open(
        server,
        Account(id: name, username: name, displayName: name),
      );
      isVerified
          ? await before.verify(
              userId: 'x',
              deviceKey: 'x1',
              name: 'Xan',
              username: 'xan',
            )
          : await before.saw({('x', 'x1')});
    }

    Finder field(String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is LabelledField && w.label == label),
      matching: find.byType(EditableText),
    );
    Future<void> signIn(WidgetTester tester) async {
      await open(tester, isSignedIn: false);
      await tester.enterText(field('Server address'), 'voice.example.org');
      await tester.enterText(field('Username'), 'ann');
      await tester.enterText(field('Password'), 'long enough');
      await tapOn(tester, button('Join server'));
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
    }

    const question = 'Keep a list from another account?';

    _testDesktop('is asked about after signing in, one by one', (tester) async {
      await leave('rin');
      await leave('kai', isVerified: false);
      await signIn(tester);
      expect(find.text(question), findsOneWidget);
      expect(words('The account rin on voice.example.org'), findsOneWidget);
      expect(words('1 device it had verified.'), findsOneWidget);
      expect(words('Xan'), findsNothing);
      await tapOn(tester, button('Keep the list'));
      expect(words('The account kai on'), findsOneWidget);
      expect(words('a list of devices it met in calls.'), findsOneWidget);
      await tapOn(tester, button('Delete the list'));
      expect(find.text(question), findsNothing);
      expect(known.leftBehind, isEmpty);
      expect(known.kept.single.username, 'rin');

      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Verified people').first);
      expect(words('1 list from another account'), findsOneWidget);
      await tapOn(tester, button('Delete'));
      await tapOn(tester, button('Delete the list'));
      expect(known.kept, isEmpty);
      expect(words('1 list from another account'), findsNothing);
    });

    _testDesktop('stays when nobody decides', (tester) async {
      await leave('rin');
      await signIn(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
      expect(known.leftBehind, hasLength(1));
      show([]);
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
    });

    _testDesktop('is not asked about when the app starts', (tester) async {
      await leave('rin');
      await open(tester);
      expect(find.text(question), findsNothing);
    });

    _testDesktop('waits while a call is being joined', (tester) async {
      await leave('rin');
      // So that the list opens late, once the person is already joining.
      final hold = list.holdLoad = Completer();
      await signIn(tester);
      expect(find.text(question), findsNothing);
      calls.state.value = const CallState(phase: CallPhase.joining);
      hold.complete();
      await tester.pumpAndSettle();
      expect(find.text(question), findsNothing);
      show([]);
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget);
    });
  });
}
