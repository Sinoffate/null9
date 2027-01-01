import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/call/call_service.dart';
import 'package:null9/call/share_support.dart';
import 'package:null9/notifications/app_notifications.dart';
import 'package:null9/screens/null9.dart';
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

void main() {
  late FakeNull9Api api;
  late FakeCallService calls;

  Future<void> openCall(
    WidgetTester tester, {
    bool triesNext = true,
    bool canBeOneApp = true,
    double text = 1,
  }) async {
    api = FakeNull9Api();
    calls = FakeCallService(
      shareSupport: ShareSupport(
        screens: true,
        windows: canBeOneApp,
        desktopAsks: true,
        isPhone: true,
      ),
    );
    tester.platformDispatcher
      ..accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        disableAnimations: true,
      )
      ..textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.view
      ..physicalSize = const Size(390, 844)
      ..devicePixelRatio = 1
      ..display.size = const Size(1080, 2400);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.display.reset);
    final live = FakeLive();
    final settings = Settings(FakeSettingsStore())
      ..isTestVersion = true
      ..triesNext = triesNext;
    final app = AppModel(
      store: FakeSessionStore()
        ..saved = SavedSession(
          ServerAddress.parse('voice.example.org'),
          'token',
          api.account,
        ),
      voice: voiceFor(calls),
      makeApi: (_) => api,
      connectLive: (_, _) => live.connect(),
      settings: settings,
      knownDevices: KnownDevices(
        FakeSecretStore(),
        now: () => DateTime(2026, 12, 3),
        shapesOf: (name) => {name.toLowerCase()},
      ),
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
    live.ready({'s1': 100});
    await tester.pumpAndSettle();
    addTearDown(app.dispose);
    await tester.tap(find.text('Workshop'));
    await tester.pumpAndSettle();
    if (find.text('Join call').evaluate().isNotEmpty) {
      await tester.tap(find.text('Join call'));
      await tester.pumpAndSettle();
    }
    expect(calls.state.value.phase, CallPhase.inCall);
  }

  Future<void> tapOn(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('is not there without the switch for 0.5.0', (tester) async {
    await openCall(tester, triesNext: false);
    expect(find.text('Share your screen'), findsNothing);
  });

  testWidgets('warns about notifications before anything is shared', (
    tester,
  ) async {
    await openCall(tester);
    await tapOn(tester, 'Share your screen');
    expect(find.text('Notifications can show in the picture'), findsOneWidget);
    expect(find.textContaining('Share a single app'), findsOneWidget);
    expect(calls.shared, isNull);
    await tapOn(tester, 'Cancel');
    expect(calls.shared, isNull);
  });

  testWidgets(
    'does not speak of a single app where Android has no such choice',
    (tester) async {
      await openCall(tester, canBeOneApp: false);
      await tapOn(tester, 'Share your screen');
      expect(
        find.text('Notifications can show in the picture'),
        findsOneWidget,
      );
      expect(find.textContaining('single app'), findsNothing);
    },
  );

  testWidgets('goes on without a list, with the recommended picture', (
    tester,
  ) async {
    await openCall(tester);
    await tapOn(tester, 'Share your screen');
    expect(find.text('Screen 1'), findsNothing);
    expect(find.text('Resolution'), findsNothing);
    await tapOn(tester, 'Go on');
    expect(calls.shared?.kind, ShareKind.screen);
    // Lines are counted as if the phone was held sideways, so never 2400.
    expect(calls.sharedHeight, 720);
    expect(calls.sharedFrameRate, 30);
    expect(calls.isSharedWithSound, isFalse);
  });

  testWidgets('shares the picture that was picked', (tester) async {
    await openCall(tester);
    await tapOn(tester, 'Share your screen');
    await tester.tap(find.textContaining('Recommended:'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1080p, 60 fps').last);
    await tester.pumpAndSettle();
    await tapOn(tester, 'Go on');
    expect(calls.sharedHeight, 1080);
    expect(calls.sharedFrameRate, 60);
    expect(calls.sharedKbps, isNull);
  });

  testWidgets('offers the picture of last time again', (tester) async {
    await openCall(tester);
    await tapOn(tester, 'Share your screen');
    await tester.tap(find.textContaining('Recommended:'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1080p, 30 fps').last);
    await tester.pumpAndSettle();
    await tapOn(tester, 'Go on');
    calls.shared = null;
    calls.state.value = const CallState(phase: CallPhase.inCall);
    await tester.pumpAndSettle();
    await tapOn(tester, 'Share your screen');
    await tapOn(tester, 'Go on');
    expect(calls.shared, isNotNull);
    expect(calls.sharedHeight, 1080);
    expect(calls.sharedFrameRate, 30);
  });

  testWidgets('has a button to stop', (tester) async {
    await openCall(tester);
    calls.state.value = const CallState(
      phase: CallPhase.inCall,
      shares: [
        CallShare(id: 'mine', name: 'Ana', isMine: true, isEncrypted: true),
      ],
    );
    await tester.pumpAndSettle();
    await tapOn(tester, 'Stop sharing');
    expect(calls.stopShareCount, 1);
  });

  testWidgets('fits with large text', (tester) async {
    await openCall(tester, text: 2);
    await tapOn(tester, 'Share your screen');
    await tapOn(tester, 'Go on');
    expect(calls.shared, isNotNull);
  });
}
