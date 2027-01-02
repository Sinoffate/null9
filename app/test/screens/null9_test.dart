import 'dart:io';

import 'dart:async';
import 'dart:ui' show PointerDeviceKind, SemanticsAction;

import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:global_keys/global_keys.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/host_info.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_details.dart';
import 'package:null9/call/voice_sound.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/network_changes.dart';
import 'package:null9/files/outgoing_file.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/account_page.dart';
import 'package:null9/screens/call_bar.dart';
import 'package:null9/screens/channel_list.dart';
import 'package:null9/screens/closed_sign.dart';
import 'package:null9/screens/hold_to_talk.dart';
import 'package:null9/screens/home_screen.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/screens/timeline_view.dart';
import 'package:null9/screens/typing_sign.dart';
import 'package:null9/screens/voice_view.dart';
import 'package:null9/stream_details/call_details_button.dart';
import 'package:null9/screens/parts.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/card_reader.dart';
import 'package:null9/security_keys/key_reader.dart';
import 'package:null9/soundboard/board_sound.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/stream_windows/stream_windows.dart';
import 'package:null9/theme/look.dart';
import 'package:null9/theme/palette.dart';
import 'package:null9/theme/reading.dart';
import 'package:null9/two_factor/models.dart';
import 'package:null9/two_factor/qr_picture.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:null9/updates/updates_view.dart';
import 'package:null9/voice_input/voice_gate.dart';
import 'package:null9/voice_input/voice_input.dart';
import 'package:null9/voice_input/voice_settings.dart';
import 'package:soundboard/soundboard.dart';

import '../fake_call_service.dart';
import '../certificates/examples.dart';
import '../fake_card_reader.dart';
import '../fake_key_reader.dart';
import '../fake_live.dart';
import '../fake_networks.dart';
import '../fake_null9_api.dart';
import '../fake_session_store.dart';
import '../fake_releases.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../soundboard/fake_sounds.dart';
import '../stream_windows/fake_windows.dart';
import '../type_to_talk/fake_speech.dart';
import '../voice_input/fake_watcher.dart';
import '../notifications/fake_notices.dart';
import '../permissions/open_app.dart' show findOnLook;

const _desktop = Size(1440, 900);
const _phone = Size(390, 844);

/// The list of messages, and not the one of people beside it.
final _messages = find
    .descendant(
      of: find.byType(TimelineView),
      matching: find.byType(CustomScrollView),
    )
    .last;

/// Runs as on Linux. Tests count as Android otherwise.
void _testDesktop(String about, WidgetTesterCallback body) => testWidgets(
  about,
  body,
  variant: TargetPlatformVariant.only(TargetPlatform.linux),
);

OutgoingFile _file(String name, {int size = 1}) => OutgoingFile(
  name: name,
  size: size,
  open: () => Stream.fromIterable(
    size == 1
        ? [
            [1],
          ]
        : [List.filled(size ~/ 2, 1), List.filled(size - size ~/ 2, 1)],
  ),
);

/// The usual font of tests is much wider than any real one.
Future<void> _useRealFont(WidgetTester tester) => tester.runAsync(() async {
  final bytes = File('fonts/AtkinsonHyperlegibleNext.ttf').readAsBytesSync();
  final font = FontLoader('Atkinson Hyperlegible Next')
    ..addFont(Future.value(ByteData.sublistView(bytes)));
  await font.load();
});

