import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/invites/invite_links.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
import 'package:null9/state/app_model.dart';
import 'package:null9/state/session_store.dart';
import 'package:null9/state/settings.dart';
import 'package:null9/streamer_mode/streamer_mode.dart';
import 'package:null9/updates/update_checks.dart';
import 'package:material_ui/material_ui.dart';

import '../fake_call_service.dart';
import '../fake_live.dart';
import '../fake_null9_api.dart';
import '../fake_releases.dart';
import '../fake_session_store.dart';
import '../fake_settings_store.dart';
import '../fake_voice.dart';
import '../notifications/fake_notices.dart';

const _code = 'aB3-invite_code-9xQ7wA';
const _link = 'null9://voice.example.org/invite#$_code';

/// None of these may do anything.
const _notInvites = [
  '',
  'null9:',
  'null9://',
  'null9://voice.example.org',
  'null9://voice.example.org/invite',
  'null9://voice.example.org/invite#',
  'null9://voice.example.org/invite#short',
  'null9://voice.example.org/invite#$_code#$_code',
  'null9://voice.example.org/invite#$_code ',
  'null9://voice.example.org/invite#$_code\n',
  'null9://voice.example.org/invite#$_code%20',
  'null9://voice.example.org/invite?x=1#$_code',
  'null9://voice.example.org/other#$_code',
  'null9://ann:secret@voice.example.org/invite#$_code',
  'null9://ann@voice.example.org/invite#$_code',
  'null9://voice.example.org:port/invite#$_code',
  'null9://voice.example.org:99999999/invite#$_code',
  'null9://voice.exämple.org/invite#$_code',
  'null9:///invite#$_code',
  'null9://voice.example.org/../invite#$_code',
  'https://voice.example.org/invite#$_code',
  '--$_link',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Settings settings;
  late FakeNull9Api api;
  late FakeCallService calls;

  setUp(() {
    api = FakeNull9Api();
    calls = FakeCallService();
    settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesLater = true;
  });

  test('a link is read', () {
    final links = InviteLinks(settings, arguments: ['--other', _link]);
    addTearDown(links.dispose);
    expect('${links.take()}', 'voice.example.org#$_code');
    expect(links.take(), isNull);
    links.open('null9://Voice.example.org:8443/invite#$_code');
    expect('${links.take()}', 'voice.example.org:8443#$_code');
  });

  test('odd and harmful links do nothing', () {
    final links = InviteLinks(settings)
      ..addListener(() => fail('It told the app.'));
    addTearDown(links.dispose);
    for (final link in [..._notInvites, null, 7, 'x' * 100000]) {
      links.open(link);
      expect(links.take(), isNull, reason: '$link');
    }
  });

  test('they need the switch', () {
    settings.triesLater = false;
    final links = InviteLinks(settings, arguments: [_link]);
    addTearDown(links.dispose);
    expect(links.take(), isNull);
  });

  /// As the system does while the app runs.
  Future<void> press(WidgetTester tester, String link) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'null9/links',
      const StandardMethodCodec().encodeMethodCall(MethodCall('open', link)),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  Future<AppModel> open(
    WidgetTester tester, {
    required bool isSignedIn,
    List<String> arguments = const [],
  }) async {
    final live = FakeLive();
    final voice = voiceFor(calls);
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = isSignedIn
            ? SavedSession(
                ServerAddress.parse('voice.example.org'),
                'token',
                api.account,
              )
            : null,
      voice: voice,
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
    );
    final notifications = AppNotifications(
      app: app,
      device: settings,
      system: FakeNotices(),
    );
    final links = InviteLinks(settings, arguments: arguments);
    await tester.pumpWidget(
      Null9(
        app: app,
        settings: settings,
        updates: UpdateChecks(settings, source: FakeReleases())..isOn = false,
        notifications: notifications,
        links: links,
      ),
    );
    addTearDown(links.dispose);
    addTearDown(notifications.dispose);
    await app.start();
    await tester.pumpAndSettle();
    if (isSignedIn) {
      live.ready({'s1': 100});
      await tester.pumpAndSettle();
    }
    addTearDown(app.dispose);
    return app;
  }

  testWidgets(
    'without an account, it says where it leads and nothing is sent',
    (tester) async {
      await open(tester, isSignedIn: false, arguments: [_link]);
      expect(find.text('Join this server?'), findsOneWidget);
      expect(find.text('voice.example.org'), findsOneWidget);
      expect(find.textContaining('contacts this server'), findsOneWidget);
      expect(api.log, isEmpty);

      await press(tester, 'null9://other.example.org/invite#$_code');
      expect(find.text('other.example.org'), findsOneWidget);
      expect(api.log, isEmpty);

      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(find.text('Join a server'), findsOneWidget);
      expect(api.log, isEmpty);

      await press(tester, _link);
      await tester.tap(find.text('Go on'));
      await tester.pumpAndSettle();
      expect(api.log, contains('about'));
      expect(find.text('Make an account'), findsOneWidget);
    },
  );

  testWidgets('someone who is signed in there is asked', (tester) async {
    await open(tester, isSignedIn: true);
    await press(tester, _link);
    expect(find.text('voice.example.org'), findsOneWidget);
    expect(api.log, isNot(contains('accept $_code')));
    // Pressed again: it waits for the answer to the first.
    await press(tester, _link);
    expect(find.byType(AlertDialog), findsOneWidget);

    api.failure = const ApiException(ApiProblem.forbidden, 'Not valid.');
    await tester.tap(find.text('Go on'));
    await tester.pumpAndSettle();
    expect(find.text('Not valid.'), findsOneWidget);
    api.failure = null;
    await tester.tap(find.text('Go on'));
    await tester.pumpAndSettle();
    expect(api.log, contains('accept $_code'));

    // The second one.
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('during a call, it waits in a note', (tester) async {
    await open(tester, isSignedIn: true);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await press(tester, _link);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Look at it'));
    await tester.pumpAndSettle();
    expect(find.text('Join this server?'), findsOneWidget);
    expect(api.log, isNot(contains('accept $_code')));
    calls.state.value = const CallState();
    await tester.pumpAndSettle();
  });

  testWidgets('after a call, it asks about one that waited', (tester) async {
    await open(tester, isSignedIn: true);
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await press(tester, _link);
    // Changing to another channel is not the end.
    calls.state.value = const CallState();
    await tester.pump(const Duration(seconds: 1));
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await tester.pump(const Duration(seconds: 40));
    await tester.pumpAndSettle();
    expect(find.text('Look at it'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);

    calls.state.value = const CallState();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Join this server?'), findsOneWidget);
    expect(api.log, isNot(contains('accept $_code')));
  });

  testWidgets('one for another address is not used', (tester) async {
    await open(tester, isSignedIn: true);
    const other = 'null9://other.example.org/invite#$_code';
    await press(tester, other);
    expect(find.text('other.example.org'), findsOneWidget);
    expect(find.text('Go on'), findsNothing);
    expect(find.textContaining(_code), findsNothing);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();

    StreamerMode.setUse(settings, StreamerModeUse.always);
    await press(tester, other);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.textContaining('example.org'), findsNothing);
    expect(api.log, isNot(contains('accept $_code')));
  });
}