void main() {
  late FakeNull9Api api;
  late FakeLive live;
  late FakeCallService calls;
  late FakeWatcher watcher;
  late VoiceInput voice;
  late FakeSessionStore store;
  late AppModel app;
  late Settings settings;
  late FakeReleases releases;
  late UpdateChecks updates;
  late FakeNotices notices;
  late FakeSoundFiles sounds;
  late FakeSoundPlayer ears;
  late FakeSpeech speech;

  setUp(() {
    api = FakeNull9Api();
    live = FakeLive();
    calls = FakeCallService();
    sounds = FakeSoundFiles();
    ears = FakeSoundPlayer();
    speech = FakeSpeech();
    store = FakeSessionStore();
    settings = Settings(FakeSettingsStore());
    watcher = FakeWatcher();
    voice = voiceFor(calls, watcher: watcher);
    releases = FakeReleases();
    // Most tests are not about the question at the first start.
    updates = UpdateChecks(settings, source: releases)..isOn = false;
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = _desktop,
    bool isSignedIn = true,
    StreamWindows? streamWindows,
    NetworkChanges? networks,
    String address = 'voice.example.org',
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
      store.saved = SavedSession(
        ServerAddress.parse(address),
        'token',
        api.account,
      );
    }
    app = AppModel(
      store: store,
      voice: voice,
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      soundFiles: sounds,
      soundPlayer: ears,
      networks: networks,
      speechMaker: speech,
    );
    notices = FakeNotices();
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: notices,
    );
    addTearDown(notifications.dispose);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: updates,
        notifications: notifications,
        streamWindows: streamWindows,
      ),
    );
    await app.start();
    await tester.pumpAndSettle();
    if (isSignedIn) {
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
    }
    // Stops its timers before the test looks for leftover ones.
    addTearDown(app.dispose);
  }

  Finder field(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is LabelledField && w.label == label),
    matching: find.byType(EditableText),
  );
  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Future<void> tapOn(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder message(String text) => find.text(text, findRichText: true);

  testWidgets('has the theme for the time of day', (tester) async {
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    settings
      ..isTestVersion = true
      ..triesLater = true
      ..dayFollowsSystem = false
      ..setDayTimes(day: (minute + 720) % 1440, night: (minute + 1380) % 1440)
      ..followsDay = true;
    await open(tester);
    Color background() => tester.element(find.byType(HomeScreen)).palette.main;
    expect(background(), Look.standard.background);
    settings.setDayTimes(
      day: (minute + 1380) % 1440,
      night: (minute + 720) % 1440,
    );
    await tester.pump();
    expect(background(), Look.light.background);
    // Stops the timer for the next change.
    await tester.pumpWidget(const SizedBox());
  });

  group('signing in', () {
    testWidgets('is not needed to get an update', (tester) async {
      releases.versions = ['9.0.0'];
      await open(tester, isSignedIn: false);
      expect(find.text('Updates'), findsOneWidget);
      await updates.answer(true);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Null9 9.0.0 is out'));
      await tapOn(tester, find.text('Null9 9.0.0 is out'));
      expect(find.text('Check for updates'), findsOneWidget);
      // What helps when signing in fails.
      final list = find
          .descendant(
            of: find.byType(UpdatesView),
            matching: find.byType(Scrollable),
          )
          .first;
      for (final text in ['Open the debug log', 'Patch notes']) {
        await tester.scrollUntilVisible(find.text(text), 100, scrollable: list);
        await tester.pumpAndSettle();
      }
    });

    testWidgets('leads to the channels', (tester) async {
      await open(tester, isSignedIn: false);
      await tester.enterText(field('Server address'), 'voice.example.org');
      await tester.enterText(field('Username'), ' Ann ');
      await tester.enterText(field('Password'), 'long enough');
      await tapOn(tester, button('Join server'));
      expect(api.log.where((asked) => asked != 'close').take(2), [
        'about',
        'sign in ann',
      ]);
      expect(find.text('nullHybrid'), findsOneWidget);
      expect(store.saved, isNotNull);
    });

    testWidgets('says what is wrong and keeps what was typed', (tester) async {
      await open(tester, isSignedIn: false);
      await tester.enterText(field('Server address'), 'http://a.example');
      await tapOn(tester, button('Join server'));
      expect(find.textContaining('must start with https://'), findsOneWidget);
      api.failure = const ApiException(ApiProblem.signedOut, 'Wrong password.');
      await tester.enterText(field('Server address'), 'a.example');
      await tapOn(tester, button('Join server'));
      expect(find.text('Wrong password.'), findsOneWidget);
      expect(find.text('a.example'), findsOneWidget);
    });

    testWidgets('hides the password', (tester) async {
      await open(tester, isSignedIn: false);
      expect(
        tester.widget<EditableText>(field('Password')).obscureText,
        isTrue,
      );
    });

    Future<void> useInvite(WidgetTester tester) async {
      await tapOn(tester, button('I have an invite'));
      await tester.enterText(
        field('Invite or setup code'),
        'voice.example.org#c0de',
      );
      await tapOn(tester, button('Continue'));
    }

    testWidgets('makes an account from an invite', (tester) async {
      await open(tester, isSignedIn: false, size: _phone);
      await tapOn(tester, button('I have an invite'));
      await tester.enterText(
        field('Invite or setup code'),
        'voice.example.org#c0de',
      );
      expect(api.log, isEmpty, reason: 'nobody pressed Continue yet');
      await tapOn(tester, button('Continue'));
      expect(api.log.first, 'about');
      await tester.enterText(field('Name that others see'), 'Ann B');
      await tester.enterText(field('Username'), 'ann');
      await tester.enterText(
        field('Password, at least 10 characters'),
        'long enough',
      );
      await tester.ensureVisible(button('Make account'));
      await tapOn(tester, button('Make account'));
      expect(api.log, contains('register ann as Ann B with c0de'));
    });

    testWidgets('keeps all but the password while joining is paused', (
      tester,
    ) async {
      await open(tester, isSignedIn: false, size: _phone);
      await tapOn(tester, button('I have an invite'));
      await tester.enterText(
        field('Invite or setup code'),
        'voice.example.org#c0de',
      );
      await tapOn(tester, button('Continue'));
      await tester.enterText(field('Username'), 'ann');
      const password = 'Password, at least 10 characters';
      await tester.enterText(field(password), 'long enough');
      api.failure = const ApiException(
        ApiProblem.joiningPaused,
        'This server is not taking new people right now.',
      );
      await tester.ensureVisible(button('Make account'));
      await tapOn(tester, button('Make account'));
      expect(
        find.text('This server is not taking new people right now.'),
        findsOne,
      );
      String typed(String label) =>
          tester.widget<EditableText>(field(label)).controller.text;
      expect((typed('Username'), typed(password)), ('ann', ''));
    });

    group('on a server without accounts', () {
      const password = 'Password, at least 10 characters';

      Future<void> tapInView(WidgetTester tester, String label) async {
        await tester.ensureVisible(button(label));
        await tapOn(tester, button(label));
      }

      Future<void> join(WidgetTester tester, {String typed = 'short'}) async {
        api.host = const HostInfo(needsSetup: true);
        await open(tester, isSignedIn: false, size: _phone);
        await tester.enterText(field('Server address'), 'voice.example.org');
        await tester.enterText(field('Username'), 'Ann');
        await tester.enterText(field('Password'), typed);
        await tapInView(tester, 'Join server');
      }

      testWidgets('makes the first account with the setup code', (
        tester,
      ) async {
        await join(tester);
        expect(api.log, [
          'about',
          'close',
        ], reason: 'the password was not sent');
        expect(find.text('Set up this server'), findsOneWidget);
        expect(
          find.textContaining('voice.example.org is new and has no accounts'),
          findsOneWidget,
        );
        await tester.enterText(field('Setup code'), ' a1b2-c3d4 ');
        await tapInView(tester, 'Make account');
        expect(
          find.text('The password needs at least 10 characters.'),
          findsOneWidget,
        );
        expect(api.log, ['about', 'close']);

        await tester.enterText(field(password), 'long enough');
        await tapInView(tester, 'Make account');
        expect(
          api.log,
          contains('set up with a1b2-c3d4 for ann as null, long enough'),
        );
        expect(find.text('nullHybrid'), findsOneWidget);
      });

      testWidgets('takes the code from where an invite goes', (tester) async {
        api.host = const HostInfo(needsSetup: true);
        await open(tester, isSignedIn: false, size: _phone);
        await useInvite(tester);
        expect(find.text('Set up this server'), findsOneWidget);
        await tester.enterText(field('Username'), 'ann');
        await tester.enterText(field(password), 'long enough');
        await tapInView(tester, 'Back');
        expect(find.text('voice.example.org#c0de'), findsOneWidget);
        await tapInView(tester, 'Continue');
        // Someone may paste the whole line again.
        await tester.enterText(field('Setup code'), 'voice.example.org#c0de');
        await tapInView(tester, 'Make account');
        expect(
          api.log,
          contains('set up with c0de for ann as null, long enough'),
        );
      });

      testWidgets('keeps the code for that server only', (tester) async {
        await join(tester);
        await tester.enterText(field('Setup code'), 'c0de');
        await tapInView(tester, 'Back');
        await tapInView(tester, 'Join server');
        String code() =>
            tester.widget<EditableText>(field('Setup code')).controller.text;
        expect(code(), 'c0de');
        await tapInView(tester, 'Back');
        await tester.enterText(field('Server address'), 'other.example.org');
        await tapInView(tester, 'Join server');
        expect(find.textContaining('other.example.org is new'), findsOneWidget);
        expect(code(), isEmpty);
      });

      testWidgets('can show the password', (tester) async {
        await join(tester);
        bool isHidden() =>
            tester.widget<EditableText>(field(password)).obscureText;
        expect(isHidden(), isTrue);
        await tester.ensureVisible(find.byTooltip('Show password'));
        await tapOn(tester, find.byTooltip('Show password'));
        expect(isHidden(), isFalse);
        await tapOn(tester, find.byTooltip('Hide password'));
        expect(isHidden(), isTrue);
      });

      testWidgets('keeps what was typed when the code is wrong', (
        tester,
      ) async {
        await join(tester, typed: 'long enough');
        await tester.enterText(field('Setup code'), 'wrong');
        api.failure = const ApiException(ApiProblem.forbidden, 'Not right.');
        await tapInView(tester, 'Make account');
        expect(find.text('Not right.'), findsOneWidget);
        expect(find.text('Set up this server'), findsOneWidget);
        expect(find.text('wrong'), findsOneWidget);
        expect(find.text('Ann'), findsOneWidget);
      });

      testWidgets('leads to signing in when someone else was first', (
        tester,
      ) async {
        await join(tester, typed: 'long enough');
        api.failure = const ApiException(ApiProblem.conflict, 'Already done.');
        await tapInView(tester, 'Make account');
        expect(find.text('Join a server'), findsOneWidget);
        expect(find.text('Already done.'), findsOneWidget);
        expect(
          tester.widget<EditableText>(field('Server address')).controller.text,
          'voice.example.org',
        );
        expect(find.text('Ann'), findsOneWidget);
      });

      testWidgets('fits a small phone with large text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final handle = tester.ensureSemantics();
        await join(tester);
        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    });

    testWidgets('says who runs a server before anyone types', (tester) async {
      api.host = HostInfo(
        name: '**Ann** <b>',
        contact: 'ann@example.org',
        youngestAge: 13,
        privacy: Uri.parse('https://example.org/privacy'),
      );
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
      await open(tester, isSignedIn: false);
      await useInvite(tester);
      expect(find.text('You are joining voice.example.org'), findsOneWidget);
      expect(find.text('Run by: **Ann** <b>'), findsOneWidget);
      expect(
        find.text('Privacy notice: https://example.org/privacy'),
        findsOneWidget,
      );
      expect(
        message(
          'You must be at least 13 to use this server. If you are younger, '
          "please don't make an account.",
        ),
        findsOneWidget,
      );
      // It is said, never asked.
      expect(find.byType(Checkbox), findsNothing);
      final typing = tester.widget<EditableText>(field('Username'));
      expect(typing.focusNode.hasFocus, isFalse);
      await tapOn(tester, button('Copy'));
      expect(copied, 'ann@example.org');
    });

    testWidgets('says what the host left out', (tester) async {
      api.host = const HostInfo(name: 'Ann');
      await open(tester, isSignedIn: false);
      await useInvite(tester);
      expect(find.text('Contact: not given'), findsOneWidget);
      expect(find.textContaining('Privacy notice'), findsNothing);
      expect(find.textContaining('not give a youngest age'), findsOneWidget);
      expect(find.textContaining('Use the contact above'), findsNothing);
      expect(find.textContaining('16'), findsNothing);
    });

    testWidgets('can join a server that says nothing', (tester) async {
      api.host = HostInfo.nothing;
      await open(tester, isSignedIn: false);
      await useInvite(tester);
      expect(find.textContaining('does not say who runs it'), findsOneWidget);
      expect(button('Make account'), findsOneWidget);
    });

    testWidgets('keeps what was typed when going back', (tester) async {
      await open(tester, isSignedIn: false);
      api.failure = ApiException.offline;
      await useInvite(tester);
      expect(find.text(ApiException.offline.message), findsOneWidget);
      expect(find.text('voice.example.org#c0de'), findsOneWidget);
      api.failure = null;
      await tapOn(tester, button('Continue'));
      await tester.enterText(field('Username'), 'ann');
      await tester.ensureVisible(button('Back'));
      await tapOn(tester, button('Back'));
      expect(find.text('voice.example.org#c0de'), findsOneWidget);
      await tapOn(tester, button('Continue'));
      expect(find.text('ann'), findsOneWidget);
    });

    testWidgets('fits a phone with very large text and long words', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final handle = tester.ensureSemantics();
      api.host = HostInfo(
        name: 'W' * 60,
        contact: 'w' * 200,
        youngestAge: 16,
        privacy: Uri.parse('https://example.org/${'w' * 400}'),
      );
      await open(tester, isSignedIn: false, size: _phone);
      await tester.ensureVisible(button('I have an invite'));
      await tapOn(tester, button('I have an invite'));
      await tester.enterText(
        field('Invite or setup code'),
        'voice.example.org#c0de',
      );
      await tester.ensureVisible(button('Continue'));
      await tapOn(tester, button('Continue'));
      expect(tester.takeException(), isNull);
      expect(find.text('Make an account'), findsOneWidget);
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  });

  group('on a desktop', () {
    _testDesktop('lists voice channels first, then text', (tester) async {
      await open(tester);
      final voice = tester.getTopLeft(find.text('Workshop')).dy;
      final text = tester.getTopLeft(find.text('releases')).dy;
      expect(voice, lessThan(text));
      expect(find.text('Voice path, packet loss and delay'), findsOneWidget);
    });

    _testDesktop('sends with Enter and keeps the box ready', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), 'Hi @ben');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(api.posted.single.body, 'Hi <@$benId>');
      expect(message('Hi @Ben'), findsOneWidget);
      final box = tester.widget<TextField>(find.byType(TextField));
      expect(box.controller!.text, isEmpty);
      expect(box.focusNode!.hasFocus, isTrue);
    });

    group('mentions', () {
      Finder list() => find.bySemanticsLabel('People to mention');
      String written(WidgetTester tester) =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      setUp(
        () => api.memberList = const [
          Member(id: 'ann', username: 'ann', displayName: 'Ann'),
          Member(id: benId, username: 'ben', displayName: 'Ben'),
          Member(id: 'u-3', username: 'bea', displayName: 'Bea'),
          Member(id: 'u-4', username: 'bo', displayName: 'Hidden Bo'),
        ],
      );

      _testDesktop('offers names after an @, and adds the chosen one', (
        tester,
      ) async {
        api.viewerIds['netcode'] = {'ann', benId, 'u-3'};
        await open(tester);
        await tester.enterText(find.byType(TextField), 'Hi @');
        await tester.pumpAndSettle();
        expect(list(), findsOneWidget);
        expect(find.text('@ben'), findsOneWidget);
        // Neither oneself nor who can't see the channel.
        expect(find.text('@ann'), findsNothing);
        expect(find.text('@bo'), findsNothing);

        await tester.enterText(find.byType(TextField), 'Hi @b');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(api.posted, isEmpty);
        expect(written(tester), 'Hi @ben ');
        expect(list(), findsNothing);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(api.posted.single.body, 'Hi <@$benId>');
        expect(message('Hi @Ben'), findsOneWidget);
      });

      _testDesktop('closes the names with Escape', (tester) async {
        await open(tester);
        await tester.enterText(find.byType(TextField), '@b');
        await tester.pumpAndSettle();
        expect(list(), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(list(), findsNothing);
        await tester.enterText(find.byType(TextField), '@be');
        await tester.pumpAndSettle();
        expect(list(), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(api.posted.single.body, '@be');
      });

      testWidgets('takes a press on a phone', (tester) async {
        await open(tester, size: _phone);
        await tapOn(tester, find.text('netcode'));
        await tester.tap(find.byType(TextField));
        await tester.enterText(find.byType(TextField), '@be');
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('@ben'));
        expect(written(tester), '@ben ');
        final box = tester.widget<TextField>(find.byType(TextField));
        expect(box.focusNode!.hasFocus, isTrue);
      });

      _testDesktop('offers names while editing', (tester) async {
        api.post('netcode', 'hello', by: 'ann');
        await open(tester);
        await tapOn(tester, find.byTooltip('Message options'));
        await tapOn(tester, find.text('Edit'));
        final box = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(box, 'hello @be');
        await tester.pumpAndSettle();
        expect(list(), findsOneWidget);
        await tapOn(tester, find.text('@ben'));
        await tapOn(tester, find.text('Save'));
        expect(message('hello @Ben'), findsOneWidget);
      });
    });

    _testDesktop('keeps what was started when changing channel', (
      tester,
    ) async {
      api.serverList = [
        api.serverList.single.withChannels([
          for (final channel in api.serverList.single.channels)
            Channel(
              id: channel.id,
              name: channel.name,
              kind: channel.kind,
              permissions: FakeNull9Api.everything,
            ),
        ]),
      ];
      await open(tester);
      await tester.enterText(find.byType(TextField), 'half a tho');
      await tapOn(tester, find.text('releases'));
      expect(find.text('half a tho'), findsNothing);
      await tapOn(tester, find.text('netcode'));
      expect(find.text('half a tho'), findsOneWidget);
    });

    _testDesktop('shows formatting in messages and replies', (tester) async {
      final root = api.post('netcode', '- **one**\n- two');
      api.post('netcode', '> quoted', root: root.id);
      await open(tester);
      expect(message('one'), findsOneWidget);
      expect(message('two'), findsOneWidget);
      await tapOn(tester, find.textContaining('1 reply'));
      expect(message('quoted'), findsOneWidget);
    });

    _testDesktop('shows files, also without any text', (tester) async {
      const file = SharedFile(id: 'f1', name: 'notes.pdf', size: 1200);
      api.post('netcode', '', files: [file]);
      await open(tester);
      expect(find.text('notes.pdf'), findsOneWidget);
    });

    _testDesktop('has no box where the person may not write', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('releases'));
      expect(find.byType(TextField), findsNothing);
      expect(find.textContaining('not write in it'), findsOneWidget);
    });

    _testDesktop('shows mentions beside the channel', (tester) async {
      await open(tester);
      final posted = api.post('releases', 'look <@ann>');
      live.event('message_created', posted.seq, message: posted);
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);
      expect(
        find.bySemanticsLabel('releases, text channel, 1 mentions, 1 unread'),
        findsOneWidget,
      );
    });

    _testDesktop('opens a thread beside the channel', (tester) async {
      final root = api.post('netcode', 'root');
      api.post('netcode', 'a reply', root: root.id);
      await open(tester);
      expect(message('a reply'), findsNothing);
      await tapOn(tester, find.textContaining('1 reply', findRichText: true));
      expect(message('a reply'), findsOneWidget);
      expect(message('root'), findsNWidgets(2));
      await tapOn(tester, find.byTooltip('Close thread'));
      expect(message('a reply'), findsNothing);
    });

    testWidgets('leaves the channel behind a thread unread on a phone', (
      tester,
    ) async {
      final root = api.post('netcode', 'root');
      final reply = api.post('netcode', 'a reply', root: root.id);
      await open(tester, size: _phone);
      await tapOn(tester, find.text('netcode'));
      await tapOn(tester, find.textContaining('1 reply', findRichText: true));
      expect(message('a reply'), findsOneWidget);
      expect(api.log, contains('read thread ${root.id} ${reply.seq}'));
      api.log.clear();

      final hidden = api.post('netcode', 'behind the thread');
      live.event('message_created', hidden.seq, message: hidden);
      final shown = api.post('netcode', 'in the thread', root: root.id);
      live.event('message_created', shown.seq, message: shown);
      await tester.pumpAndSettle();
      expect(message('in the thread'), findsOneWidget);
      expect(api.log, contains('read thread ${root.id} ${shown.seq}'));
      expect(api.log, isNot(contains('read netcode ${hidden.seq}')));

      await tapOn(tester, find.byTooltip('Back'));
      expect(message('behind the thread'), findsOneWidget);
      expect(api.log, contains('read netcode ${hidden.seq}'));
    });

    _testDesktop('offers only what may be done to a message', (tester) async {
      api.serverList = [
        api.serverList.single.withChannels(const [
          Channel(
            id: 'netcode',
            name: 'netcode',
            kind: ChannelKind.text,
            permissions: {'view_channel', 'send_messages'},
          ),
        ]),
      ];
      api
        ..post('netcode', 'theirs')
        ..post('netcode', 'mine', by: 'ann');
      await open(tester);
      final menus = find.byTooltip('Message options');
      await tapOn(tester, menus.at(1));
      expect(find.text('Reply in a thread'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tapOn(tester, menus.at(0));
      expect(find.text('Copy text'), findsOneWidget);
      await tapOn(tester, find.text('Edit'));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'changed',
      );
      await tapOn(tester, button('Save'));
      expect(message('changed'), findsOneWidget);
      expect(find.text('edited'), findsOneWidget);
    });

    _testDesktop('asks before deleting', (tester) async {
      api.post('netcode', 'mine', by: 'ann');
      await open(tester);
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('Delete'));
      expect(api.log, isNot(contains('delete m101')));
      await tapOn(tester, button('Delete'));
      expect(api.log, contains('delete m101'));
    });

    _testDesktop('holds new messages while someone reads back', (tester) async {
      for (var n = 1; n <= 40; n++) {
        api.post('netcode', 'message $n');
      }
      await open(tester);
      expect(message('message 40'), findsOneWidget);
      await tester.drag(_messages, const Offset(0, 900));
      await tester.pumpAndSettle();
      final top = tester.getTopLeft(message('message 25'));
      final late = api.post('netcode', 'the latest');
      live.event('message_created', late.seq, message: late);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(message('message 25')), top);
      expect(api.log, isNot(contains('read netcode ${late.seq}')));
      await tapOn(tester, button('New messages'));
      expect(message('the latest'), findsOneWidget);
      expect(api.log, contains('read netcode ${late.seq}'));
    });

    _testDesktop('asks before trying again for older messages', (tester) async {
      for (var n = 1; n <= 60; n++) {
        api.post('netcode', 'message $n');
      }
      await open(tester);
      api
        ..failure = ApiException.offline
        ..log.clear();
      final list = _messages;
      for (var n = 0; n < 5; n++) {
        await tester.drag(list, const Offset(0, 2000));
        await tester.pumpAndSettle();
      }
      expect(api.log, ['messages netcode']);
      expect(find.text(ApiException.offline.message), findsOneWidget);
      api.failure = null;
      await tapOn(tester, button('Try again'));
      expect(find.text(ApiException.offline.message), findsNothing);
      await tester.drag(list, const Offset(0, 3000));
      await tester.pumpAndSettle();
      expect(message('message 1'), findsOneWidget);
    });

    _testDesktop('keeps an edit that could not be saved', (tester) async {
      api.post('netcode', 'teh', by: 'ann');
      await open(tester);
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('Edit'));
      api.failure = ApiException.offline;
      final box = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(box, 'the');
      await tapOn(tester, button('Save'));
      expect(find.text(ApiException.offline.message), findsOneWidget);
      expect(find.text('the'), findsOneWidget);
      api.failure = null;
      await tapOn(tester, button('Save'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(message('the'), findsOneWidget);
    });

    _testDesktop('says when chat is offline and keeps messages', (
      tester,
    ) async {
      await open(tester);
      api.failure = ApiException.offline;
      live
        ..failure = ApiException.offline
        ..drop();
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Chat is offline.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Did it restart?');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(find.text('Waiting to send'), findsOneWidget);
      api.failure = null;
      live.failure = null;
      await tester.tap(button('Try now'));
      await tester.pump();
      live.ready();
      await tester.pumpAndSettle();
      expect(find.textContaining('Chat is offline.'), findsNothing);
      expect(find.text('Waiting to send'), findsNothing);
      expect(api.posted.single.body, 'Did it restart?');
    });

    _testDesktop('a refused message can be changed', (tester) async {
      await open(tester);
      api.failure = const ApiException(ApiProblem.refused, 'Not like that.');
      await tester.enterText(find.byType(TextField), 'oops @ben');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Not sent. Not like that.'), findsOneWidget);
      await tapOn(tester, button('Change it'));
      expect(find.text('oops @ben'), findsOneWidget);
      expect(find.textContaining('Not sent.'), findsNothing);
    });

    _testDesktop('sends files without any text', (tester) async {
      await open(tester);
      expect(find.byTooltip('Add files'), findsOneWidget);
      final files = app.session!.timeline!.draftFiles;
      files.value = [_file('a.txt'), _file('b.txt')];
      await tester.pump();
      await tapOn(tester, find.byTooltip('Remove b.txt'));
      expect(find.text('b.txt, 1 byte'), findsNothing);
      await tapOn(tester, find.byTooltip('Send'));
      await tester.pumpAndSettle();
      expect(files.value, isEmpty);
      expect(api.posted.single.body, '');
      expect(api.posted.single.files.single.name, 'a.txt');
      expect(find.text('a.txt'), findsOneWidget);
    });

    _testDesktop('shows how far files are, and can stop them', (tester) async {
      await open(tester);
      final rest = Completer<void>();
      api.onUpload = () => rest.future;
      app.session!.timeline!.draftFiles.value = [_file('a.txt', size: 4)];
      await tester.enterText(find.byType(TextField), 'Look');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump();
      expect(find.text('Sending… 50%'), findsOneWidget);
      await tester.tap(button('Cancel'));
      await tester.pump();
      expect(find.text('a.txt, 4 bytes'), findsOneWidget);
      expect(find.text('Look'), findsOneWidget, reason: 'back in the box');
      rest.complete();
      await tester.pumpAndSettle();
      expect(api.posted, isEmpty);
      expect(api.announced, isEmpty);
    });

    _testDesktop('refuses more files than a message can hold', (tester) async {
      await open(tester);
      app.session!.timeline!.draftFiles.value = [
        for (var n = 0; n < 11; n++) _file('$n.txt'),
      ];
      await tester.pump();
      expect(find.text('A message can hold 10 files.'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Send'));
      expect(api.posted, isEmpty);
    });

    _testDesktop('offers no files when the server shares none', (tester) async {
      final old = api.serverList.first;
      api.serverList = [
        ServerDetails(
          id: old.id,
          name: old.name,
          seq: old.seq,
          permissions: old.permissions,
          channels: old.channels,
        ),
      ];
      await open(tester);
      expect(find.byTooltip('Add files'), findsNothing);
      expect(find.byTooltip('Send'), findsOneWidget);
    });

    _testDesktop('reactions show at once, live and by keyboard', (
      tester,
    ) async {
      final id = api.post('netcode', 'It works').id;
      api.setReaction(id, '🎉', benId, reacted: true);
      await open(tester);
      await tester.tap(find.text('🎉 1'));
      await tester.pumpAndSettle();
      expect(find.text('🎉 2'), findsOneWidget);
      expect(
        // The finder for tooltips only knows Flutter's own class.
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'You and Ben',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('🎉 2'));
      await tester.pumpAndSettle();
      expect(find.text('🎉 1'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Add a reaction'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'rocket',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('🚀 1'), findsOneWidget);

      final changed = api.setReaction(id, '👀', benId, reacted: true);
      live.event('message_updated', 101, message: changed);
      await tester.pumpAndSettle();
      expect(find.text('👀 1'), findsOneWidget);
      expect(find.text('edited'), findsNothing);
    });

    _testDesktop('a first reaction comes from the menu', (tester) async {
      api.post('netcode', 'It works');
      await open(tester);
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('Add a reaction'));
      await tapOn(tester, find.byTooltip('thumbs up'));
      expect(find.text('👍 1'), findsOneWidget);
    });

    _testDesktop('lists who reacted, and a moderator can remove one', (
      tester,
    ) async {
      final id = api.post('netcode', 'It works').id;
      api.setReaction(id, '👎', benId, reacted: true);
      await open(tester);
      await tapOn(tester, find.byTooltip('Message options'));
      await tapOn(tester, find.text('See who reacted'));
      await tapOn(tester, find.byTooltip('Remove 👎 from Ben'));
      expect(api.log, contains('take back 👎 $benId'));
      expect(find.text('No reactions.'), findsOneWidget);
    });

    _testDesktop('says why a reaction was refused', (tester) async {
      final id = api.post('netcode', 'It works').id;
      api.setReaction(id, '🎉', benId, reacted: true);
      await open(tester);
      api.failure = const ApiException(ApiProblem.tooFast, 'Slow down.');
      await tapOn(tester, find.text('🎉 1'));
      expect(find.text('Slow down.'), findsOneWidget);
      expect(find.text('🎉 1'), findsOneWidget);
    });

    _testDesktop('makes an invite that carries the address', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('Invite people'));
      await tapOn(tester, button('Make invite'));
      expect(api.log, contains('invite to s1 for 1, 168 hours'));
      expect(find.text('voice.example.org#c0de'), findsOneWidget);
    });

    _testDesktop('greets the owner of a new server', (tester) async {
      api.memberList = [api.memberList.first];
      await open(tester);
      expect(find.text('Your server is ready'), findsOneWidget);
    });

    _testDesktop('starts without any server', (tester) async {
      api.serverList = [];
      await open(tester);
      expect(find.text('You are not in a server yet'), findsOneWidget);
      await tester.enterText(field('Name of a new server'), 'nullHybrid');
      await tapOn(tester, button('Make server'));
      expect(api.log, contains('create server nullHybrid'));
      expect(find.text('nullHybrid'), findsOneWidget);
    });

    _testDesktop('refuses an invite for another address', (tester) async {
      await open(tester);
      await tapOn(tester, find.byTooltip('Add a server'));
      await tester.enterText(field('Invite'), 'other.example#c0de');
      await tapOn(tester, button('Use invite'));
      expect(find.textContaining('other.example'), findsWidgets);
      expect(api.log, isNot(contains('accept c0de')));
    });

    _testDesktop('signs out', (tester) async {
      await open(tester);
      await tapOn(tester, find.byTooltip('You'));
      await tapOn(tester, find.text('Sign out'));
      expect(find.text('Join a server'), findsOneWidget);
      expect(store.saved, isNull);
    });
  });

  group('calls', () {
    Future<void> join(WidgetTester tester) async {
      await tapOn(tester, find.text('Workshop'));
    }

    void share() {
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        shares: [
          CallShare(id: 'mine', name: 'Ana', isMine: true, isEncrypted: true),
        ],
      );
    }

    /// Screen readers get it as a hint instead, so byTooltip does not find it.
    Finder tip(String text) => find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message == text,
    );

    Iterable<String> asked() =>
        api.log.where((line) => line.startsWith('call'));

    _testDesktop('start with one click, and move with another', (tester) async {
      api.addLounge();
      await open(tester);
      expect(tip('Join Workshop'), findsOneWidget);
      await join(tester);
      expect(find.text('In Workshop'), findsOneWidget);
      expect(tip('Show Workshop'), findsOneWidget);
      await tapOn(tester, tip('Move to Lounge'));
      expect(find.text('In Lounge'), findsOneWidget);
      expect(find.text('Ana (you)'), findsOneWidget);
      expect(asked(), ['call workshop', 'call lounge']);
    });

    _testDesktop('take a double click as one, and are not joined twice', (
      tester,
    ) async {
      final hold = api.holdCall = Completer();
      await open(tester);
      await tester.tap(find.text('Workshop'));
      await tester.pump(const Duration(milliseconds: 80));
      expect(find.text('Joining…'), findsNWidgets(2));
      await tester.tap(tip('Show Workshop'));
      hold.complete();
      await tester.pumpAndSettle();
      await tapOn(tester, tip('Show Workshop'));
      expect(asked(), ['call workshop']);
      expect(calls.leaveCount, 0);
      expect(find.text('Ana (you)'), findsOneWidget);
    });

    _testDesktop('stay closed to a right click that only looks', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.text('Workshop'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Open without joining'));
      expect(asked(), isEmpty);
      await tapOn(tester, button('Join call'));
      expect(find.text('In Workshop'), findsOneWidget);
      await tester.tap(tip('Show Workshop'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Open without joining'), findsNothing);
    });

    _testDesktop('are joined with Enter, never by moving the focus', (
      tester,
    ) async {
      await open(tester);
      final row = tip('Join Workshop');
      bool isOnRow() {
        final focused = FocusManager.instance.primaryFocus?.context;
        return focused != null &&
            find
                .descendant(
                  of: row,
                  matching: find.byElementPredicate((e) => e == focused),
                )
                .evaluate()
                .isNotEmpty;
      }

      for (var n = 0; n < 40 && !isOnRow(); n++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
      }
      expect(isOnRow(), isTrue);
      expect(asked(), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('Open without joining'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(asked(), isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('In Workshop'), findsOneWidget);
    });

    testWidgets('start with a tap on a phone, and not by scrolling', (
      tester,
    ) async {
      await open(tester, size: _phone);
      await tester.drag(find.text('Workshop'), const Offset(0, 60));
      await tester.pumpAndSettle();
      await tester.longPress(find.text('Workshop'));
      await tester.pumpAndSettle();
      expect(asked(), isEmpty);
      await tapOn(tester, find.text('Open without joining'));
      expect(button('Join call'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(asked(), isEmpty);
      await join(tester);
      expect(find.text('Ana (you)'), findsOneWidget);
    });

    _testDesktop('tell a screen reader what a press does', (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      final row = find.semantics.byLabel('Workshop, voice channel');
      expect(row, findsOne);
      expect(row.evaluate().single.hint, 'Join Workshop');
      tester.semantics.customAction(
        row,
        const CustomSemanticsAction(label: 'Open without joining'),
      );
      await tester.pumpAndSettle();
      expect(asked(), isEmpty);
      expect(button('Join call'), findsOneWidget);
      handle.dispose();
    });

    _testDesktop('only show a channel that this person may not join', (
      tester,
    ) async {
      api.addLounge(permissions: {'view_channel'});
      await open(tester);
      await tapOn(tester, tip('Show Lounge'));
      expect(asked(), isEmpty);
      expect(
        find.textContaining('You may not join calls here.'),
        findsOneWidget,
      );
    });

    _testDesktop('ask before a move ends a share', (tester) async {
      api.addLounge();
      await open(tester);
      await join(tester);
      share();
      await tester.pumpAndSettle();
      final lounge = tip('Move to Lounge');
      await tester.tap(lounge);
      await tester.pump(const Duration(milliseconds: 80));
      // The second click of a double click.
      await tester.tap(lounge, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.text('Stop sharing and move to Lounge?'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('In Workshop'), findsOneWidget);
      expect(asked(), ['call workshop']);

      await tapOn(tester, lounge);
      await tapOn(tester, button('Move'));
      expect(find.text('In Lounge'), findsOneWidget);
    });

    for (final size in [_desktop, _phone]) {
      testWidgets('offer the way back when a move fails, at $size', (
        tester,
      ) async {
        api.addLounge();
        if (size == _phone) {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        await open(tester, size: size);
        await join(tester);
        if (size == _phone) await tapOn(tester, find.byTooltip('Back'));
        calls.joinError = const CallException('No connection.');
        await tapOn(tester, find.text('Lounge'));
        expect(find.text('No connection.'), findsOneWidget);
        expect(tester.takeException(), isNull);
        calls.joinError = null;
        await tapOn(tester, button('Go back to Workshop'));
        expect(find.text('In Workshop'), findsOneWidget);
        expect(find.text('No connection.'), findsNothing);
      });
    }

    _testDesktop('keep their controls whatever is open', (tester) async {
      await open(tester);
      await join(tester);
      expect(find.text('Ana (you)'), findsOneWidget);
      expect(find.text('Encrypted'), findsOneWidget);
      await tapOn(tester, find.text('netcode'));
      expect(find.text('In Workshop'), findsOneWidget);
      await tapOn(tester, button('Mute'));
      expect(calls.state.value.isMuted, isTrue);
      expect(button('Unmute'), findsOneWidget);
      await tapOn(tester, button('Leave'));
      expect(find.text('In Workshop'), findsNothing);
    });

    _testDesktop('say what blocks the microphone, and help', (tester) async {
      calls.microphoneProblem = MicrophoneProblem.refused;
      await open(tester);
      await join(tester);
      expect(find.text('Null9 cannot use your microphone'), findsOneWidget);
      expect(
        find.textContaining('You can hear everyone, but they cannot hear you.'),
        findsOneWidget,
      );
      // In the list of people and in the call bar.
      expect(find.text('Microphone blocked'), findsNWidgets(2));
      await tapOn(tester, button('Allow microphone'));
      expect(calls.fixCount, 1);

      calls.findMicrophone(MicrophoneProblem.blocked);
      await tester.pumpAndSettle();
      expect(button('Allow microphone'), findsNothing);
      calls.fixError = const CallException('No such page.');
      await tapOn(tester, button('Open settings'));
      expect(find.text('No such page.'), findsOneWidget);
      // That covers the call bar for a moment.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      calls.findMicrophone(null);
      await tester.pumpAndSettle();
      expect(find.text('Null9 cannot use your microphone'), findsNothing);
      expect(find.textContaining('Unmute when you are ready'), findsOneWidget);
      expect(calls.state.value.isMicrophoneOpen, isFalse);
      await tapOn(tester, button('Unmute'));
      expect(calls.state.value.isMuted, isFalse);
    });

    _testDesktop('say that this person is hard to hear, and help', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      expect(find.text('You are hard to hear'), findsNothing);
      calls.findTrouble(MicrophoneTrouble.tooQuiet);
      await tester.pumpAndSettle();
      expect(find.text('You are hard to hear'), findsOneWidget);
      expect(find.text('Your microphone is very quiet.'), findsOneWidget);
      await tapOn(tester, button('Close'));
      expect(find.text('You are hard to hear'), findsNothing);
      expect(calls.microphoneTrouble, isNull);

      calls.findTrouble(MicrophoneTrouble.distorted);
      await tester.pumpAndSettle();
      expect(find.text('Your voice is distorted'), findsOneWidget);
      await tapOn(tester, button('Look at it'));
      expect(calls.microphoneTrouble, isNull);
      expect(find.text('Even out voices'), findsOneWidget);
    });

    _testDesktop('have night voice beside the microphone', (tester) async {
      settings
        ..isTestVersion = true
        ..triesLater = true;
      await open(tester);
      await join(tester);
      await calls.setMuted(true);
      await tester.pumpAndSettle();
      expect(find.text('Night voice is on'), findsNothing);
      await tapOn(tester, button('Microphone'));
      await tapOn(tester, find.text('Night voice'));
      expect(calls.nightVoice.isOn, isTrue);
      expect(calls.state.value.isMuted, isTrue);
      expect(find.text('Night voice is on'), findsOneWidget);
      expect(find.textContaining('Your room is not quiet'), findsNothing);
      calls.voiceLift.isRoomLoud = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('Your room is not quiet'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.textContaining('Your room is not quiet'), findsNothing);

      await tapOn(tester, find.text('Turn off'));
      expect(calls.nightVoice.isOn, isFalse);
      expect(find.text('Night voice is on'), findsNothing);

      calls.voiceLift.works = false;
      calls.nightVoice.turnOn();
      await tester.pumpAndSettle();
      expect(find.text('Night voice did not start'), findsOneWidget);
      calls.voiceLift.works = true;
      await tapOn(tester, find.text('Try again'));
      expect(find.text('Night voice is on'), findsOneWidget);
      calls.voiceLift.hasFailed = true;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Night voice stopped'), findsOneWidget);
      calls.nightVoice.turnOff();
    });

    _testDesktop('offer no night voice before its version, or where it can not '
        'run', (tester) async {
      await open(tester);
      await join(tester);
      await tapOn(tester, button('Microphone'));
      expect(find.text('Night voice'), findsNothing);
      settings
        ..isTestVersion = true
        ..triesLater = true;
      calls.voiceLift.isSupported = false;
      await tester.pumpAndSettle();
      expect(find.text('Night voice'), findsNothing);
    });

    _testDesktop('put a problem with encryption before the microphone', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      calls
        ..findTrouble(MicrophoneTrouble.distorted)
        ..findOverdue({'me'});
      await tester.pumpAndSettle();
      expect(find.text('Your voice is distorted'), findsNothing);
      calls.findOverdue({});
      await tester.pumpAndSettle();
      expect(find.text('Your voice is distorted'), findsOneWidget);
    });

    for (final (scale, space) in [
      (1.0, TextSpace.normal),
      (2.0, TextSpace.normal),
      (1.0, TextSpace.widest),
      (2.0, TextSpace.widest),
    ]) {
      testWidgets('say on a phone what is wrong, $scale, ${space.name}', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        settings.reading = Reading(space: space, isWholeApp: true);
        await open(tester, size: _phone);
        await join(tester);
        calls.findTrouble(MicrophoneTrouble.tooQuiet);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('You are hard to hear'), findsOneWidget);
        // The buttons of the call stay in view.
        expect(button('Mute').hitTestable(), findsOneWidget);
        expect(button('Leave').hitTestable(), findsOneWidget);
        await tester.ensureVisible(button('Look at it'));
        await tapOn(tester, button('Look at it'));
        expect(find.text('Voice and sound'), findsOneWidget);
        expect(find.text('You are hard to hear'), findsNothing);
      });
    }

    _testDesktop('say that there is no microphone', (tester) async {
      calls.microphoneProblem = MicrophoneProblem.missing;
      await open(tester);
      await join(tester);
      expect(find.text('No microphone is connected'), findsOneWidget);
      expect(find.text('No microphone'), findsNWidgets(2));
      expect(button('Open settings'), findsNothing);
      // The call bar stays when another channel is open, and so does the reason.
      await tapOn(tester, find.text('netcode'));
      expect(find.text('No microphone'), findsOneWidget);
      await tapOn(tester, button('Unmute'));
      expect(find.text('No microphone is connected.'), findsOneWidget);
    });

    _testDesktop('say first that a moderator muted someone', (tester) async {
      calls.microphoneProblem = MicrophoneProblem.blocked;
      await open(tester);
      await join(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        isMuted: true,
        maySpeak: false,
        microphoneProblem: MicrophoneProblem.blocked,
        people: [FakeCallService.me],
        notPrivate: null,
      );
      await tester.pumpAndSettle();
      expect(find.text('Null9 cannot use your microphone'), findsNothing);
      expect(find.textContaining('You may not speak here'), findsWidgets);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('show a blocked microphone on a phone, text times $scale', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        calls.microphoneProblem = MicrophoneProblem.blocked;
        voice = voiceFor(
          calls,
          settings: const VoiceSettings(mode: VoiceMode.pushToTalk),
        );
        await open(tester, size: _phone);
        await join(tester);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('in your phone settings'), findsOneWidget);
        await tester.scrollUntilVisible(
          button('Open settings'),
          50,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.ensureVisible(button('Open settings'));
        await tester.pumpAndSettle();
        await tapOn(tester, button('Open settings'));
        expect(calls.fixCount, 1);
        // Holding the button does nothing.
        final finger = await tester.startGesture(
          tester.getCenter(find.byType(TalkButton)),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(calls.isMicrophoneOpen, isFalse);
        await finger.up();
        await tester.pumpAndSettle();
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }

    CallPerson device(String id, String name, {bool isConnected = true}) =>
        CallPerson(
          id: id,
          name: name,
          isMe: false,
          isMuted: !isConnected,
          isEncrypted: isConnected,
          isConnected: isConnected,
          deviceKey: 'key of $id',
        );
    void withCode(String code, List<CallPerson> others) =>
        calls.state.value = CallState(
          phase: CallPhase.inCall,
          people: [FakeCallService.me, ...others],
          code: code,
          notPrivate: null,
        );
    const code = '40718 02951 66370 18824 93105 57462';
    const nextCode = '00001 00002 00003 00004 00005 00006';

    _testDesktop('compare their code device by device', (tester) async {
      await open(tester);
      await join(tester);
      withCode(code, [device('ben:1', 'Ben'), device('tess:1', 'Tess')]);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Encrypted'));
      await tapOn(tester, button('Compare one code for the whole call'));
      for (final group in code.split(' ')) {
        expect(find.text(group), findsOneWidget);
      }
      await tapOn(tester, find.byType(CheckboxListTile).first);
      expect(find.text('Compared'), findsOneWidget);
      await tapOn(tester, find.byType(CheckboxListTile).last);
      expect(find.text('Compared'), findsNWidgets(2));
      // One sign never stands for both.
      expect(find.text('Encrypted'), findsOneWidget);
      withCode(nextCode, [
        device('ben:1', 'Ben'),
        device('tess:1', 'Tess'),
        device('orrin:1', 'Orrin'),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('40718'), findsNothing);
      expect(find.text('00006'), findsOneWidget);
      expect(find.textContaining('Someone joined'), findsOneWidget);
      expect(find.text('Compared'), findsNothing);
      expect(find.text('Orrin joined'), findsOneWidget);
      calls.state.value = const CallState();
      await tester.pumpAndSettle();
      expect(find.textContaining('There is no code'), findsOneWidget);
      await tapOn(tester, button('Done'));
    });

    _testDesktop('tell of a new device whatever is open', (tester) async {
      await open(tester);
      await join(tester);
      withCode(code, [device('ben:1', 'Ben')]);
      await tapOn(tester, find.text('netcode'));
      withCode(nextCode, [device('ben:1', 'Ben'), device('ben:2', 'Ben')]);
      await tester.pumpAndSettle();
      final news = find.text('Ben joined on a new device');
      expect(news, findsOneWidget);
      expect(find.byTooltip('Close this message'), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(news, findsNothing);
      await tapOn(tester, find.text('Workshop').first);
      expect(find.text('Ben, device 2'), findsOneWidget);
      expect(find.textContaining('On a new device'), findsNothing);
      await tapOn(tester, find.text('Encrypted'));
      expect(find.text('On a new device. Code not compared'), findsOneWidget);
      await tapOn(tester, button('Compare one code for the whole call'));
      expect(find.textContaining('Ben is here on 2 devices'), findsOneWidget);
    });

    _testDesktop('show that encryption is checked while joining', (
      tester,
    ) async {
      await open(tester);
      calls.holdJoin = Completer();
      await tapOn(tester, find.text('Workshop').first);
      expect(find.text('Joining Workshop'), findsOneWidget);
      // The large message and the sign.
      expect(find.text('Checking encryption'), findsNWidgets(2));
      expect(find.textContaining('you hear nothing until'), findsOneWidget);
      // Also in the list of people beside it.
      expect(find.text('Ann (you)'), findsNWidgets(2));
      expect(tester.widget<ButtonStyleButton>(button('Share')).enabled, false);
      expect(find.text('Leave'), findsNothing);
      await tapOn(tester, button('Mute'));
      calls.holdJoin!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Checking encryption'), findsNothing);
      expect(button('Unmute'), findsOneWidget);
      expect(find.text('Encrypted'), findsOneWidget);
      expect(button('Leave'), findsOneWidget);
    });

    _testDesktop('can be cancelled while joining', (tester) async {
      await open(tester);
      calls.holdJoin = Completer();
      await tapOn(tester, find.text('Workshop').first);
      await tapOn(tester, button('Cancel'));
      expect(find.text('Joining Workshop'), findsNothing);
      expect(calls.leaveCount, 1);
      calls.holdJoin!.complete();
      await tester.pumpAndSettle();
      expect(button('Join call'), findsOneWidget);
    });

    void withBlocked(
      Set<String> overdue, {
      bool isMe = false,
      bool isPassed = false,
    }) => calls.state.value = CallState(
      phase: CallPhase.inCall,
      people: [
        CallPerson(
          id: FakeCallService.me.id,
          name: FakeCallService.me.name,
          isMe: true,
          isMuted: false,
          isEncrypted: !isMe,
        ),
        CallPerson(
          id: 'ben:1',
          name: 'Ben',
          isMe: false,
          isMuted: false,
          isEncrypted: isPassed || isMe,
          deviceKey: 'key',
        ),
      ],
      code: code,
      overdue: overdue,
      notPrivate: null,
    );

    _testDesktop('say whose sound did not pass, until it does', (tester) async {
      await open(tester);
      await join(tester);
      withBlocked({});
      await tester.pumpAndSettle();
      expect(find.text('Checking encryption'), findsWidgets);
      expect(find.text("You can't hear Ben"), findsNothing);
      withBlocked({'ben:1'});
      await tester.pumpAndSettle();
      expect(find.text("Problem with Ben's sound"), findsOneWidget);
      expect(find.text("You can't hear Ben"), findsOneWidget);
      expect(find.text('Sound off, encryption not confirmed'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(find.text("You can't hear Ben"), findsNothing);
      expect(find.text("Problem with Ben's sound"), findsOneWidget);
      // It passes, and later there is a new problem.
      withBlocked({}, isPassed: true);
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsOneWidget);
      withBlocked({'ben:1'});
      await tester.pumpAndSettle();
      expect(find.text("You can't hear Ben"), findsOneWidget);
      withBlocked({}, isPassed: true);
      await tester.pumpAndSettle();
      expect(find.text("You can't hear Ben"), findsNothing);
    });

    _testDesktop('offer to join again when nobody hears you', (tester) async {
      await open(tester);
      await join(tester);
      withBlocked({FakeCallService.me.id}, isMe: true);
      await tester.pumpAndSettle();
      expect(find.text('Problem with your sound'), findsOneWidget);
      expect(find.text("The others can't hear you"), findsOneWidget);
      await tapOn(tester, button('Join again'));
      expect(calls.leaveCount, 1);
      expect(find.text('Encrypted'), findsOneWidget);
    });

    _testDesktop('tick only the checks that pass now', (tester) async {
      await open(tester);
      await join(tester);
      withBlocked({FakeCallService.me.id}, isMe: true);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Problem with your sound'));
      // The title says no more than the sign.
      expect(find.text('This call is encrypted'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('^Passes')), findsNWidgets(2));
      expect(
        find.bySemanticsLabel(RegExp('^Not checked now\nSound and screens')),
        findsOneWidget,
      );
      withBlocked({}, isPassed: true);
      await tester.pumpAndSettle();
      expect(find.text('This call is encrypted'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Passes')), findsNWidgets(3));
      calls.state.value = const CallState();
      await tester.pumpAndSettle();
      expect(find.text('The call is over'), findsOneWidget);
    });

    _testDesktop('offer to try again when there was no encryption', (
      tester,
    ) async {
      await open(tester);
      calls.joinError = const CallException(
        'No keys.',
        trouble: CallTrouble.encryption,
      );
      await join(tester);
      expect(find.text('You did not join the call'), findsOneWidget);
      expect(find.text('No keys.'), findsNothing);
      // One button for one thing, and no promise beside the error.
      expect(button('Join call'), findsNothing);
      expect(find.textContaining('Calls are encrypted'), findsNothing);
      await tapOn(tester, find.byTooltip('Close this message'));
      expect(find.text('You did not join the call'), findsNothing);
      await tapOn(tester, button('Join call'));
      calls.joinError = null;
      await tapOn(tester, button('Try again'));
      expect(find.text('You did not join the call'), findsNothing);
      expect(find.text('In Workshop'), findsOneWidget);
    });

    for (final (trouble, words) in [
      (CallTrouble.encryption, 'Encryption stopped working.'),
      (CallTrouble.brokenRule, 'The server broke a rule that keeps calls'),
    ]) {
      _testDesktop('say that you were taken out: ${trouble.name}', (
        tester,
      ) async {
        await open(tester);
        await join(tester);
        await tapOn(tester, find.text('netcode'));
        calls.state.value = CallState(notice: 'Over.', trouble: trouble);
        await tester.pumpAndSettle();
        expect(find.text('Null9 took you out of the call'), findsOneWidget);
        expect(find.textContaining(words), findsOneWidget);
        await tapOn(tester, button('Join again'));
        expect(find.text('Null9 took you out of the call'), findsNothing);
        expect(find.text('In Workshop'), findsOneWidget);
      });
    }

    _testDesktop('say that a server only works at home', (tester) async {
      final networks = FakeNetworks();
      await open(tester, networks: networks, address: '192.168.1.2');
      await join(tester);
      networks.controller.add(NetworkKind.mobile);
      calls.state.value = const CallState(notice: 'Lost.', wasLost: true);
      await tester.pumpAndSettle();
      expect(
        find.text('This server is only reachable at home'),
        findsOneWidget,
      );
      expect(button('Join again'), findsNothing);
      expect(find.byTooltip('Close this message'), findsOneWidget);
      networks.controller.add(NetworkKind.wifi);
      await tester.pumpAndSettle();
      expect(find.textContaining('You can reach '), findsOneWidget);
      expect(find.text('You were in Workshop.'), findsOneWidget);
      await tapOn(tester, button('Join again'));
      expect(find.textContaining('You can reach '), findsNothing);
      expect(find.text('In Workshop'), findsOneWidget);
    });

    _testDesktop('never blame encryption for a full channel', (tester) async {
      await open(tester);
      calls.joinError = const CallException('This call is full.');
      await join(tester);
      expect(find.text('This call is full.'), findsOneWidget);
      expect(find.text('You did not join the call'), findsNothing);
      await tapOn(tester, button('OK'));
      expect(find.text('This call is full.'), findsNothing);
    });

    _testDesktop('show who can listen without being connected', (tester) async {
      await open(tester);
      await join(tester);
      withCode(code, [device('tess:1', 'Tess', isConnected: false)]);
      await tester.pumpAndSettle();
      expect(find.text('Tess'), findsOneWidget);
      expect(
        find.textContaining('Can listen, but is not connected'),
        findsOneWidget,
      );
    });

    testWidgets('compare their code on a phone, with very large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: _phone);
      await join(tester);
      withCode(code, [device('ben:1', 'Ben'), device('ben:2', 'Ben')]);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Encrypted'));
      await tester.ensureVisible(button('Compare one code for the whole call'));
      await tester.pumpAndSettle();
      await tapOn(tester, button('Compare one code for the whole call'));
      expect(find.text('57462'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fit a button to talk on a phone, with very large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      voice = voiceFor(
        calls,
        settings: const VoiceSettings(mode: VoiceMode.pushToTalk),
      );
      await open(tester, size: _phone);
      await join(tester);
      withCode(code, [device('ben:1', 'Ben')]);
      await tester.pumpAndSettle();
      final talk = find.descendant(
        of: find.byType(TalkButton),
        matching: find.text('Hold to talk'),
      );
      expect(talk.hitTestable(), findsOneWidget);
      expect(button('Leave').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('say where the button to talk is, on other screens', (
      tester,
    ) async {
      voice = voiceFor(
        calls,
        settings: const VoiceSettings(mode: VoiceMode.pushToTalk),
      );
      await open(tester, size: _phone);
      await join(tester);
      expect(find.text('Open the call to talk'), findsNothing);
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.text('Open the call to talk'), findsOneWidget);
      await tapOn(tester, find.text('In Workshop'));
      expect(find.text('Hold to talk'), findsNWidgets(2));
    });

    for (final (width, scale) in [
      (390.0, 1.0),
      (360.0, 1.0),
      (360.0, 1.3),
      (360.0, 2.0),
    ]) {
      testWidgets('keep the button to talk under the finger, on $width wide '
          'at $scale', (tester) async {
        await _useRealFont(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        voice = voiceFor(
          calls,
          settings: const VoiceSettings(mode: VoiceMode.pushToTalk),
        );
        await open(tester, size: Size(width, 844));
        await join(tester);
        withCode(code, [device('ben:1', 'Ben')]);
        await tester.pumpAndSettle();
        final place = tester.getRect(find.byType(TalkButton));
        final finger = await tester.startGesture(place.center);
        await tester.pumpAndSettle();
        expect(calls.state.value.isMicrophoneOpen, isTrue);
        expect(tester.getRect(find.byType(TalkButton)), place);
        await finger.up();
        await tester.pumpAndSettle(VoiceGate.keyTail);
        await calls.setMuted(true);
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(TalkButton)), place);
        expect(tester.takeException(), isNull);
      });
    }

    _testDesktop('never call themselves encrypted before the check', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [
          FakeCallService.me,
          CallPerson(
            id: 'ben:2',
            name: 'Ben',
            isMe: false,
            isMuted: false,
            isEncrypted: false,
          ),
        ],
        shares: [
          CallShare(id: 'x', name: 'Ben', isMine: false, isEncrypted: false),
        ],
        notPrivate: null,
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsNothing);
      // The sign, and beside Ben.
      expect(find.text('Checking encryption'), findsNWidgets(2));
      expect(find.text('picture x'), findsNothing);
      expect(find.textContaining("Watch Ben's screen"), findsNothing);
    });

    _testDesktop('tell missing sound from an encryption problem', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      CallPerson person(CallPerson one, {bool isEncrypted = true}) =>
          CallPerson(
            id: one.id,
            name: one.name,
            isMe: one.isMe,
            isMuted: false,
            isEncrypted: isEncrypted,
            isSilent: true,
          );
      const ben = CallPerson(
        id: 'ben:2',
        name: 'Ben',
        isMe: false,
        isMuted: false,
        isEncrypted: false,
      );
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [person(FakeCallService.me), person(ben, isEncrypted: false)],
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsNothing);
      expect(find.text('Checking encryption'), findsNothing);
      expect(find.text('Blocked until encryption is checked'), findsNothing);
      expect(find.text('Waiting for sound'), findsOneWidget);
      expect(find.text('No sound from them yet'), findsOneWidget);
      // In the list of people, and where it says whether others hear you.
      expect(find.text('Your microphone gives no sound'), findsNWidgets(2));

      // Someone else who can't be checked still counts.
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [FakeCallService.me, person(ben, isEncrypted: false), ben],
      );
      await tester.pumpAndSettle();
      // In the sign, and next to Ben.
      expect(find.text('Checking encryption'), findsNWidgets(2));
    });

    _testDesktop('share no faster than the server allows', (tester) async {
      api.grant = CallGrant(
        url: 'wss://calls.example',
        token: FakeNull9Api.callToken('${FakeNull9Api.ann.id}:1'),
        screenLimits: const ScreenLimits(maxFps: 15),
      );
      await open(tester);
      await join(tester);
      await tapOn(tester, button('Share'));
      expect(find.textContaining('at most 15 frames per second'), findsOne);
      expect(find.textContaining('at 15 frames per second'), findsOne);
      await tapOn(tester, find.text('Screen 1'));
      await tapOn(tester, find.text('Share Screen 1'));
      expect(calls.shareLimits.maxFrameRate, 15);
      expect(calls.shared, isNotNull);
      expect(calls.sharedKbps, isNotNull);
    });

    _testDesktop('deafen, and unmuting ends that', (tester) async {
      await open(tester);
      await join(tester);
      await tapOn(tester, button('Deafen'));
      expect(calls.state.value.isDeafened, isTrue);
      expect(find.text('Deafened'), findsOneWidget);
      await tapOn(tester, button('Unmute'));
      expect(calls.state.value.isDeafened, isFalse);
      expect(calls.state.value.isMuted, isFalse);
    });

    void showBen({bool isTalking = false, bool isMuted = false}) =>
        calls.state.value = CallState(
          phase: CallPhase.inCall,
          people: [
            FakeCallService.me,
            CallPerson(
              id: 'ben:2',
              name: 'Ben',
              isMe: false,
              isMuted: isMuted,
              isEncrypted: true,
              isTalking: isTalking,
            ),
          ],
        );

    _testDesktop('show who is talking', (tester) async {
      await open(tester);
      await join(tester);
      showBen(isTalking: true);
      await tester.pumpAndSettle();
      expect(find.text('Talking'), findsOneWidget);
      // The media server says so a moment longer than it is true.
      showBen(isTalking: true, isMuted: true);
      await tester.pumpAndSettle();
      expect(find.text('Talking'), findsNothing);
    });

    for (final (size, place) in [(_desktop, CallBar), (_phone, VoiceView)]) {
      testWidgets('show how the connection does at ${size.width}', (
        tester,
      ) async {
        await open(tester, size: size);
        await join(tester);
        calls.connection.value = const CallDetails(
          ping: Duration(milliseconds: 23),
          received: VoiceWay(kbps: 64, lost: 0.031),
        );
        await tester.pumpAndSettle();
        expect(find.byType(CallDetailsButton), findsOneWidget);
        await tapOn(
          tester,
          find.descendant(of: find.byType(place), matching: find.text('23 ms')),
        );
        expect(find.text('Packet loss, receiving'), findsOneWidget);
        expect(find.text('3.1%'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    group('The name of the call', () {
      const long = 'The big room for everyone who plays tonight';

      Future<void> show(
        WidgetTester tester, {
        required Duration ping,
        String channel = 'Workshop',
      }) async {
        await _useRealFont(tester);
        api.serverList = [
          api.serverList.first.withChannels([
            Channel(
              id: 'workshop',
              name: channel,
              kind: ChannelKind.voice,
              permissions: FakeNull9Api.everything,
            ),
          ]),
        ];
        await open(tester);
        await tapOn(tester, find.text(channel));
        showBen();
        calls.connection.value = CallDetails(ping: ping);
        await tester.pumpAndSettle();
        expect(find.text('More'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      RenderParagraph title(WidgetTester tester, String channel) =>
          tester.renderObject(find.text('In $channel'));

      double lines(RenderParagraph text) =>
          text.size.height /
          text.getFullHeightForCaret(const TextPosition(offset: 0));

      for (final ping in const [Duration.zero, Duration(milliseconds: 12345)]) {
        _testDesktop('is whole beside a ping of $ping', (tester) async {
          await show(tester, ping: ping);
          final name = title(tester, 'Workshop');
          expect(lines(name), closeTo(1, 0.1));
          expect(name.didExceedMaxLines, isFalse);
        });
      }

      _testDesktop('is shortened when it is long, and a tip has all of it', (
        tester,
      ) async {
        await show(tester, ping: Duration.zero, channel: long);
        final name = title(tester, long);
        expect(lines(name), closeTo(1, 0.1));
        expect(name.didExceedMaxLines, isTrue);
        expect(name.size.width, greaterThan(100));
        expect(tip('In $long'), findsOneWidget);
      });

      _testDesktop('keeps its room with large text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await show(tester, ping: Duration.zero);
        final name = title(tester, 'Workshop');
        expect(lines(name), closeTo(1, 0.1));
        expect(name.didExceedMaxLines, isFalse);
      });
    });

    _testDesktop('change how loud one person is', (tester) async {
      await open(tester);
      await join(tester);
      showBen();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Options for Someone'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Options for Someone'));
      await tester.drag(find.byType(Slider), const Offset(-1000, 0));
      await tester.pumpAndSettle();
      expect(find.text('0%'), findsOneWidget);
      expect(calls.volumes, {'ben:2': 0});
      expect(settings.choice<num>('volume.ben'), 0);
      await tapOn(tester, find.byTooltip('Back to normal volume'));
      expect(calls.volumes, {'ben:2': 1});
      expect(settings.choice<num>('volume.ben'), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
    });

    _testDesktop('open the menu of a person with a right click', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      showBen();
      await tester.pumpAndSettle();
      final ben = find.text('Listening').last;
      await tester.tap(ben, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsOneWidget);
      expect(
        (tester.getTopLeft(find.text('Volume for you')) - tester.getCenter(ben))
            .distance,
        lessThan(60),
        reason: 'It opens at the pointer',
      );
    });

    _testDesktop('say why one could not be joined', (tester) async {
      await open(tester);
      calls.joinError = const CallException('The microphone is blocked.');
      await join(tester);
      expect(find.text('The microphone is blocked.'), findsOneWidget);
    });

    _testDesktop('say why one ended, whatever is open', (tester) async {
      await open(tester);
      await join(tester);
      await tapOn(tester, find.text('netcode'));
      calls.state.value = const CallState(notice: 'Encryption stopped.');
      await tester.pumpAndSettle();
      expect(find.text('Encryption stopped.'), findsOneWidget);
      await tapOn(tester, button('OK'));
      expect(find.text('Encryption stopped.'), findsNothing);
    });

    _testDesktop('show no lock until they are known to be private', (
      tester,
    ) async {
      await open(tester);
      await join(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [FakeCallService.me],
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsNothing);
    });

    CallPerson someone(String name, {bool isMuted = false}) => CallPerson(
      id: '$name:1',
      name: name,
      isMe: false,
      isMuted: isMuted,
      isEncrypted: false,
    );

    _testDesktop('say when others hear you', (tester) async {
      await open(tester);
      await join(tester);
      expect(find.text('Opens when you speak'), findsOneWidget);
      calls.level.add(0.5);
      await tester.pump();
      expect(find.text('Others hear you'), findsOneWidget);
      expect(find.byIcon(Icons.mic), findsNWidgets(2));
      await tapOn(tester, button('Mute'));
      expect(find.text('You are muted'), findsOneWidget);
    });

    _testDesktop('say that a music channel keeps the noise', (tester) async {
      await open(tester);
      await join(tester);
      final note = find.text('Music, noise removal off');
      expect(note, findsNothing);
      await calls.setSound(const VoiceSound(mode: SoundMode.music));
      await tester.pumpAndSettle();
      expect(note, findsOneWidget);
    });

    _testDesktop('say how to talk with a key', (tester) async {
      await voice.change(const VoiceSettings(mode: VoiceMode.pushToTalk));
      await open(tester);
      await join(tester);
      expect(find.text('Choose a key to talk in the settings'), findsOneWidget);
      await voice.change(voice.settings.withTalkKey(HoldKey.f9));
      await tester.pumpAndSettle();
      expect(find.text('Hold F9 to talk'), findsOneWidget);
      watcher.hold(true);
      await tester.pump();
      expect(find.text('Others hear you'), findsOneWidget);
      watcher.hold(false);
      await tester.pump(VoiceGate.keyTail);
      await tester.pumpAndSettle();
      expect(find.text('Hold F9 to talk'), findsOneWidget);
      watcher.result = const CannotWatch(CannotWatchReason.systemError);
      watcher.lose();
      // The app was made outside the test's own time.
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
      expect(find.textContaining('talk key does not work'), findsOneWidget);
    });

    _testDesktop('tell about an unplugged microphone', (tester) async {
      await voice.change(voice.settings.withMicrophone('m2'));
      await open(tester);
      await join(tester);
      calls.microphoneList = [calls.microphoneList.first];
      await tester.pump(VoiceInput.deviceCheck);
      await tester.pumpAndSettle();
      expect(find.textContaining('Desk microphone'), findsOneWidget);
      await tapOn(tester, button('OK'));
      expect(find.textContaining('Desk microphone'), findsNothing);
    });

    _testDesktop('stay encrypted while someone is muted', (tester) async {
      await open(tester);
      await join(tester);
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [FakeCallService.me, someone('Ben', isMuted: true)],
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsOneWidget);
      expect(find.text('Muted'), findsOneWidget);
      expect(find.textContaining('Blocked'), findsNothing);
    });

    _testDesktop('claim nothing while everyone is muted', (tester) async {
      await open(tester);
      await join(tester);
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [someone('Ben', isMuted: true)],
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsNothing);
      expect(find.text('Ready to encrypt'), findsOneWidget);
    });

    _testDesktop('check what a muted person shares', (tester) async {
      await open(tester);
      await join(tester);
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [FakeCallService.me, someone('Ben', isMuted: true)],
        shares: const [
          CallShare(id: 'x', name: 'Ben', isMine: false, isEncrypted: false),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.text('Checking encryption'), findsOneWidget);
    });

    _testDesktop('show no lock before anyone is in them', (tester) async {
      await open(tester);
      await join(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
      );
      await tester.pumpAndSettle();
      expect(find.text('Encrypted'), findsNothing);
    });
  });

  group('the soundboard', () {
    const names = ['Air horn', 'Ta-da', 'A rather long name for one sound'];

    /// Opens the app with sounds that were added earlier.
    Future<void> openWith(
      WidgetTester tester, {
      Size size = _desktop,
      int count = 3,
    }) async {
      final all = [
        for (var i = 0; i < count; i++)
          BoardSound(
            id: '$i' * 16,
            name: names[i],
            fileName: 'file $i.wav',
            length: Duration(seconds: i + 2),
          ),
      ];
      saveSounds(settings, all);
      for (final sound in all) {
        sounds.saved[sound.id] = sounds.sound;
      }
      await open(tester, size: size);
    }

    Future<void> openBoard(WidgetTester tester) async {
      await tapOn(tester, find.text('Workshop'));
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Soundboard'));
    }

    Finder sound(String name, {bool isPlaying = false}) => find
        .bySemanticsLabel(RegExp('^${isPlaying ? 'Stop' : 'Play'} $name, '));

    _testDesktop('plays a sound into the call and stops it', (tester) async {
      await openWith(tester);
      await openBoard(tester);
      expect(find.textContaining('Everyone in Workshop hears'), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(button('Stop the sound')).enabled,
        isFalse,
      );
      await tester.tap(find.text('Ta-da'));
      await tester.pump();
      expect(calls.playedSound, isNotNull);
      expect(ears.played, hasLength(1));
      calls.soundPosition = const Duration(seconds: 1);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Playing, 1 of 3 seconds'), findsOneWidget);
      expect(sound('Ta-da', isPlaying: true), findsOneWidget);
      await tapOn(tester, find.text('Stop the sound'));
      expect(calls.soundPosition, isNull);
      expect(sound('Ta-da'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Stop the sound'), findsNothing);
    });

    _testDesktop('says why a sound did not play', (tester) async {
      await openWith(tester);
      await openBoard(tester);
      calls.soundError = const CallException('Sounds do not work now.');
      await tapOn(tester, find.text('Ta-da'));
      expect(find.text('Sounds do not work now.'), findsOneWidget);
      expect(sound('Ta-da'), findsOneWidget);
    });

    _testDesktop('is off for someone who may not speak', (tester) async {
      await openWith(tester);
      await openBoard(tester);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
        people: [FakeCallService.me],
        notPrivate: null,
      );
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Ta-da'));
      expect(calls.playedSound, isNull);
      expect(find.textContaining('Everyone in Workshop hears'), findsNothing);
    });

    _testDesktop('is empty at first, and leads to its settings', (
      tester,
    ) async {
      await openWith(tester, count: 0);
      await openBoard(tester);
      expect(find.textContaining('You have no sounds yet'), findsOneWidget);
      await tapOn(tester, find.text('Add or change sounds'));
      sounds.pickNext('Drum roll.mp3');
      await tapOn(tester, find.text('Add a sound'));
      expect(find.text('Drum roll'), findsOneWidget);
      expect(find.text('Drum roll.mp3, 3 seconds'), findsOneWidget);
      sounds
        ..pickNext('Broken.mp3')
        ..failure = const SoundException(SoundProblem.unreadable);
      await tapOn(tester, find.text('Add a sound'));
      expect(
        find.textContaining('Broken.mp3 was not added. It is damaged'),
        findsOneWidget,
      );
    });

    _testDesktop('settings try, name and remove a sound', (tester) async {
      await openWith(tester, count: 1);
      await tapOn(tester, find.byTooltip('You'));
      await tapOn(tester, find.text('Settings'));
      await tapOn(tester, find.text('Soundboard'));
      await tapOn(tester, find.byTooltip('Play Air horn to yourself'));
      expect(ears.played, hasLength(1));
      expect(calls.playedSound, isNull);
      await tapOn(tester, find.byTooltip('Stop Air horn'));
      expect(ears.played.single.isOver, isTrue);
      await tapOn(tester, find.text('Edit'));
      await tester.enterText(find.byType(TextField).last, 'Fog horn');
      await tapOn(tester, find.text('Done'));
      expect(find.text('Fog horn'), findsOneWidget);
      await tapOn(tester, find.text('Edit'));
      await tapOn(tester, find.text('Remove this sound'));
      expect(find.text('Fog horn'), findsNothing);
      expect(sounds.saved, isEmpty);
    });

    _testDesktop('shows who plays a sound, also when it is me', (tester) async {
      await openWith(tester);
      await openBoard(tester);
      await tester.tap(find.text('Ta-da'));
      await tester.pump();
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        people: [
          FakeCallService.me,
          CallPerson(
            id: '$benId:1',
            name: 'Ben',
            isMe: false,
            isMuted: false,
            isEncrypted: true,
            isPlayingSound: true,
          ),
        ],
        notPrivate: null,
      );
      await tester.pump();
      expect(find.text('Playing a sound'), findsWidgets);
      await calls.stopSound();
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('fits on a phone with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openWith(tester, size: _phone);
      await tapOn(tester, find.byTooltip('You'));
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tester.ensureVisible(find.text('Soundboard'));
      await tapOn(tester, find.text('Soundboard'));
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Edit').first);
      await tapOn(tester, find.text('Edit').first);
      expect(tester.takeException(), isNull);
    });
  });

  group('type to talk', () {
    final field = find.widgetWithText(TextField, 'Type what to say');

    Future<void> join(WidgetTester tester, {Size size = _desktop}) async {
      settings
        ..isTestVersion = true
        ..triesLater = true;
      await open(tester, size: size);
      await tapOn(tester, find.text('Workshop'));
    }

    Future<void> openBox(WidgetTester tester) async {
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Type to talk'));
    }

    Future<void> type(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField).last, text);
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump(const Duration(milliseconds: 150));
    }

    _testDesktop('is not there without the switch', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('Workshop'));
      await tapOn(tester, find.text('More'));
      expect(find.text('Soundboard'), findsOneWidget);
      expect(find.text('Type to talk'), findsNothing);
    });

    _testDesktop('reads lines out while muted, one after the other', (
      tester,
    ) async {
      await join(tester);
      await calls.setMuted(true);
      await openBox(tester);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(find.textContaining('Everyone in Workshop hears'), findsOneWidget);
      await type(tester, 'Go left');
      await type(tester, 'Then right');
      expect(calls.sentSound, SentSound.line);
      expect(calls.state.value.isMuted, isTrue);
      expect(find.text('Being read'), findsOneWidget);
      expect(find.text('Go left'), findsOneWidget);
      expect(find.text('Then right'), findsOneWidget);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

      // It goes on without the box, and the call panel says so.
      expect(find.text('Reading, 1 waits'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.text('Being read'), findsNothing);
      expect(find.text('Reading, 1 waits'), findsOneWidget);
      await tester.tap(find.text('Stop'));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Reading'), findsOneWidget);
      expect(speech.spoken, ['Go left', 'Then right']);
      await calls.stopSound();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Reading'), findsNothing);
    });

    _testDesktop('keeps what was typed, and only one box is open', (
      tester,
    ) async {
      await join(tester);
      await openBox(tester);
      await tester.enterText(field, 'Not yet');
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Soundboard'));
      expect(find.text('Add or change sounds'), findsOneWidget);
      expect(find.text('Say it'), findsNothing);
      await openBox(tester);
      expect(find.text('Add or change sounds'), findsNothing);
      expect(find.text('Not yet'), findsOneWidget);
      expect(find.text('7 of 300'), findsOneWidget);
    });

    _testDesktop('does not cut a line that is too long', (tester) async {
      await join(tester);
      await openBox(tester);
      await type(tester, 'a' * 323);
      expect(find.text('323 of 300'), findsOneWidget);
      expect(
        tester.widget<ButtonStyleButton>(button('Say it')).enabled,
        isFalse,
      );
      expect(speech.spoken, isEmpty);
    });

    _testDesktop('closes the field while five lines wait', (tester) async {
      await join(tester);
      await openBox(tester);
      for (var i = 0; i < 6; i++) {
        await type(tester, 'Line $i');
      }
      expect(find.text('Wait until a line is done'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove this line').first);
      await tester.pump();
      expect(find.text('Line 1'), findsNothing);
      expect(field, findsOneWidget);
      await tapOn(tester, find.text('Leave'));
      expect(calls.sentSound, isNull);
    });

    _testDesktop('gives a line back that did not work', (tester) async {
      speech.length = 0;
      await join(tester);
      await openBox(tester);
      await type(tester, 'Привет!');
      expect(find.text("This voice can't read that"), findsOneWidget);
      expect(find.text('Привет!'), findsOneWidget);
      expect(find.text('7 of 300'), findsOneWidget);
    });

    _testDesktop('picks a voice', (tester) async {
      await join(tester);
      await openBox(tester);
      await tapOn(tester, find.text('Automatic'));
      await tapOn(tester, find.text('Hedda (de-DE)'));
      expect(find.text('Hedda'), findsOneWidget);
      await type(tester, 'Links');
      expect(speech.voiceId, 'v2');
      await calls.stopSound();
      await tester.pump(const Duration(milliseconds: 150));
    });

    _testDesktop('says what to do without a voice', (tester) async {
      speech.known = const [];
      await join(tester);
      await openBox(tester);
      expect(find.text('This computer has no voice yet'), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      expect(find.text('Say it'), findsNothing);
    });

    _testDesktop('stops when a moderator mutes the person', (tester) async {
      await join(tester);
      await openBox(tester);
      await type(tester, 'Go left');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        maySpeak: false,
      );
      await tester.pump(const Duration(milliseconds: 150));
      expect(calls.sentSound, isNull);
      expect(find.text('Your line was stopped'), findsOneWidget);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Type to talk'));
      expect(find.text('You may not speak in Workshop'), findsOneWidget);
      expect(tester.widget<TextField>(field).enabled, isFalse);
      await tester.pump(const Duration(seconds: 10));
    });

    _testDesktop('fits with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await join(tester, size: const Size(900, 600));
      await openBox(tester);
      await type(tester, 'Go left ' * 30);
      await type(tester, 'Then right');
      expect(tester.takeException(), isNull);
      await calls.stopSound();
      await tester.pump(const Duration(milliseconds: 150));
      await calls.stopSound();
      await tester.pump(const Duration(milliseconds: 150));
    });
  });

  group('a priority speaker', () {
    void tell({bool ann = false, bool ben = false}) => live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': const <String>[],
      'calls': {
        'workshop': {
          'ann': {'priority': ann},
          benId: {'priority': ben},
          'cleo': {'priority': false},
        },
      },
    });

    void talk({required bool isHeard}) {
      CallPerson someone(String id, String name, {bool isTalking = false}) =>
          CallPerson(
            id: '$id:1',
            name: name,
            isMe: false,
            isMuted: false,
            isEncrypted: true,
            isTalking: isTalking,
          );
      calls.state.value = CallState(
        phase: CallPhase.inCall,
        people: [
          FakeCallService.me,
          someone(benId, 'Ben', isTalking: isHeard),
          someone('cleo', 'Cleo'),
        ],
        notPrivate: null,
        isPriorityHeard: isHeard,
      );
    }

    Future<void> join(WidgetTester tester, {bool mayBeOne = true}) async {
      api.serverList = [
        ServerDetails(
          id: 's1',
          name: 'nullHybrid',
          seq: 100,
          channels: [
            Channel(
              id: 'workshop',
              name: 'Workshop',
              kind: ChannelKind.voice,
              permissions: {
                ...FakeNull9Api.everything,
                if (mayBeOne) 'priority_speaker',
              },
            ),
          ],
        ),
      ];
      await open(tester);
      await tapOn(tester, find.text('Workshop'));
    }

    _testDesktop('is turned on behind "More", and says so', (tester) async {
      await join(tester);
      expect(find.text('You are a priority speaker'), findsNothing);
      await tapOn(tester, find.text('More'));
      expect(find.text('Off'), findsOneWidget);
      await tapOn(tester, find.text('Priority speaker'));
      expect(api.log.last, 'priority workshop true');
      tell(ann: true);
      await tester.pumpAndSettle();
      expect(find.text('You are a priority speaker'), findsOneWidget);
      // Nobody has to explain it to them.
      expect(find.text('Change how much'), findsNothing);
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('On'));
      expect(api.log.last, 'priority workshop false');
      api.failure = ApiException.offline;
      await tapOn(tester, find.text('More'));
      await tapOn(tester, find.text('Priority speaker').last);
      expect(find.text(ApiException.offline.message), findsWidgets);
      api.failure = null;
    });

    _testDesktop('needs the permission', (tester) async {
      await join(tester, mayBeOne: false);
      await tapOn(tester, find.text('More'));
      expect(find.text('Soundboard'), findsOneWidget);
      expect(find.text('Priority speaker'), findsNothing);
    });

    _testDesktop('leaves out "More" when there is nothing in it', (
      tester,
    ) async {
      calls
        ..canPlaySounds = false
        ..canRecord = false;
      await join(tester, mayBeOne: false);
      expect(find.text('More'), findsNothing);
    });

    _testDesktop('shows to everyone, and who is quieter', (tester) async {
      await join(tester);
      tell(ben: true);
      talk(isHeard: false);
      await tester.pumpAndSettle();
      expect(find.text('Priority speaker'), findsOneWidget);
      expect(find.text('Priority'), findsOneWidget);
      expect(find.textContaining('Quieter'), findsNothing);
      talk(isHeard: true);
      await tester.pumpAndSettle();
      expect(find.text('Quieter while Ben talks'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('in Workshop, priority speaker')),
        findsOneWidget,
      );
    });

    _testDesktop('leaves room for the name beside a shared screen', (
      tester,
    ) async {
      await _useRealFont(tester);
      await join(tester);
      live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': const <String>[],
        'calls': {
          'workshop': {
            benId: {
              'priority': true,
              'self_muted': true,
              'sharing_screen': true,
              'watch_groups': ['ben:1'],
            },
          },
        },
      });
      talk(isHeard: false);
      await tester.pumpAndSettle();
      Finder inList(Finder what) =>
          find.descendant(of: find.byType(ChannelList), matching: what);
      expect(tester.getSize(inList(find.text('Ben'))).width, greaterThan(20));
      expect(inList(find.byIcon(Icons.star_outline)), findsOneWidget);
    });

    _testDesktop('is explained once, with the way to change it', (
      tester,
    ) async {
      await join(tester);
      tell(ben: true);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('While Ben talks, the others are quieter for you'),
        findsOneWidget,
      );
      await tapOn(tester, find.text('Change how much'));
      expect(find.textContaining('the others are quieter'), findsNothing);
      await tester.ensureVisible(find.text('Follow priority speakers'));
      expect(calls.othersDuringPriority, closeTo(0.4, 1e-9));
      await tapOn(tester, find.text('Follow priority speakers'));
      expect(calls.othersDuringPriority, 1);
      expect(find.textContaining('Quieter while a priority'), findsNothing);
    });

    testWidgets('fits on a phone with very large text', (tester) async {
      await _useRealFont(tester);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      store.saved = null;
      await open(tester, size: _phone);
      api.serverList = [
        for (final server in api.serverList)
          ServerDetails(
            id: server.id,
            name: server.name,
            seq: server.seq,
            channels: [
              for (final channel in server.channels)
                Channel(
                  id: channel.id,
                  name: channel.name,
                  kind: channel.kind,
                  permissions: {...channel.permissions, 'priority_speaker'},
                ),
            ],
          ),
      ];
      live.event('channels_changed', 101);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Workshop'));
      tell(ann: true, ben: true);
      talk(isHeard: true);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('More'), findsOneWidget);
    });
  });

  group('who is here', () {
    void presence({
      List<String> online = const ['ann', benId, 'gone'],
      bool isBeingRemoved = false,
      bool isEmpty = false,
    }) => live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': online,
      'calls': {
        if (!isEmpty)
          'workshop': {
            benId: {
              'sharing_screen': true,
              'muted': false,
              'being_removed': isBeingRemoved,
            },
            'ann': {
              'sharing_screen': false,
              'muted': true,
              'being_removed': false,
            },
          },
      },
    });

    /// Two people, neither of whom this one is in a call with.
    void others({bool hasNew = false, bool hasBen = true}) => live.push({
      'type': 'presence',
      'server_id': 's1',
      'online': ['ann', benId],
      'calls': {
        'workshop': {
          for (final id in [if (hasNew) 'aaron', if (hasBen) benId, 'ann'])
            id: {
              'sharing_screen': false,
              'muted': false,
              'being_removed': false,
            },
        },
      },
    });

    Finder inList(String name) => find.descendant(
      of: find.byType(ChannelList),
      matching: find.text(name),
    );

    _testDesktop('has the volume of each person behind a right click', (
      tester,
    ) async {
      await open(tester);
      others();
      await tester.pumpAndSettle();
      await tester.tap(inList('Ben'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOneWidget);
      expect(find.text('Open without joining'), findsNothing);
      await tester.drag(find.byType(Slider), const Offset(1000, 0));
      await tester.pumpAndSettle();
      expect(find.text('200%'), findsOneWidget);
      expect(settings.choice<num>('volume.$benId'), 2);
      expect(calls.volumes, isEmpty, reason: 'It waits for a call with them');

      // The menu stays with Ben when someone comes in above.
      others(hasNew: true);
      await tester.pumpAndSettle();
      expect(find.text('200%'), findsOneWidget);
      others(hasBen: false);
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsNothing);
    });

    _testDesktop('has a menu for each person that works with the keyboard', (
      tester,
    ) async {
      await open(tester);
      others();
      await tester.pumpAndSettle();
      await tester.tap(inList('Ben'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('90%'), findsOneWidget);
      expect(settings.choice<num>('volume.$benId'), 0.9);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsNothing);
    });

    _testDesktop('has no volume for this person', (tester) async {
      await open(tester);
      others();
      await tester.pumpAndSettle();
      await tester.tap(inList('Ann'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsNothing);
    });

    testWidgets('has the volume behind a long press on a phone', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await open(tester, size: _phone);
      others();
      await tester.pumpAndSettle();
      await tester.longPress(inList('Ben'));
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOneWidget);
      expect(find.semantics.byLabel('Volume of Ben, for you'), findsOne);
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(380, 830));
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsNothing);
      tester.semantics.customAction(
        find.semantics.byLabel('Ben, in Workshop'),
        const CustomSemanticsAction(label: 'Options for Ben'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Volume for you'), findsOneWidget);
      semantics.dispose();
    });

    _testDesktop('shows under each voice channel', (tester) async {
      await open(tester);
      expect(find.textContaining('Online'), findsNothing);
      presence();
      await tester.pumpAndSettle();
      // Someone who just left the server does not count.
      expect(find.text('Online, 2'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Ben, in Workshop, sharing a screen'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Ann, in Workshop, muted by a moderator'),
        findsOneWidget,
      );
      presence(isEmpty: true);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('in Workshop')), findsNothing);
    });

    void talking(List<String> people) => live.push({
      'type': 'talking',
      'server_id': 's1',
      'channels': {if (people.isNotEmpty) 'workshop': people},
    });

    _testDesktop('shows who is talking, also from outside the call', (
      tester,
    ) async {
      await open(tester);
      presence();
      talking([benId]);
      await tester.pumpAndSettle();
      final ben = find.bySemanticsLabel(
        'Ben, in Workshop, talking, sharing a screen',
      );
      expect(ben, findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Ann, .*talking')), findsNothing);
      final place = tester.getRect(find.text('Ben').first);
      talking([]);
      await tester.pumpAndSettle();
      expect(ben, findsNothing);
      expect(tester.getRect(find.text('Ben').first), place);
    });

    _testDesktop('trusts only this app about their own call', (tester) async {
      await open(tester);
      presence();
      await app.session!.joinCall(
        app.session!.server!.channels.firstWhere((c) => c.id == 'workshop'),
      );
      talking(['ann']);
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [
          CallPerson(
            id: '$benId:1',
            name: 'Ben',
            isMe: false,
            isMuted: false,
            isEncrypted: true,
            isTalking: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('^Ben, .*talking')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Ann, .*talking')), findsNothing);
    });

    _testDesktop('shows who muted or deafened themselves', (tester) async {
      await open(tester);
      void ben(Json closed) => live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', benId],
        'calls': {
          'workshop': {benId: closed},
        },
      });
      Finder sign(String words) => find.descendant(
        of: find.byType(ChannelList),
        matching: find.byWidgetPredicate(
          (it) => it is ClosedSign && it.words == words,
        ),
      );
      ben({});
      await tester.pumpAndSettle();
      expect(find.byType(ClosedSign), findsNothing);
      ben({'self_muted': true});
      await tester.pumpAndSettle();
      expect(sign('Muted'), findsOneWidget);
      expect(sign('Deafened'), findsNothing);
      expect(find.bySemanticsLabel('Ben, in Workshop, muted'), findsOneWidget);
      ben({'self_muted': true, 'deafened': true});
      await tester.pumpAndSettle();
      expect(sign('Muted'), findsOneWidget);
      expect(sign('Deafened'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Ben, in Workshop, muted and deafened'),
        findsOneWidget,
      );
      // A moderator's mute takes the place of their own.
      ben({'self_muted': true, 'muted': true});
      await tester.pumpAndSettle();
      expect(sign('Muted'), findsNothing);
      expect(sign('Muted by a moderator'), findsOneWidget);
    });

    _testDesktop('shows it in the open call too', (tester) async {
      await open(tester);
      live.push({
        'type': 'presence',
        'server_id': 's1',
        'online': ['ann', benId],
        'calls': {
          'workshop': {
            benId: {'self_muted': true, 'deafened': true},
          },
        },
      });
      final session = app.session!;
      await session.joinCall(
        session.server!.channels.firstWhere((c) => c.id == 'workshop'),
      );
      session.showCall();
      calls.state.value = const CallState(
        phase: CallPhase.inCall,
        notPrivate: null,
        people: [
          CallPerson(
            id: '$benId:1',
            name: 'Ben',
            isMe: false,
            isMuted: true,
            isEncrypted: true,
          ),
        ],
      );
      await tester.pumpAndSettle();
      final signs = find.descendant(
        of: find.byType(VoiceView),
        matching: find.byType(ClosedSign),
      );
      expect(signs, findsNWidgets(2));
      expect(find.text('Deafened'), findsOneWidget);
    });

    for (final isModerator in [true, false]) {
      _testDesktop('${isModerator ? 'tells' : 'does not tell'} '
          '${isModerator ? 'moderators' : 'others'} who is not yet removed', (
        tester,
      ) async {
        api.serverList = [
          ServerDetails(
            id: 's1',
            name: 'nullHybrid',
            seq: 100,
            channels: [
              Channel(
                id: 'workshop',
                name: 'Workshop',
                kind: ChannelKind.voice,
                permissions: {'view_channel', if (isModerator) 'move_members'},
              ),
            ],
          ),
        ];
        await open(tester);
        presence(isBeingRemoved: true);
        await tester.pumpAndSettle();
        expect(
          find.text('Ben, not yet removed'),
          isModerator ? findsOneWidget : findsNothing,
        );
      });
    }

    _testDesktop('say nobody is away before the server said who is online', (
      tester,
    ) async {
      await open(tester);
      expect(find.byTooltip('Ben\n@ben'), findsOneWidget);
      expect(find.textContaining('Offline'), findsNothing);
      expect(find.textContaining('Online'), findsNothing);
      presence();
      await tester.pumpAndSettle();
      expect(find.text('Online, 2'), findsOneWidget);
      // The connection came back, and the server has not said it again.
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(find.byTooltip('Ben\n@ben'), findsOneWidget);
      expect(find.textContaining('Online'), findsNothing);
    });

    _testDesktop('is listed, and kept up to date', (tester) async {
      await open(tester);
      presence();
      await tester.pumpAndSettle();
      expect(find.text('Online, 2'), findsOneWidget);
      expect(find.textContaining('Offline'), findsNothing);
      presence(online: ['ann']);
      await tester.pumpAndSettle();
      expect(find.text('Online, 1'), findsOneWidget);
      expect(find.text('Offline, 1'), findsOneWidget);
      // After a lost connection, nobody counts until the server says so.
      live.drop();
      await tester.pump(const Duration(seconds: 2));
      live.ready();
      await tester.pumpAndSettle();
      expect(find.textContaining('Online'), findsNothing);
      expect(find.bySemanticsLabel(RegExp('in Workshop')), findsNothing);
    });

    testWidgets('fits on a phone with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: _phone);
      presence(isBeingRemoved: true);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('People'));
      expect(find.text('Online, 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('on a phone', () {
    testWidgets('goes from the list to a channel and back', (tester) async {
      final root = api.post('netcode', 'root');
      api.post('netcode', 'a reply', root: root.id);
      await open(tester, size: _phone);
      expect(message('root'), findsNothing);
      await tapOn(tester, find.text('netcode'));
      await tapOn(tester, find.textContaining('1 reply', findRichText: true));
      expect(find.text('in netcode'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(message('root'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Back'));
      expect(find.text('releases'), findsOneWidget);
    });

    testWidgets('does not mark a channel read behind the list', (tester) async {
      final posted = api.post('netcode', 'hello');
      await open(tester, size: _phone);
      expect(api.log, isNot(contains('read netcode ${posted.seq}')));
      await tapOn(tester, find.text('netcode'));
      expect(api.log, contains('read netcode ${posted.seq}'));
    });

    testWidgets('holds every call control, with very large text', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: _phone);
      await app.session!.joinCall(
        app.session!.server!.channels.firstWhere((c) => c.id == 'workshop'),
      );
      await tester.pumpAndSettle();
      for (final text in ['Mute', 'Deafen', 'Leave']) {
        expect(button(text).hitTestable(), findsOneWidget, reason: text);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      api.post('netcode', 'hello there, this is a longer message');
      await open(tester, size: _phone);
      await tapOn(tester, find.text('netcode'));
      expect(tester.takeException(), isNull);
    });
  });

  group('finding things', () {
    Future<void> search(WidgetTester tester, String words) async {
      await tapOn(tester, find.byTooltip('Search'));
      await tester.enterText(field('Words to find'), words);
      await tapOn(tester, button('Search'));
    }

    for (final size in [_desktop, _phone]) {
      _testDesktop('opens an old message among its neighbours at $size', (
        tester,
      ) async {
        for (var n = 1; n <= 200; n++) {
          api.post('netcode', n == 40 ? 'the needle' : 'message $n');
        }
        final newest = api.posted.last;
        await open(tester, size: size);
        api.log.clear();
        await search(tester, 'needle');
        expect(find.text('1 message for needle'), findsOneWidget);
        await tapOn(tester, message('the needle'));
        expect(message('the needle'), findsOneWidget);
        expect(message('message 39'), findsOneWidget);
        expect(message('message 41'), findsOneWidget);
        expect(message('message 200'), findsNothing);
        expect(api.log, isNot(contains('read netcode ${newest.seq}')));
        final before = tester.getTopLeft(message('message 39')).dy;
        await tester.drag(_messages, const Offset(0, -100));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(message('message 39')).dy, lessThan(before));
        for (var n = 0; n < 60; n++) {
          await tester.drag(_messages, const Offset(0, -400));
          await tester.pump();
          await tester.pump();
        }
        expect(message('message 200'), findsOneWidget);
        // The desktop showed the newest message before.
        expect(api.log.contains('read netcode ${newest.seq}'), size == _phone);
      });
    }

    _testDesktop('goes back to the newest, also to write', (tester) async {
      for (var n = 1; n <= 200; n++) {
        api.post('netcode', n == 40 ? 'the needle' : 'message $n');
      }
      await open(tester);
      await search(tester, 'needle');
      await tapOn(tester, message('the needle'));
      await tapOn(tester, button('To the newest'));
      expect(message('message 200'), findsOneWidget);
      expect(find.text('To the newest'), findsNothing);
      await search(tester, 'needle');
      await tapOn(tester, message('the needle'));
      await tester.enterText(find.byType(TextField), 'found it');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(message('found it'), findsOneWidget);
      expect(message('message 200'), findsOneWidget);
    });

    _testDesktop('opens a reply in its thread', (tester) async {
      final root = api.post('netcode', 'root');
      api.post('netcode', 'the needle', root: root.id);
      await open(tester);
      await search(tester, 'needle');
      await tapOn(tester, message('the needle'));
      expect(find.text('Thread'), findsOneWidget);
      expect(message('the needle'), findsOneWidget);
    });

    _testDesktop('says when nothing is found or it fails', (tester) async {
      await open(tester);
      await search(tester, 'needle');
      expect(find.text('Nothing found for needle.'), findsOneWidget);
      api.failure = ApiException.offline;
      await tapOn(tester, button('Search'));
      expect(find.text(ApiException.offline.message), findsOneWidget);
      api.failure = null;
      api.post('netcode', 'needle');
      await tapOn(tester, button('Try again'));
      expect(find.text('1 message for needle'), findsOneWidget);
    });

    _testDesktop('says which picture a search found by its words', (
      tester,
    ) async {
      const shot = SharedFile(
        id: 'f1',
        name: 'shot.png',
        size: 1200,
        hasWords: true,
      );
      final sent = api.post('netcode', 'Look', files: [shot]);
      settings
        ..isTestVersion = true
        ..triesLater = true;
      api.words['f1'] = 'Error 1204';
      await open(tester);
      await search(tester, '1204');
      expect(message('Look'), findsOneWidget);
      expect(find.text('Found in a picture'), findsOneWidget);
      // The same picture, found by what the message says.
      await search(tester, 'Look');
      expect(sent.body, 'Look');
      expect(find.text('Found in a picture'), findsNothing);
      await search(tester, '1205');
      expect(
        find.text('Pictures are found only by words that a device could read.'),
        findsOneWidget,
      );
    });

    _testDesktop('shows files in search and in followed threads', (
      tester,
    ) async {
      const file = SharedFile(id: 'f1', name: 'notes.pdf', size: 1200);
      final root = api.post('releases', 'needle', files: [file]);
      api
        ..post('releases', 'reply', root: root.id)
        ..followed.add(root.id);
      await open(tester);
      await search(tester, 'needle');
      expect(find.text('notes.pdf'), findsOneWidget);
      await tapOn(tester, find.text('Threads'));
      expect(find.text('notes.pdf'), findsOneWidget);
      expect(find.byTooltip('Stop following'), findsOneWidget);
    });

    _testDesktop(
      'lets a screen reader reach every button in a followed thread',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final root = api.post('netcode', 'root');
        api
          ..post('netcode', 'reply', root: root.id)
          ..followed.add(root.id);
        await open(tester);
        await tapOn(tester, find.text('Threads'));
        expect(
          find.semantics.byPredicate(
            (node) =>
                !node.isMergedIntoParent &&
                node.tooltip == 'Stop following' &&
                !node.label.contains('root') &&
                node.getSemanticsData().hasAction(SemanticsAction.tap),
          ),
          findsOne,
        );
        tester.semantics.tap(find.semantics.byLabel(RegExp('root')));
        await tester.pumpAndSettle();
        expect(find.text('in netcode'), findsOneWidget);
        semantics.dispose();
      },
    );

    _testDesktop('copies several messages with line breaks', (tester) async {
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
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      api
        ..post('netcode', 'first')
        ..post('netcode', '- **one**\n- two')
        ..post('netcode', 'last');
      await open(tester);
      final mouse = await tester.startGesture(
        tester.getTopLeft(message('first')) + const Offset(1, 5),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.moveTo(tester.getCenter(message('last')));
      await tester.pump();
      await mouse.moveTo(
        tester.getBottomRight(message('last')) - const Offset(1, 5),
      );
      await tester.pump();
      await mouse.up();
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
      await tester.pumpAndSettle();
      expect(copied, 'first\n- **one**\n- two\nlast');
    });

    _testDesktop('stay unread while a stream window has the keyboard', (
      tester,
    ) async {
      final system = FakeWindows(tester);
      await open(tester, streamWindows: StreamWindows(system));
      bool isInView() => app.session!.inView.isNotEmpty;
      expect(isInView(), isTrue);
      system.focus(101, true);
      await tester.pumpAndSettle();
      expect(isInView(), isFalse);
      system.focus(101, false);
      await tester.pumpAndSettle();
      expect(isInView(), isTrue);
    });

    _testDesktop('lists followed threads and opens one', (tester) async {
      final root = api.post('netcode', 'root');
      api.post('netcode', 'psst <@ann>', root: root.id);
      api.followed.add(root.id);
      await open(tester);
      await tapOn(tester, find.text('releases'));
      await tapOn(tester, find.text('Threads'));
      expect(
        find.textContaining('1 mention, 1 unread', findRichText: true),
        findsOneWidget,
      );
      await tapOn(tester, message('root'));
      expect(find.text('in netcode'), findsOneWidget);
      await tapOn(tester, find.text('Threads'));
      await tapOn(tester, find.byTooltip('Stop following'));
      expect(api.log, contains('follow ${root.id} false'));
      expect(find.textContaining('You follow a thread once'), findsOneWidget);
    });

    _testDesktop('makes a channel only where that is allowed', (tester) async {
      await open(tester);
      expect(find.text('Make a channel'), findsNothing);
      final old = api.serverList.single;
      api.serverList = [
        ServerDetails(
          id: old.id,
          name: old.name,
          seq: 105,
          channels: old.channels,
          permissions: const {'manage_channels'},
        ),
      ];
      live.event('access_changed', 105);
      await tester.pumpAndSettle();
      await tapOn(tester, find.text('Make a channel'));
      expect(find.textContaining('cannot change between'), findsOneWidget);
      await tapOn(tester, button('Make channel'));
      expect(find.text('Give the channel a name.'), findsOneWidget);
      await tapOn(tester, find.text('Messages and threads'));
      await tester.enterText(field('Channel name'), 'off-topic');
      await tapOn(tester, button('Make channel'));
      expect(api.log, contains('create off-topic text'));
      expect(find.text('off-topic'), findsNWidgets(2));
    });

    group('makes a channel', () {
      const staff = Group(
        id: 'staff',
        name: 'Staff',
        permissions: {'manage_channels'},
      );
      void serve({
        Set<String> permissions = const {},
        List<Channel>? channels,
      }) {
        final old = api.serverList.first;
        api.serverList = [
          ServerDetails(
            id: old.id,
            name: old.name,
            seq: old.seq,
            channels: channels ?? old.channels,
            permissions: permissions,
            groups: const [
              staff,
              Group(id: 'open', name: 'Open', permissions: {'view_channel'}),
            ],
          ),
        ];
      }

      Future<void> name(WidgetTester tester, String name) async {
        await tester.enterText(field('Channel name'), name);
        await tapOn(tester, button('Make channel'));
      }

      _testDesktop('of the kind beside whose heading they press', (
        tester,
      ) async {
        serve(permissions: {'manage_channels'}, channels: const []);
        await open(tester);
        await tapOn(tester, find.byTooltip('Make a text channel'));
        await name(tester, 'plans');
        expect(api.log, contains('create plans text'));
        await tapOn(tester, find.byTooltip('Make a voice channel'));
        await name(tester, 'raids');
        expect(api.log, contains('create raids voice'));
        // Made, not joined.
        expect(api.log.where((line) => line.startsWith('call')), isEmpty);
      });

      _testDesktop('in the group that they may manage, and nowhere else', (
        tester,
      ) async {
        serve();
        await open(tester);
        expect(find.byTooltip('Make a voice channel'), findsNothing);
        expect(find.byTooltip('Make a channel in Open'), findsNothing);
        await tapOn(tester, find.byTooltip('Make a channel in Staff'));
        await name(tester, 'desk');
        expect(api.permissions.madeWith!.$1, 'staff');

        await tester.tap(find.text('Staff'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Make a text channel in Staff'));
        await name(tester, 'notes');
        expect(api.log, contains('create notes text'));
        expect(api.permissions.madeWith!.$1, 'staff');

        await tester.tap(find.text('netcode').first, buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.textContaining('Make a text channel'), findsNothing);
      });

      _testDesktop('with a right click anywhere in the list', (tester) async {
        serve(permissions: {'manage_channels'});
        await open(tester);
        Future<void> rightClick(Offset where) async {
          await tester.tapAt(where, buttons: kSecondaryButton);
          await tester.pumpAndSettle();
        }

        await rightClick(tester.getCenter(find.text('releases')));
        expect(find.text('Make a text channel'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await rightClick(tester.getCenter(find.text('Workshop')));
        expect(find.text('Open without joining'), findsOneWidget);
        expect(find.text('Make a voice channel'), findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        await rightClick(const Offset(150, 850));
        await tapOn(tester, find.text('Make a voice channel'));
        await name(tester, 'raids');
        expect(api.log, contains('create raids voice'));
      });

      testWidgets('with a long press on a phone', (tester) async {
        serve(permissions: {'manage_channels'});
        await open(tester, size: _phone);
        await tester.longPress(find.text('Text'));
        await tester.pumpAndSettle();
        await tapOn(tester, find.text('Make a text channel'));
        await name(tester, 'plans');
        expect(api.log, contains('create plans text'));
      });
    });

    for (final size in [_desktop, _phone]) {
      testWidgets('has readable text and named buttons at $size', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final root = api.post('netcode', 'root needle');
        api.post('netcode', 'psst <@ann>', root: root.id);
        api.followed.add(root.id);
        await open(tester, size: size);
        await tapOn(tester, find.text('Threads'));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        if (size == _phone) await tapOn(tester, find.byTooltip('Back'));
        await search(tester, 'needle');
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      });
    }
  });

  group('checking for updates', () {
    void askAgain() => updates.isOn = null;

    for (final (how, isSignedIn) in [('in', true), ('out', false)]) {
      testWidgets('is asked once, signed $how', (tester) async {
        askAgain();
        await open(tester, isSignedIn: isSignedIn);
        expect(find.text('Check for new versions?'), findsOneWidget);
        expect(releases.checks, 0);
        await tapOn(tester, button('Don’t check'));
        expect(find.text('Check for new versions?'), findsNothing);
        expect(updates.isOn, isFalse);
        expect(releases.checks, 0);
      });
    }

    testWidgets('is not asked where F-Droid updates the app', (tester) async {
      updates = UpdateChecks(
        settings,
        source: releases,
        packageManager: 'F-Droid',
      );
      await open(tester);
      expect(find.text('Check for new versions?'), findsNothing);
      expect(releases.checks, 0);
    });

    testWidgets('counts closing the question as no', (tester) async {
      askAgain();
      await open(tester);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('Check for new versions?'), findsNothing);
      expect(updates.isOn, isFalse);
      expect(releases.checks, 0);
    });

    for (final size in [_desktop, _phone]) {
      testWidgets('tells about a new version at ${size.width}', (tester) async {
        askAgain();
        releases.versions = ['9999.0.0'];
        await open(tester, size: size);
        await tapOn(tester, button('Check'));
        expect(releases.checks, 1);
        expect(find.text('Null9 9999.0.0 is out.'), findsOneWidget);
        await tapOn(tester, button('See'));
        // The page names it too, with its notes, without another check.
        expect(find.text('Null9 9999.0.0 is out'), findsOneWidget);
        expect(find.text('Null9 9999.0.0 is out.'), findsNothing);
        expect(releases.checks, 1);
        // On a phone the notes of this version are further down.
        await tester.scrollUntilVisible(
          find.text('Patch notes'),
          200,
          scrollable: find
              .ancestor(
                of: find.text('Null9 9999.0.0 is out'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      });
    }

    testWidgets('can be turned off in the settings', (tester) async {
      updates.isOn = true;
      await open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Updates'));
      await tapOn(tester, find.text('Check when Null9 starts'));
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      expect(updates.isOn, isFalse);
    });

    testWidgets('fits a phone with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      askAgain();
      releases.versions = ['9999.0.0'];
      await open(tester, size: _phone);
      await tapOn(tester, button('Check'));
      expect(find.text('Null9 9999.0.0 is out.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('notifications', () {
    Future<void> mention(WidgetTester tester) async {
      final message = api.post('releases', 'New build, <@ann>');
      live.push({
        'type': 'event',
        'server_id': 's1',
        'seq': message.seq,
        'kind': 'message_created',
        'message': messageJson(message, createdAt: DateTime.now()),
      });
      await tester.pumpAndSettle();
    }

    _testDesktop('a click opens the message, whatever is open', (tester) async {
      await open(tester);
      await mention(tester);
      expect(notices.visible.values.single.body, 'New build, @Ann');
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.byTooltip('Add a server'));
      notices.click(notices.visible.keys.single);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.text('Colors'), findsNothing);
      expect(app.session!.channel!.id, 'releases');
      expect(message('New build, <@ann>'), findsOneWidget);
      expect(notices.visible, isEmpty);
    });

    _testDesktop('are set for a server and for a channel', (tester) async {
      await open(tester);
      await tapOn(
        tester,
        find.byTooltip('Notifications: Same as the server (Mentions only)'),
      );
      await tapOn(tester, find.text('All messages'));
      expect(api.log, contains('notify netcode all'));
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapOn(tester, find.text('Notifications'));
      await tapOn(tester, find.text('Mentions only'));
      await tapOn(tester, find.text('Nothing'));
      expect(api.log, contains('notify s1 nothing'));
    });
  });

  group('typing', () {
    Finder writing([String hint = 'Message netcode']) => find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == hint,
      ),
      matching: find.byType(EditableText),
    );
    List<Json> told() => [
      for (final message in live.socket.sent.cast<Json>())
        if (message['type'] == 'typing') message,
    ];
    void push(String userId, {bool isTyping = true, String? rootId}) =>
        live.push({
          'type': 'typing',
          'channel_id': 'netcode',
          'root_id': ?rootId,
          'user_id': userId,
          'typing': isTyping,
        });

    testWidgets('shows others by name, and moves nothing', (tester) async {
      await open(tester);
      final before = tester.getRect(writing());
      push(benId);
      await tester.pumpAndSettle();
      expect(find.text('Ben is typing'), findsOneWidget);
      expect(tester.getRect(writing()), before);
      push(benId, isTyping: false);
      await tester.pumpAndSettle();
      expect(find.textContaining('typing'), findsNothing);
    });

    testWidgets('ends when the message arrives', (tester) async {
      await open(tester);
      push(benId);
      await tester.pumpAndSettle();
      live.event('message_created', 101, message: api.post('netcode', 'Hello'));
      await tester.pumpAndSettle();
      expect(find.textContaining('typing'), findsNothing);
    });

    testWidgets('tells others while writing, until it is sent', (tester) async {
      await open(tester);
      await tester.enterText(writing(), 'Hel');
      await tester.enterText(writing(), 'Hello');
      expect(told(), [
        {'type': 'typing', 'channel_id': 'netcode', 'typing': true},
      ]);
      await tapOn(tester, find.byTooltip('Send'));
      expect(told(), hasLength(2));
      expect(told().last['typing'], isFalse);
    });

    testWidgets('ends when another channel opens', (tester) async {
      await open(tester);
      await tester.enterText(writing(), 'Hello');
      await tapOn(tester, find.text('releases'));
      expect(told().last, {
        'type': 'typing',
        'channel_id': 'netcode',
        'typing': false,
      });
      // The draft that waits there is not typing.
      await tapOn(tester, find.text('netcode'));
      expect(told(), hasLength(2));
    });

    testWidgets('a device can keep its own settings', (tester) async {
      await open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      final same = find.text('Use the same settings on all your devices');
      await tester.scrollUntilVisible(
        same,
        200,
        scrollable: find
            .descendant(
              of: find.byType(AccountPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      expect(settings.sharesSettings, isTrue);
      await tapOn(tester, same);
      expect(settings.sharesSettings, isFalse);
    });

    testWidgets('can be kept to oneself', (tester) async {
      await open(tester);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      final shared = find.text('Show others when you are typing');
      await tester.scrollUntilVisible(
        shared,
        200,
        scrollable: find
            .descendant(
              of: find.byType(AccountPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tapOn(tester, shared);
      expect(settings.sharesTyping, isFalse);
      await tapOn(tester, find.text('nullHybrid'));
      await tester.enterText(writing(), 'Hello');
      expect(told(), isEmpty);
    });

    test('names a few people and counts the rest', () {
      expect(typingText(['Ann', 'Ben']), 'Ann and Ben are typing');
      expect(typingText(['A', 'B', 'C']), 'A, B and C are typing');
      expect(
        typingText(['A', 'B', 'C', 'D']),
        'A, B, C and 1 other are typing',
      );
      expect(
        typingText(['A', 'B', 'C', 'D', 'E']),
        'A, B, C and 2 others are typing',
      );
    });
  });

  /// For screens where something always moves.
  Future<void> pumpSome(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('two-factor sign-in', () {
    late List<String> copied;

    setUp(() => copied = []);

    Future<void> openPage(WidgetTester tester, {Size size = _desktop}) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      await open(tester, size: size);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      if (size == _phone) await tapOn(tester, find.text('Account'));
      // The page makes only what is near the screen.
      await tester.scrollUntilVisible(
        find.text('Two-factor sign-in (2FA)'),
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

    Future<void> press(WidgetTester tester, String label) async {
      await tester.ensureVisible(button(label));
      await tester.pumpAndSettle();
      await tapOn(tester, button(label));
    }

    Future<void> enterPassword(WidgetTester tester) async {
      await openPage(tester);
      await press(tester, 'Turn on two-factor sign-in');
      await tester.enterText(field('Password'), 'long enough');
      await press(tester, 'Continue');
    }

    Future<void> enterCode(WidgetTester tester, String code) async {
      await tester.enterText(
        field('The 6 digits that the app shows now'),
        code,
      );
      await press(tester, 'Turn on');
    }

    for (final size in [_desktop, _phone]) {
      testWidgets('is turned on with a code, at $size', (tester) async {
        await openPage(tester, size: size);
        await press(tester, 'Turn on two-factor sign-in');
        await tester.enterText(field('Password'), 'long enough');
        await press(tester, 'Continue');

        expect(find.byType(QrPicture), findsOneWidget);
        await press(tester, 'Copy key');
        expect(copied, ['ABCD EFGH IJKL MNOP QRST UVWX YZ23 4567']);
        await enterCode(tester, '000000');
        expect(find.textContaining('That code is not right'), findsOneWidget);
        await enterCode(tester, FakeNull9Api.rightCode);
        expect(
          api.log.last,
          'confirm two-factor with 123456, others out: false',
        );

        // Nothing but the button closes the codes.
        expect(find.byType(QrPicture), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.binding.handlePopRoute();
        await tester.tapAt(const Offset(2, 2));
        await tester.pumpAndSettle();
        await press(tester, 'Copy codes');
        expect(copied.last, FakeNull9Api.recoveryCodeList.join('\n'));
        await press(tester, 'I saved them');
        expect(find.text('You have 8 recovery codes left.'), findsOneWidget);
      });
    }

    testWidgets('can sign out the other devices', (tester) async {
      await enterPassword(tester);
      await tester.ensureVisible(find.text('Sign out my other devices'));
      await tapOn(tester, find.text('Sign out my other devices'));
      await enterCode(tester, FakeNull9Api.rightCode);
      expect(api.log.last, endsWith('others out: true'));
    });

    testWidgets('stays off when it is cancelled', (tester) async {
      await enterPassword(tester);
      await press(tester, 'Cancel');
      expect(api.twoFactorOn, isFalse);
      expect(button('Turn on two-factor sign-in'), findsOneWidget);
    });

    testWidgets('says that it may be on when the answer is lost', (
      tester,
    ) async {
      await enterPassword(tester);
      api.twoFactorFailure = ApiException.offline;
      await enterCode(tester, FakeNull9Api.rightCode);
      expect(find.textContaining('It may be on already'), findsOneWidget);
      api
        ..twoFactorFailure = null
        ..twoFactorOn = true;
      await press(tester, 'Cancel');
      expect(button('New recovery codes'), findsOneWidget);
    });

    testWidgets('warns when few recovery codes are left, and makes new ones', (
      tester,
    ) async {
      api
        ..twoFactorOn = true
        ..recoveryCodesLeft = 1;
      await openPage(tester);
      expect(find.textContaining('You have 1 recovery code'), findsOneWidget);
      await press(tester, 'New recovery codes');
      await tester.enterText(field('Password'), 'long enough');
      await tester.enterText(
        field('Code from your authenticator app'),
        FakeNull9Api.rightCode,
      );
      await press(tester, 'Make new codes');
      expect(
        find.text(FakeNull9Api.recoveryCodeList.join('\n')),
        findsOneWidget,
      );
      await press(tester, 'I saved them');
      expect(find.text('You have 8 recovery codes left.'), findsOneWidget);
    });

    testWidgets('is turned off with the password and a code', (tester) async {
      api.twoFactorOn = true;
      await openPage(tester);
      await press(tester, 'Turn off two-factor sign-in');
      await tester.enterText(field('Password'), 'long enough');
      final code = field('Code from your authenticator app');
      await tester.enterText(code, '000000');
      await press(tester, 'Turn off');
      expect(find.textContaining('That code is not right'), findsOneWidget);
      await tester.enterText(code, FakeNull9Api.rightCode);
      await press(tester, 'Turn off');
      expect(find.byType(AlertDialog), findsNothing);
      expect(button('Turn on two-factor sign-in'), findsOneWidget);
    });

    testWidgets('is not offered by an old server', (tester) async {
      api.twoFactorFailure = const ApiException(
        ApiProblem.notFound,
        'Not found.',
      );
      await openPage(tester);
      expect(find.textContaining('too old for it'), findsOneWidget);
      expect(button('Turn on two-factor sign-in'), findsNothing);
    });

    Future<void> signIn(WidgetTester tester) async {
      api.twoFactorOn = true;
      await open(tester, isSignedIn: false);
      await tester.enterText(field('Server address'), 'voice.example.org');
      await tester.enterText(field('Username'), 'Ann');
      await tester.enterText(field('Password'), 'long enough');
      await press(tester, 'Join server');
    }

    testWidgets('asks for a code after the password', (tester) async {
      await signIn(tester);
      expect(find.text('Enter your code'), findsOneWidget);
      // Asking is not a problem.
      expect(find.byType(Problem), findsNothing);
      expect(find.textContaining('ann on voice.example.org'), findsOneWidget);
      final code = field('Code from your authenticator app');
      await tester.enterText(code, '000000');
      await press(tester, 'Sign in');
      expect(find.textContaining('That code is not right'), findsOneWidget);
      expect(store.saved, isNull);
      await tester.enterText(code, FakeNull9Api.rightCode);
      await press(tester, 'Sign in');
      expect(find.text('nullHybrid'), findsOneWidget);
      expect(store.saved, isNotNull);
    });

    testWidgets('leads back from the code to the password', (tester) async {
      await signIn(tester);
      await press(tester, 'Back');
      expect(field('Password'), findsOneWidget);

      // As when the password was changed on another device.
      await press(tester, 'Join server');
      api.twoFactorFailure = const ApiException(
        ApiProblem.signedOut,
        'Wrong username or password.',
      );
      await press(tester, 'Sign in');
      expect(field('Password'), findsOneWidget);
      expect(find.text('Wrong username or password.'), findsOneWidget);
    });

    testWidgets('says what to do after too many codes', (tester) async {
      await signIn(tester);
      api.twoFactorFailure = const ApiException(ApiProblem.tooFast, 'Wait.');
      await press(tester, 'Sign in');
      expect(find.textContaining('use a recovery code'), findsOneWidget);
    });

    SecurityKey ownKey(String id, String name) =>
        SecurityKey(id: id, name: name, addedAt: DateTime(2026, 12, 29));

    /// The dialog moves for as long as it waits, so nothing settles.
    Future<void> pressAndWait(WidgetTester tester, String label) async {
      await tester.ensureVisible(button(label));
      await tester.tap(button(label));
      await pumpSome(tester);
    }

    Future<void> startSigningIn(WidgetTester tester) async {
      await open(tester, isSignedIn: false);
      await tester.enterText(field('Server address'), 'voice.example.org');
      await tester.enterText(field('Username'), 'Ann');
      await tester.enterText(field('Password'), 'long enough');
      await pressAndWait(tester, 'Join server');
    }

    group('with security keys', () {
      late FakeKeyReader reader;

      setUp(() {
        final before = KeyReader.here;
        KeyReader.here = reader = FakeKeyReader();
        addTearDown(() => KeyReader.here = before);
        api.knowsKeys = true;
      });

      Future<void> touch(WidgetTester tester) async {
        reader.touch();
        await tester.pumpAndSettle();
      }

      testWidgets('is turned on with a key', (tester) async {
        await openPage(tester);
        await press(tester, 'Add a security key');
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(field('Name for this key'), ' Blue ');
        await pressAndWait(tester, 'Continue');
        expect(find.textContaining('key that you want to add'), findsOneWidget);
        expect(reader.asked.single.$1.rpId, 'voice.example.org');
        await touch(tester);
        expect(api.log.last, 'add the key Blue, others out: false');
        expect(
          find.text(FakeNull9Api.recoveryCodeList.join('\n')),
          findsOneWidget,
        );
        await press(tester, 'I saved them');
        expect(find.text('Blue'), findsOneWidget);
        expect(find.textContaining('only one security key'), findsOneWidget);
      });

      testWidgets('never leaves the person waiting for a key that crashed', (
        tester,
      ) async {
        await openPage(tester);
        await press(tester, 'Add a security key');
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(field('Name for this key'), 'Blue');
        await pressAndWait(tester, 'Continue');
        reader.crash();
        await tester.pumpAndSettle();
        expect(find.textContaining('did not answer'), findsOneWidget);
        await pressAndWait(tester, 'Try again');
        expect(reader.isWaiting, isTrue);
        await touch(tester);
        expect(api.log.last, 'add the key Blue, others out: false');
      });

      testWidgets('asks for the PIN until it is right', (tester) async {
        api.securityKeys.add(ownKey('k1', 'Blue'));
        await openPage(tester);
        await press(tester, 'New recovery codes');
        await tester.enterText(field('Password'), 'long enough');
        await pressAndWait(tester, 'Make new codes');
        reader.fail(KeyProblem.pinNeeded);
        await tester.pumpAndSettle();
        final pin = field('PIN of the security key');
        await tester.enterText(pin, '1111');
        // Two dialogs are open, so the last one is meant.
        await tester.tap(button('Continue').last);
        await pumpSome(tester);
        reader.fail(KeyProblem.pinWrong, triesLeft: 7);
        await tester.pumpAndSettle();
        expect(find.textContaining('After 7 more'), findsOneWidget);
        await tester.enterText(pin, '2222');
        await tester.tap(button('Continue').last);
        await pumpSome(tester);
        await touch(tester);
        expect(reader.asked.map((one) => one.$2), [null, '1111', '2222']);
        expect(
          find.text(FakeNull9Api.recoveryCodeList.join('\n')),
          findsOneWidget,
        );
      });

      testWidgets('takes a code instead of the key', (tester) async {
        api
          ..twoFactorOn = true
          ..securityKeys.add(ownKey('k1', 'Blue'));
        await openPage(tester);
        await tapOn(tester, find.byTooltip('Remove Blue'));
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(
          field('Code from your authenticator app'),
          FakeNull9Api.rightCode,
        );
        await press(tester, 'Remove');
        expect(reader.asked, isEmpty);
        expect(api.securityKeys, isEmpty);
        expect(button('Add a security key'), findsOneWidget);
      });

      testWidgets('leaves the keys when the app is removed', (tester) async {
        api
          ..twoFactorOn = true
          ..securityKeys.addAll([ownKey('k1', 'Blue'), ownKey('k2', 'Red')]);
        await openPage(tester);
        expect(find.textContaining('You have a spare'), findsOneWidget);
        await press(tester, 'Remove the authenticator app');
        await tester.enterText(field('Password'), 'long enough');
        await pressAndWait(tester, 'Remove');
        await touch(tester);
        expect(api.twoFactorOn, isFalse);
        expect(find.text('Red'), findsOneWidget);
        expect(button('Add an authenticator app'), findsOneWidget);
      });

      testWidgets('adds an app without new recovery codes', (tester) async {
        api.securityKeys.add(ownKey('k1', 'Blue'));
        await openPage(tester);
        await press(tester, 'Add an authenticator app');
        await tester.enterText(field('Password'), 'long enough');
        await pressAndWait(tester, 'Continue');
        await touch(tester);
        await tester.enterText(
          field('The 6 digits that the app shows now'),
          FakeNull9Api.rightCode,
        );
        await press(tester, 'Add');
        expect(find.byType(AlertDialog), findsNothing);
        expect(api.twoFactorOn, isTrue);
      });

      testWidgets('does not touch the key for another server', (tester) async {
        api
          ..securityKeys.add(ownKey('k1', 'Blue'))
          ..keyName = 'other.example.org';
        await openPage(tester);
        await press(tester, 'Turn off two-factor sign-in');
        await tester.enterText(field('Password'), 'long enough');
        await press(tester, 'Turn off');
        expect(reader.asked, isEmpty);
        expect(find.textContaining('another address'), findsOneWidget);
        expect(api.securityKeys, isNotEmpty);
      });

      testWidgets('signs in with a key', (tester) async {
        api.securityKeys.add(ownKey('k1', 'Blue'));
        await startSigningIn(tester);
        // It is the only second step, so there is nothing to choose.
        expect(reader.isWaiting, isTrue);
        await touch(tester);
        expect(find.text('nullHybrid'), findsOneWidget);
        expect(store.saved, isNotNull);
      });

      testWidgets('asks for a key again after it was cancelled', (
        tester,
      ) async {
        api.securityKeys.add(ownKey('k1', 'Blue'));
        await startSigningIn(tester);
        await pressAndWait(tester, 'Cancel');
        expect(find.byType(Problem), findsNothing);
        expect(field('Recovery code'), findsOneWidget);
        await pressAndWait(tester, 'Use my security key');
        await touch(tester);
        expect(store.saved, isNotNull);
      });

      testWidgets('lets the person choose between key and app', (tester) async {
        api
          ..twoFactorOn = true
          ..securityKeys.add(ownKey('k1', 'Blue'));
        await startSigningIn(tester);
        await tester.pumpAndSettle();
        expect(reader.asked, isEmpty);
        await tester.enterText(
          field('Code from your authenticator app'),
          FakeNull9Api.rightCode,
        );
        await press(tester, 'Sign in');
        expect(store.saved, isNotNull);
      });

      testWidgets('takes a code on a device without keys', (tester) async {
        KeyReader.here = null;
        api.securityKeys.add(ownKey('k1', 'Blue'));
        await startSigningIn(tester);
        await tester.pumpAndSettle();
        expect(find.textContaining("can't use security keys"), findsOneWidget);
        expect(button('Use my security key'), findsNothing);
        await tester.enterText(field('Recovery code'), FakeNull9Api.rightCode);
        await press(tester, 'Sign in');
        expect(store.saved, isNotNull);
      });
    });

    group('with smart cards', () {
      late FakeCardReader reader;

      setUp(() {
        final before = CardReader.here;
        CardReader.here = reader = FakeCardReader();
        addTearDown(() => CardReader.here = before);
        api.knowsCards = true;
      });

      Future<void> sign(WidgetTester tester) async {
        reader.sign();
        await tester.pumpAndSettle();
      }

      Future<void> enterPin(WidgetTester tester, String pin) async {
        await tester.enterText(field('PIN of the card'), pin);
        // Two dialogs are open, so the last one is meant.
        await tester.tap(button('Continue').last);
        await pumpSome(tester);
      }

      testWidgets('never leaves the person waiting for a card that crashed', (
        tester,
      ) async {
        await openPage(tester);
        await press(tester, 'Add a smart card');
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(field('Name for this card'), 'Work');
        await pressAndWait(tester, 'Continue');
        reader.crash();
        await tester.pumpAndSettle();
        expect(find.textContaining('did not answer'), findsOneWidget);
        await pressAndWait(tester, 'Try again');
        expect(reader.isWaiting, isTrue);
        await sign(tester);
      });

      testWidgets('is turned on with a card', (tester) async {
        await openPage(tester);
        await press(tester, 'Add a smart card');
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(field('Name for this card'), ' Work ');
        await pressAndWait(tester, 'Continue');
        expect(
          find.textContaining('card that you want to add'),
          findsOneWidget,
        );
        final (order, pin, chosen) = reader.asked.single;
        expect((order.purpose, pin, chosen), (CardPurpose.add, null, null));

        final several = [example('p256').$1, example('rsa').$1];
        reader.fail(CardException(CardProblem.choose, choices: several));
        await tester.pumpAndSettle();
        expect(find.text('Certificate without a name'), findsOneWidget);
        await tester.tap(find.text('Ann Example'));
        await pumpSome(tester);
        expect(reader.asked.last.$3, several.first.publicKey);

        reader.fail(const CardException(CardProblem.pinNeeded));
        await tester.pumpAndSettle();
        await enterPin(tester, '1111');
        reader.fail(const CardException(CardProblem.pinWrong, triesLeft: 2));
        await tester.pumpAndSettle();
        await enterPin(tester, '2222');
        expect(reader.asked.last.$2, '2222');
        await sign(tester);
        expect(api.log.last, 'add the card Work, others out: false');
        expect(
          find.text(FakeNull9Api.recoveryCodeList.join('\n')),
          findsOneWidget,
        );
        await press(tester, 'I saved them');
        expect(find.text('Work'), findsOneWidget);
        expect(find.textContaining('only one smart card'), findsOneWidget);
      });

      testWidgets('is turned off with a card', (tester) async {
        api.cards.add(ownKey('c1', 'Work'));
        await openPage(tester);
        await press(tester, 'Turn off two-factor sign-in');
        await tester.enterText(field('Password'), 'long enough');
        await pressAndWait(tester, 'Turn off');
        expect(reader.asked.single.$1.purpose, CardPurpose.change);
        await sign(tester);
        expect(api.cards, isEmpty);
      });

      testWidgets('removes a card with a code', (tester) async {
        api
          ..twoFactorOn = true
          ..cards.add(ownKey('c1', 'Work'));
        await openPage(tester);
        await tapOn(tester, find.byTooltip('Remove Work'));
        await tester.enterText(field('Password'), 'long enough');
        await tester.enterText(
          field('Code from your authenticator app'),
          FakeNull9Api.rightCode,
        );
        await press(tester, 'Remove');
        expect(reader.asked, isEmpty);
        expect(api.cards, isEmpty);
      });

      testWidgets('signs nothing for another server', (tester) async {
        api
          ..cards.add(ownKey('c1', 'Work'))
          ..keyName = 'other.example.org';
        await openPage(tester);
        await press(tester, 'Turn off two-factor sign-in');
        await tester.enterText(field('Password'), 'long enough');
        await press(tester, 'Turn off');
        expect(reader.asked, isEmpty);
        expect(find.textContaining('another address'), findsOneWidget);
        expect(api.cards, isNotEmpty);
      });

      testWidgets('signs in with a card', (tester) async {
        api.cards.add(ownKey('c1', 'Work'));
        await startSigningIn(tester);
        // It is the only second step, so there is nothing to choose.
        expect(reader.asked.single.$1.purpose, CardPurpose.signIn);
        await sign(tester);
        expect(store.saved, isNotNull);
      });

      testWidgets('lets the person choose between card and key', (
        tester,
      ) async {
        final before = KeyReader.here;
        final keys = FakeKeyReader();
        KeyReader.here = keys;
        addTearDown(() => KeyReader.here = before);
        api
          ..knowsKeys = true
          ..cards.add(ownKey('c1', 'Work'))
          ..securityKeys.add(ownKey('k1', 'Blue'));
        await startSigningIn(tester);
        await tester.pumpAndSettle();
        expect(reader.asked, isEmpty);
        await pressAndWait(tester, 'Use my security key');
        expect(keys.isWaiting, isTrue);
        await pressAndWait(tester, 'Cancel');
        await pressAndWait(tester, 'Use my smart card');
        await sign(tester);
        expect(store.saved, isNotNull);
      });

      testWidgets('asks which one to use for a change', (tester) async {
        final before = KeyReader.here;
        KeyReader.here = FakeKeyReader();
        addTearDown(() => KeyReader.here = before);
        api
          ..knowsKeys = true
          ..cards.add(ownKey('c1', 'Work'))
          ..securityKeys.add(ownKey('k1', 'Blue'));
        await openPage(tester);
        await press(tester, 'New recovery codes');
        await tester.enterText(field('Password'), 'long enough');
        await press(tester, 'Make new codes');
        await tester.tap(find.text('My smart card'));
        await pumpSome(tester);
        await sign(tester);
        expect(
          find.text(FakeNull9Api.recoveryCodeList.join('\n')),
          findsOneWidget,
        );
      });

      testWidgets('takes a code on a device without a card reader', (
        tester,
      ) async {
        CardReader.here = null;
        api.cards.add(ownKey('c1', 'Work'));
        await startSigningIn(tester);
        await tester.pumpAndSettle();
        expect(find.textContaining("can't use smart cards"), findsOneWidget);
        expect(button('Use my smart card'), findsNothing);
      });
    });
  });

  group('the account', () {
    Future<void> openAccount(
      WidgetTester tester, {
      Size size = _desktop,
    }) async {
      await open(tester, size: size);
      await tapOn(tester, find.byTooltip('Null9 settings'));
      if (size == _phone) await tapOn(tester, find.text('Account'));
    }

    /// The page makes only what is near the screen.
    Future<void> scrollTo(WidgetTester tester, Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // It can be there and still be below the edge of the screen.
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    /// It is at the end of the page.
    Future<void> tapDelete(WidgetTester tester) async {
      await scrollTo(tester, button('Delete account'));
      await tapOn(tester, button('Delete account'));
    }

    Future<void> openDeletion(WidgetTester tester) async {
      await openAccount(tester);
      await tapDelete(tester);
    }

    ServerDetails owned(String id, String name) => ServerDetails(
      id: id,
      name: name,
      seq: 100,
      ownerId: 'ann',
      channels: api.serverList.first.channels,
    );

    _testDesktop('shows who runs the server', (tester) async {
      await openAccount(tester);
      expect(find.text('ann on voice.example.org'), findsOneWidget);
      await scrollTo(tester, find.text('Run by: Ann'));
      expect(find.text('Run by: Ann'), findsOneWidget);
      expect(
        message('You must be at least 16 to use this server.'),
        findsOneWidget,
      );
      expect(find.textContaining('You are joining'), findsNothing);
    });

    _testDesktop('follows a server that was updated', (tester) async {
      api.host = HostInfo.nothing;
      await openAccount(tester);
      await scrollTo(tester, find.text('About this server'));
      expect(find.text('Run by: Ann'), findsNothing);
      api.host = const HostInfo(name: 'Ann');
      live.drop();
      await tester.pump(const Duration(seconds: 5));
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
      expect(find.text('Run by: Ann'), findsOneWidget);
    });

    _testDesktop('says when it cannot, and tries again', (tester) async {
      await open(tester);
      api.failure = ApiException.offline;
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await scrollTo(tester, button('Try again'));
      expect(find.text('Could not reach the server'), findsOneWidget);
      api.failure = null;
      await tapOn(tester, button('Try again'));
      expect(find.text('Run by: Ann'), findsOneWidget);
    });

    _testDesktop('is deleted with the password', (tester) async {
      await openDeletion(tester);
      expect(
        message(
          'This deletes your account on voice.example.org and in every server '
          'there. It cannot be undone.',
        ),
        findsOneWidget,
      );
      await tester.enterText(field('Password'), 'long enough');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(api.log, isNot(contains(startsWith('delete account'))));
      await tapOn(tester, button('Delete my account'));
      expect(api.log, contains('delete account with long enough'));
      expect(find.textContaining('Your account was deleted.'), findsOneWidget);
      expect(button('Join server'), findsOneWidget);
    });

    _testDesktop('stays after a wrong password or no answer', (tester) async {
      await openDeletion(tester);
      const wrong = 'That is not your password. Nothing was deleted.';
      api.failure = const ApiException(ApiProblem.forbidden, wrong);
      await tapOn(tester, button('Delete my account'));
      expect(find.text(wrong), findsOneWidget);
      api.failure = ApiException.offline;
      await tapOn(tester, button('Delete my account'));
      expect(find.text(perhapsDeleted), findsOneWidget);
      await tapOn(tester, button('Cancel'));
      expect(find.text('Your profile'), findsOneWidget);
    });

    _testDesktop('waits until their servers are gone', (tester) async {
      api.serverList = [owned('s1', 'nullHybrid'), owned('s2', 'Friday raids')];
      await openDeletion(tester);
      expect(find.textContaining('You own 2 servers.'), findsOneWidget);
      expect(field('Password'), findsNothing);

      await tapOn(tester, button('Hand over').first);
      await tapOn(tester, find.text('Ben'));
      await tapOn(tester, button('Continue'));
      expect(find.text('Hand over nullHybrid to Ben?'), findsOneWidget);
      expect(api.log, isNot(contains(startsWith('hand s1'))));
      await tester.enterText(field('Password'), 'long enough');
      await tapOn(tester, button('Hand over').last);
      expect(api.log, contains('hand s1 to $benId with long enough'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('You own 1 server.'), findsOneWidget);

      await tapOn(tester, button('Delete server'));
      expect(find.text('Delete Friday raids?'), findsOneWidget);
      expect(find.textContaining('It cannot be undone.'), findsWidgets);
      expect(api.log, isNot(contains(startsWith('delete server s2'))));
      await tester.enterText(field('Password'), 'long enough');
      await tapOn(tester, button('Delete server').last);
      expect(api.log, contains('delete server s2 with long enough'));
      expect(find.byType(AlertDialog), findsNothing);
      expect(field('Password'), findsOneWidget);
    });

    /// As far as the window that asks who it is.
    Future<void> handToBen(WidgetTester tester) async {
      api.serverList = [owned('s1', 'nullHybrid')];
      await openDeletion(tester);
      await tapOn(tester, button('Hand over'));
      await tapOn(tester, find.text('Ben'));
      await tapOn(tester, button('Continue'));
    }

    _testDesktop('hands over nothing after a wrong password', (tester) async {
      await handToBen(tester);
      await tester.enterText(field('Password'), 'wrong');
      const wrong = 'That is not your password.';
      api.failure = const ApiException(ApiProblem.forbidden, wrong);
      await tapOn(tester, button('Hand over').last);
      expect(find.text(wrong), findsOneWidget);
      expect(find.text('Hand over nullHybrid to Ben?'), findsOneWidget);
      api.failure = null;
      await tapOn(tester, button('Cancel').last);
      expect(find.textContaining('You own 1 server.'), findsOneWidget);
    });

    _testDesktop('hands over with a code', (tester) async {
      api.twoFactorOn = true;
      await handToBen(tester);
      await tester.enterText(field('Password'), 'long enough');
      await tester.enterText(field('Code from your authenticator app'), '1');
      await tapOn(tester, button('Hand over').last);
      expect(find.textContaining('That code is not right'), findsOneWidget);
      await tester.enterText(
        field('Code from your authenticator app'),
        FakeNull9Api.rightCode,
      );
      await tapOn(tester, button('Hand over').last);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('You own 1 server.'), findsNothing);
    });

    _testDesktop('deletes no server on one that is too old for it', (
      tester,
    ) async {
      api.serverList = [owned('s1', 'nullHybrid')];
      await openDeletion(tester);
      await tapOn(tester, button('Delete server'));
      await tester.enterText(field('Password'), 'long enough');
      api.failure = const ApiException(ApiProblem.notFound, 'Not found.');
      await tapOn(tester, button('Delete server').last);
      expect(find.textContaining('has to update it first'), findsOneWidget);
      expect(find.text('Delete nullHybrid?'), findsOneWidget);
    });

    _testDesktop('lets a smart card sign for deleting a server only', (
      tester,
    ) async {
      final before = CardReader.here;
      final reader = FakeCardReader();
      CardReader.here = reader;
      addTearDown(() => CardReader.here = before);
      api
        ..serverList = [owned('s1', 'nullHybrid')]
        ..knowsCards = true
        ..cards.add(
          SecurityKey(id: 'c1', name: 'Work', addedAt: DateTime(2026)),
        );
      await openDeletion(tester);
      await tapOn(tester, button('Delete server'));
      await tester.enterText(field('Password'), 'long enough');
      await tester.tap(button('Delete server').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(reader.asked.single.$1.purpose, CardPurpose.deleteServer);
      reader.sign();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('You own 1 server.'), findsNothing);
    });

    _testDesktop('lets a smart card sign for handing over only', (
      tester,
    ) async {
      final before = CardReader.here;
      final reader = FakeCardReader();
      CardReader.here = reader;
      addTearDown(() => CardReader.here = before);
      api
        ..knowsCards = true
        ..cards.add(
          SecurityKey(id: 'c1', name: 'Work', addedAt: DateTime(2026)),
        );
      await handToBen(tester);
      await tester.enterText(field('Password'), 'long enough');
      await tester.tap(button('Hand over').last);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(reader.asked.single.$1.purpose, CardPurpose.giveServer);
      reader.sign();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('You own 1 server.'), findsNothing);
    });

    _testDesktop('says that the call ends, and keeps its controls', (
      tester,
    ) async {
      await open(tester);
      await tapOn(tester, find.text('Workshop'));
      await tapOn(tester, find.byTooltip('Null9 settings'));
      await tapDelete(tester);
      expect(find.text('You will leave the call you are in.'), findsOneWidget);
      await tapOn(tester, button('Mute'));
      expect(calls.state.value.isMuted, isTrue);
    });

    _testDesktop('of someone else leaves an empty place', (tester) async {
      final root = api.post('netcode', 'their words');
      api.post('netcode', 'an answer', by: 'ann', root: root.id);
      api.eraseAuthor(benId);
      await open(tester);
      expect(find.text('Deleted account'), findsOneWidget);
      expect(find.text('This message was deleted.'), findsOneWidget);
      expect(find.text('D'), findsNothing);
    });

    for (final size in [_desktop, _phone]) {
      testWidgets('can be read and used at $size', (tester) async {
        final handle = tester.ensureSemantics();
        if (size == _phone) {
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          api.serverList = [owned('s1', 'A server with a rather long name')];
        }
        await openAccount(tester, size: size);
        await expectLater(tester, meetsGuideline(textContrastGuideline));
        await tapDelete(tester);
        for (var n = 0; n < 4; n++) {
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await tester.drag(find.byType(ListView).last, const Offset(0, -400));
          await tester.pumpAndSettle();
        }
        handle.dispose();
      });
    }
  });

  group('settings', () {
    Future<void> openSettings(WidgetTester tester) async {
      await tapOn(tester, find.byTooltip('Null9 settings'));
    }

    _testDesktop('open beside the call controls', (tester) async {
      await open(tester);
      await tapOn(tester, find.text('Workshop'));
      await openSettings(tester);
      expect(find.text('Your profile'), findsOneWidget);
      await tapOn(tester, button('Mute'));
      expect(calls.state.value.isMuted, isTrue);
      await tapOn(tester, find.text('Updates'));
      expect(find.text('Patch notes'), findsOneWidget);
      await tapOn(tester, find.byTooltip('Close settings'));
      expect(find.text('netcode'), findsOneWidget);
      await openSettings(tester);
      await tapOn(tester, find.text('In Workshop'));
      expect(find.text('Colors'), findsNothing);
    });

    _testDesktop('open and close with one button that says so', (tester) async {
      await open(tester);
      expect(find.text('Settings'), findsOneWidget);
      await tapOn(tester, find.text('Settings'));
      expect(find.text('Null9 settings'), findsOneWidget);
      await tapOn(tester, find.text('Settings'));
      expect(find.text('Null9 settings'), findsNothing);
      expect(find.text('netcode'), findsWidgets);
    });

    testWidgets('are one tap away on a phone', (tester) async {
      await open(tester, size: _phone);
      await tapOn(tester, find.byIcon(Icons.settings_outlined).first);
      expect(find.text('Null9 settings'), findsOneWidget);
      expect(find.text('Voice and sound'), findsOneWidget);
    });

    _testDesktop('hold the microphone choices, also in a call', (tester) async {
      await open(tester);
      await openSettings(tester);
      await tapOn(tester, find.text('Voice and sound'));
      expect(button('Test my microphone'), findsOneWidget);
      await tapOn(tester, find.text('While I hold a key'));
      expect(voice.settings.mode, VoiceMode.pushToTalk);
      calls.state.value = const CallState(phase: CallPhase.inCall);
      await tester.pumpAndSettle();
      expect(button('Test my microphone'), findsNothing);
      calls.level.add(0.5);
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      calls.state.value = const CallState();
      await tester.pumpAndSettle();
      expect(button('Test my microphone'), findsOneWidget);
    });

    _testDesktop('close when a server is chosen', (tester) async {
      await open(tester);
      await openSettings(tester);
      await tapOn(tester, find.text('nullHybrid'));
      expect(find.text('Colors'), findsNothing);
    });

    _testDesktop('change the look of the whole app', (tester) async {
      await open(tester);
      await openSettings(tester);
      await tapOn(tester, find.text('Look'));
      await findOnLook(tester, find.text('Ember'));
      await tapOn(tester, find.text('Ember'));
      expect(settings.look.name, 'Ember');
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.theme!.scaffoldBackgroundColor, settings.look.background);
    });

    testWidgets('go from the list to a page and back', (tester) async {
      await open(tester, size: _phone);
      await openSettings(tester);
      expect(find.text('Colors'), findsNothing);
      await tapOn(tester, find.text('Look'));
      expect(find.text('Interface'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Updates'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('netcode'), findsOneWidget);
    });

    testWidgets('fit with very large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester, size: _phone);
      await openSettings(tester);
      await tapOn(tester, find.text('Look'));
      final page = tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(ListView).first,
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      // Down to the end, however long the page gets. The limit only ends a test gone wrong.
      for (var n = 0; n < 500 && page.extentAfter > 0; n++) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(page.extentAfter, 0);
      expect(find.text('Paste a theme'), findsOneWidget);
    });

    for (final size in [_desktop, _phone]) {
      testWidgets('have readable text and named buttons at $size', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        settings.saveTheme(Look.readyMade.last.copyWith(name: 'Mine'));
        await open(tester, size: size);
        await openSettings(tester);
        await tapOn(tester, find.text('Look'));
        for (var n = 0; n < 4; n++) {
          await expectLater(tester, meetsGuideline(textContrastGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          if (size == _desktop) break;
          await tester.drag(find.byType(ListView).first, const Offset(0, -400));
          await tester.pumpAndSettle();
        }
        handle.dispose();
      });
    }
  });

  for (final size in [_desktop, _phone]) {
    testWidgets('has readable text and named buttons at $size', (tester) async {
      final handle = tester.ensureSemantics();
      final root = api.post(
        'netcode',
        'root `code` <@$benId> https://a.example\n\n```\nblock\n```',
      );
      api.post('netcode', 'reply', root: root.id);
      await open(tester, size: size);
      if (size == _phone) await tapOn(tester, find.text('netcode'));
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
